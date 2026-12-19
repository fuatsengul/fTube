package main

import (
	"reflect"
	"strings"
	"testing"
)

func TestFileProgressMapsPiecesToTheFile(t *testing.T) {
	// Two files: 1000 bytes, then 4000; pieces of 500, so the second file runs from piece 2
	// (byte 1000) to piece 9.
	st := &tsStatus{StatString: "Torrent working", DownloadSpeed: 2e6, ActivePeers: 9, Seeders: 4,
		Files: []tsFile{{ID: 2, Length: 4000}, {ID: 1, Length: 1000}}}
	c := &tsCache{PiecesLength: 500, Pieces: map[string]tsPiece{
		"0": {Completed: true}, // the first file's
		"2": {Completed: true}, "3": {Completed: true},
		"5": {Completed: false, Size: 100}, // partly there: doesn't count
		"9": {Completed: true},
	}}
	c.Readers = append(c.Readers, struct {
		Start  int `json:"Start"`
		End    int `json:"End"`
		Reader int `json:"Reader"`
	}{Start: 2, End: 9, Reader: 4})
	p := fileProgress(st, c, 2)
	if p.Size != 4000 || p.Have != 1500 || p.Speed != 2e6 || p.Peers != 9 {
		t.Fatalf("progress %+v", p)
	}
	if want := [][2]float64{{0, 0.25}, {0.875, 1}}; !reflect.DeepEqual(p.Ranges, want) {
		t.Errorf("ranges %v, want %v", p.Ranges, want)
	}
	if want := []float64{0.25}; !reflect.DeepEqual(p.Readers, want) {
		t.Errorf("readers %v, want %v", p.Readers, want)
	}
	if p := fileProgress(st, nil, 2); p.Size != 4000 || len(p.Ranges) != 0 {
		t.Errorf("without a cache: %+v", p)
	}
}

func TestThumbAtSnapsToSegments(t *testing.T) {
	starts := []float64{0, 8, 17.5, 23.5}
	for _, c := range []struct {
		t    float64
		at   float64
		slot int
	}{{0, 0, 0}, {7.9, 0, 0}, {8, 8, 1}, {20, 17.5, 2}, {99, 23.5, 3}} {
		if at, slot := thumbAt(starts, c.t); at != c.at || slot != c.slot {
			t.Errorf("t=%v: %v/%d, want %v/%d", c.t, at, slot, c.at, c.slot)
		}
	}
	if at, slot := thumbAt(nil, 37); at != 30 || slot != 3 {
		t.Errorf("no segments: %v/%d", at, slot)
	}
}

func TestParseStoryboard(t *testing.T) {
	vtt := strings.Join([]string{"WEBVTT", "",
		"00:00:00.000 --> 00:00:05.000", "/sb/i/abc/storyboard3_L2/M0.jpg?sqp=x&sigh=y#xywh=0,0,160,90", "",
		"00:00:05.000 --> 00:00:10.000", "http://iv.local:3000/sb/i/abc/storyboard3_L2/M0.jpg?sqp=x#xywh=160,0,160,90", "",
		"00:00:10.000 --> 00:00:15.000", "https://evil.example/x.jpg#xywh=0,0,160,90", ""}, "\n")
	sb := parseStoryboard(vtt)
	if sb.W != 160 || sb.H != 90 || len(sb.Cues) != 2 {
		t.Fatalf("storyboard %+v", sb)
	}
	if c := sb.Cues[1]; c.Start != 5 || c.End != 10 || c.X != 160 || !strings.HasPrefix(c.URL, "sb?u=%2Fsb%2Fi%2Fabc") {
		t.Errorf("cue %+v", c)
	}
}
