package main

import (
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// testMKV builds a short Matroska file with keyframes at known, uneven times: H.264, AC3 5.1
// and AAC audio, a SubRip and an ASS subtitle. It needs ffmpeg; without it the test is skipped.
func testMKV(t *testing.T) (string, []float64) {
	t.Helper()
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not installed")
	}
	dir := t.TempDir()
	srt := filepath.Join(dir, "tr.srt")
	var b strings.Builder
	for i := 0; i < 15; i++ {
		fmt.Fprintf(&b, "%d\n00:00:%02d,000 --> 00:00:%02d,500\nCue %d\n\n", i+1, i*2, i*2+1, i*2)
	}
	os.WriteFile(srt, []byte(b.String()), 0o644)
	keys := []float64{0, 2.75, 8, 11.833333, 17.583333, 23.583333, 24.875}
	var kf []string
	for _, k := range keys {
		kf = append(kf, fmt.Sprintf("%.4f", k))
	}
	out := filepath.Join(dir, "test.mkv")
	cmd := exec.Command("ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
		"-f", "lavfi", "-i", "testsrc2=size=320x180:rate=24",
		"-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
		"-f", "lavfi", "-i", "sine=frequency=880:sample_rate=48000",
		"-i", srt, "-i", srt, "-t", "30",
		"-map", "0:v", "-map", "1:a", "-map", "2:a", "-map", "3", "-map", "4",
		"-c:v", "libx264", "-preset", "ultrafast", "-g", "1000", "-sc_threshold", "0",
		"-force_key_frames", strings.Join(kf, ","), "-pix_fmt", "yuv420p",
		"-c:a:0", "ac3", "-ac:a:0", "6", "-c:a:1", "aac", "-c:s:0", "srt", "-c:s:1", "ass",
		"-metadata:s:a:0", "language=eng", "-metadata:s:a:0", "title=English 5.1",
		"-metadata:s:a:1", "language=tur", "-metadata:s:s:0", "language=tur",
		"-metadata:s:s:1", "language=eng", "-disposition:a:1", "0", "-disposition:s:1", "forced",
		out)
	if msg, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("ffmpeg: %v\n%s", err, msg)
	}
	return out, keys
}

func TestReadMKV(t *testing.T) {
	path, keys := testMKV(t)
	f, err := os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	st, _ := f.Stat()
	m, err := readMKV(f, st.Size())
	if err != nil {
		t.Fatal(err)
	}
	if math.Abs(m.Duration-30) > 0.2 {
		t.Errorf("duration %.3f, want 30", m.Duration)
	}
	v := m.video()
	if v == nil || v.Codec != "V_MPEG4/ISO/AVC" || v.Width != 320 || v.Height != 180 {
		t.Fatalf("video track %+v", v)
	}
	audio, subs := m.ofType(2), m.ofType(17)
	if len(audio) != 2 || audio[0].Codec != "A_AC3" || audio[0].Channels != 6 || audio[0].Language != "eng" || audio[0].Name != "English 5.1" ||
		audio[1].Codec != "A_AAC" || audio[1].Language != "tur" {
		t.Errorf("audio %+v", audio)
	}
	if len(subs) != 2 || subs[0].Codec != "S_TEXT/UTF8" || subs[0].Language != "tur" || subs[1].Codec != "S_TEXT/ASS" || !subs[1].Forced {
		t.Errorf("subs %+v", subs)
	}
	if len(m.Keyframes) < len(keys) {
		t.Fatalf("keyframes %v, want at least %v", m.Keyframes, keys)
	}
	for _, k := range keys {
		hit := false
		for _, got := range m.Keyframes {
			hit = hit || math.Abs(got-k) < 0.022
		}
		if !hit {
			t.Errorf("no keyframe at %.3f in %v", k, m.Keyframes)
		}
	}
}

func TestReadMKVRejectsOthers(t *testing.T) {
	r := strings.NewReader(strings.Repeat("not a video file ", 100))
	if _, err := readMKV(r, int64(r.Len())); err == nil {
		t.Error("read a text file as Matroska")
	}
}
