package main

// The web UI's API. The web UI itself is a sync client (it reads and writes records through
// /v1/sync like a TV does); these endpoints add what a browser can't do on its own: search
// Invidious, Prowlarr and TMDb with the household's keys (which never reach the browser), and
// tell a TV to play something.

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

var (
	quickHTTP = &http.Client{Timeout: 20 * time.Second}
	slowHTTP  = &http.Client{Timeout: 90 * time.Second} // Prowlarr asks every indexer
)

// setting reads a household setting the TVs share (see SyncSchema.SETTING).
func (s *server) setting(name string) string {
	r := s.store.Get("setting", name)
	if r == nil {
		return ""
	}
	var v string
	if json.Unmarshal(r.Value, &v) != nil {
		return ""
	}
	return strings.TrimSpace(v)
}

// baseURL accepts "192.168.1.5:8090" as readily as a full URL, like the TVs do.
func baseURL(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	if !strings.Contains(raw, "://") {
		raw = "http://" + raw
	}
	return strings.TrimRight(raw, "/")
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func apiError(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]string{"error": msg})
}

func getJSON(client *http.Client, u string, headers map[string]string, out any) error {
	req, err := http.NewRequest(http.MethodGet, u, nil)
	if err != nil {
		return err
	}
	req.Header.Set("Accept", "application/json")
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 200))
		return fmt.Errorf("HTTP %d %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}
	return json.NewDecoder(resp.Body).Decode(out)
}

// region YouTube (through the household's Invidious)

// video is the app's Video shape, so the web UI can save and record what it finds exactly as
// the TVs do.
type video struct {
	ID                 string `json:"id"`
	Title              string `json:"title"`
	Author             string `json:"author"`
	AuthorID           string `json:"authorId"`
	LengthSeconds      int    `json:"lengthSeconds"`
	ViewCount          int64  `json:"viewCount,omitempty"`
	PublishedText      string `json:"publishedText,omitempty"`
	ThumbnailURL       string `json:"thumbnailUrl,omitempty"`
	IsLive             bool   `json:"isLive,omitempty"`
	AuthorThumbnailURL string `json:"authorThumbnailUrl,omitempty"`
}

type channel struct {
	ID           string `json:"id"`
	Name         string `json:"name"`
	ThumbnailURL string `json:"thumbnailUrl,omitempty"`
	SubCountText string `json:"subCountText,omitempty"`
}

type ivThumb struct {
	Quality string `json:"quality"`
	URL     string `json:"url"`
	Width   int    `json:"width"`
}

type ivItem struct {
	Type             string    `json:"type"`
	Title            string    `json:"title"`
	VideoID          string    `json:"videoId"`
	Author           string    `json:"author"`
	AuthorID         string    `json:"authorId"`
	LengthSeconds    int       `json:"lengthSeconds"`
	ViewCount        int64     `json:"viewCount"`
	PublishedText    string    `json:"publishedText"`
	LiveNow          bool      `json:"liveNow"`
	VideoThumbnails  []ivThumb `json:"videoThumbnails"`
	AuthorThumbnails []ivThumb `json:"authorThumbnails"`
	SubCount         int64     `json:"subCount"`
	SubCountText     string    `json:"subCountText"`
}

func absolute(base, u string) string {
	switch {
	case u == "":
		return ""
	case strings.HasPrefix(u, "//"):
		return "https:" + u
	case strings.HasPrefix(u, "/"):
		return base + u
	}
	return u
}

func pickThumb(base string, thumbs []ivThumb, want int) string {
	best := ""
	bestDiff := 1 << 30
	for _, t := range thumbs {
		d := t.Width - want
		if d < 0 {
			d = -d
		}
		if d < bestDiff {
			best, bestDiff = t.URL, d
		}
	}
	return absolute(base, best)
}

func (it ivItem) video(base string) video {
	thumb := pickThumb(base, it.VideoThumbnails, 320)
	if thumb == "" {
		thumb = base + "/vi/" + it.VideoID + "/mqdefault.jpg"
	}
	return video{
		ID: it.VideoID, Title: it.Title, Author: it.Author, AuthorID: it.AuthorID,
		LengthSeconds: it.LengthSeconds, ViewCount: it.ViewCount, PublishedText: it.PublishedText,
		ThumbnailURL: thumb, IsLive: it.LiveNow, AuthorThumbnailURL: pickThumb(base, it.AuthorThumbnails, 88),
	}
}

func (it ivItem) channel(base string) channel {
	sub := it.SubCountText
	// Invidious's search sometimes reports a handful of subscribers for big channels; a
	// number that small is more likely wrong than true, so leave it out.
	if sub == "" && it.SubCount >= 1000 {
		sub = abbreviate(it.SubCount) + " subscribers"
	}
	return channel{ID: it.AuthorID, Name: it.Author, ThumbnailURL: pickThumb(base, it.AuthorThumbnails, 176), SubCountText: sub}
}

func abbreviate(n int64) string {
	switch {
	case n >= 1_000_000:
		return strconv.FormatFloat(float64(n)/1_000_000, 'f', 1, 64) + "M"
	case n >= 1_000:
		return strconv.FormatFloat(float64(n)/1_000, 'f', 1, 64) + "K"
	}
	return strconv.FormatInt(n, 10)
}

func (s *server) invidious() (string, error) {
	if s.stack.invidious != "" {
		return s.stack.invidious, nil
	}
	base := baseURL(s.setting("serverURL"))
	if base == "" {
		return "", errors.New("No Invidious server yet: set one in Settings, or connect a TV that has one.")
	}
	return base, nil
}

// GET /api/youtube/search?q=&page=  → {videos, channels}
func (s *server) handleYouTubeSearch(w http.ResponseWriter, r *http.Request) {
	base, err := s.invidious()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	q := strings.TrimSpace(r.URL.Query().Get("q"))
	if q == "" {
		apiError(w, http.StatusBadRequest, "Nothing to search for.")
		return
	}
	page := r.URL.Query().Get("page")
	if page == "" {
		page = "1"
	}
	params := url.Values{"q": {q}, "page": {page}, "type": {"all"}}
	var items []ivItem
	if err := getJSON(quickHTTP, base+"/api/v1/search?"+params.Encode(), nil, &items); err != nil {
		apiError(w, http.StatusBadGateway, "Invidious: "+err.Error())
		return
	}
	videos, channels := []video{}, []channel{}
	for _, it := range items {
		switch it.Type {
		case "video":
			videos = append(videos, it.video(base))
		case "channel":
			channels = append(channels, it.channel(base))
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"videos": videos, "channels": channels})
}

// GET /api/youtube/channel?id=&continuation=  → {channel, videos, continuation}
func (s *server) handleYouTubeChannel(w http.ResponseWriter, r *http.Request) {
	base, err := s.invidious()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	id := r.URL.Query().Get("id")
	if !regexp.MustCompile(`^[A-Za-z0-9_-]{10,40}$`).MatchString(id) {
		apiError(w, http.StatusBadRequest, "Bad channel id.")
		return
	}
	var info struct {
		Author           string    `json:"author"`
		AuthorID         string    `json:"authorId"`
		AuthorThumbnails []ivThumb `json:"authorThumbnails"`
		SubCount         int64     `json:"subCount"`
		Description      string    `json:"description"`
	}
	var page struct {
		Videos       []ivItem `json:"videos"`
		Continuation string   `json:"continuation"`
	}
	params := url.Values{}
	if c := r.URL.Query().Get("continuation"); c != "" {
		params.Set("continuation", c)
	}
	if err := getJSON(quickHTTP, base+"/api/v1/channels/"+id+"/videos?"+params.Encode(), nil, &page); err != nil {
		apiError(w, http.StatusBadGateway, "Invidious: "+err.Error())
		return
	}
	out := map[string]any{"continuation": page.Continuation}
	if r.URL.Query().Get("continuation") == "" {
		if err := getJSON(quickHTTP, base+"/api/v1/channels/"+id+"?fields=author,authorId,authorThumbnails,subCount,description", nil, &info); err == nil {
			out["channel"] = ivItem{Author: info.Author, AuthorID: info.AuthorID, AuthorThumbnails: info.AuthorThumbnails, SubCount: info.SubCount}.channel(base)
			out["description"] = info.Description
		}
	}
	videos := []video{}
	for _, it := range page.Videos {
		videos = append(videos, it.video(base))
	}
	out["videos"] = videos
	writeJSON(w, http.StatusOK, out)
}

// GET /api/youtube/video?id=  → video (for a pasted link)
func (s *server) handleYouTubeVideo(w http.ResponseWriter, r *http.Request) {
	base, err := s.invidious()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	id := r.URL.Query().Get("id")
	if !regexp.MustCompile(`^[A-Za-z0-9_-]{11}$`).MatchString(id) {
		apiError(w, http.StatusBadRequest, "Bad video id.")
		return
	}
	var it ivItem
	fields := "title,videoId,author,authorId,lengthSeconds,viewCount,publishedText,liveNow,videoThumbnails,authorThumbnails"
	if err := getJSON(quickHTTP, base+"/api/v1/videos/"+id+"?fields="+fields, nil, &it); err != nil {
		apiError(w, http.StatusBadGateway, "Invidious: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, it.video(base))
}

// endregion

// Torrent search lives in search.go.

// region TMDb (movies and shows)

var tmdbPaths = regexp.MustCompile(`^(search/(movie|tv|multi)|movie/\d+|tv/\d+|tv/\d+/season/\d+|trending/(movie|tv|all)/(day|week)|(movie|tv)/(popular|top_rated)|(movie|tv)/\d+/recommendations)$`)

// GET /api/tmdb/<path>?<query> → TMDb's JSON, unchanged.
func (s *server) handleTMDb(w http.ResponseWriter, r *http.Request) {
	key := s.setting("tmdbAPIKey")
	if key == "" {
		apiError(w, http.StatusConflict, "No TMDb key: add one in Settings (free from themoviedb.org).")
		return
	}
	path := strings.TrimPrefix(r.URL.Path, "/api/tmdb/")
	if !tmdbPaths.MatchString(path) {
		apiError(w, http.StatusNotFound, "Not a TMDb path this server passes on.")
		return
	}
	params := url.Values{}
	for _, k := range []string{"query", "page", "year", "first_air_date_year", "language", "append_to_response"} {
		if v := r.URL.Query().Get(k); v != "" {
			params.Set(k, v)
		}
	}
	params.Set("api_key", key)
	var raw json.RawMessage
	if err := getJSON(quickHTTP, "https://api.themoviedb.org/3/"+path+"?"+params.Encode(), nil, &raw); err != nil {
		// Never echo the URL: it carries the key.
		msg := err.Error()
		if i := strings.Index(msg, "api_key"); i >= 0 {
			msg = "request failed"
		}
		apiError(w, http.StatusBadGateway, "TMDb: "+msg)
		return
	}
	w.Header().Set("Cache-Control", "private, max-age=600")
	w.Header().Set("Content-Type", "application/json")
	w.Write(raw)
}

// endregion

// region TVs

// GET /v1/commands?device=&name=&model=  (TVs) — long poll for things to do.
func (s *server) handleCommands(w http.ResponseWriter, r *http.Request) {
	if !s.authorized(r) {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	q := r.URL.Query()
	id := q.Get("device")
	if id == "" || len(id) > 64 {
		http.Error(w, "device missing", http.StatusBadRequest)
		return
	}
	cmds := s.devices.Poll(id, trim(q.Get("name"), 60), trim(q.Get("model"), 60), 25*time.Second, r.Context().Done(), s.libraryWake(r))
	if cmds == nil {
		cmds = []Command{}
	}
	_, seq := s.store.Stats()
	writeJSON(w, http.StatusOK, map[string]any{"commands": cmds, "syncSeq": seq})
}

// New clients opt in on their existing long poll. Older clients keep the old cadence.
func (s *server) libraryWake(r *http.Request) <-chan struct{} {
	since, err := strconv.ParseInt(r.URL.Query().Get("syncSeq"), 10, 64)
	if err != nil || since < 0 {
		return nil
	}
	return s.store.Watch(since)
}

func trim(s string, n int) string {
	s = strings.TrimSpace(s)
	if len(s) > n {
		s = s[:n]
	}
	return s
}

// POST /v1/nowplaying  {device, playing: NowPlaying | null}  (TVs) — what the player shows.
func (s *server) handleNowPlaying(w http.ResponseWriter, r *http.Request) {
	if !s.authorized(r) {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return
	}
	var body struct {
		Device  string      `json:"device"`
		Playing *NowPlaying `json:"playing"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 256<<10)).Decode(&body); err != nil || body.Device == "" || len(body.Device) > 64 {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	if p := body.Playing; p != nil {
		p.Title, p.Subtitle = trim(p.Title, 300), trim(p.Subtitle, 300)
	}
	s.devices.Report(body.Device, body.Playing)
	s.noteProgress(body.Playing)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// GET /api/devices[?since=<version>] — with since, waits up to 25 s for something to change.
func (s *server) handleDevices(w http.ResponseWriter, r *http.Request) {
	if v := r.URL.Query().Get("since"); v != "" {
		if since, err := strconv.ParseUint(v, 10, 64); err == nil {
			s.devices.Wait(since, 25*time.Second, r.Context().Done(), s.libraryWake(r))
		}
	}
	list, version := s.devices.List()
	_, seq := s.store.Stats()
	writeJSON(w, http.StatusOK, map[string]any{"devices": list, "syncSeq": seq, "version": version, "now": time.Now().UnixMilli()})
}

var controlActions = map[string]bool{"play": true, "pause": true, "toggle": true, "seek": true, "skip": true, "stop": true,
	"audio": true, "subtitle": true, "quality": true, "delay": true, "volume": true}

var uploadID = regexp.MustCompile(`^[0-9a-f]{1,64}$`)

// POST /api/devices/<id>/play     {kind, videoId|magnet, title, profile, startSeconds}
// POST /api/devices/<id>/control  {action, seconds, track, fileId, upload, language, label}
// DELETE /api/devices/<id>
func (s *server) handleDevice(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/api/devices/")
	id, action, _ := strings.Cut(rest, "/")
	who := s.caller(r)
	if r.Method == http.MethodDelete && action == "" {
		if !who.owner {
			apiError(w, http.StatusForbidden, "Only the household's owner can forget a TV.")
			return
		}
		s.devices.Forget(id)
		writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
		return
	}
	if r.Method != http.MethodPost || (action != "play" && action != "control") {
		apiError(w, http.StatusNotFound, "Unknown action.")
		return
	}
	var in struct {
		Command
		// Which film or episode a torrent is, when the page knows: kept here (the TVs don't take
		// it) to mark it watched as the TV finishes it (watched.go).
		Media *mediaRef `json:"media"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&in); err != nil {
		apiError(w, http.StatusBadRequest, "Bad request.")
		return
	}
	cmd := in.Command
	if action == "control" {
		if !controlActions[cmd.Action] {
			apiError(w, http.StatusBadRequest, "Unknown control.")
			return
		}
		if (cmd.Upload != "" && !uploadID.MatchString(cmd.Upload)) || cmd.FileID < 0 || len(cmd.Track) > 64 || len(cmd.Language) > 12 {
			apiError(w, http.StatusBadRequest, "Bad track.")
			return
		}
		if cmd.Volume != nil {
			v := math.Max(0, math.Min(100, *cmd.Volume))
			cmd.Volume = &v
		}
		cmd = Command{Kind: "control", Action: cmd.Action, Seconds: cmd.Seconds, Track: cmd.Track,
			FileID: cmd.FileID, Upload: cmd.Upload, Language: cmd.Language, Label: trim(cmd.Label, 200),
			Volume: cmd.Volume, Muted: cmd.Muted}
	} else {
		switch {
		case cmd.Kind == "youtube" && regexp.MustCompile(`^[A-Za-z0-9_-]{11}$`).MatchString(cmd.VideoID):
		case cmd.Kind == "magnet" && strings.HasPrefix(cmd.Magnet, "magnet:") && (cmd.FileIndex == nil || (*cmd.FileIndex >= 0 && *cmd.FileIndex <= math.MaxInt32)):
		default:
			apiError(w, http.StatusBadRequest, "Nothing playable in that.")
			return
		}
		if !who.owner {
			cmd.Profile = who.member.Profile // a member plays as themselves
		}
		if m := btih.FindStringSubmatch(cmd.Magnet); m != nil && in.Media.valid() {
			watching.hint(m[1], *in.Media)
		}
	}
	var b [8]byte
	rand.Read(b[:])
	cmd.ID = hex.EncodeToString(b[:])
	if !s.devices.Send(id, cmd) {
		apiError(w, http.StatusConflict, "That TV isn't listening. Open fTube on it and try again.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// endregion

// requireAuth guards the web API with the same token the TVs use.
// requireMediaAuth also accepts the token from the ftube_token cookie, for GET and HEAD only.
func (s *server) requireMediaAuth(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		ok := s.authorized(r)
		if !ok && (r.Method == http.MethodGet || r.Method == http.MethodHead) && s.token != "" {
			if c, err := r.Cookie("ftube_token"); err == nil {
				if v, err := url.QueryUnescape(c.Value); err == nil {
					ok = s.callerFor(v) != nil
				}
			}
		}
		if !ok {
			apiError(w, http.StatusUnauthorized, "Wrong or missing token.")
			return
		}
		h(w, r)
	}
}

func (s *server) requireAuth(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !s.authorized(r) {
			apiError(w, http.StatusUnauthorized, "Wrong or missing token.")
			return
		}
		h(w, r)
	}
}
