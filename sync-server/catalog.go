package main

// The film and series catalogue behind the page's Browse: IMDb's own datasets
// (datasets.imdbws.com, free for personal use), read once a week. Films and series with enough
// votes to mean something are kept with their years, genres, runtime and IMDb rating, so the
// page can filter and sort by them; TMDb supplies each one's poster and the page to open. Every
// rating is kept too, packed small, for showing IMDb's rating on any film's page.
//
// Reading the datasets means downloading about 200 MB and going through some 11 million rows;
// it happens in the background, and what it makes is saved, so a restart doesn't repeat it.

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	imdbBase        = "https://datasets.imdbws.com/"
	catalogMinVotes = 1000
	catalogRefresh  = 7 * 24 * time.Hour
	discoverPage    = 30
)

var imdbGenres = []string{"Action", "Adult", "Adventure", "Animation", "Biography", "Comedy", "Crime", "Documentary",
	"Drama", "Family", "Fantasy", "Film-Noir", "Game-Show", "History", "Horror", "Music", "Musical", "Mystery", "News",
	"Reality-TV", "Romance", "Sci-Fi", "Short", "Sport", "Talk-Show", "Thriller", "War", "Western"}

type catTitle struct {
	ID      uint32 `json:"i"`
	Kind    uint8  `json:"k"` // 1 film, 2 series
	Year    uint16 `json:"y"`
	EndYear uint16 `json:"e,omitempty"`
	Runtime uint16 `json:"r,omitempty"`
	Genres  uint32 `json:"g"`
	Rating  uint8  `json:"a"` // ×10
	Votes   uint32 `json:"v"`
	Name    string `json:"n"`
}

type tmdbRef struct {
	ID     int    `json:"id"` // 0: TMDb doesn't know it
	Poster string `json:"p,omitempty"`
	Title  string `json:"t,omitempty"`
}

type catalog struct {
	mu      sync.RWMutex
	dir     string
	titles  []catTitle
	ratings []uint64 // id<<32 | votes<<8 | rating×10, by id
	built   time.Time
	state   string // what's happening while there's nothing yet, or why it failed

	tmdbMu    sync.Mutex
	tmdb      map[uint32]tmdbRef
	tmdbDirty bool
}

var imdb = &catalog{tmdb: map[uint32]tmdbRef{}}

// region Reading the datasets

func imdbID(s string) (uint32, bool) {
	if !strings.HasPrefix(s, "tt") {
		return 0, false
	}
	n, err := strconv.ParseUint(s[2:], 10, 32)
	return uint32(n), err == nil
}

func packRating(id uint32, rating float64, votes int) uint64 {
	return uint64(id)<<32 | uint64(min(votes, 1<<24-1))<<8 | uint64(math.Round(rating*10))
}

// parseRatings reads title.ratings.tsv: tconst, averageRating, numVotes.
func parseRatings(r io.Reader) ([]uint64, error) {
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 64<<10), 1<<20)
	out := make([]uint64, 0, 1<<21)
	for first := true; sc.Scan(); first = false {
		f := strings.Split(sc.Text(), "\t")
		if first || len(f) < 3 {
			continue
		}
		id, ok := imdbID(f[0])
		rating, err1 := strconv.ParseFloat(f[1], 64)
		votes, err2 := strconv.Atoi(f[2])
		if ok && err1 == nil && err2 == nil {
			out = append(out, packRating(id, rating, votes))
		}
	}
	if err := sc.Err(); err != nil {
		return nil, err
	}
	sort.Slice(out, func(i, j int) bool { return out[i] < out[j] })
	return out, nil
}

// lookupRating finds an id's rating (×10) and votes.
func lookupRating(ratings []uint64, id uint32) (uint8, uint32, bool) {
	i := sort.Search(len(ratings), func(i int) bool { return ratings[i]>>32 >= uint64(id) })
	if i == len(ratings) || uint32(ratings[i]>>32) != id {
		return 0, 0, false
	}
	return uint8(ratings[i] & 0xff), uint32(ratings[i] >> 8 & (1<<24 - 1)), true
}

var (
	kindMovie    = []byte("movie")
	kindSeries   = []byte("tvSeries")
	kindMini     = []byte("tvMiniSeries")
	imdbNone     = []byte(`\N`)
	tabSeparator = []byte{'\t'}
)

// parseBasics reads title.basics.tsv (tconst, titleType, primaryTitle, originalTitle, isAdult,
// startYear, endYear, runtimeMinutes, genres) and keeps the films and series with a rating of
// at least minVotes votes.
func parseBasics(r io.Reader, ratings []uint64, minVotes uint32) ([]catTitle, error) {
	genreBit := map[string]uint32{}
	for i, g := range imdbGenres {
		genreBit[g] = 1 << i
	}
	num := func(b []byte) uint16 {
		if bytes.Equal(b, imdbNone) {
			return 0
		}
		n, _ := strconv.Atoi(string(b))
		return uint16(max(0, min(n, math.MaxUint16)))
	}
	br := bufio.NewReaderSize(r, 1<<20)
	var out []catTitle
	for first := true; ; first = false {
		line, err := br.ReadSlice('\n')
		if err == bufio.ErrBufferFull { // a line longer than the buffer: never a title we keep
			for err == bufio.ErrBufferFull {
				_, err = br.ReadSlice('\n')
			}
			continue
		}
		if len(line) > 0 && !first {
			f := bytes.Split(bytes.TrimRight(line, "\r\n"), tabSeparator)
			if len(f) >= 9 {
				var kind uint8
				switch {
				case bytes.Equal(f[1], kindMovie):
					kind = 1
				case bytes.Equal(f[1], kindSeries), bytes.Equal(f[1], kindMini):
					kind = 2
				}
				if kind != 0 && len(f[4]) > 0 && f[4][0] == '0' {
					if id, ok := imdbID(string(f[0])); ok {
						if rating, votes, ok := lookupRating(ratings, id); ok && votes >= minVotes {
							t := catTitle{ID: id, Kind: kind, Year: num(f[5]), EndYear: num(f[6]), Runtime: num(f[7]),
								Rating: rating, Votes: votes, Name: string(f[2])}
							for _, g := range strings.Split(string(f[8]), ",") {
								t.Genres |= genreBit[g]
							}
							out = append(out, t)
						}
					}
				}
			}
		}
		if err == io.EOF {
			return out, nil
		}
		if err != nil {
			return nil, err
		}
	}
}

func fetchDataset(ctx context.Context, name string, read func(io.Reader) error) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, imdbBase+name, nil)
	if err != nil {
		return err
	}
	resp, err := streamHTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("%s: HTTP %d", name, resp.StatusCode)
	}
	gz, err := gzip.NewReader(resp.Body)
	if err != nil {
		return err
	}
	defer gz.Close()
	return read(gz)
}

func (c *catalog) build(ctx context.Context) error {
	start := time.Now()
	var ratings []uint64
	err := fetchDataset(ctx, "title.ratings.tsv.gz", func(r io.Reader) (err error) {
		ratings, err = parseRatings(r)
		return
	})
	if err != nil {
		return err
	}
	var titles []catTitle
	err = fetchDataset(ctx, "title.basics.tsv.gz", func(r io.Reader) (err error) {
		titles, err = parseBasics(r, ratings, catalogMinVotes)
		return
	})
	if err != nil {
		return err
	}
	if len(titles) < 1000 {
		return fmt.Errorf("only %d titles", len(titles))
	}
	c.mu.Lock()
	c.titles, c.ratings, c.built, c.state = titles, ratings, time.Now(), ""
	c.mu.Unlock()
	log.Printf("imdb: %d titles, %d ratings in %s", len(titles), len(ratings), time.Since(start).Round(time.Second))
	return c.save()
}

// endregion

// region Keeping it

func (c *catalog) save() error {
	c.mu.RLock()
	titles, ratings, built := c.titles, c.ratings, c.built
	c.mu.RUnlock()
	b, err := json.Marshal(titles)
	if err != nil {
		return err
	}
	raw := make([]byte, 8*len(ratings))
	for i, v := range ratings {
		binary.LittleEndian.PutUint64(raw[i*8:], v)
	}
	for name, data := range map[string][]byte{"imdb-titles.json": b, "imdb-ratings.bin": raw} {
		p := filepath.Join(c.dir, name)
		if err := os.WriteFile(p+".tmp", data, 0o644); err != nil {
			return err
		}
		if err := os.Rename(p+".tmp", p); err != nil {
			return err
		}
		os.Chtimes(p, built, built)
	}
	return nil
}

func (c *catalog) load() {
	b, err1 := os.ReadFile(filepath.Join(c.dir, "imdb-titles.json"))
	raw, err2 := os.ReadFile(filepath.Join(c.dir, "imdb-ratings.bin"))
	st, err3 := os.Stat(filepath.Join(c.dir, "imdb-ratings.bin"))
	var titles []catTitle
	if err1 != nil || err2 != nil || err3 != nil || json.Unmarshal(b, &titles) != nil || len(raw)%8 != 0 {
		return
	}
	ratings := make([]uint64, len(raw)/8)
	for i := range ratings {
		ratings[i] = binary.LittleEndian.Uint64(raw[i*8:])
	}
	c.mu.Lock()
	c.titles, c.ratings, c.built = titles, ratings, st.ModTime()
	c.mu.Unlock()
	if b, err := os.ReadFile(filepath.Join(c.dir, "imdb-tmdb.json")); err == nil {
		var m map[uint32]tmdbRef
		if json.Unmarshal(b, &m) == nil {
			c.tmdbMu.Lock()
			c.tmdb = m
			c.tmdbMu.Unlock()
		}
	}
}

// start loads what was saved and keeps it fresh: a first build if there's nothing, then one a
// week. The TMDb matches found meanwhile are saved every few minutes.
func (c *catalog) start(dir string) {
	c.dir = dir
	c.load()
	go func() {
		time.Sleep(20 * time.Second) // let the server settle first
		for {
			c.mu.RLock()
			stale := time.Since(c.built) > catalogRefresh
			empty := len(c.titles) == 0
			c.mu.RUnlock()
			if stale {
				if empty {
					c.setState("Getting IMDb's film list for the first time. This takes a few minutes.")
				}
				ctx, cancel := context.WithTimeout(context.Background(), 30*time.Minute)
				if err := c.build(ctx); err != nil {
					log.Printf("imdb: %v", err)
					if empty {
						c.setState("Couldn't get IMDb's film list: " + err.Error() + ". Trying again in an hour.")
					}
				}
				cancel()
			}
			c.saveTMDb()
			time.Sleep(time.Hour)
		}
	}()
	go func() {
		for range time.Tick(5 * time.Minute) {
			c.saveTMDb()
		}
	}()
}

func (c *catalog) setState(s string) {
	c.mu.Lock()
	c.state = s
	c.mu.Unlock()
}

func (c *catalog) saveTMDb() {
	c.tmdbMu.Lock()
	if !c.tmdbDirty || c.dir == "" {
		c.tmdbMu.Unlock()
		return
	}
	b, err := json.Marshal(c.tmdb)
	c.tmdbDirty = false
	c.tmdbMu.Unlock()
	if err == nil {
		p := filepath.Join(c.dir, "imdb-tmdb.json")
		if os.WriteFile(p+".tmp", b, 0o644) == nil {
			os.Rename(p+".tmp", p)
		}
	}
}

// endregion

// region Browse

type discoverItem struct {
	IMDb    string   `json:"imdbId"`
	Title   string   `json:"title"`
	Year    int      `json:"year,omitempty"`
	EndYear int      `json:"endYear,omitempty"`
	Runtime int      `json:"runtime,omitempty"`
	Genres  []string `json:"genres"`
	Rating  float64  `json:"rating"`
	Votes   int      `json:"votes"`
	TMDb    int      `json:"tmdbId,omitempty"`
	Poster  string   `json:"posterPath,omitempty"`
}

type discoverQuery struct {
	kind            uint8
	sort            string
	from, to        int
	minRating       uint8
	minVotes        uint32
	genre, notGenre uint32
	page            int
}

func parseDiscover(q url.Values) discoverQuery {
	d := discoverQuery{kind: 1, sort: q.Get("sort"), page: 1}
	if q.Get("type") == "tv" {
		d.kind = 2
	}
	d.from, _ = strconv.Atoi(q.Get("from"))
	d.to, _ = strconv.Atoi(q.Get("to"))
	if v, err := strconv.ParseFloat(q.Get("min"), 64); err == nil && v > 0 {
		d.minRating = uint8(math.Round(math.Min(v, 10) * 10))
	}
	if v, err := strconv.Atoi(q.Get("votes")); err == nil && v > 0 {
		d.minVotes = uint32(v)
	} else if d.sort == "rating" {
		d.minVotes = 25000 // the obscure 9.6s otherwise come first
	} else {
		d.minVotes = 2000
	}
	for i, g := range imdbGenres {
		if strings.EqualFold(g, q.Get("genre")) {
			d.genre = 1 << i
		}
	}
	// Short films, talk shows and the like crowd out what people mean by "films".
	for _, g := range []string{"Short", "Talk-Show", "Game-Show", "News", "Reality-TV", "Adult"} {
		if i := genreIndex(g); i >= 0 && d.genre != 1<<i {
			d.notGenre |= 1 << i
		}
	}
	if p, err := strconv.Atoi(q.Get("page")); err == nil && p > 1 {
		d.page = p
	}
	return d
}

func genreIndex(g string) int {
	for i, x := range imdbGenres {
		if x == g {
			return i
		}
	}
	return -1
}

// match filters and sorts the catalogue for a query.
func match(titles []catTitle, d discoverQuery) []catTitle {
	var out []catTitle
	for _, t := range titles {
		if t.Kind != d.kind || t.Votes < d.minVotes || t.Rating < d.minRating || t.Genres&d.notGenre != 0 ||
			(d.genre != 0 && t.Genres&d.genre == 0) || (d.from > 0 && int(t.Year) < d.from) || (d.to > 0 && int(t.Year) > d.to) ||
			t.Year == 0 {
			continue
		}
		out = append(out, t)
	}
	less := map[string]func(a, b catTitle) bool{
		"rating": func(a, b catTitle) bool { return a.Rating > b.Rating || a.Rating == b.Rating && a.Votes > b.Votes },
		"newest": func(a, b catTitle) bool { return a.Year > b.Year || a.Year == b.Year && a.Votes > b.Votes },
		"oldest": func(a, b catTitle) bool { return a.Year < b.Year || a.Year == b.Year && a.Votes > b.Votes },
	}[d.sort]
	if less == nil { // "popular": most voted
		less = func(a, b catTitle) bool { return a.Votes > b.Votes }
	}
	sort.SliceStable(out, func(i, j int) bool { return less(out[i], out[j]) })
	return out
}

func genreNames(bits uint32) []string {
	out := []string{}
	for i, g := range imdbGenres {
		if bits&(1<<i) != 0 {
			out = append(out, g)
		}
	}
	return out
}

// GET /api/discover?type=movie|tv&sort=popular|rating|newest|oldest&from=&to=&min=&votes=&genre=&page=
func (s *server) handleDiscover(w http.ResponseWriter, r *http.Request) {
	imdb.mu.RLock()
	titles, state, built := imdb.titles, imdb.state, imdb.built
	imdb.mu.RUnlock()
	if len(titles) == 0 {
		if state == "" {
			state = "IMDb's film list isn't ready yet. Try again in a few minutes."
		}
		apiError(w, http.StatusServiceUnavailable, state)
		return
	}
	d := parseDiscover(r.URL.Query())
	found := match(titles, d)
	pages := (len(found) + discoverPage - 1) / discoverPage
	from := min((d.page-1)*discoverPage, len(found))
	page := found[from:min(from+discoverPage, len(found))]
	items := make([]discoverItem, len(page))
	for i, t := range page {
		items[i] = discoverItem{IMDb: fmt.Sprintf("tt%07d", t.ID), Title: t.Name, Year: int(t.Year), EndYear: int(t.EndYear),
			Runtime: int(t.Runtime), Genres: genreNames(t.Genres), Rating: float64(t.Rating) / 10, Votes: int(t.Votes)}
	}
	s.attachTMDb(r.Context(), page, items)
	w.Header().Set("Cache-Control", "private, max-age=300")
	writeJSON(w, http.StatusOK, map[string]any{"results": items, "total": len(found), "page": d.page, "pages": pages,
		"genres": imdbGenres, "updated": built.UnixMilli()})
}

// attachTMDb fills in each title's TMDb id and poster, asking TMDb (six at a time) for the ones
// it hasn't matched before.
func (s *server) attachTMDb(ctx context.Context, page []catTitle, items []discoverItem) {
	key := s.setting("tmdbAPIKey")
	var wg sync.WaitGroup
	sem := make(chan struct{}, 6)
	for i, t := range page {
		imdb.tmdbMu.Lock()
		ref, known := imdb.tmdb[t.ID]
		imdb.tmdbMu.Unlock()
		if !known && key != "" {
			wg.Add(1)
			go func() {
				defer wg.Done()
				sem <- struct{}{}
				defer func() { <-sem }()
				if found, err := findTMDb(ctx, key, items[i].IMDb, t.Kind); err == nil {
					imdb.tmdbMu.Lock()
					imdb.tmdb[t.ID] = found
					imdb.tmdbDirty = true
					imdb.tmdbMu.Unlock()
					apply(&items[i], found)
				}
			}()
			continue
		}
		apply(&items[i], ref)
	}
	wg.Wait()
}

func apply(item *discoverItem, ref tmdbRef) {
	item.TMDb, item.Poster = ref.ID, ref.Poster
	if ref.Title != "" {
		item.Title = ref.Title
	}
}

func findTMDb(ctx context.Context, key, tconst string, kind uint8) (tmdbRef, error) {
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	u := "https://api.themoviedb.org/3/find/" + tconst + "?external_source=imdb_id&api_key=" + url.QueryEscape(key)
	req, _ := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	resp, err := quickHTTP.Do(req)
	if err != nil {
		return tmdbRef{}, errors.New("TMDb unreachable") // never the URL: it carries the key
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return tmdbRef{}, fmt.Errorf("TMDb: HTTP %d", resp.StatusCode)
	}
	var out struct {
		Movies []struct {
			ID     int    `json:"id"`
			Title  string `json:"title"`
			Poster string `json:"poster_path"`
		} `json:"movie_results"`
		TV []struct {
			ID     int    `json:"id"`
			Name   string `json:"name"`
			Poster string `json:"poster_path"`
		} `json:"tv_results"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		return tmdbRef{}, err
	}
	if kind == 1 && len(out.Movies) > 0 {
		return tmdbRef{ID: out.Movies[0].ID, Poster: out.Movies[0].Poster, Title: out.Movies[0].Title}, nil
	}
	if kind == 2 && len(out.TV) > 0 {
		return tmdbRef{ID: out.TV[0].ID, Poster: out.TV[0].Poster, Title: out.TV[0].Name}, nil
	}
	return tmdbRef{}, nil
}

// GET /api/imdb?ids=tt0111161,tt0068646 → {"tt0111161": {"rating": 9.3, "votes": 3000000}, …}
func (s *server) handleIMDbRatings(w http.ResponseWriter, r *http.Request) {
	imdb.mu.RLock()
	ratings := imdb.ratings
	imdb.mu.RUnlock()
	out := map[string]map[string]any{}
	for i, s := range strings.Split(r.URL.Query().Get("ids"), ",") {
		if i >= 100 {
			break
		}
		if id, ok := imdbID(strings.TrimSpace(s)); ok {
			if rating, votes, ok := lookupRating(ratings, id); ok {
				out[strings.TrimSpace(s)] = map[string]any{"rating": float64(rating) / 10, "votes": votes}
			}
		}
	}
	w.Header().Set("Cache-Control", "private, max-age=3600")
	writeJSON(w, http.StatusOK, out)
}

// endregion
