package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"slices"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/Tensai75/nzbparser"
)

func TestNoDateSearchStartsWithNewest20kAndReturnsCompleteNZB(t *testing.T) {
	addr, xoverCalls := fakeNNTP(t)
	requestJSON, err := json.Marshal(request{
		Host:        strings.Split(addr, ":")[0],
		Port:        portFromAddress(t, addr),
		Groups:      []string{"alt.test"},
		Header:      "token",
		Connections: 5,
	})
	if err != nil {
		t.Fatal(err)
	}
	input, err := os.CreateTemp(t.TempDir(), "request-*.json")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := input.Write(requestJSON); err != nil {
		t.Fatal(err)
	}
	if _, err := input.Seek(0, 0); err != nil {
		t.Fatal(err)
	}
	defer input.Close()

	result := run(input)
	if result.Status != "found" {
		t.Fatalf("status = %q, want found (XOVER calls %d)", result.Status, xoverCalls.Load())
	}
	if !strings.Contains(string(result.NZB), "token.mkv") {
		t.Fatalf("returned NZB does not contain expected file: %s", result.NZB)
	}
	if got := xoverCalls.Load(); got != 4 {
		t.Fatalf("XOVER requests = %d, want four 5,000-article blocks", got)
	}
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

func fakeNNTP(t *testing.T) (string, *atomic.Int32) {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	var xoverCalls atomic.Int32
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			go serveFakeNNTP(conn, &xoverCalls)
		}
	}()
	return listener.Addr().String(), &xoverCalls
}

func serveFakeNNTP(conn net.Conn, xoverCalls *atomic.Int32) {
	defer conn.Close()
	_, _ = fmt.Fprint(conn, "200 ready\r\n")
	scanner := bufio.NewScanner(conn)
	writer := bufio.NewWriter(conn)
	for scanner.Scan() {
		command := scanner.Text()
		var response string
		switch {
		case strings.HasPrefix(command, "DATE"):
			response = "111 20261211070000\r\n"
		case strings.HasPrefix(command, "GROUP "):
			response = "211 500000 1 500000 alt.test\r\n"
		case strings.HasPrefix(command, "OVER "):
			response = "400 OVER unsupported; use XOVER\r\n"
		case strings.HasPrefix(command, "XOVER "):
			xoverCalls.Add(1)
			response = "224 overview follows\r\n"
			if command == "XOVER 495001-500000" {
				response += "499999\t[1/1] - \"token.mkv\" yEnc (1/2)\tPoster <p@example.test>\tFri, 11 Dec 2026 07:00:00 +0000\t<message-1@example.test>\t\t512\t1\r\n" +
					"500000\t[1/1] - \"token.mkv\" yEnc (2/2)\tPoster <p@example.test>\tFri, 11 Dec 2026 07:00:00 +0000\t<message-2@example.test>\t\t512\t1\r\n"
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
