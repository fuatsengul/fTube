package main

import (
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestCleanQuery(t *testing.T) {
	for in, want := range map[string]string{
		"Fullmetal Alchemist: Brotherhood S01E01": "Fullmetal Alchemist Brotherhood S01E01",
		"Takopi's Original Sin":                   "Takopi s Original Sin",
		"Law & Order":                             "Law Order",
		"Spider-Man: No Way Home":                 "Spider-Man No Way Home",
		"S.W.A.T.  S02E03":                        "S.W.A.T. S02E03",
		"  ":                                      "",
	} {
		if got := cleanQuery(in); got != want {
			t.Errorf("cleanQuery(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestSearchPlan(t *testing.T) {
	q, ep := searchPlan("Grey's Anatomy S05E01")
	if strings.Join(q, "|") != "Grey s Anatomy S05E01|Grey s Anatomy S05|Grey s Anatomy" || ep == nil || *ep != (episodeRef{Season: 5, Episode: 1}) {
		t.Errorf("episode plan = %q %+v", q, ep)
	}
	q, ep = searchPlan("The Expanse S02")
	if strings.Join(q, "|") != "The Expanse S02|The Expanse" || ep == nil || *ep != (episodeRef{Season: 2}) {
		t.Errorf("season plan = %q %+v", q, ep)
	}
	q, ep = searchPlan("Dune: Part Two")
	if strings.Join(q, "|") != "Dune Part Two" || ep != nil {
		t.Errorf("film plan = %q %+v", q, ep)
	}
	// Other names go right after the query as asked, folded and without their subtitle.
	q, _ = searchPlan("The Hammer and The Rose A Behzat C. Story S01E05", "Çekiç ve Gül: Bir Behzat Ç. Hikayesi", "The Hammer & The Rose: A Behzat Ç. Story")
	if strings.Join(q, "|") != "The Hammer and The Rose A Behzat C. Story S01E05|Cekic ve Gul Bir Behzat C. Hikayesi|Cekic ve Gul|The Hammer and The Rose A Behzat C. Story S01|The Hammer and The Rose A Behzat C. Story" {
		t.Errorf("plan with other names = %q", q)
	}
	q, _ = searchPlan("Amelie 2001", "Le Fabuleux Destin d'Amélie Poulain")
	if strings.Join(q, "|") != "Amelie 2001|Le Fabuleux Destin d Amelie Poulain 2001" {
		t.Errorf("film plan with original title = %q", q)
	}
	q, _ = searchPlan("Breaking Bad S01E01", "Breaking Bad")
	if strings.Join(q, "|") != "Breaking Bad S01E01|Breaking Bad S01|Breaking Bad" {
		t.Errorf("same-name plan = %q", q)
	}
}

func TestMatchEpisode(t *testing.T) {
	e := func(s, n int) episodeRef { return episodeRef{Season: s, Episode: n} }
	a := func(s, n, abs int) episodeRef { return episodeRef{Season: s, Episode: n, Absolute: abs} }
	cases := []struct {
		title    string
		ep       episodeRef
		ok, pack bool
	}{
		{"The.Expanse.S01E01.1080p.BluRay.x264", e(1, 1), true, false},
		{"The Expanse S01E02 720p", e(1, 1), false, false},
		{"The.Expanse.S02E01.HDTV", e(1, 1), false, false},
		{"Show S01E01-E03 1080p", e(1, 2), true, true},
		{"Show S01E01E02 1080p", e(1, 2), true, true},
		{"Show 1x05 HDTV", e(1, 5), true, false},
		{"The.Expanse.S01.1080p.BluRay", e(1, 4), true, true},
		{"The Expanse S01-S06 Complete", e(3, 4), true, true},
		{"The Expanse Season 2 1080p", e(2, 4), true, true},
		{"The Expanse S03 1080p", e(1, 4), false, false},
		{"[SubsPlease] Takopii no Genzai - 05 (1080p) [ABCD1234].mkv", e(1, 5), true, false},
		{"[SubsPlease] Takopii no Genzai - 06 (1080p)", e(1, 5), false, false},
		{"Fullmetal Alchemist Brotherhood 1-64 [720p][MP4][AAC]", e(1, 12), true, true},
		{"Fullmetal Alchemist Brotherhood 1-64 [720p]", e(1, 65), false, false},
		{"[Erai-raws] Fullmetal Alchemist: Brotherhood - 01 ~ 64 (V2) [1080p]", e(1, 1), true, true},
		{"[Group] Show - 01 ~ 12 [1080p]", e(1, 13), false, false},
		{"Fullmetal Alchemist Brotherhood (2009) BDRip DDP5.1", e(1, 1), false, false},
		{"Fullmetal Alchemist Brotherhood Complete BDRip", e(1, 7), true, true},
		{"Show EP07 1080p", e(1, 7), true, false},
		{"Show 1080p x264", e(1, 1), false, false},
		// Season searches keep packs only.
		{"The.Expanse.S02.1080p", e(2, 0), true, true},
		{"The.Expanse.S02E01.1080p", e(2, 0), false, false},
		// Turkish releases: "B" for Bölüm, sezon/bölüm words, and episodes counted from the first.
		{"Cekic ve Gul Bir Behzat C Hikayesi S01E08 1080P BluTV WEB DL", e(1, 8), true, false},
		{"Cekic ve Gül Bir Behzat C Hikayesi S01B05 1080p BluTV WEB DL", e(1, 5), true, false},
		{"Cekic ve Gül Bir Behzat C Hikayesi S01B05 1080p", e(1, 6), false, false},
		{"Behzat C 4 Sezon 3 Bolüm [WEBRip] (1080p)", e(4, 3), true, false},
		{"Behzat C 4. Sezon 3. Bölüm", e(4, 4), false, false},
		{"Behzat Ç Sezon 2 Bölüm 7 720p", e(2, 7), true, false},
		{"Cekic ve Gül  Bir Behzat C Hikayesi S02 BoxSet 1080p BLUTV", e(2, 3), true, true},
		{"Kurulus Osman 5. Sezon 1080p", e(5, 2), true, true},
		{"Kurulus Osman 5. Sezon 1080p", e(4, 2), false, false},
		{"Yali.Capkini.Bolum.80.720p.AVC.STAR.TV.WEB-DL.AAC", a(3, 1, 80), true, false},
		{"yali-capkini-53.-bolum", a(2, 17, 53), true, false},
		{"yali-capkini-53.-bolum", a(2, 18, 54), false, false},
		{"Dizi 7. Bölüm 1080p", e(1, 7), true, false},
		{"Dizi 7. Bölüm 1080p", e(2, 7), false, false},
	}
	for _, c := range cases {
		ok, pack := matchEpisode(c.title, c.ep)
		if ok != c.ok || pack != c.pack {
			t.Errorf("matchEpisode(%q, %+v) = %v,%v want %v,%v", c.title, c.ep, ok, pack, c.ok, c.pack)
		}
	}
}

func TestPrimaryFile(t *testing.T) {
	files := []tsFile{
		{ID: 1, Path: "Show.S01/Show.S01E01.mkv", Length: 900},
		{ID: 2, Path: "Show.S01/Show.S01E02.mkv", Length: 800},
		{ID: 3, Path: "Show.S01/Show.S01E03.mkv", Length: 1000},
		{ID: 4, Path: "Show.S01/Sample/show.s01e02.sample.mkv", Length: 50},
		{ID: 5, Path: "Show.S01/readme.txt", Length: 5000},
	}
	if got := primaryFile(files, episodeRef{Season: 1, Episode: 2}); got != 2 {
		t.Errorf("episode 2 → file %d, want 2", got)
	}
	if got := primaryFile(files, episodeRef{}); got != 3 {
		t.Errorf("no hint → file %d, want the biggest (3)", got)
	}
	if got := primaryFile(files, episodeRef{Season: 1, Episode: 9}); got != 3 {
		t.Errorf("missing episode → file %d, want the biggest (3)", got)
	}
	// A Turkish season pack names its files by the episode counted from the show's first.
	pack := []tsFile{
		{ID: 0, Path: "Kurulus Osman 5. Sezon/Kurulus.Osman.131.Bolum.1080p.mkv", Length: 900},
		{ID: 1, Path: "Kurulus Osman 5. Sezon/Kurulus.Osman.132.Bolum.1080p.mkv", Length: 800},
		{ID: 2, Path: "Kurulus Osman 5. Sezon/Kurulus.Osman.133.Bolum.1080p.mkv", Length: 1000},
	}
	if got := primaryFile(pack, episodeRef{Season: 5, Episode: 2, Absolute: 132}); got != 1 {
		t.Errorf("Bölüm 132 → file %d, want 1", got)
	}
}

func TestTorrentMagnet(t *testing.T) {
	info := "d6:lengthi1024e4:name8:file.mkv12:piece lengthi16384e6:pieces20:aaaaaaaaaaaaaaaaaaaae"
	file := "d8:announce30:udp://tracker.example:1337/ann13:announce-listll30:udp://tracker.example:1337/annel22:http://other.example/aee4:info" + info + "e"
	m, err := torrentMagnet([]byte(file), "File (2024)")
	if err != nil {
		t.Fatal(err)
	}
	sum := sha1.Sum([]byte(info))
	want := "magnet:?xt=urn:btih:" + hex.EncodeToString(sum[:]) + "&dn=File+%282024%29&tr=" +
		url.QueryEscape("udp://tracker.example:1337/ann") + "&tr=" + url.QueryEscape("http://other.example/a")
	if m != want {
		t.Errorf("magnet\n got %s\nwant %s", m, want)
	}
	for _, bad := range []string{"", "<html>", "d4:infoi1e", "d4:info"} {
		if _, err := torrentMagnet([]byte(bad), "x"); err == nil {
			t.Errorf("torrentMagnet(%q) took it", bad)
		}
	}
}

// A fake Prowlarr: Fast answers at once, Slow never within the budget, Broken fails.
func fakeProwlarr(t *testing.T) *httptest.Server {
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-Api-Key") != "k" {
			http.Error(w, "no", http.StatusUnauthorized)
			return
		}
		switch r.URL.Path {
		case "/api/v1/indexer":
			json.NewEncoder(w).Encode([]map[string]any{
				{"id": 1, "name": "Fast", "enable": true, "protocol": "torrent", "capabilities": map[string]any{"categories": []map[string]any{{"id": 2000}, {"id": 5000}}}},
				{"id": 2, "name": "Slow", "enable": true, "protocol": "torrent", "capabilities": map[string]any{"categories": []map[string]any{{"id": 5000}}}},
				{"id": 3, "name": "Broken", "enable": true, "protocol": "torrent"},
				{"id": 4, "name": "Off", "enable": false, "protocol": "torrent"},
				{"id": 5, "name": "Music", "enable": true, "protocol": "torrent", "capabilities": map[string]any{"categories": []map[string]any{{"id": 3000}}}},
			})
		case "/api/v1/search":
			q := r.URL.Query()
			switch q.Get("indexerIds") {
			case "1":
				hits := map[string][]map[string]any{
					"The Expanse S01E01": {
						{"title": "The.Expanse.S01E01.1080p", "indexer": "Fast", "seeders": 5, "infoHash": "AAAA000000000000000000000000000000000001", "categories": []map[string]any{{"id": 5040}}},
					},
					"The Expanse S01": {
						{"title": "The.Expanse.S01.1080p.BluRay", "indexer": "Fast", "seeders": 50, "guid": "magnet:?xt=urn:btih:aaaa000000000000000000000000000000000002", "categories": []map[string]any{{"id": 5000}}},
						{"title": "The.Expanse.S01E01.1080p", "indexer": "Fast", "seeders": 5, "infoHash": "aaaa000000000000000000000000000000000001"},
					},
					"The Expanse": {
						{"title": "The.Expanse.S02E01.1080p", "indexer": "Fast", "seeders": 90, "infoHash": "aaaa000000000000000000000000000000000003"},
						{"title": "The Expanse Complete Series", "indexer": "Fast", "seeders": 30, "downloadUrl": "http://prowlarr/1/download?apikey=k&link=x"},
						{"title": "The Expanse XXX", "indexer": "Fast", "seeders": 99, "infoHash": "aaaa000000000000000000000000000000000004", "categories": []map[string]any{{"id": 6000}}},
						{"title": "The Expanse S01E01 no link", "indexer": "Fast", "seeders": 1},
					},
				}
				json.NewEncoder(w).Encode(hits[q.Get("query")])
			case "2":
				select {
				case <-r.Context().Done():
				case <-time.After(5 * time.Second):
				}
			case "3":
				w.WriteHeader(http.StatusBadRequest)
				w.Write([]byte(`{"message":"Search failed due to all selected indexers being unavailable"}`))
			default:
				t.Errorf("searched indexer %q", q.Get("indexerIds"))
			}
		}
	}))
}

func TestTorrentSearchFanOut(t *testing.T) {
	prowlarr := fakeProwlarr(t)
	defer prowlarr.Close()
	oldSoft, oldHard := searchSoftBudget, searchBudget
	searchSoftBudget, searchBudget = 300*time.Millisecond, 3*time.Second
	defer func() { searchSoftBudget, searchBudget = oldSoft, oldHard }()

	store, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	set := func(k, v string) *Record {
		b, _ := json.Marshal(v)
		return &Record{NS: "setting", Key: k, Value: b, UpdatedAt: time.Now().UnixMilli()}
	}
	if _, err := store.Apply([]*Record{set("prowlarrURL", prowlarr.URL), set("prowlarrAPIKey", "k")}, "test"); err != nil {
		t.Fatal(err)
	}
	srv := &server{store: store}

	start := time.Now()
	rec := httptest.NewRecorder()
	srv.handleTorrentSearch(rec, httptest.NewRequest("GET", "/api/torrents/search?q="+url.QueryEscape("The Expanse: S01E01")+"&cat=tv", nil))
	if took := time.Since(start); took > time.Second {
		t.Errorf("search waited %v for the slow indexer", took)
	}
	var got struct {
		Releases []release   `json:"releases"`
		Slow     []string    `json:"slow"`
		Failed   []string    `json:"failed"`
		Episode  *episodeRef `json:"episode"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	var titles []string
	for _, r := range got.Releases {
		titles = append(titles, r.Title)
	}
	// Best-seeded first; S02E01 and the adult one dropped; the episode once, not as a pack.
	want := "The.Expanse.S01.1080p.BluRay|The Expanse Complete Series|The.Expanse.S01E01.1080p"
	if strings.Join(titles, "|") != want {
		t.Errorf("releases = %q\nwant %q", titles, want)
	}
	if len(got.Releases) == 3 {
		if !got.Releases[0].Pack || got.Releases[2].Pack {
			t.Errorf("pack flags: %+v", got.Releases)
		}
		if c := got.Releases[1]; c.Magnet != "" || c.Resolve == "" || strings.Contains(rec.Body.String(), "apikey") {
			t.Errorf("download-only release should carry an id, not the link: %+v", c)
		}
		if got.Releases[2].InfoHash != "aaaa000000000000000000000000000000000001" {
			t.Errorf("hash not lower-cased: %+v", got.Releases[2])
		}
	}
	if strings.Join(got.Slow, ",") != "Slow" || strings.Join(got.Failed, ",") != "Broken" {
		t.Errorf("slow %q failed %q", got.Slow, got.Failed)
	}
	if got.Episode == nil || *got.Episode != (episodeRef{Season: 1, Episode: 1}) {
		t.Errorf("episode = %+v", got.Episode)
	}
}

func TestResolveDownload(t *testing.T) {
	info := "d4:name1:xe"
	torrent := "d8:announce17:udp://t.example/a4:info" + info + "e"
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/magnet":
			http.Redirect(w, r, "magnet:?xt=urn:btih:abc", http.StatusMovedPermanently)
		case "/hop":
			http.Redirect(w, r, "/file", http.StatusFound)
		case "/file":
			w.Write([]byte(torrent))
		default:
			http.NotFound(w, r)
		}
	}))
	defer ts.Close()
	if m, err := resolveDownload(ts.URL+"/magnet", "x"); err != nil || m != "magnet:?xt=urn:btih:abc" {
		t.Errorf("redirect: %q %v", m, err)
	}
	sum := sha1.Sum([]byte(info))
	if m, err := resolveDownload(ts.URL+"/hop", "x"); err != nil || !strings.HasPrefix(m, "magnet:?xt=urn:btih:"+hex.EncodeToString(sum[:])) {
		t.Errorf("torrent file: %q %v", m, err)
	}
	if _, err := resolveDownload(ts.URL+"/gone", "x"); err == nil {
		t.Error("404 resolved")
	}
}

// With nothing back at the soft budget, the search keeps waiting for the first answer.
func TestTorrentSearchWaitsForFirstAnswer(t *testing.T) {
	prowlarr := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/indexer":
			json.NewEncoder(w).Encode([]map[string]any{{"id": 1, "name": "Late", "enable": true, "protocol": "torrent"}})
		case "/api/v1/search":
			time.Sleep(400 * time.Millisecond)
			json.NewEncoder(w).Encode([]map[string]any{{"title": "Late.Film.2020", "seeders": 3, "infoHash": "bbbb000000000000000000000000000000000001"}})
		}
	}))
	defer prowlarr.Close()
	oldSoft, oldHard := searchSoftBudget, searchBudget
	searchSoftBudget, searchBudget = 100*time.Millisecond, 3*time.Second
	defer func() { searchSoftBudget, searchBudget = oldSoft, oldHard }()
	indexerCache.Lock()
	indexerCache.key = ""
	indexerCache.Unlock()

	store, _ := OpenStore(t.TempDir())
	defer store.Close()
	b := func(v string) json.RawMessage { j, _ := json.Marshal(v); return j }
	now := time.Now().UnixMilli()
	store.Apply([]*Record{{NS: "setting", Key: "prowlarrURL", Value: b(prowlarr.URL), UpdatedAt: now}, {NS: "setting", Key: "prowlarrAPIKey", Value: b("k"), UpdatedAt: now}}, "test")
	srv := &server{store: store}
	rec := httptest.NewRecorder()
	srv.handleTorrentSearch(rec, httptest.NewRequest("GET", "/api/torrents/search?q=Late+Film", nil))
	if !strings.Contains(rec.Body.String(), "Late.Film.2020") {
		t.Errorf("gave up before the first answer: %s", rec.Body)
	}
}
