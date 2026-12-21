package main

// Torrent search, through the household's Prowlarr.
//
// Prowlarr's own search waits for its slowest indexer, so one site timing out holds every result
// back. Here each indexer is asked on its own, and whatever has come back when the time is up is
// what's shown, with the indexers that didn't answer named. An episode search also asks for the
// season and for the show itself, and keeps the season packs and the anime-style "- 05" releases
// that contain the episode, which a plain "Name S01E05" search misses.

import (
	"bytes"
	"context"
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
)

// How long a search waits for slow indexers: once something has come back, up to
// searchSoftBudget; with nothing yet, up to searchBudget (variables for the tests).
var (
	searchSoftBudget = 6 * time.Second
	searchBudget     = 15 * time.Second
)

const indexerListTTL = 2 * time.Minute

type release struct {
	Title    string `json:"title"`
	Indexer  string `json:"indexer,omitempty"`
	Size     int64  `json:"size"`
	Seeders  int    `json:"seeders"`
	Leechers int    `json:"leechers"`
	// Magnet is empty for a release the indexer only offers as a .torrent download; Resolve is
	// then what /api/torrents/resolve turns into a magnet when it's played.
	Magnet   string `json:"magnet"`
	Resolve  string `json:"resolve,omitempty"`
	InfoHash string `json:"infoHash,omitempty"`
	Category int    `json:"category,omitempty"` // 2000 movies, 5000 TV, …
	Age      string `json:"publishDate,omitempty"`
	Pack     bool   `json:"pack,omitempty"` // a season or series pack found for an episode search
}

var btih = regexp.MustCompile(`(?i)xt=urn:btih:([a-z0-9]{32,40})`)

type prowlarrHit struct {
	Title       string `json:"title"`
	Indexer     string `json:"indexer"`
	Size        int64  `json:"size"`
	Seeders     int    `json:"seeders"`
	Leechers    int    `json:"leechers"`
	GUID        string `json:"guid"`
	MagnetURL   string `json:"magnetUrl"`
	DownloadURL string `json:"downloadUrl"`
	InfoHash    string `json:"infoHash"`
	PublishDate string `json:"publishDate"`
	Categories  []struct {
		ID int `json:"id"`
	} `json:"categories"`
}

// region Indexers

type indexerInfo struct {
	ID    int
	Name  string
	Bands map[int]bool // top-level categories it searches: 2000, 5000, …
}

var indexerCache struct {
	sync.Mutex
	key  string
	at   time.Time
	list []indexerInfo
}

// prowlarrIndexers lists the enabled torrent indexers, cached briefly so a search doesn't cost
// an extra round trip.
func prowlarrIndexers(base, key string) ([]indexerInfo, error) {
	indexerCache.Lock()
	defer indexerCache.Unlock()
	if indexerCache.key == base+key && time.Since(indexerCache.at) < indexerListTTL {
		return indexerCache.list, nil
	}
	var raw []struct {
		ID           int    `json:"id"`
		Name         string `json:"name"`
		Enable       bool   `json:"enable"`
		Protocol     string `json:"protocol"`
		Capabilities struct {
			Categories []struct {
				ID int `json:"id"`
			} `json:"categories"`
		} `json:"capabilities"`
	}
	if err := getJSON(quickHTTP, base+"/api/v1/indexer", map[string]string{"X-Api-Key": key}, &raw); err != nil {
		return nil, err
	}
	list := []indexerInfo{}
	for _, it := range raw {
		if !it.Enable || it.Protocol != "torrent" {
			continue
		}
		info := indexerInfo{ID: it.ID, Name: it.Name, Bands: map[int]bool{}}
		for _, c := range it.Capabilities.Categories {
			if c.ID < 100000 {
				info.Bands[c.ID/1000*1000] = true
			}
		}
		list = append(list, info)
	}
	indexerCache.key, indexerCache.at, indexerCache.list = base+key, time.Now(), list
	return list, nil
}

func (ix indexerInfo) searches(cats []int) bool {
	if len(ix.Bands) == 0 {
		return true
	}
	for _, c := range cats {
		if ix.Bands[c] {
			return true
		}
	}
	return false
}

// endregion

// region Queries

// cleanQuery drops the punctuation that trips indexers up: "Fullmetal Alchemist: Brotherhood"
// finds nothing on some, "Takopi's" fewer releases than "Takopi s". Hyphens and dots stay, for
// "Spider-Man" and "S.W.A.T.".
func cleanQuery(q string) string {
	var b strings.Builder
	for _, r := range q {
		if unicode.IsLetter(r) || unicode.IsDigit(r) || r == '-' || r == '.' {
			b.WriteRune(r)
		} else {
			b.WriteRune(' ')
		}
	}
	return strings.Join(strings.Fields(b.String()), " ")
}

var (
	episodeQuery = regexp.MustCompile(`(?i)^(.+?)\s+S(\d{1,2})E(\d{1,3})$`)
	seasonQuery  = regexp.MustCompile(`(?i)^(.+?)\s+S(\d{1,2})$`)
)

// episodeRef is the episode (or, with Episode 0, the season) a search is for.
type episodeRef struct {
	Season  int `json:"season"`
	Episode int `json:"episode,omitempty"`
	// Absolute counts episodes from the show's first, for releases numbered that way: Turkish
	// series are mostly "Bölüm 80", not S03E12. Zero when it isn't known.
	Absolute int `json:"absolute,omitempty"`
}

// searchPlan is the queries a search sends. The first is what was asked for and is kept as
// it comes; the others are only there for the releases that contain the episode. alts are the
// title's other names (the original-language one first): releases of a Turkish or Korean show
// carry those, never the English name TMDb gives it.
func searchPlan(q string, alts ...string) (queries []string, ep *episodeRef) {
	q = cleanQuery(q)
	name, suffix := q, ""
	if m := episodeQuery.FindStringSubmatch(q); m != nil {
		s, _ := strconv.Atoi(m[2])
		e, _ := strconv.Atoi(m[3])
		name, ep = m[1], &episodeRef{Season: s, Episode: e}
	} else if m := seasonQuery.FindStringSubmatch(q); m != nil {
		s, _ := strconv.Atoi(m[2])
		name, ep = m[1], &episodeRef{Season: s}
	} else if m := queryYear.FindStringSubmatch(q); m != nil {
		name, suffix = m[1], " "+m[2] // a film's year stays with each of its names
	}
	queries = []string{q}
	seen := map[string]bool{fold(strings.ToLower(name)): true}
	added := 0
	for _, alt := range alts {
		for _, a := range []string{alt, beforeSubtitle(alt)} {
			a = cleanQuery(fold(a))
			k := strings.ToLower(a)
			if a == "" || seen[k] || added == 2 {
				continue
			}
			seen[k] = true
			added++
			queries = append(queries, a+suffix)
		}
	}
	if ep != nil {
		if ep.Episode > 0 {
			queries = append(queries, fmt.Sprintf("%s S%02d", name, ep.Season))
		}
		queries = append(queries, name)
	}
	return queries, ep
}

var queryYear = regexp.MustCompile(`^(.+?) ((?:19|20)\d\d)$`)

// beforeSubtitle is a title without what follows its colon: "Çekiç ve Gül: Bir Behzat Ç.
// Hikayesi" is released as "Cekic ve Gul …", and indexers want every word they're given.
func beforeSubtitle(title string) string {
	if i := strings.IndexAny(title, ":–"); i > 2 {
		return title[:i]
	}
	return title
}

// fold spells a title without diacritics, the way release names are written: "Çekiç ve Gül"
// is "Cekic ve Gul".
func fold(s string) string { return folder.Replace(s) }

var folder = strings.NewReplacer(
	"ç", "c", "Ç", "C", "ğ", "g", "Ğ", "G", "ı", "i", "İ", "I", "ö", "o", "Ö", "O", "ş", "s", "Ş", "S",
	"ü", "u", "Ü", "U", "â", "a", "Â", "A", "î", "i", "Î", "I", "û", "u", "Û", "U",
	"á", "a", "à", "a", "ä", "a", "ã", "a", "å", "a", "é", "e", "è", "e", "ê", "e", "ë", "e",
	"í", "i", "ì", "i", "ï", "i", "ó", "o", "ò", "o", "ô", "o", "õ", "o", "ú", "u", "ù", "u",
	"ñ", "n", "ß", "ss", "ø", "o", "æ", "ae", "œ", "oe", "č", "c", "š", "s", "ž", "z", "ł", "l",
	"Á", "A", "É", "E", "Í", "I", "Ó", "O", "Ú", "U", "Ñ", "N",
)

var (
	// "B" is Turkish "Bölüm" (episode): "S01B05".
	anyEpisode   = regexp.MustCompile(`(?i)\bS(\d{1,2}) ?[EB](\d{1,3})(?:(?: ?- ?| ?)[EB]?(\d{1,3}))?\b|\b(\d{1,2})x(\d{2,3})\b`)
	sezonBolum   = regexp.MustCompile(`(?i)\b(?:(\d{1,2})\.?\s*Sezon|Sezon\s*(\d{1,2}))[ -]*(?:(\d{1,3})\.?\s*Bolum|Bolum\s*(\d{1,3}))\b`)
	seasonTag    = regexp.MustCompile(`(?i)\bS(\d{1,2})(?: ?- ?S?(\d{1,2}))?\b`)
	seasonWord   = regexp.MustCompile(`(?i)\b(?:Seasons?|Sezon) ?(\d{1,2})(?: ?(?:-|to|&) ?(\d{1,2}))?\b|\b(\d{1,2})\.?\s*Sezon\b`)
	bolum        = regexp.MustCompile(`(?i)\bBolum\s*(\d{1,4})\b|\b(\d{1,4})\.?\s*Bolum\b`)
	completeWord = regexp.MustCompile(`(?i)\b(complete|collection|integrale|batch)\b`)
	numberRange  = regexp.MustCompile(`(?:^|[ \[(])0*(\d{1,4}) ?[-~] ?0*(\d{1,4})(?:[ \])]|$)`)
)

// matchEpisode says whether a release named title contains the episode (or, for Episode 0,
// the season), and whether it's a pack of several.
func matchEpisode(title string, ep episodeRef) (ok, pack bool) {
	t := strings.NewReplacer(".", " ", "_", " ").Replace(fold(title))
	if m := sezonBolum.FindStringSubmatch(t); m != nil {
		// "Behzat C 4 Sezon 3 Bolum": a named episode in Turkish.
		s, e := atoi(m[1]+m[2]), atoi(m[3]+m[4])
		return ep.Episode > 0 && s == ep.Season && e == ep.Episode, false
	}
	if ms := anyEpisode.FindAllStringSubmatch(t, -1); ms != nil {
		// Named episodes: only these count, so S02E05 never passes for S01E05.
		for _, m := range ms {
			s, e, last := atoi(m[1]), atoi(m[2]), atoi(m[3])
			if m[4] != "" {
				s, e, last = atoi(m[4]), atoi(m[5]), 0
			}
			if s != ep.Season || ep.Episode == 0 {
				continue
			}
			if e == ep.Episode {
				return true, false
			}
			if last > e && e <= ep.Episode && ep.Episode <= last {
				return true, true // S01E01-E03
			}
		}
		return false, false
	}
	seasons := append(seasonTag.FindAllStringSubmatch(t, -1), seasonWord.FindAllStringSubmatch(t, -1)...)
	for _, m := range seasons {
		from, to := atoi(m[1]), atoi(m[2])
		if len(m) > 3 && m[3] != "" {
			from = atoi(m[3]) // "4. Sezon"
		}
		if to == 0 {
			to = from
		}
		if from <= ep.Season && ep.Season <= to {
			return true, true
		}
	}
	if len(seasons) > 0 {
		return false, false // packs of other seasons
	}
	if m := bolum.FindStringSubmatch(strings.ReplaceAll(t, "-", " ")); m != nil && ep.Episode > 0 {
		// "Yali Capkini Bolum 80": counted from the first episode of the show.
		n, want := atoi(m[1]+m[2]), ep.Absolute
		if want == 0 && ep.Season == 1 {
			want = ep.Episode
		}
		return want > 0 && n == want, false
	}
	if ep.Season == 1 && ep.Episode > 0 {
		// Anime is numbered from the first episode on: "[Group] Name - 05 (1080p)".
		// Ranges first: "- 01 ~ 64" is a batch, not episode 1.
		for _, m := range numberRange.FindAllStringSubmatch(t, -1) {
			from, to := atoi(m[1]), atoi(m[2])
			if from < to && to < 1900 && from <= ep.Episode && ep.Episode <= to {
				return true, true // "Name 1-64"
			}
		}
		abs := regexp.MustCompile(fmt.Sprintf(`(?i)(?: - |\bE|\bEP ?|\bEpisode |\[|#)0*%d(?:v\d)?(?:[ \])]|$)`, ep.Episode))
		if abs.MatchString(t) && !numberRange.MatchString(t) {
			return true, false
		}
	}
	if completeWord.MatchString(t) {
		return true, true
	}
	return false, false
}

func atoi(s string) int {
	n, _ := strconv.Atoi(s)
	return n
}

// mediaNames is a film's or show's other names from TMDb (ref "movie:10378" or "tv:209475"):
// the original-language title first, then what the country it's from calls it. For a show,
// also how many episodes each season has. Kept for a day; nothing when TMDb can't be asked.
func (s *server) mediaNames(ref string) (alts []string, seasons map[int]int) {
	kind, id, ok := strings.Cut(ref, ":")
	if !ok || (kind != "movie" && kind != "tv") || !digits.MatchString(id) {
		return nil, nil
	}
	namesCache.Lock()
	if c, ok := namesCache.m[ref]; ok && time.Since(c.at) < 24*time.Hour {
		namesCache.Unlock()
		return c.alts, c.seasons
	}
	namesCache.Unlock()
	key := s.setting("tmdbAPIKey")
	if key == "" {
		return nil, nil
	}
	var raw struct {
		OriginalTitle string   `json:"original_title"`
		OriginalName  string   `json:"original_name"`
		Origin        []string `json:"origin_country"`
		Seasons       []struct {
			Number   int `json:"season_number"`
			Episodes int `json:"episode_count"`
		} `json:"seasons"`
		Alternative struct {
			Titles  []tmdbAltTitle `json:"titles"`  // films
			Results []tmdbAltTitle `json:"results"` // shows
		} `json:"alternative_titles"`
	}
	u := "https://api.themoviedb.org/3/" + kind + "/" + id + "?append_to_response=alternative_titles&api_key=" + url.QueryEscape(key)
	if err := getJSON(quickHTTP, u, nil, &raw); err != nil {
		return nil, nil
	}
	alts = append(alts, raw.OriginalTitle+raw.OriginalName)
	for _, t := range append(raw.Alternative.Titles, raw.Alternative.Results...) {
		if len(raw.Origin) > 0 && t.Country == raw.Origin[0] && t.Type == "" {
			alts = append(alts, t.Title)
		}
	}
	if kind == "tv" {
		seasons = map[int]int{}
		for _, se := range raw.Seasons {
			seasons[se.Number] = se.Episodes
		}
	}
	namesCache.Lock()
	namesCache.m[ref] = namesEntry{alts, seasons, time.Now()}
	namesCache.Unlock()
	return alts, seasons
}

type tmdbAltTitle struct {
	Country string `json:"iso_3166_1"`
	Title   string `json:"title"`
	Type    string `json:"type"`
}

type namesEntry struct {
	alts    []string
	seasons map[int]int
	at      time.Time
}

var (
	namesCache = struct {
		sync.Mutex
		m map[string]namesEntry
	}{m: map[string]namesEntry{}}
	digits = regexp.MustCompile(`^\d{1,9}$`)
)

// absoluteEpisode is an episode's number counted from the show's first (specials, season 0,
// left out), or 0 when the earlier seasons' lengths aren't known.
func absoluteEpisode(seasons map[int]int, season, episode int) int {
	if seasons == nil {
		return 0
	}
	n := episode
	for s := 1; s < season; s++ {
		c, ok := seasons[s]
		if !ok {
			return 0
		}
		n += c
	}
	return n
}

// endregion

// region Search

type searchJob struct {
	query   string
	primary bool // the query as asked; the others only add releases that contain the episode
	indexer indexerInfo
}

type searchResult struct {
	job  searchJob
	hits []prowlarrHit
	err  error
}

func prowlarrQuery(ctx context.Context, base, key string, job searchJob, cats []int) ([]prowlarrHit, error) {
	params := url.Values{"query": {job.query}, "type": {"search"}, "limit": {"100"}}
	for _, c := range cats {
		params.Add("categories", strconv.Itoa(c))
	}
	if job.indexer.ID != 0 {
		params.Set("indexerIds", strconv.Itoa(job.indexer.ID))
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, base+"/api/v1/search?"+params.Encode(), nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/json")
	req.Header.Set("X-Api-Key", key)
	resp, err := slowHTTP.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		var e struct {
			Message string `json:"message"`
		}
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		if json.Unmarshal(body, &e) == nil && e.Message != "" {
			return nil, errors.New(e.Message)
		}
		return nil, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	var hits []prowlarrHit
	return hits, json.NewDecoder(resp.Body).Decode(&hits)
}

// GET /api/torrents/search?q=&cat=movies|tv|all →
// {releases, episode?, slow: [indexer], failed: [indexer]}
func (s *server) handleTorrentSearch(w http.ResponseWriter, r *http.Request) {
	base, key, err := s.prowlarrConn()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	// With the title's TMDb id ("tv:209475") the search also goes by its original name, and a
	// show's episode gets its number counted from the first.
	alts, seasons := s.mediaNames(r.URL.Query().Get("tmdb"))
	queries, ep := searchPlan(r.URL.Query().Get("q"), alts...)
	if ep != nil && ep.Episode > 0 {
		ep.Absolute = absoluteEpisode(seasons, ep.Season, ep.Episode)
	}
	if queries[0] == "" {
		apiError(w, http.StatusBadRequest, "Nothing to search for.")
		return
	}
	cats := []int{2000, 5000}
	switch r.URL.Query().Get("cat") {
	case "movies":
		cats = []int{2000}
	case "tv":
		cats = []int{5000}
	}

	// One request per indexer and query, or a single combined one if the list isn't to be had.
	indexers, err := prowlarrIndexers(base, key)
	if err != nil {
		indexers = []indexerInfo{{Name: "Prowlarr"}}
	}
	var jobs []searchJob
	for i, q := range queries {
		for _, ix := range indexers {
			if ix.ID == 0 || ix.searches(cats) {
				jobs = append(jobs, searchJob{query: q, primary: i == 0, indexer: ix})
			}
		}
	}
	if len(jobs) == 0 {
		apiError(w, http.StatusConflict, "Prowlarr has no enabled indexer that searches films or TV.")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), searchBudget)
	defer cancel()
	results := make(chan searchResult, len(jobs)) // buffered: late answers never block
	for _, job := range jobs {
		go func(job searchJob) {
			// Prowlarr asks each indexer one query at a time, a couple of seconds apart: the
			// query as asked goes first, so it's the one answered if time runs out.
			if !job.primary {
				select {
				case <-time.After(150 * time.Millisecond):
				case <-ctx.Done():
				}
			}
			hits, err := prowlarrQuery(ctx, base, key, job, cats)
			results <- searchResult{job, hits, err}
		}(job)
	}

	answered := map[string]bool{}
	failed := map[string]string{}
	var got []searchResult
	// Past the soft budget, whatever has come back is shown: a site that's slow today shouldn't
	// hold the rest back, and Prowlarr keeps its late answer for the next search.
	soft := time.After(searchSoftBudget)
	hits := 0
wait:
	for pending := len(jobs); pending > 0; pending-- {
		select {
		case res := <-results:
			if res.err != nil {
				if ctx.Err() == nil {
					failed[res.job.indexer.Name] = res.err.Error()
				}
				continue
			}
			answered[res.job.indexer.Name] = true
			got = append(got, res)
			hits += len(res.hits)
		case <-soft:
			soft = nil
			if hits > 0 {
				break wait
			}
			pending++ // nothing yet: this turn took no answer, keep waiting
		case <-ctx.Done():
			break wait
		}
	}
	slow, failedNames := []string{}, []string{}
	for _, ix := range indexers {
		if answered[ix.Name] {
			continue
		}
		if _, bad := failed[ix.Name]; bad {
			failedNames = append(failedNames, ix.Name)
		} else if ix.ID == 0 || ix.searches(cats) {
			slow = append(slow, ix.Name)
		}
	}
	if len(got) == 0 && len(failed) > 0 && len(slow) == 0 {
		for _, msg := range failed {
			apiError(w, http.StatusBadGateway, "Prowlarr: "+msg)
			return
		}
	}

	out := mergeReleases(got, ep)
	resp := map[string]any{"releases": out, "slow": slow, "failed": failedNames}
	if ep != nil {
		resp["episode"] = ep
	}
	if len(out) > 0 || len(slow) > 0 || len(failedNames) > 0 {
		logf := fmt.Sprintf("search %q: %d releases", queries[0], len(out))
		if len(slow) > 0 {
			logf += fmt.Sprintf(", no answer from %s", strings.Join(slow, ", "))
		}
		if len(failedNames) > 0 {
			logf += fmt.Sprintf(", failed: %s", strings.Join(failedNames, ", "))
		}
		log.Print(logf)
	}
	writeJSON(w, http.StatusOK, resp)
}

// mergeReleases turns Prowlarr's hits into releases: streamable ones only, each once, adult
// left out, the extra queries' hits only where they contain the episode, best-seeded first.
func mergeReleases(got []searchResult, ep *episodeRef) []release {
	// The query as asked first, so a release found by both keeps its plain (non-pack) form.
	sort.SliceStable(got, func(i, j int) bool { return got[i].job.primary && !got[j].job.primary })
	seen := map[string]bool{}
	out := []release{}
	for _, res := range got {
		for _, it := range res.hits {
			if it.Title == "" {
				continue
			}
			pack := false
			if ep != nil {
				ok, isPack := matchEpisode(it.Title, *ep)
				if !res.job.primary && !ok {
					continue
				}
				pack = ok && isPack
			}
			cat, adult := 0, false
			for _, c := range it.Categories {
				if c.ID < 100000 {
					if c.ID/1000 == 6 {
						adult = true
					}
					if cat == 0 {
						cat = c.ID / 1000 * 1000
					}
				}
			}
			if adult {
				continue
			}
			magnet := ""
			switch {
			case strings.HasPrefix(it.GUID, "magnet:"):
				magnet = it.GUID
			case strings.HasPrefix(it.MagnetURL, "magnet:"):
				magnet = it.MagnetURL
			case it.InfoHash != "":
				magnet = "magnet:?xt=urn:btih:" + it.InfoHash + "&dn=" + url.QueryEscape(it.Title)
			}
			hash := strings.ToLower(it.InfoHash)
			if m := btih.FindStringSubmatch(magnet); hash == "" && m != nil {
				hash = strings.ToLower(m[1])
			}
			resolve := ""
			if magnet == "" {
				if !strings.HasPrefix(it.DownloadURL, "http") {
					continue // nothing TorrServer could open
				}
				resolve = resolver.add(it.DownloadURL, it.Title)
			}
			dedupe := "h:" + hash
			if hash == "" {
				dedupe = fmt.Sprintf("t:%s:%d", strings.ToLower(it.Title), it.Size)
			}
			if seen[dedupe] {
				continue
			}
			seen[dedupe] = true
			out = append(out, release{
				Title: it.Title, Indexer: it.Indexer, Size: it.Size, Seeders: it.Seeders, Leechers: it.Leechers,
				Magnet: magnet, Resolve: resolve, InfoHash: hash, Category: cat, Age: it.PublishDate, Pack: pack,
			})
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Seeders > out[j].Seeders })
	return out
}

// endregion

// region Resolving .torrent downloads

// resolver remembers the Prowlarr download links of releases that came without a magnet. The
// links carry Prowlarr's API key, so the browser only ever sees an id for one.
var resolver = &downloadLinks{links: map[string]downloadLink{}}

type downloadLink struct {
	url, title string
	at         time.Time
}

type downloadLinks struct {
	sync.Mutex
	links map[string]downloadLink
}

func (d *downloadLinks) add(link, title string) string {
	sum := sha1.Sum([]byte(link))
	id := hex.EncodeToString(sum[:10])
	d.Lock()
	defer d.Unlock()
	if len(d.links) > 5000 {
		for k, v := range d.links {
			if time.Since(v.at) > 6*time.Hour {
				delete(d.links, k)
			}
		}
	}
	d.links[id] = downloadLink{link, title, time.Now()}
	return id
}

func (d *downloadLinks) get(id string) (downloadLink, bool) {
	d.Lock()
	defer d.Unlock()
	l, ok := d.links[id]
	return l, ok
}

var noRedirectHTTP = &http.Client{
	Timeout:       30 * time.Second,
	CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
}

// GET /api/torrents/resolve?id= → {magnet, infoHash} for a release found without a magnet.
func (s *server) handleTorrentResolve(w http.ResponseWriter, r *http.Request) {
	link, ok := resolver.get(r.URL.Query().Get("id"))
	if !ok {
		apiError(w, http.StatusNotFound, "That search has expired: search again.")
		return
	}
	magnet, err := resolveDownload(link.url, link.title)
	if err != nil {
		apiError(w, http.StatusBadGateway, "Couldn't get that torrent: "+err.Error())
		return
	}
	hash := ""
	if m := btih.FindStringSubmatch(magnet); m != nil {
		hash = strings.ToLower(m[1])
	}
	writeJSON(w, http.StatusOK, map[string]string{"magnet": magnet, "infoHash": hash})
}

// resolveDownload follows a download link to a magnet: Prowlarr either redirects to one or
// hands over the .torrent file, whose info hash and trackers make one.
func resolveDownload(link, title string) (string, error) {
	for hop := 0; hop < 4; hop++ {
		resp, err := noRedirectHTTP.Get(link)
		if err != nil {
			return "", err
		}
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 16<<20))
		resp.Body.Close()
		if loc := resp.Header.Get("Location"); resp.StatusCode/100 == 3 && loc != "" {
			if strings.HasPrefix(loc, "magnet:") {
				return loc, nil
			}
			next, err := resp.Request.URL.Parse(loc)
			if err != nil {
				return "", err
			}
			link = next.String()
			continue
		}
		if resp.StatusCode/100 != 2 {
			return "", fmt.Errorf("HTTP %d", resp.StatusCode)
		}
		if m := bytes.TrimSpace(body); bytes.HasPrefix(m, []byte("magnet:")) {
			return string(m), nil
		}
		return torrentMagnet(body, title)
	}
	return "", errors.New("too many redirects")
}

var errBencode = errors.New("not a torrent file")

// torrentMagnet makes a magnet from a .torrent file: the SHA-1 of its info dictionary, as it
// appears in the file, and its trackers.
func torrentMagnet(b []byte, title string) (string, error) {
	if len(b) == 0 || b[0] != 'd' {
		return "", errBencode
	}
	var hash string
	var trackers []string
	i := 1
	for i < len(b) && b[i] != 'e' {
		key, next, err := bencodeString(b, i)
		if err != nil {
			return "", err
		}
		end, err := bencodeEnd(b, next, 0)
		if err != nil {
			return "", err
		}
		switch key {
		case "info":
			if b[next] != 'd' {
				return "", errBencode
			}
			sum := sha1.Sum(b[next:end])
			hash = hex.EncodeToString(sum[:])
		case "announce":
			if t, _, err := bencodeString(b, next); err == nil {
				trackers = append(trackers, t)
			}
		case "announce-list":
			trackers = append(trackers, bencodeStrings(b[next:end])...)
		}
		i = end
	}
	if hash == "" || i >= len(b) {
		return "", errBencode
	}
	m := "magnet:?xt=urn:btih:" + hash + "&dn=" + url.QueryEscape(title)
	seen := map[string]bool{}
	for _, t := range trackers {
		if len(seen) < 12 && !seen[t] && (strings.HasPrefix(t, "http") || strings.HasPrefix(t, "udp")) {
			seen[t] = true
			m += "&tr=" + url.QueryEscape(t)
		}
	}
	return m, nil
}

// bencodeString reads the string starting at i: "4:spam".
func bencodeString(b []byte, i int) (string, int, error) {
	colon := bytes.IndexByte(b[i:], ':')
	if colon <= 0 {
		return "", 0, errBencode
	}
	n, err := strconv.Atoi(string(b[i : i+colon]))
	start := i + colon + 1
	if err != nil || n < 0 || start+n > len(b) {
		return "", 0, errBencode
	}
	return string(b[start : start+n]), start + n, nil
}

// bencodeEnd returns where the value starting at i ends.
func bencodeEnd(b []byte, i, depth int) (int, error) {
	if i >= len(b) || depth > 64 {
		return 0, errBencode
	}
	switch c := b[i]; {
	case c == 'i':
		e := bytes.IndexByte(b[i:], 'e')
		if e < 0 {
			return 0, errBencode
		}
		return i + e + 1, nil
	case c == 'l' || c == 'd':
		i++
		for i < len(b) && b[i] != 'e' {
			var err error
			if i, err = bencodeEnd(b, i, depth+1); err != nil {
				return 0, err
			}
		}
		if i >= len(b) {
			return 0, errBencode
		}
		return i + 1, nil
	case c >= '0' && c <= '9':
		_, end, err := bencodeString(b, i)
		return end, err
	}
	return 0, errBencode
}

// bencodeStrings collects every string inside a (nested) list, as announce-list holds them.
func bencodeStrings(b []byte) []string {
	var out []string
	for i := 0; i < len(b); {
		switch c := b[i]; {
		case c == 'l' || c == 'e':
			i++
		case c >= '0' && c <= '9':
			s, end, err := bencodeString(b, i)
			if err != nil {
				return out
			}
			out = append(out, s)
			i = end
		default:
			end, err := bencodeEnd(b, i, 0)
			if err != nil {
				return out
			}
			i = end
		}
	}
	return out
}

// endregion
