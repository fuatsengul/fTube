package main

import (
	"fmt"
	"net/http"
	"testing"
	"time"
)

func TestSyncWakesBothScreens(t *testing.T) {
	s, mux := newTestServer(t)
	mux.HandleFunc("/v1/commands", s.requireOwner(s.handleCommands))
	mux.HandleFunc("/api/devices", s.requireAuth(s.handleDevices))
	_, seq := s.store.Stats()
	// Pre-register the TV so the browser won't wake just because the TV appeared.
	s.devices.Poll("tv", "TV", "", 0, nil, nil)
	_, version := s.devices.List()
	responses := make(chan map[string]any, 2)
	for _, path := range []string{
		fmt.Sprintf("/api/devices?since=%d&syncSeq=%d", version, seq),
		fmt.Sprintf("/v1/commands?device=tv&syncSeq=%d", seq),
	} {
		go func() {
			_, out := call(t, mux, "GET", path, "owner", nil)
			responses <- out
		}()
	}
	select {
	case <-responses:
		t.Fatal("idle poll returned before a change")
	case <-time.After(30 * time.Millisecond):
	}
	r := rec("resume", "mom/v1", `{"seconds":91}`, 10)
	if _, err := s.store.Apply([]*Record{r}, "tv2"); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 2; i++ {
		select {
		case out := <-responses:
			if out["syncSeq"] != float64(seq+1) || out["changes"] != nil {
				t.Fatalf("unexpected notice: %v", out)
			}
		case <-time.After(time.Second):
			t.Fatal("screen didn't wake")
		}
	}
	// A client reconnecting after the write must not miss it.
	select {
	case <-s.store.Watch(seq):
	default:
		t.Fatal("missed change between polls")
	}
	ch := s.store.Watch(seq + 1)
	s.store.Apply([]*Record{r}, "tv2")
	select {
	case <-ch:
		t.Fatal("duplicate woke listeners")
	default:
	}
}

func TestRejectedBatchNeverPublished(t *testing.T) {
	s, _ := newTestServer(t)
	_, seq := s.store.Stats()
	for _, bad := range []*Record{nil, rec("saved", "mom/b", "{}", 0)} {
		n, err := s.store.Apply([]*Record{rec("saved", "mom/a", "{}", 1), bad}, "tv")
		if err == nil || n != 0 || s.store.Get("saved", "mom/a") != nil {
			t.Fatal("part of a failed batch was applied")
		}
	}
	if _, got := s.store.Stats(); got != seq {
		t.Fatal("failed batch advanced the cursor")
	}
}

func TestSkippedChangeReconcilesOnRetry(t *testing.T) {
	s, mux := newTestServer(t)
	tok := signIn(t, mux, "mom")
	s.store.Apply([]*Record{
		{NS: "resume", Key: "mom/v1", Deleted: true, UpdatedAt: 20},
		rec("blockedChannel", "kid/private", "{}", 20),
	}, "tv")
	_, seq := s.store.Stats()
	code, out := call(t, mux, "POST", "/v1/sync", tok, syncRequest{
		Device: "web", Since: seq, Changes: []*Record{
			rec("resume", "mom/v1", `{"seconds":50}`, 10),
			rec("blockedChannel", "kid/private", "{}", 10),
		},
	})
	if code != 200 || out["accepted"] != float64(0) || out["seq"] != float64(seq) {
		t.Fatal(out)
	}
	conflicts, _ := out["conflicts"].([]any)
	if len(conflicts) != 1 || conflicts[0].(map[string]any)["deleted"] != true {
		t.Fatalf("want only mom's tombstone, got %v", out)
	}
}

func TestSendExactFile(t *testing.T) {
	s, mux := newTestServer(t)
	s.devices.Poll("tv", "TV", "", 0, nil, nil)
	index := 0
	cmd := Command{Kind: "magnet", Magnet: "magnet:?xt=urn:btih:example", FileIndex: &index}
	code, _ := call(t, mux, http.MethodPost, "/api/devices/tv/play", "owner", cmd)
	got := s.devices.Poll("tv", "TV", "", 0, nil, nil)
	if code != 200 || len(got) != 1 || got[0].FileIndex == nil || *got[0].FileIndex != index {
		t.Fatal(code, got)
	}
}
