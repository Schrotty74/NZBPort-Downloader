package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/Tensai75/nzbparser"
)

func TestNoDateSearchStartsWithNewest20kAndReturnsCompleteNZB(t *testing.T) {
	addr, ranges := fakeNNTP(t)
	result := runTestSearch(t, addr, []string{"alt.test"}, 5, "token")
	if result.Status != "found" || !strings.Contains(string(result.NZB), "token.mkv") {
		t.Fatalf("expected a complete NZB, got %q", result.Status)
	}
	if len(ranges) != 1 || <-ranges != "XOVER 480001-500000" {
		t.Fatal("expected one 20,000-article request for the initial window")
	}
}

func TestNoDateSearchRetainsBatchWindowsAndArticleBudget(t *testing.T) {
	addr, ranges := fakeNNTP(t)
	result := runTestSearch(t, addr, []string{"alt.one", "alt.two", "alt.three", "alt.four", "alt.five"}, 1, "absent")
	if result.Status != "limitReached" || len(ranges) != 400 {
		t.Fatalf("status = %q, requests = %d, want four groups of 100 requests", result.Status, len(ranges))
	}
	for i := 0; i < 400; i++ {
		end := 501_000 - (i%100)*5_000
		want := fmt.Sprintf("XOVER %d-%d", end-4_999, end)
		if got := <-ranges; got != want {
			t.Fatalf("request %d = %q, want %q", i, got, want)
		}
	}
}

func TestSearchContinuesToSecondGroupAfter90SecondsOfOverview(t *testing.T) {
	addr, ranges := fakeNNTP(t)
	started := time.Now()
	result := runTestSearch(t, addr, []string{"alt.test.slow", "alt.test"}, 5, "token")
	if elapsed := time.Since(started); elapsed <= 90*time.Second {
		t.Fatalf("search lasted %v, want more than 90 seconds", elapsed)
	}
	if result.Status != "found" || !strings.Contains(string(result.NZB), "part-2@example.test") {
		t.Fatalf("expected complete NZB from second group, got %q", result.Status)
	}
	if len(ranges) != 2 || <-ranges != "XOVER 1-20000" || <-ranges != "XOVER 480001-500000" {
		t.Fatal("expected an overview from each group in order")
	}
}

func TestOverviewTimeoutAndRetriesAreNotReportedAsNoMatch(t *testing.T) {
	addr, ranges := fakeNNTP(t)
	started := time.Now()
	result := runTestSearch(t, addr, []string{"alt.test.stalled", "alt.test.empty"}, 1, "token")
	if result.Status != "serverError" || time.Since(started) < 10*time.Second {
		t.Fatalf("expected a server error after an overview timeout, got %q", result.Status)
	}
	var got []string
	for len(ranges) > 0 {
		got = append(got, <-ranges)
	}
	want := []string{
		"XOVER 15001-20000", "XOVER 15001-20000", "XOVER 15001-20000", "XOVER 15001-20000",
		"XOVER 15001-20000", "XOVER 10001-15000", "XOVER 5001-10000", "XOVER 1-5000",
	}
	if !slices.Equal(got, want) {
		t.Fatalf("requests = %v, want %v", got, want)
	}
}

func runTestSearch(t *testing.T, addr string, groups []string, connections int, header string) response {
	t.Helper()
	input, err := os.CreateTemp(t.TempDir(), "request-*.json")
	if err != nil {
		t.Fatal(err)
	}
	defer input.Close()
	err = json.NewEncoder(input).Encode(request{
		Host: "127.0.0.1", Port: portFromAddress(t, addr),
		Groups: groups, Header: header, Connections: connections,
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := input.Seek(0, 0); err != nil {
		t.Fatal(err)
	}
	return run(input)
}

func TestValidRequestRequiresBothOptionalDates(t *testing.T) {
	start := int64(100)
	base := request{Host: "localhost", Port: 119, Groups: []string{"alt.test"}, Header: "x"}
	base.Start = &start
	if validRequest(base) {
		t.Fatal("request with only a start date should be invalid")
	}
}

func TestCompleteRejectsMissingSegment(t *testing.T) {
	nzb := testNZB()
	nzb.Files[0].Segments = nil
	nzbparser.ScanNzbFile(nzb)
	if complete(nzb) {
		t.Fatal("NZB with a missing segment should be incomplete")
	}
}

func fakeNNTP(t *testing.T) (string, chan string) {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	ranges := make(chan string, 512)
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			go serveFakeNNTP(conn, ranges)
		}
	}()
	return listener.Addr().String(), ranges
}

func serveFakeNNTP(conn net.Conn, ranges chan<- string) {
	defer conn.Close()
	_, _ = fmt.Fprint(conn, "200 ready\r\n")
	scanner := bufio.NewScanner(conn)
	writer := bufio.NewWriter(conn)
	var group string
	for scanner.Scan() {
		command := scanner.Text()
		var response string
		switch {
		case strings.HasPrefix(command, "DATE"):
			response = "111 20261211070000\r\n"
		case strings.HasPrefix(command, "GROUP "):
			group = strings.TrimPrefix(command, "GROUP ")
			if group == "alt.test.slow" || group == "alt.test.stalled" || group == "alt.test.empty" {
				response = fmt.Sprintf("211 20000 1 20000 %s\r\n", group)
			} else {
				response = fmt.Sprintf("211 501000 1 501000 %s\r\n", group)
				if group == "alt.test" {
					response = "211 500000 1 500000 alt.test\r\n"
				}
			}
		case strings.HasPrefix(command, "OVER "):
			response = "400 OVER unsupported; use XOVER\r\n"
		case strings.HasPrefix(command, "XOVER "):
			ranges <- command
			if group == "alt.test.stalled" {
				_, _ = writer.WriteString("224 overview follows\r\n")
				_ = writer.Flush()
				time.Sleep(11 * time.Second)
				return
			}
			if group == "alt.test.slow" {
				if !streamSlowOverview(writer) {
					return
				}
				continue
			}
			response = "224 overview follows\r\n"
			if group == "alt.test" && command == "XOVER 480001-500000" {
				response += "499999\t[1/1] - \"token.mkv\" yEnc (1/2)\tPoster <p@example.test>\tFri, 11 Dec 2026 07:00:00 +0000\t<message-1@example.test>\t\t512\t1\r\n" +
					"500000\t[1/1] - \"token.mkv\" yEnc (2/2)\tPoster <p@example.test>\tFri, 11 Dec 2026 07:00:00 +0000\t<part-2@example.test>\t\t512\t1\r\n"
			}
			response += ".\r\n"
		case strings.HasPrefix(command, "QUIT"):
			response = "205 closing connection\r\n"
			_, _ = writer.WriteString(response)
			_ = writer.Flush()
			return
		default:
			response = "500 unsupported command\r\n"
		}
		_, _ = writer.WriteString(response)
		if writer.Flush() != nil {
			return
		}
	}
}

func streamSlowOverview(writer *bufio.Writer) bool {
	_, _ = writer.WriteString("224 overview follows\r\n")
	for article := 1; article <= 47; article++ {
		_, _ = fmt.Fprintf(writer, "%d\tOther subject\tPoster <p@example.test>\tFri, 11 Dec 2026 07:00:00 +0000\t<other-%d@example.test>\t\t512\t1\r\n", article, article)
		if writer.Flush() != nil {
			return false
		}
		if article < 47 {
			time.Sleep(2 * time.Second)
		}
	}
	_, _ = writer.WriteString(".\r\n")
	return writer.Flush() == nil
}

func testNZB() *nzbparser.Nzb {
	nzb := &nzbparser.Nzb{Files: nzbparser.NzbFiles{{
		Subject:       "release-token [1/1] \"token.mkv\" (1/1) yEnc",
		Poster:        "Poster <p@example.test>",
		TotalSegments: 1,
		Segments:      nzbparser.NzbSegments{{Number: 1, Id: "message@example.test", Bytes: 5}},
	}}}
	nzbparser.ScanNzbFile(nzb)
	return nzb
}

func portFromAddress(t *testing.T, address string) int {
	t.Helper()
	_, port, err := net.SplitHostPort(address)
	if err != nil {
		t.Fatal(err)
	}
	var value int
	if _, err := fmt.Sscanf(port, "%d", &value); err != nil {
		t.Fatal(err)
	}
	return value
}

func TestExactUploadTimestampChecksClosestWindowFirst(t *testing.T) {
	start, focus, end := int64(10000), int64(16000), int64(22000)
	req := request{Start: &start, Focus: &focus, End: &end}
	got := req.dateWindows()
	want := [][2]int64{{15100, 16900}, {14200, 17800}, {10000, 22000}}
	if !slices.Equal(got, want) {
		t.Fatalf("date windows = %v, want %v", got, want)
	}
	req.Focus = nil
	if got := req.dateWindows(); len(got) != 1 || got[0] != want[2] {
		t.Fatalf("date without time = %v, want %v", got, want[2:])
	}
}

func TestExpandedDateSearchOnlyReadsNewArticleNumbers(t *testing.T) {
	wanted := articleRange{10, 50}
	scanned := []articleRange{{18, 30}, {45, 70}, {10, 10}}
	want := []articleRange{{11, 17}, {31, 44}}
	if got := wanted.excluding(scanned); !slices.Equal(got, want) {
		t.Fatalf("remaining ranges = %v, want %v", got, want)
	}
}

func TestDayOnlyDateChecksExact24HourDayBeforeExpanding(t *testing.T) {
	start, end := int64(0), int64(48*3600)
	req := request{Start: &start, End: &end}
	wantPass1 := [][2]int64{{0, 48 * 3600}}
	if got := req.dateWindows(); !slices.Equal(got, wantPass1) {
		t.Fatalf("pass 1 day-only date windows = %v, want %v", got, wantPass1)
	}
	req.UnboundedDate = true
	wantPass2 := [][2]int64{{12 * 3600, 36 * 3600}, {0, 48 * 3600}}
	if got := req.dateWindows(); !slices.Equal(got, wantPass2) {
		t.Fatalf("pass 2 day-only date windows = %v, want %v", got, wantPass2)
	}
}

func TestArticleRangeChunks(t *testing.T) {
	cases := []struct {
		name string
		r    articleRange
		size uint
		want []articleRange
	}{
		{"exact multiple", articleRange{1, 600}, 200, []articleRange{{1, 200}, {201, 400}, {401, 600}}},
		{"remainder", articleRange{10, 25}, 10, []articleRange{{10, 19}, {20, 25}}},
		{"smaller than chunk", articleRange{5, 8}, 10, []articleRange{{5, 8}}},
		{"empty inverted", articleRange{10, 5}, 10, nil},
		{"zero size", articleRange{10, 25}, 0, []articleRange{{10, 25}}},
	}
	for _, tc := range cases {
		if got := tc.r.chunks(tc.size); !slices.Equal(got, tc.want) {
			t.Fatalf("%s: chunks(%v, %d) = %v, want %v", tc.name, tc.r, tc.size, got, tc.want)
		}
	}
}

func TestSortDatedPlansPrefersSmallestRangeAndKeepsTieOrder(t *testing.T) {
	if got := rangeCount([]articleRange{{10, 19}, {30, 34}}); got != 15 {
		t.Fatalf("rangeCount = %d, want 15", got)
	}
	plans := []datedGroupPlan{
		{group: "alt.large", count: 5_000_000},
		{group: "alt.tie.first", count: 50_000},
		{group: "alt.tie.second", count: 50_000},
	}
	sortDatedPlans(plans)
	want := []string{"alt.tie.first", "alt.tie.second", "alt.large"}
	got := []string{plans[0].group, plans[1].group, plans[2].group}
	if !slices.Equal(got, want) {
		t.Fatalf("order = %v, want %v", got, want)
	}
}
