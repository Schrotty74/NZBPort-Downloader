package main

import (
	"cmp"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"slices"
	"strings"
	"sync"
	"time"

	directsearch "github.com/Tensai75/nntpDirectSearch"
	"github.com/Tensai75/nntpPool"
	"github.com/Tensai75/nzbparser"
	"github.com/Tensai75/subjectparser"
)

const (
	maxConnections           = 20
	articleBudget            = uint(2_000_000)
	maxRecentRange           = uint(500_000)
	overviewStep             = uint(20_000)
	datedMinChunk            = uint(200_000)
	recentBatchPerConnection = uint(5_000)
	initialRecentBatch       = uint(20_000)
)

type request struct {
	Host        string   `json:"host"`
	Port        int      `json:"port"`
	TLS         bool     `json:"tls"`
	Username    string   `json:"username"`
	Password    string   `json:"password"`
	Groups      []string `json:"groups"`
	Header      string   `json:"header"`
	Start         *int64   `json:"start,omitempty"`
	End           *int64   `json:"end,omitempty"`
	Focus         *int64   `json:"focus,omitempty"`
	UnboundedDate bool     `json:"unboundedDate,omitempty"`
	Connections   int      `json:"connections"`
}

type response struct {
	Status string `json:"status"`
	NZB    []byte `json:"nzb,omitempty"`
}

type progressEvent struct {
	Stage   string `json:"stage"`
	Group   string `json:"group"`
	Scanned uint64 `json:"scanned"`
	Total   uint64 `json:"total"`
}

type progressReporter struct {
	mu       sync.Mutex
	lastEmit time.Time
}

func (p *progressReporter) emit(ev progressEvent, force bool) {
	if p == nil {
		return
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	now := time.Now()
	if !force && now.Sub(p.lastEmit) < 250*time.Millisecond {
		return
	}
	p.lastEmit = now
	if data, err := json.Marshal(ev); err == nil {
		_, _ = os.Stderr.Write(append(data, '\n'))
	}
}

func main() {
	_ = json.NewEncoder(os.Stdout).Encode(run(os.Stdin))
}

func run(input *os.File) response {
	var req request
	if err := json.NewDecoder(input).Decode(&req); err != nil || !validRequest(req) {
		return response{Status: "serverError"}
	}

	connections := max(1, min(req.Connections, maxConnections))
	pool, err := nntpPool.New(&nntpPool.Config{
		Name:         "NZBPort Direct Search",
		Host:         req.Host,
		Port:         uint32(req.Port),
		SSL:          req.TLS,
		User:         req.Username,
		Pass:         req.Password,
		MaxConns:     uint32(connections),
		ConnWaitTime: time.Second,
		IdleTimeout:  30 * time.Second,
		HealthCheck:  true,
		// Keep the pool bounded by the requested connection count.
		MaxTooManyConnsErrors: 0,
		MaxConnErrors:         3,
	}, 1)
	if err != nil {
		return response{Status: "serverError"}
	}
	defer pool.Close()

	search, err := directsearch.New(pool, context.Background())
	if err != nil {
		return response{Status: "serverError"}
	}
	logDone := make(chan struct{})
	defer close(logDone)
	go func() {
		for {
			select {
			case <-logDone:
				return
			case <-search.Log: // Drain diagnostics; never emit server or credential data.
			}
		}
	}()
	if err := search.SetConfig(directsearch.DirectSearchConfig{
		Connections:                uint(connections),
		Step:                       overviewStep,
		OverviewTimeout:            5,
		OverviewRetries:            3,
		BoundariesScannerStep:      500,
		BoundariesScannerTolerance: 15,
	}); err != nil {
		return response{Status: "serverError"}
	}

	failures := 0
	budget := articleBudget
	truncatedRecentRange := false
	reporter := &progressReporter{}
	groups := uniqueNonempty(req.Groups)
	if req.Start != nil {
		return runDatedSearch(search, req, groups, connections, reporter)
	}
	for _, group := range groups {
		if err := search.SwitchToGroup(group); err != nil {
			failures++
			continue
		}

		last, first, err := groupRange(pool, group)
		if err != nil || first == 0 || last < first {
			failures++
			continue
		}
		end := uint(last)
		groupFirst := uint(first)
		if end-groupFirst+1 > maxRecentRange {
			groupFirst = end - maxRecentRange + 1
			truncatedRecentRange = true
		}
		total := uint64(end - groupFirst + 1)
		baseScanned := uint64(0)
		reporter.emit(progressEvent{Stage: "scanning", Group: group, Scanned: 0, Total: total}, true)
		var groupCandidates map[string]*nzbparser.Nzb
		for end >= uint(first) {
			if budget == 0 {
				return response{Status: "limitReached"}
			}
			if end < groupFirst {
				break
			}
			parallelWidth := recentBatchPerConnection * uint(connections)
			if end == uint(last) {
				parallelWidth = min(parallelWidth, initialRecentBatch)
			}
			width := min(parallelWidth, budget, end-groupFirst+1)
			start := end - width + 1
			candidates, err := search.MessageScanner(req.Header, start, end, func() {
				reporter.emit(progressEvent{Stage: "scanning", Group: group, Scanned: min(baseScanned+search.GetLinesRead(), total), Total: total}, false)
			})
			budget -= width // Count the actual article range scanned, without overlap.
			baseScanned += uint64(width)
			reporter.emit(progressEvent{Stage: "scanning", Group: group, Scanned: min(baseScanned, total), Total: total}, true)
			if err != nil {
				failures++
				break
			}
			mergeCandidates(&groupCandidates, candidates)
			if result := resolveMerged(groupCandidates); result.Status != "noCompleteMatch" {
				return result // Preserve first safely complete group wins.
			}
			if start == groupFirst {
				break
			}
			end = start - 1
		}
	}

	if failures > 0 {
		return response{Status: "serverError"}
	}
	if req.Start == nil && budget == 0 {
		return response{Status: "limitReached"}
	}
	if req.Start == nil && truncatedRecentRange {
		return response{Status: "recentRangeExhausted"}
	}
	return response{Status: "noCompleteMatch"}
}

func resolveMerged(merged map[string]*nzbparser.Nzb) response {
	var selected *nzbparser.Nzb
	for _, candidate := range merged {
		if !complete(candidate) {
			continue
		}
		if selected != nil {
			return response{Status: "ambiguous"}
		}
		selected = candidate
	}
	if selected == nil {
		return response{Status: "noCompleteMatch"}
	}
	data, err := nzbparser.Write(selected)
	if err != nil {
		return response{Status: "serverError"}
	}
	return response{Status: "found", NZB: data}
}

type datedGroupPlan struct {
	group string
	todo  []articleRange
	count uint
}

func rangeCount(ranges []articleRange) uint {
	var total uint
	for _, r := range ranges {
		if r.first <= r.last {
			total += r.last - r.first + 1
		}
	}
	return total
}

func sortDatedPlans(plans []datedGroupPlan) {
	slices.SortStableFunc(plans, func(a, b datedGroupPlan) int {
		return cmp.Compare(a.count, b.count)
	})
}

func runDatedSearch(search *directsearch.DirectSearch, req request, groups []string, connections int, reporter *progressReporter) response {
	failures := 0
	currentGroup := ""
	switchGroup := func(group string) error {
		if currentGroup == group {
			return nil
		}
		if err := search.SwitchToGroup(group); err != nil {
			currentGroup = ""
			return err
		}
		currentGroup = group
		return nil
	}

	scannedByGroup := make(map[string][]articleRange, len(groups))
	candidatesByGroup := make(map[string]map[string]*nzbparser.Nzb, len(groups))
	chunkSize := max(overviewStep*uint(connections), datedMinChunk)

	if !req.UnboundedDate {
		budget := articleBudget
		datedRangeLimit := false
		for _, group := range groups {
			if err := switchGroup(group); err != nil {
				failures++
				continue
			}
			var scanned []articleRange
			var groupCandidates map[string]*nzbparser.Nzb
			for _, window := range req.dateWindows() {
				reporter.emit(progressEvent{Stage: "boundaries", Group: group}, true)
				bounds, err := search.BoundariesScanner(time.Unix(window[0], 0), time.Unix(window[1], 0), nil)
				if err != nil {
					failures++
					continue
				}
				wanted := articleRange{bounds.FirstMessage.MessageID, bounds.LastMessage.MessageID}
				todo := wanted.excluding(scanned)
				required := rangeCount(todo)
				if required > budget {
					datedRangeLimit = true
					continue
				}
				budget -= required
				total := uint64(required)
				baseScanned := uint64(0)
				reporter.emit(progressEvent{Stage: "scanning", Group: group, Scanned: 0, Total: total}, true)
				for _, piece := range todo {
					for _, chunk := range piece.chunks(chunkSize) {
						candidates, err := search.MessageScanner(req.Header, chunk.first, chunk.last, func() {
							reporter.emit(progressEvent{Stage: "scanning", Group: group, Scanned: min(baseScanned+search.GetLinesRead(), total), Total: total}, false)
						})
						baseScanned += uint64(chunk.last - chunk.first + 1)
						reporter.emit(progressEvent{Stage: "scanning", Group: group, Scanned: min(baseScanned, total), Total: total}, true)
						if err != nil {
							failures++
							continue
						}
						scanned = append(scanned, chunk)
						mergeCandidates(&groupCandidates, candidates)
						if result := resolveMerged(groupCandidates); result.Status != "noCompleteMatch" {
							return result
						}
					}
				}
			}
		}
		if datedRangeLimit {
			return response{Status: "limitReached"}
		}
		if failures > 0 {
			return response{Status: "serverError"}
		}
		return response{Status: "noCompleteMatch"}
	}

	for _, window := range req.dateWindows() {
		plans := make([]datedGroupPlan, 0, len(groups))
		for _, group := range groups {
			if err := switchGroup(group); err != nil {
				failures++
				continue
			}
			reporter.emit(progressEvent{Stage: "boundaries", Group: group}, true)
			bounds, err := search.BoundariesScanner(time.Unix(window[0], 0), time.Unix(window[1], 0), nil)
			if err != nil {
				failures++
				continue
			}
			wanted := articleRange{bounds.FirstMessage.MessageID, bounds.LastMessage.MessageID}
			todo := wanted.excluding(scannedByGroup[group])
			count := rangeCount(todo)
			if count == 0 {
				continue
			}
			plans = append(plans, datedGroupPlan{group: group, todo: todo, count: count})
		}
		sortDatedPlans(plans)
		for _, plan := range plans {
			if err := switchGroup(plan.group); err != nil {
				failures++
				continue
			}
			total := uint64(plan.count)
			baseScanned := uint64(0)
			reporter.emit(progressEvent{Stage: "scanning", Group: plan.group, Scanned: 0, Total: total}, true)
			groupCandidates := candidatesByGroup[plan.group]
			for _, piece := range plan.todo {
				for _, chunk := range piece.chunks(chunkSize) {
					candidates, err := search.MessageScanner(req.Header, chunk.first, chunk.last, func() {
						reporter.emit(progressEvent{Stage: "scanning", Group: plan.group, Scanned: min(baseScanned+search.GetLinesRead(), total), Total: total}, false)
					})
					baseScanned += uint64(chunk.last - chunk.first + 1)
					reporter.emit(progressEvent{Stage: "scanning", Group: plan.group, Scanned: min(baseScanned, total), Total: total}, true)
					if err != nil {
						failures++
						continue
					}
					scannedByGroup[plan.group] = append(scannedByGroup[plan.group], chunk)
					mergeCandidates(&groupCandidates, candidates)
					candidatesByGroup[plan.group] = groupCandidates
					if result := resolveMerged(groupCandidates); result.Status != "noCompleteMatch" {
						return result
					}
				}
			}
		}
	}
	if failures > 0 {
		return response{Status: "serverError"}
	}
	return response{Status: "noCompleteMatch"}
}

type articleRange struct {
	first, last uint
}

func (r articleRange) chunks(size uint) []articleRange {
	if r.first > r.last {
		return nil
	}
	if size == 0 {
		return []articleRange{r}
	}
	var out []articleRange
	for start := r.first; ; {
		end := r.last
		if r.last-start >= size {
			end = start + size - 1
		}
		out = append(out, articleRange{start, end})
		if end == r.last {
			break
		}
		start = end + 1
	}
	return out
}

func (r articleRange) excluding(scanned []articleRange) []articleRange {
	pending := []articleRange{r}
	for _, existing := range scanned {
		var remaining []articleRange
		for _, piece := range pending {
			if existing.last < piece.first || existing.first > piece.last {
				remaining = append(remaining, piece)
				continue
			}
			if piece.first < existing.first {
				remaining = append(remaining, articleRange{piece.first, existing.first - 1})
			}
			if existing.last < piece.last {
				remaining = append(remaining, articleRange{existing.last + 1, piece.last})
			}
		}
		pending = remaining
	}
	return pending
}

func (req request) dateWindows() [][2]int64 {
	full := [2]int64{*req.Start, *req.End}
	if req.Focus == nil {
		if req.UnboundedDate && full[1]-full[0] == 48*3600 {
			return [][2]int64{{full[0] + 12*3600, full[1] - 12*3600}, full}
		}
		return [][2]int64{full}
	}
	if *req.Focus <= full[0] || *req.Focus >= full[1] {
		return [][2]int64{full}
	}
	var windows [][2]int64
	for _, minutes := range []int64{15, 30} {
		offset := minutes * 60
		focused := [2]int64{max(full[0], *req.Focus-offset), min(full[1], *req.Focus+offset)}
		if focused == full {
			break
		}
		windows = append(windows, focused)
	}
	return append(windows, full)
}

func validRequest(req request) bool {
	if strings.TrimSpace(req.Host) == "" || req.Port < 1 || req.Port > 65535 || strings.TrimSpace(req.Header) == "" || len(uniqueNonempty(req.Groups)) == 0 {
		return false
	}
	return (req.Start == nil && req.End == nil) || (req.Start != nil && req.End != nil && *req.Start <= *req.End)
}

func uniqueNonempty(values []string) []string {
	seen := make(map[string]struct{}, len(values))
	unique := make([]string, 0, len(values))
	for _, value := range values {
		value = strings.TrimSpace(value)
		if value == "" {
			continue
		}
		if _, ok := seen[value]; ok {
			continue
		}
		seen[value] = struct{}{}
		unique = append(unique, value)
	}
	return unique
}

func groupRange(pool nntpPool.ConnectionPool, group string) (last, first int, err error) {
	conn, err := pool.Get(context.Background())
	if err != nil {
		return 0, 0, err
	}
	defer pool.Put(conn)
	_, first, last, err = conn.Group(group)
	return last, first, err
}

func mergeCandidates(into *map[string]*nzbparser.Nzb, candidates []*nzbparser.Nzb) {
	for _, candidate := range candidates {
		if candidate == nil || len(candidate.Files) == 0 {
			continue
		}
		key := candidateIdentity(candidate)
		if key == "" {
			continue
		}
		if *into == nil {
			*into = make(map[string]*nzbparser.Nzb)
		}
		merged := (*into)[key]
		if merged == nil {
			merged = &nzbparser.Nzb{Meta: candidate.Meta}
			(*into)[key] = merged
		}
		mergeFiles(merged, candidate)
		nzbparser.ScanNzbFile(merged)
	}
}

func candidateIdentity(nzb *nzbparser.Nzb) string {
	for _, file := range nzb.Files {
		parsed, err := subjectparser.Parse(file.Subject)
		if err == nil {
			return parsed.Header + "\x00" + file.Poster + "\x00" + fmt.Sprint(parsed.TotalFiles)
		}
	}
	return ""
}

func mergeFiles(into, from *nzbparser.Nzb) {
	fileIndexes := make(map[string]int, len(into.Files))
	for i, file := range into.Files {
		fileIndexes[fileKey(file)] = i
	}
	for _, file := range from.Files {
		key := fileKey(file)
		index, exists := fileIndexes[key]
		if !exists {
			file.Segments = append([]nzbparser.NzbSegment(nil), file.Segments...)
			into.Files = append(into.Files, file)
			fileIndexes[key] = len(into.Files) - 1
			continue
		}
		target := &into.Files[index]
		seen := make(map[string]struct{}, len(target.Segments))
		for _, segment := range target.Segments {
			seen[segment.Id] = struct{}{}
		}
		for _, segment := range file.Segments {
			if _, exists := seen[segment.Id]; !exists {
				target.Segments = append(target.Segments, segment)
				seen[segment.Id] = struct{}{}
			}
		}
		for _, group := range file.Groups {
			if !slices.Contains(target.Groups, group) {
				target.Groups = append(target.Groups, group)
			}
		}
	}
}

func fileKey(file nzbparser.NzbFile) string {
	parsed, err := subjectparser.Parse(file.Subject)
	if err != nil {
		return file.Subject
	}
	return fmt.Sprintf("%s\x00%s\x00%d\x00%d\x00%s\x00%d", parsed.Header, file.Poster, parsed.File, parsed.TotalFiles, parsed.Filename, parsed.TotalSegments)
}

func complete(nzb *nzbparser.Nzb) bool {
	if nzb == nil || nzb.TotalFiles < 1 || len(nzb.Files) != nzb.TotalFiles || nzb.TotalSegments < 1 || nzb.Segments != nzb.TotalSegments {
		return false
	}
	fileNumbers := make(map[int]struct{}, len(nzb.Files))
	for _, file := range nzb.Files {
		parsed, err := subjectparser.Parse(file.Subject)
		if err == nil && parsed.TotalFiles > 1 {
			if parsed.File < 1 || parsed.File > parsed.TotalFiles {
				return false
			}
			if _, exists := fileNumbers[parsed.File]; exists {
				return false
			}
			fileNumbers[parsed.File] = struct{}{}
		}
		if file.TotalSegments < 1 || len(file.Segments) != file.TotalSegments {
			return false
		}
		seen := make(map[int]struct{}, len(file.Segments))
		for _, segment := range file.Segments {
			if segment.Number < 1 || segment.Number > file.TotalSegments || strings.TrimSpace(segment.Id) == "" {
				return false
			}
			if _, exists := seen[segment.Number]; exists {
				return false
			}
			seen[segment.Number] = struct{}{}
		}
		if len(seen) != file.TotalSegments {
			return false
		}
	}
	if len(fileNumbers) > 0 && len(fileNumbers) != nzb.TotalFiles {
		return false
	}
	return true
}
