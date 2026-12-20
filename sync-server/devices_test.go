package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestNowPlayingWakesWaiters(t *testing.T) {
	d := OpenDevices(t.TempDir())
	done := make(chan struct{})
	defer close(done)
	go d.Poll("tv1", "Living Room", "", time.Second, done, nil)
	time.Sleep(20 * time.Millisecond)

	list, v := d.List()
	if len(list) != 1 || !list[0].Online || list[0].Playing != nil {
		t.Fatalf("unexpected list %+v", list)
	}
	woke := make(chan struct{})
	go func() { d.Wait(v, 5*time.Second, done, nil); close(woke) }()
	d.Report("tv1", &NowPlaying{Title: "A", Position: 12})
	select {
	case <-woke:
	case <-time.After(time.Second):
		t.Fatal("Wait didn't wake on a report")
	}
	list, v2 := d.List()
	if v2 == v || list[0].Playing == nil || list[0].Playing.Title != "A" || list[0].Playing.At == 0 {
		t.Fatalf("report not listed: %+v v=%d", list[0].Playing, v2)
	}
	// Clearing twice only counts once.
	d.Report("tv1", nil)
	_, v3 := d.List()
	d.Report("tv1", nil)
	if _, v4 := d.List(); v4 != v3 {
		t.Fatal("a repeated clear bumped the version")
	}
	// Wait returns at once for an old version.
	start := time.Now()
	d.Wait(v, time.Second, done, nil)
	if time.Since(start) > 100*time.Millisecond {
		t.Fatal("Wait blocked on an old version")
	}
}

// The remote's track choices reach the TV with their fields, and its menus come back to the page.
func TestTrackControlsPassThrough(t *testing.T) {
	s := &server{devices: OpenDevices(t.TempDir())}
	done := make(chan struct{})
	defer close(done)
	got := make(chan []Command, 1)
	go func() { got <- s.devices.Poll("tv1", "TV", "", 2*time.Second, done, nil) }()
	time.Sleep(20 * time.Millisecond)

	post := func(body string) int {
		w := httptest.NewRecorder()
		s.handleDevice(w, httptest.NewRequest(http.MethodPost, "/api/devices/tv1/control", strings.NewReader(body)))
		return w.Code
	}
	for _, bad := range []string{`{"action":"explode"}`, `{"action":"subtitle","upload":"../../etc"}`, `{"action":"subtitle","fileId":-1}`} {
		if code := post(bad); code != http.StatusBadRequest {
			t.Errorf("%s: HTTP %d", bad, code)
		}
	}
	if code := post(`{"action":"subtitle","fileId":123,"language":"tr","label":"Movie.2024.TR","videoId":"nope"}`); code != http.StatusOK {
		t.Fatalf("HTTP %d", code)
	}
	cmds := <-got
	if len(cmds) != 1 || cmds[0].Kind != "control" || cmds[0].Action != "subtitle" || cmds[0].FileID != 123 ||
		cmds[0].Language != "tr" || cmds[0].Label != "Movie.2024.TR" || cmds[0].VideoID != "" {
		t.Fatalf("command %+v", cmds)
	}

	s.devices.Report("tv1", &NowPlaying{Title: "A", Tracks: json.RawMessage(`{"subtitle":"s0"}`)})
	list, _ := s.devices.List()
	if string(list[0].Playing.Tracks) != `{"subtitle":"s0"}` {
		t.Fatalf("tracks %s", list[0].Playing.Tracks)
	}
}
