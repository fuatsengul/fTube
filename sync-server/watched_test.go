package main

import (
	"encoding/json"
	"testing"
	"time"
)

func TestWatchedKey(t *testing.T) {
	s, _ := newTestServer(t)
	now := time.Now().UnixMilli()
	s.store.Apply([]*Record{{NS: "movie", Key: "693134", Value: json.RawMessage(`{"tmdbId":693134,"title":"Dune: Part Two","year":"2024"}`), UpdatedAt: now},
		{NS: "show", Key: "1416", Value: json.RawMessage(`{"tmdbId":1416,"name":"Grey's Anatomy","year":"2005"}`), UpdatedAt: now}}, "test")
	tv := func(id, s, e int) *mediaRef { return &mediaRef{Type: "tv", ID: id, Season: s, Episode: e} }
	cases := []struct {
		hint            *mediaRef
		file, title, to string
	}{
		{tv(63639, 1, 1), "The.Expanse.S01E01.mkv", "x", "tv:63639:s1e1"},
		// A pack: the file says which episode is on.
		{&mediaRef{Type: "tv", ID: 63639, Season: 1, Episode: 1, Pack: true}, "Season 1/The.Expanse.S01E04.mkv", "The Expanse S01", "tv:63639:s1e4"},
		{&mediaRef{Type: "tv", ID: 63639, Season: 1, Episode: 1, Pack: true}, "04.mkv", "The Expanse S01", ""},
		{tv(31911, 1, 5), "[SubsPlease] Hagane - 05 (1080p).mkv", "x", "tv:31911:s1e5"},
		{&mediaRef{Type: "movie", ID: 693134}, "dune.mkv", "x", "movie:693134"},
		// No hint: the household's lists.
		{nil, "The.Expanse.S02E03.1080p.mkv", "", "tv:63639:s2e3"},
		{nil, "The Expanse (2015) S02E03.mkv", "", "tv:63639:s2e3"},
		{nil, "Greys.Anatomy.S05E01.HDTV.mkv", "", "tv:1416:s5e1"},
		{nil, "[Group] Greys Anatomy - S05E01.mkv", "", "tv:1416:s5e1"},
		{nil, "Severance.S01E01.mkv", "", ""},
		{nil, "movie.mkv", "Dune.Part.Two.2024.2160p.WEB-DL", "movie:693134"},
		{nil, "movie.mkv", "Dune Part Two (2021) 1080p", ""},
		{nil, "movie.mkv", "Dune 2021 1080p", ""},
	}
	for _, c := range cases {
		if got := s.watchedKey(c.hint, c.file, c.title); got != c.to {
			t.Errorf("watchedKey(%+v, %q, %q) = %q, want %q", c.hint, c.file, c.title, got, c.to)
		}
	}
}

func TestNoteProgress(t *testing.T) {
	s, mux := newTestServer(t)
	report := func(pos float64) {
		video, _ := json.Marshal(map[string]any{"title": "The Expanse S01E02", "torrent": map[string]any{"infoHash": "abc", "fileName": "The.Expanse.S01E02.mkv"}})
		code, _ := call(t, mux, "POST", "/v1/nowplaying", "owner", map[string]any{"device": "tv1", "playing": map[string]any{
			"title": "x", "profile": "mom", "position": pos, "duration": 2700, "video": json.RawMessage(video)}})
		if code != 200 {
			t.Fatalf("nowplaying: %d", code)
		}
	}
	report(1200)
	if s.store.Get("mediaWatched", "mom/tv:63639:s1e2") != nil {
		t.Fatal("marked at 44%")
	}
	report(2500)
	r := s.store.Get("mediaWatched", "mom/tv:63639:s1e2")
	if r == nil || string(r.Value) != `{"on":true}` {
		t.Fatalf("not marked at 93%%: %+v", r)
	}
	// Taken back during the credits: not marked again straight away.
	s.store.Apply([]*Record{{NS: "mediaWatched", Key: "mom/tv:63639:s1e2", Deleted: true, UpdatedAt: time.Now().UnixMilli() + 1}}, "web")
	report(2600)
	if s.store.Get("mediaWatched", "mom/tv:63639:s1e2") != nil {
		t.Error("re-marked after being taken back")
	}
}

func TestWatchedFromBrowser(t *testing.T) {
	s, mux := newTestServer(t)
	tok := signIn(t, mux, "mom")
	// A member marks for themselves whatever profile the page names.
	code, out := call(t, mux, "POST", "/api/watched", tok, map[string]any{"profile": "kid",
		"media": map[string]any{"type": "tv", "id": 63639, "season": 1, "episode": 1, "pack": true}, "fileName": "The.Expanse.S01E07.mkv"})
	if code != 200 || out["key"] != "tv:63639:s1e7" {
		t.Fatalf("watched: %d %v", code, out)
	}
	if s.store.Get("mediaWatched", "mom/tv:63639:s1e7") == nil || s.store.Get("mediaWatched", "kid/tv:63639:s1e7") != nil {
		t.Error("marked for the wrong profile")
	}
	if _, out := call(t, mux, "POST", "/api/watched", "owner", map[string]any{"profile": "kid", "fileName": "clip.mkv", "title": "Home video"}); out["key"] != "" {
		t.Errorf("unknown file marked as %v", out["key"])
	}
}
