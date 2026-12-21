package main

// Marking episodes and films watched when a TV finishes them.
//
// The marks are the `mediaWatched` records the web page and the TVs already share
// ("<profile>/tv:<id>:s<n>e<m>", "<profile>/movie:<id>"). A TV only knows it's playing a torrent,
// not which TMDb episode that is, so the server works it out from what the TV reports:
//   - when the web page sent the torrent, it said which film or episode it was (`media`), and
//     the file's own name settles which episode of a season pack is on;
//   - otherwise the release name is matched against the household's movie and show lists:
//     "The.Expanse.S01E05…" is episode 5 of The Expanse if the list has The Expanse.

import (
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"path"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
)

const watchedAt = 0.9 // the share of a film or episode that counts as having watched it

// mediaRef is a film or an episode on TMDb.
type mediaRef struct {
	Type    string `json:"type"` // "tv" | "movie"
	ID      int    `json:"id"`
	Season  int    `json:"season,omitempty"`
	Episode int    `json:"episode,omitempty"`
	Pack    bool   `json:"pack,omitempty"` // the torrent holds more than this episode
}

func (m *mediaRef) valid() bool {
	return m != nil && m.ID > 0 && (m.Type == "movie" || (m.Type == "tv" && m.Season >= 0 && m.Episode >= 0))
}

// watchState remembers what the web page said each torrent is, and what's been marked lately
// so a mark taken back during the credits isn't put straight back.
type watchState struct {
	mu     sync.Mutex
	hints  map[string]watchHint // by info hash
	marked map[string]time.Time // "<profile>/<key>"
}

type watchHint struct {
	media mediaRef
	at    time.Time
}

var watching = &watchState{hints: map[string]watchHint{}, marked: map[string]time.Time{}}

func (w *watchState) hint(hash string, m mediaRef) {
	w.mu.Lock()
	defer w.mu.Unlock()
	for k, h := range w.hints {
		if time.Since(h.at) > 48*time.Hour {
			delete(w.hints, k)
		}
	}
	w.hints[strings.ToLower(hash)] = watchHint{m, time.Now()}
}

func (w *watchState) lookup(hash string) *mediaRef {
	w.mu.Lock()
	defer w.mu.Unlock()
	if h, ok := w.hints[strings.ToLower(hash)]; ok {
		return &h.media
	}
	return nil
}

// once reports whether id hasn't been marked in the last 12 hours, and notes it.
func (w *watchState) once(id string) bool {
	w.mu.Lock()
	defer w.mu.Unlock()
	for k, at := range w.marked {
		if time.Since(at) > 12*time.Hour {
			delete(w.marked, k)
		}
	}
	if _, seen := w.marked[id]; seen {
		return false
	}
	w.marked[id] = time.Now()
	return true
}

// noteProgress marks what a TV is playing as watched once it's 90% through.
func (s *server) noteProgress(np *NowPlaying) {
	if np == nil || np.Live || np.Profile == "" || np.Duration < 120 || np.Position < np.Duration*watchedAt {
		return
	}
	var v struct {
		Title   string `json:"title"`
		Torrent *struct {
			InfoHash string `json:"infoHash"`
			FileName string `json:"fileName"`
		} `json:"torrent"`
	}
	if json.Unmarshal(np.Video, &v) != nil || v.Torrent == nil {
		return
	}
	key := s.watchedKey(watching.lookup(v.Torrent.InfoHash), v.Torrent.FileName, v.Title)
	if key == "" {
		return
	}
	s.markWatched(np.Profile, key)
}

// POST /api/watched {profile, media?, fileName, title} → {key}: a film or episode finished in a
// browser. The page says what it was when it knows (media); the server works out the rest as it
// does for a TV, so the browser and the TVs mark the same things.
func (s *server) handleWatched(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		apiError(w, http.StatusMethodNotAllowed, "POST only")
		return
	}
	var in struct {
		Profile  string    `json:"profile"`
		Media    *mediaRef `json:"media"`
		FileName string    `json:"fileName"`
		Title    string    `json:"title"`
	}
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10)).Decode(&in) != nil {
		apiError(w, http.StatusBadRequest, "Bad request.")
		return
	}
	if who := s.caller(r); !who.owner {
		in.Profile = who.member.Profile
	}
	key := s.watchedKey(in.Media, in.FileName, in.Title)
	if key != "" && in.Profile != "" {
		s.markWatched(in.Profile, key)
	}
	writeJSON(w, http.StatusOK, map[string]string{"key": key})
}

func (s *server) markWatched(profile, key string) {
	id := profile + "/" + key
	if !watching.once(id) || s.store.Get("mediaWatched", id) != nil || s.store.Get("profile", profile) == nil {
		return
	}
	rec := &Record{NS: "mediaWatched", Key: id, Value: json.RawMessage(`{"on":true}`), UpdatedAt: time.Now().UnixMilli()}
	if _, err := s.store.Apply([]*Record{rec}, "server"); err != nil {
		log.Printf("mark watched %s: %v", id, err)
		return
	}
	log.Printf("watched: %s", id)
}

// watchedKey names the film or episode a torrent file is: "tv:<id>:s<n>e<m>" or "movie:<id>",
// or "" when it can't be told.
func (s *server) watchedKey(hint *mediaRef, fileName, title string) string {
	name := path.Base(fileName)
	if name == "." || name == "/" {
		name = ""
	}
	season, episode, prefix := episodeIn(name)
	if episode == 0 {
		season, episode, prefix = episodeIn(title)
	}
	if hint != nil && hint.valid() {
		switch {
		case hint.Type == "movie":
			return fmt.Sprintf("movie:%d", hint.ID)
		case episode > 0:
			return fmt.Sprintf("tv:%d:s%de%d", hint.ID, season, episode)
		case hint.Episode > 0 && !hint.Pack:
			return fmt.Sprintf("tv:%d:s%de%d", hint.ID, hint.Season, hint.Episode)
		}
		return ""
	}
	if episode > 0 {
		if id := s.libraryMatch("show", prefix, 0); id > 0 {
			return fmt.Sprintf("tv:%d:s%de%d", id, season, episode)
		}
		return ""
	}
	for _, n := range []string{title, name} {
		if m := movieName.FindStringSubmatch(strings.NewReplacer(".", " ", "_", " ").Replace(n)); m != nil {
			year, _ := strconv.Atoi(m[2])
			if id := s.libraryMatch("movie", m[1], year); id > 0 {
				return fmt.Sprintf("movie:%d", id)
			}
		}
	}
	return ""
}

var (
	namedEpisode = regexp.MustCompile(`(?i)\bS(\d{1,2}) ?[EB](\d{1,3})\b|\b(\d{1,2})x(\d{2,3})\b`)
	movieName    = regexp.MustCompile(`^(.+?)[ (\[]+((?:19|20)\d\d)(?:[ )\]]|$)`)
	leadingTag   = regexp.MustCompile(`^(\[[^\]]*\]\s*)+`)
	trailingYear = regexp.MustCompile(`\s*[(\[]?(?:19|20)\d\d[)\]]?\s*$`)
)

// episodeIn finds "S01E05" (or "1x05") in a release or file name, with the name before it.
func episodeIn(name string) (season, episode int, prefix string) {
	t := strings.NewReplacer(".", " ", "_", " ").Replace(name)
	loc := namedEpisode.FindStringSubmatchIndex(t)
	if loc == nil {
		return 0, 0, ""
	}
	m := namedEpisode.FindStringSubmatch(t)
	if m[1] != "" {
		season, episode = atoi(m[1]), atoi(m[2])
	} else {
		season, episode = atoi(m[3]), atoi(m[4])
	}
	return season, episode, strings.TrimRight(t[:loc[0]], " -")
}

// normName compares titles: "Grey's Anatomy" and "Greys.Anatomy" are the same.
func normName(s string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(s) {
		switch {
		case r == '\'' || r == '’':
		case unicode.IsLetter(r) || unicode.IsDigit(r):
			b.WriteRune(r)
		default:
			b.WriteRune(' ')
		}
	}
	return strings.Join(strings.Fields(b.String()), " ")
}

// libraryMatch finds a film or show on the household's list by name (and a film's year, give
// or take one): the TMDb id, or 0.
func (s *server) libraryMatch(ns, name string, year int) int {
	name = leadingTag.ReplaceAllString(name, "")
	if ns == "show" {
		name = trailingYear.ReplaceAllString(name, "")
	}
	want := normName(name)
	if want == "" {
		return 0
	}
	for _, r := range s.store.All(ns) {
		var v struct {
			TMDbID int    `json:"tmdbId"`
			Title  string `json:"title"`
			Name   string `json:"name"`
			Year   string `json:"year"`
		}
		if json.Unmarshal(r.Value, &v) != nil || v.TMDbID == 0 {
			continue
		}
		title := v.Title
		if ns == "show" {
			title = v.Name
		}
		if normName(title) != want {
			continue
		}
		if y, _ := strconv.Atoi(v.Year); year != 0 && y != 0 && (y-year > 1 || year-y > 1) {
			continue
		}
		return v.TMDbID
	}
	return 0
}
