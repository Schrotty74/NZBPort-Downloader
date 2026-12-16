package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"time"

	directsearch "github.com/Tensai75/nntpDirectSearch"
	"github.com/Tensai75/nntpPool"
	"github.com/Tensai75/nzbparser"
	"github.com/Tensai75/subjectparser"
)

const (
	maxConnections           = 15
	articleBudget            = uint(2_000_000)
	maxRecentRange           = uint(500_000)
	overviewStep             = uint(20_000)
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
	Start       *int64   `json:"start,omitempty"`
	End         *int64   `json:"end,omitempty"`
	Focus       *int64   `json:"focus,omitempty"`
	Connections int      `json:"connections"`
}

type response struct {
	Status string `json:"status"`
	NZB    []byte `json:"nzb,omitempty"`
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
		OverviewTimeout:            10,
		OverviewRetries:            3,
		BoundariesScannerStep:      128,
		BoundariesScannerTolerance: 15,
	}); err != nil {
		return response{Status: "serverError"}
	}

	failures := 0
	budget := articleBudget
	truncatedRecentRange := false
	datedRangeLimit := false
	for _, group := range uniqueNonempty(req.Groups) {
		if err := search.SwitchToGroup(group); err != nil {
			failures++
			continue
		}
		if req.Start != nil {
			var scanned []articleRange
			var groupCandidates map[string]*nzbparser.Nzb
			for _, window := range req.dateWindows() {
				bounds, err := search.BoundariesScanner(time.Unix(window[0], 0), time.Unix(window[1], 0), nil)
				if err != nil {
					failures++
					continue
				}
				wanted := articleRange{bounds.FirstMessage.MessageID, bounds.LastMessage.MessageID}
				todo := wanted.excluding(scanned)
				var required uint
				for _, piece := range todo {
					required += piece.last - piece.first + 1
				}
				if required > budget {
					datedRangeLimit = true
					continue
				}
				for _, piece := range todo {
					budget -= piece.last - piece.first + 1
					candidates, err := search.MessageScanner(req.Header, piece.first, piece.last, nil)
					if err != nil {
						failures++
						continue
					}
					scanned = append(scanned, piece)
					mergeCandidates(&groupCandidates, candidates)
				}
				if result := resolveMerged(groupCandidates); result.Status != "noCompleteMatch" {
					return result
				}
			}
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
			candidates, err := search.MessageScanner(req.Header, start, end, nil)
			budget -= width // Count the actual article range scanned, without overlap.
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

	if datedRangeLimit {
		return response{Status: "limitReached"}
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

type articleRange struct {
	first, last uint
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
	if req.Focus == nil || *req.Focus <= full[0] || *req.Focus >= full[1] {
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
			if !contains(target.Groups, group) {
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

func contains(values []string, value string) bool {
	for _, candidate := range values {
		if candidate == value {
			return true
		}
	}
	return false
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
