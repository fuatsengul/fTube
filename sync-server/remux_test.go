package main

import (
	"context"
	"math"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"testing"
	"time"
)

// firstPTS is the first video and audio timestamps in a TS segment.
func firstPTS(t *testing.T, file string) (video, audio float64) {
	t.Helper()
	out, err := exec.Command("ffprobe", "-v", "error", "-show_entries", "packet=codec_type,pts_time", "-of", "csv=p=0", file).Output()
	if err != nil {
		t.Fatalf("ffprobe %s: %v", file, err)
	}
	video, audio = -1, -1
	for _, line := range strings.Split(strings.TrimSpace(string(out)), "\n") {
		kind, ts, _ := strings.Cut(line, ",")
		v, err := strconv.ParseFloat(strings.TrimSuffix(ts, ","), 64)
		if err != nil {
			continue
		}
		if kind == "video" && (video < 0 || v < video) {
			video = v
		}
		if kind == "audio" && audio < 0 {
			audio = v
		}
	}
	return
}

func TestRemuxSegmentsStartOnTheirKeyframes(t *testing.T) {
	file, _ := testMKV(t)
	if remux.ffmpeg == "" {
		t.Skip("ffmpeg not installed")
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { http.ServeFile(w, r, file) }))
	defer srv.Close()
	f, _ := os.Open(file)
	st, _ := f.Stat()
	m, err := readMKV(f, st.Size())
	f.Close()
	if err != nil {
		t.Fatal(err)
	}
	info := describeMKV(m, true)
	if !info.HLS {
		t.Fatalf("not remuxable: %s", info.Reason)
	}
	info.url = srv.URL
	want := []float64{0, 8, 17.583, 23.583}
	if len(info.starts) != len(want) {
		t.Fatalf("segments start at %v, want %v", info.starts, want)
	}
	for i, w := range want {
		if math.Abs(info.starts[i]-w) > 0.022 {
			t.Fatalf("segments start at %v, want %v", info.starts, want)
		}
	}
	if pl := string(info.playlist()); !strings.Contains(pl, "#EXTINF:8.000,\n0.ts") || !strings.Contains(pl, "#EXTINF:6.000,\n2.ts\n#EXTINF:6.4") || !strings.HasSuffix(pl, "3.ts\n#EXT-X-ENDLIST\n") {
		t.Errorf("playlist:\n%s", pl)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	check := func(key string, audio int, n int) {
		path, err := remux.segment(ctx, key, n, func(n int) (*remuxSession, error) { return remux.start(key, info, audio, n) })
		if err != nil {
			t.Fatalf("%s segment %d: %v", key, n, err)
		}
		v, a := firstPTS(t, path)
		if math.Abs(v-info.starts[n]) > 0.002 && (n > 0 || v > 0.05) { // the very start may move a frame
			t.Errorf("%s segment %d starts at %.3f, want %.3f", key, n, v, info.starts[n])
		}
		if a < 0 || math.Abs(a-info.starts[n]) > 0.1 {
			t.Errorf("%s segment %d: audio from %.3f", key, n, a)
		}
	}
	// From the start, then a seek forward into a fresh ffmpeg, with the other audio track.
	check("h/0/a0-test", 0, 0)
	check("h/0/a0-test", 0, 1)
	check("h/0/a1-test", 1, 2)
	check("h/0/a1-test", 1, 3)
	check("h/0/a0-test", 0, 3)
	vtt := string(remux.subtitles("h/0/a1-test", 0))
	if !strings.Contains(vtt, "Cue 20") || strings.Contains(vtt, "Cue 4\n") {
		t.Errorf("subtitles from the session at 17.6s:\n%s", vtt)
	}
	remux.mu.Lock()
	for k, s := range remux.sessions {
		remux.dropLocked(k)
		<-s.exited
	}
	remux.mu.Unlock()
	time.Sleep(100 * time.Millisecond) // the sessions' folders go once ffmpeg has exited
	os.RemoveAll(remux.root)
}
