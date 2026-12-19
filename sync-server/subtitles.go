package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

// Subtitles for the web player, and for the TVs to share.
//
// OpenSubtitles goes through the server, so its key and login stay here and a file fetched
// once is kept: downloads count against a small daily quota, and the TVs and browsers all
// read the same copy. Files people add themselves are kept here too, by content hash, and a
// history entry points at them (`subtitleUpload`) so every TV can load them.
//
//	GET  /api/subtitles/search?q=&lang=tr,en&hash=<torrent>&index=<file>
//	GET  /api/subtitles/os/<file id>.srt|.vtt
//	GET  /api/subtitles/up/<id>.srt|.vtt
//	POST /api/subtitles?name=   (the file as the body) → {id}

const (
	osBase  = "https://api.opensubtitles.com/api/v1"
	osAgent = "ftube v1.0" // they reject requests without a descriptive User-Agent
)

var (
	osIDPattern     = regexp.MustCompile(`^[0-9]{1,12}$`)
	upIDPattern     = regexp.MustCompile(`^[0-9a-f]{20}$`)
	langPattern     = regexp.MustCompile(`^[a-z]{2,3}(-[a-z]{2,4})?$`)
	srtTimePattern  = regexp.MustCompile(`(\d{1,2}:\d{2}:\d{2})[,.](\d{1,3})`)
	vttShortTime    = regexp.MustCompile(`(^|\s)(\d{2}:\d{2})\.(\d{3})`)
	assTagPattern   = regexp.MustCompile(`\{\\[^}]*\}`)
	timingLine      = regexp.MustCompile(`-->`)
	osLogin         sync.Mutex
	osToken         string
	osTokenIssued   time.Time
	osTokenAccount  string
	subtitleFetches sync.Map // file id → *sync.Mutex, so two players don't spend two downloads
)

type subResult struct {
	ID              int    `json:"id"`
	Language        string `json:"language"`
	Release         string `json:"release"`
	Downloads       int    `json:"downloads"`
	HearingImpaired bool   `json:"hearingImpaired"`
	HashMatch       bool   `json:"hashMatch"`
}

func (s *server) subtitleDir() string {
	dir := filepath.Join(s.dir, "subtitles")
	os.MkdirAll(dir, 0o755)
	return dir
}

func osRequest(ctx context.Context, method, path, key, token string, body any) (*http.Request, error) {
	var rd io.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, osBase+path, rd)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Api-Key", key)
	req.Header.Set("User-Agent", osAgent)
	req.Header.Set("Accept", "application/json")
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	return req, nil
}

func osDo(req *http.Request, out any) error {
	resp, err := quickHTTP.Do(req)
	if err != nil {
		return errors.New("OpenSubtitles didn't answer.")
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if resp.StatusCode/100 != 2 {
		var e struct {
			Message string `json:"message"`
		}
		if json.Unmarshal(data, &e) == nil && e.Message != "" {
			return errors.New("OpenSubtitles: " + e.Message)
		}
		if resp.StatusCode == 401 {
			return errors.New("OpenSubtitles rejected the API key or login (Settings).")
		}
		return fmt.Errorf("OpenSubtitles: HTTP %d", resp.StatusCode)
	}
	return json.Unmarshal(data, out)
}

// GET /api/subtitles/search
func (s *server) handleSubtitleSearch(w http.ResponseWriter, r *http.Request) {
	key := s.setting("openSubtitlesAPIKey")
	if key == "" {
		apiError(w, http.StatusConflict, "Add an OpenSubtitles API key in Settings to search for subtitles.")
		return
	}
	q := r.URL.Query()
	query := trim(q.Get("q"), 200)
	var langs []string
	for _, l := range strings.Split(strings.ToLower(q.Get("lang")), ",") {
		if l = strings.TrimSpace(l); langPattern.MatchString(l) {
			langs = append(langs, l)
		}
	}
	// A hash match is cut for this exact file, so worth a few seconds to compute.
	movieHash := ""
	if hash, idx := q.Get("hash"), q.Get("index"); hashPattern.MatchString(hash) && idx != "" {
		if index, err := strconv.Atoi(idx); err == nil {
			ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
			movieHash, _ = s.torrentMovieHash(ctx, strings.ToLower(hash), index)
			cancel()
		}
	}
	if query == "" && movieHash == "" {
		apiError(w, http.StatusBadRequest, "Type what to search for.")
		return
	}
	params := url.Values{}
	if query != "" {
		params.Set("query", query)
	}
	if movieHash != "" {
		params.Set("moviehash", movieHash)
	}
	if len(langs) > 0 {
		sort.Strings(langs) // they redirect unsorted lists
		params.Set("languages", strings.Join(langs, ","))
	}
	req, err := osRequest(r.Context(), http.MethodGet, "/subtitles?"+params.Encode(), key, "", nil)
	if err != nil {
		apiError(w, http.StatusBadRequest, err.Error())
		return
	}
	var res struct {
		Data []struct {
			Attributes struct {
				Language        string `json:"language"`
				Release         string `json:"release"`
				DownloadCount   int    `json:"download_count"`
				HearingImpaired bool   `json:"hearing_impaired"`
				MoviehashMatch  bool   `json:"moviehash_match"`
				Files           []struct {
					FileID   int    `json:"file_id"`
					FileName string `json:"file_name"`
				} `json:"files"`
			} `json:"attributes"`
		} `json:"data"`
	}
	if err := osDo(req, &res); err != nil {
		apiError(w, http.StatusBadGateway, err.Error())
		return
	}
	out := []subResult{}
	for _, d := range res.Data {
		a := d.Attributes
		if len(a.Files) == 0 || a.Files[0].FileID == 0 {
			continue
		}
		release := a.Release
		if release == "" {
			release = a.Files[0].FileName
		}
		out = append(out, subResult{a.Files[0].FileID, a.Language, release, a.DownloadCount, a.HearingImpaired, a.MoviehashMatch})
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].HashMatch != out[j].HashMatch {
			return out[i].HashMatch
		}
		return out[i].Downloads > out[j].Downloads
	})
	writeJSON(w, http.StatusOK, map[string]any{"results": out, "hashed": movieHash != ""})
}

// torrentMovieHash is OpenSubtitles' hash of a file in a torrent: its size plus the 64-bit
// little-endian words of its first and last 64 KiB, read through TorrServer.
func (s *server) torrentMovieHash(ctx context.Context, hash string, index int) (string, error) {
	base, err := s.torrServer()
	if err != nil {
		return "", err
	}
	var t tsTorrent
	if err := torrPost(base, map[string]any{"action": "get", "hash": hash}, &t); err != nil {
		return "", err
	}
	var size int64
	for _, f := range t.FileStats {
		if f.ID == index {
			size = f.Length
		}
	}
	const chunk = 65536
	if size < chunk {
		return "", errors.New("file too small")
	}
	read := func(from int64) ([]byte, error) {
		u := fmt.Sprintf("%s/stream/video?link=%s&index=%d&play", base, hash, index)
		req, _ := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", from, from+chunk-1))
		resp, err := streamHTTP.Do(req)
		if err != nil {
			return nil, err
		}
		defer resp.Body.Close()
		if resp.StatusCode != http.StatusPartialContent {
			return nil, fmt.Errorf("HTTP %d", resp.StatusCode)
		}
		b := make([]byte, chunk)
		_, err = io.ReadFull(resp.Body, b)
		return b, err
	}
	type part struct {
		b   []byte
		err error
	}
	head, tail := make(chan part, 1), make(chan part, 1)
	go func() { b, err := read(0); head <- part{b, err} }()
	go func() { b, err := read(size - chunk); tail <- part{b, err} }()
	sum := uint64(size)
	for _, ch := range []chan part{head, tail} {
		p := <-ch
		if p.err != nil {
			return "", p.err
		}
		for i := 0; i < chunk; i += 8 {
			sum += binary.LittleEndian.Uint64(p.b[i:])
		}
	}
	return fmt.Sprintf("%016x", sum), nil
}

// osLoginToken signs in once and keeps the token for most of its day; failed logins are
// rate-limited, so they aren't retried.
func (s *server) osLoginToken(ctx context.Context, key string) (string, error) {
	user, pass := s.setting("openSubtitlesUsername"), s.setting("openSubtitlesPassword")
	if user == "" || pass == "" {
		return "", errors.New("Add the OpenSubtitles username and password in Settings to download subtitles.")
	}
	osLogin.Lock()
	defer osLogin.Unlock()
	if osToken != "" && osTokenAccount == user && time.Since(osTokenIssued) < 20*time.Hour {
		return osToken, nil
	}
	req, err := osRequest(ctx, http.MethodPost, "/login", key, "", map[string]string{"username": user, "password": pass})
	if err != nil {
		return "", err
	}
	var res struct {
		Token string `json:"token"`
	}
	if err := osDo(req, &res); err != nil {
		return "", err
	}
	if res.Token == "" {
		return "", errors.New("Couldn't sign in to OpenSubtitles.")
	}
	osToken, osTokenIssued, osTokenAccount = res.Token, time.Now(), user
	return osToken, nil
}

// fetchOpenSubtitle returns the SRT for a file id, downloading it only the first time.
func (s *server) fetchOpenSubtitle(ctx context.Context, id string) ([]byte, error) {
	path := filepath.Join(s.subtitleDir(), "os-"+id+".srt")
	if b, err := os.ReadFile(path); err == nil {
		return b, nil
	}
	m, _ := subtitleFetches.LoadOrStore(id, &sync.Mutex{})
	m.(*sync.Mutex).Lock()
	defer m.(*sync.Mutex).Unlock()
	if b, err := os.ReadFile(path); err == nil {
		return b, nil
	}
	key := s.setting("openSubtitlesAPIKey")
	if key == "" {
		return nil, errors.New("Add an OpenSubtitles API key in Settings.")
	}
	token, err := s.osLoginToken(ctx, key)
	if err != nil {
		return nil, err
	}
	fileID, _ := strconv.Atoi(id)
	req, err := osRequest(ctx, http.MethodPost, "/download", key, token, map[string]int{"file_id": fileID})
	if err != nil {
		return nil, err
	}
	var res struct {
		Link    string `json:"link"`
		Message string `json:"message"`
	}
	if err := osDo(req, &res); err != nil {
		return nil, err
	}
	if res.Link == "" {
		msg := res.Message
		if msg == "" {
			msg = "OpenSubtitles didn't send the file."
		}
		return nil, errors.New(msg)
	}
	get, _ := http.NewRequestWithContext(ctx, http.MethodGet, res.Link, nil)
	get.Header.Set("User-Agent", osAgent)
	resp, err := quickHTTP.Do(get)
	if err != nil {
		return nil, errors.New("Couldn't fetch the subtitle file.")
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		return nil, fmt.Errorf("Couldn't fetch the subtitle file (HTTP %d).", resp.StatusCode)
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil || len(raw) == 0 {
		return nil, errors.New("The subtitle file was empty.")
	}
	srt := normalizeSubtitle(raw)
	tmp := path + ".tmp"
	if os.WriteFile(tmp, srt, 0o644) == nil {
		os.Rename(tmp, path)
	}
	return srt, nil
}

// GET /api/subtitles/os/<id>.srt|.vtt, /api/subtitles/up/<id>.srt|.vtt
// POST /api/subtitles
func (s *server) handleSubtitles(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/api/subtitles")
	if rest == "" || rest == "/" {
		if r.Method != http.MethodPost {
			apiError(w, http.StatusMethodNotAllowed, "POST a subtitle file.")
			return
		}
		s.uploadSubtitle(w, r)
		return
	}
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		apiError(w, http.StatusMethodNotAllowed, "GET only")
		return
	}
	kind, file, _ := strings.Cut(strings.TrimPrefix(rest, "/"), "/")
	ext := filepath.Ext(file)
	id := strings.TrimSuffix(file, ext)
	if ext != ".srt" && ext != ".vtt" {
		http.NotFound(w, r)
		return
	}
	var srt []byte
	var err error
	switch {
	case kind == "os" && osIDPattern.MatchString(id):
		srt, err = s.fetchOpenSubtitle(r.Context(), id)
	case kind == "up" && upIDPattern.MatchString(id):
		srt, err = os.ReadFile(filepath.Join(s.subtitleDir(), "up-"+id+".srt"))
		if err != nil {
			apiError(w, http.StatusNotFound, "That subtitle file isn't on the server any more.")
			return
		}
	default:
		http.NotFound(w, r)
		return
	}
	if err != nil {
		apiError(w, http.StatusBadGateway, err.Error())
		return
	}
	// Both kinds are named by what's in them, so they never change.
	w.Header().Set("Cache-Control", "private, max-age=604800, immutable")
	if ext == ".vtt" {
		w.Header().Set("Content-Type", "text/vtt; charset=utf-8")
		w.Write(srtToVTT(srt))
		return
	}
	w.Header().Set("Content-Type", "application/x-subrip; charset=utf-8")
	w.Write(srt)
}

func (s *server) uploadSubtitle(w http.ResponseWriter, r *http.Request) {
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 4<<20))
	if err != nil {
		apiError(w, http.StatusRequestEntityTooLarge, "That file is too big for a subtitle (4 MB at most).")
		return
	}
	srt := normalizeSubtitle(raw)
	if !timingLine.Match(srt) {
		apiError(w, http.StatusBadRequest, "That doesn't look like an SRT or VTT subtitle file.")
		return
	}
	sum := sha256.Sum256(srt)
	id := hex.EncodeToString(sum[:])[:20]
	path := filepath.Join(s.subtitleDir(), "up-"+id+".srt")
	if _, err := os.Stat(path); err != nil {
		tmp := path + ".tmp"
		if err := os.WriteFile(tmp, srt, 0o644); err != nil || os.Rename(tmp, path) != nil {
			apiError(w, http.StatusInternalServerError, "Couldn't store the file.")
			return
		}
	}
	writeJSON(w, http.StatusOK, map[string]string{"id": id})
}

// normalizeSubtitle makes any SRT or WebVTT file a clean UTF-8 SRT: Turkish files are often in
// Windows-1254, VTT needs its header dropped and its times written the SRT way, and the
// override tags some SRTs carry from ASS ({\an8}) show up as text in most players.
func normalizeSubtitle(raw []byte) []byte {
	raw = bytes.TrimPrefix(raw, []byte("\xef\xbb\xbf"))
	text := string(raw)
	if !utf8.ValidString(text) {
		text = decodeWindows1254(raw)
	}
	text = strings.ReplaceAll(strings.ReplaceAll(text, "\r\n", "\n"), "\r", "\n")
	if strings.HasPrefix(strings.TrimSpace(text), "WEBVTT") {
		text = vttToSRT(text)
	}
	text = assTagPattern.ReplaceAllString(text, "")
	return []byte(strings.TrimSpace(text) + "\n")
}

func vttToSRT(text string) string {
	blocks := strings.Split(text, "\n\n")
	var out []string
	n := 0
	for _, b := range blocks {
		lines := strings.Split(strings.TrimSpace(b), "\n")
		at := -1
		for i, l := range lines {
			if strings.Contains(l, "-->") {
				at = i
				break
			}
		}
		if at < 0 {
			continue // the header, NOTE and STYLE blocks
		}
		timing := vttShortTime.ReplaceAllString(lines[at], "${1}00:${2}.${3}")
		timing = srtTimePattern.ReplaceAllString(timing, "$1,$2")
		// Drop cue settings ("align:start") after the end time.
		if parts := strings.Fields(timing); len(parts) >= 3 && parts[1] == "-->" {
			timing = parts[0] + " --> " + parts[2]
		}
		n++
		out = append(out, fmt.Sprintf("%d\n%s\n%s", n, timing, strings.Join(lines[at+1:], "\n")))
	}
	return strings.Join(out, "\n\n")
}

func srtToVTT(srt []byte) []byte {
	var b bytes.Buffer
	b.WriteString("WEBVTT\n\n")
	for _, line := range strings.Split(string(srt), "\n") {
		if strings.Contains(line, "-->") {
			line = srtTimePattern.ReplaceAllStringFunc(line, func(t string) string {
				m := srtTimePattern.FindStringSubmatch(t)
				ms := (m[2] + "00")[:3]
				hms := m[1]
				if len(hms) == 7 { // h:mm:ss
					hms = "0" + hms
				}
				return hms + "." + ms
			})
		}
		b.WriteString(line)
		b.WriteByte('\n')
	}
	return b.Bytes()
}

// Windows-1254 is Latin-1 with Turkish letters in six places and Windows-1252's punctuation in
// 0x80–0x9F.
var cp1254High = [32]rune{
	0x20AC, 0xFFFD, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0xFFFD, 0xFFFD, 0xFFFD,
	0xFFFD, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0xFFFD, 0xFFFD, 0x0178,
}

func decodeWindows1254(b []byte) string {
	var sb strings.Builder
	sb.Grow(len(b) + len(b)/8)
	for _, c := range b {
		switch {
		case c < 0x80:
			sb.WriteByte(c)
		case c < 0xA0:
			sb.WriteRune(cp1254High[c-0x80])
		case c == 0xD0:
			sb.WriteRune('Ğ')
		case c == 0xDD:
			sb.WriteRune('İ')
		case c == 0xDE:
			sb.WriteRune('Ş')
		case c == 0xF0:
			sb.WriteRune('ğ')
		case c == 0xFD:
			sb.WriteRune('ı')
		case c == 0xFE:
			sb.WriteRune('ş')
		default:
			sb.WriteRune(rune(c))
		}
	}
	return sb.String()
}
