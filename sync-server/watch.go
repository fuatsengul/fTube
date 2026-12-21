package main

// Watching in the browser.
//
// YouTube: Invidious (with companion) offers no muxed streams, only separate video and audio
// files, so a <video> element can't play them directly. Each file is fragmented MP4 with a
// segment index (sidx), though, which is all HLS needs: this builds HLS playlists whose segments
// are byte ranges of those files, and proxies the bytes. Safari (iPhone, iPad, Mac) plays that
// natively; other browsers play it through hls.js. Only H.264 + AAC are offered, which every
// browser decodes.
//
// Torrents: the file is added to TorrServer and its stream proxied, so the browser needs no
// route to TorrServer and the page stays same-origin. MP4/H.264 plays everywhere as it is; an
// MKV is repackaged as HLS instead (remux.go), with the chosen audio track and its subtitles.

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net"
	"net/http"
	"net/url"
	"path"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// streamHTTP is for proxied media: no overall timeout (a stream can run for hours), but a
// stalled connect or a server that never answers still fails.
var streamHTTP = &http.Client{
	Transport: &http.Transport{
		DialContext:           (&net.Dialer{Timeout: 10 * time.Second}).DialContext,
		ResponseHeaderTimeout: 60 * time.Second,
		MaxIdleConnsPerHost:   8,
		IdleConnTimeout:       90 * time.Second,
	},
}

var videoIDPattern = regexp.MustCompile(`^[A-Za-z0-9_-]{11}$`)

// region YouTube → HLS

type ivFormat struct {
	Itag    json.Number `json:"itag"`
	URL     string      `json:"url"`
	Type    string      `json:"type"`
	Init    string      `json:"init"`
	Index   string      `json:"index"`
	Bitrate json.Number `json:"bitrate"`
	Size    string      `json:"size"`
	FPS     int         `json:"fps"`
	Quality string      `json:"qualityLabel"`
	Track   *struct {
		ID        string `json:"id"`
		IsDefault bool   `json:"audioIsDefault"`
	} `json:"audioTrack"`
}

func (f ivFormat) codecs() string {
	if i := strings.Index(f.Type, `codecs="`); i >= 0 {
		rest := f.Type[i+8:]
		if j := strings.Index(rest, `"`); j >= 0 {
			return rest[:j]
		}
	}
	return ""
}

func (f ivFormat) bitrate() int64 { n, _ := f.Bitrate.Int64(); return n }

type segment struct {
	offset, length int64
	seconds        float64
}

type watchFormat struct {
	ivFormat
	upstream string
	mime     string
	once     sync.Once
	segments []segment
	segErr   error
}

type watchInfo struct {
	fetched time.Time
	length  int
	video   []*watchFormat // best first
	audio   *watchFormat
	byItag  map[string]*watchFormat
	caption []caption
}

type caption struct {
	Label string `json:"label"`
	Lang  string `json:"lang"`
	URL   string `json:"url"`
}

var (
	watchMu    sync.Mutex
	watchCache = map[string]*watchInfo{}
)

const watchTTL = 2 * time.Hour // Invidious's stream URLs last about six

func (s *server) watchInfo(id string) (*watchInfo, error) {
	watchMu.Lock()
	if w := watchCache[id]; w != nil && time.Since(w.fetched) < watchTTL {
		watchMu.Unlock()
		return w, nil
	}
	watchMu.Unlock()

	base, err := s.invidious()
	if err != nil {
		return nil, err
	}
	var raw struct {
		LengthSeconds   int        `json:"lengthSeconds"`
		LiveNow         bool       `json:"liveNow"`
		AdaptiveFormats []ivFormat `json:"adaptiveFormats"`
		Captions        []struct {
			Label string `json:"label"`
			Code  string `json:"language_code"`
		} `json:"captions"`
	}
	fields := "lengthSeconds,liveNow,adaptiveFormats,captions"
	if err := getJSON(quickHTTP, base+"/api/v1/videos/"+id+"?local=true&fields="+fields, nil, &raw); err != nil {
		return nil, fmt.Errorf("Invidious: %w", err)
	}
	if raw.LiveNow {
		return nil, errors.New("Live streams can only be watched on a TV for now.")
	}

	w := &watchInfo{fetched: time.Now(), length: raw.LengthSeconds, byItag: map[string]*watchFormat{}}
	resolve := func(u string) string {
		if strings.HasPrefix(u, "/") {
			return base + u
		}
		return u
	}
	// Video: H.264 only, one per resolution and frame rate, up to 1080p.
	seen := map[string]bool{}
	for _, f := range raw.AdaptiveFormats {
		if !strings.HasPrefix(f.Type, "video/mp4") || !strings.HasPrefix(f.codecs(), "avc1") || f.Init == "" || f.Index == "" {
			continue
		}
		h := height(f.Size)
		if h == 0 || h > 1080 {
			continue
		}
		key := fmt.Sprintf("%d@%d", h, f.FPS)
		if seen[key] {
			continue
		}
		seen[key] = true
		wf := &watchFormat{ivFormat: f, upstream: resolve(f.URL), mime: "video/mp4"}
		w.video = append(w.video, wf)
		w.byItag[f.Itag.String()] = wf
	}
	sort.Slice(w.video, func(i, j int) bool { return w.video[i].bitrate() > w.video[j].bitrate() })
	// Audio: AAC, the original track rather than a dubbed one, stereo (itag 140) where there is
	// one, and never the dynamic-range-compressed duplicate.
	score := func(f ivFormat) int {
		n := 0
		if f.Track == nil || f.Track.IsDefault {
			n += 2
		}
		if f.Itag.String() == "140" {
			n++
		}
		return n
	}
	for _, f := range raw.AdaptiveFormats {
		if !strings.HasPrefix(f.Type, "audio/mp4") || !strings.HasPrefix(f.codecs(), "mp4a.40.2") || f.Init == "" || f.Index == "" ||
			strings.Contains(f.URL, "drc") {
			continue
		}
		if w.audio == nil || score(f) > score(w.audio.ivFormat) ||
			(score(f) == score(w.audio.ivFormat) && f.bitrate() > w.audio.bitrate()) {
			w.audio = &watchFormat{ivFormat: f, upstream: resolve(f.URL), mime: "audio/mp4"}
		}
	}
	if w.audio != nil {
		w.byItag["a"+w.audio.Itag.String()] = w.audio
	}
	if len(w.video) == 0 || w.audio == nil {
		return nil, errors.New("No stream this browser can play.")
	}
	for _, c := range raw.Captions {
		w.caption = append(w.caption, caption{Label: c.Label, Lang: c.Code,
			URL: "captions?label=" + url.QueryEscape(c.Label)})
	}

	watchMu.Lock()
	for k, old := range watchCache { // keep the cache small
		if time.Since(old.fetched) > watchTTL {
			delete(watchCache, k)
		}
	}
	watchCache[id] = w
	watchMu.Unlock()
	return w, nil
}

func height(size string) int {
	if i := strings.IndexByte(size, 'x'); i > 0 {
		n, _ := strconv.Atoi(size[i+1:])
		return n
	}
	return 0
}

func width(size string) int {
	if i := strings.IndexByte(size, 'x'); i > 0 {
		n, _ := strconv.Atoi(size[:i])
		return n
	}
	return 0
}

// byteRange parses Invidious's "start-end".
func byteRange(r string) (start, end int64, ok bool) {
	a, b, found := strings.Cut(r, "-")
	if !found {
		return 0, 0, false
	}
	s, err1 := strconv.ParseInt(a, 10, 64)
	e, err2 := strconv.ParseInt(b, 10, 64)
	return s, e, err1 == nil && err2 == nil && e >= s
}

// loadSegments reads the file's sidx box and turns its references into byte ranges.
func (f *watchFormat) loadSegments() ([]segment, error) {
	f.once.Do(func() {
		start, end, ok := byteRange(f.Index)
		if !ok {
			f.segErr = errors.New("no index")
			return
		}
		req, _ := http.NewRequest(http.MethodGet, f.upstream, nil)
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", start, end))
		resp, err := quickHTTP.Do(req)
		if err != nil {
			f.segErr = err
			return
		}
		defer resp.Body.Close()
		if resp.StatusCode/100 != 2 {
			f.segErr = fmt.Errorf("index: HTTP %d", resp.StatusCode)
			return
		}
		b, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		if err != nil {
			f.segErr = err
			return
		}
		f.segments, f.segErr = parseSidx(b, start)
	})
	return f.segments, f.segErr
}

// parseSidx reads an ISO BMFF segment index box found at file offset `at`.
func parseSidx(b []byte, at int64) ([]segment, error) {
	if len(b) < 32 || string(b[4:8]) != "sidx" {
		return nil, errors.New("not a sidx box")
	}
	be := binary.BigEndian
	boxSize := int64(be.Uint32(b[0:4]))
	version := b[8]
	p := 12 + 4 // version/flags, reference_ID
	timescale := float64(be.Uint32(b[p:]))
	p += 4
	var firstOffset int64
	if version == 0 {
		firstOffset = int64(be.Uint32(b[p+4:]))
		p += 8
	} else {
		if len(b) < p+16 {
			return nil, errors.New("short sidx")
		}
		firstOffset = int64(be.Uint64(b[p+8:]))
		p += 16
	}
	p += 2 // reserved
	if len(b) < p+2 || timescale == 0 {
		return nil, errors.New("short sidx")
	}
	count := int(be.Uint16(b[p:]))
	p += 2
	if len(b) < p+12*count {
		return nil, errors.New("short sidx")
	}
	offset := at + boxSize + firstOffset
	segs := make([]segment, 0, count)
	for i := 0; i < count; i++ {
		ref := be.Uint32(b[p:])
		size := int64(ref & 0x7fffffff)
		dur := float64(be.Uint32(b[p+4:])) / timescale
		p += 12
		if ref>>31 == 1 {
			return nil, errors.New("nested sidx")
		}
		segs = append(segs, segment{offset: offset, length: size, seconds: dur})
		offset += size
	}
	return segs, nil
}

// GET /api/watch/yt/{id}/master.m3u8 | /{itag}.m3u8 | /{itag} (bytes) | /captions?label=
func (s *server) handleWatchYouTube(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/api/watch/yt/")
	id, file, _ := strings.Cut(rest, "/")
	if !videoIDPattern.MatchString(id) || file == "" {
		http.NotFound(w, r)
		return
	}
	switch file {
	case "captions":
		s.proxyCaptions(w, r, id)
		return
	case "storyboard":
		s.storyboard(w, r, id)
		return
	case "sb":
		s.proxyStoryboard(w, r)
		return
	}
	info, err := s.watchInfo(id)
	if err != nil {
		apiError(w, http.StatusBadGateway, err.Error())
		return
	}
	switch {
	case file == "info":
		type quality struct {
			Height int `json:"height"`
			FPS    int `json:"fps"`
		}
		var qs []quality
		for _, v := range info.video {
			qs = append(qs, quality{height(v.Size), v.FPS})
		}
		writeJSON(w, http.StatusOK, map[string]any{"captions": info.caption, "qualities": qs, "lengthSeconds": info.length})
	case file == "master.m3u8":
		writeMaster(w, info)
	case strings.HasSuffix(file, ".m3u8"):
		f := info.byItag[strings.TrimSuffix(file, ".m3u8")]
		if f == nil {
			http.NotFound(w, r)
			return
		}
		segs, err := f.loadSegments()
		if err != nil {
			apiError(w, http.StatusBadGateway, "Couldn't read the stream's index: "+err.Error())
			return
		}
		writeMedia(w, f, segs, path.Base(file[:len(file)-5]))
	default:
		f := info.byItag[file]
		if f == nil {
			http.NotFound(w, r)
			return
		}
		proxy(w, r, f.upstream, f.mime)
	}
}

func writeMaster(w http.ResponseWriter, info *watchInfo) {
	var b bytes.Buffer
	b.WriteString("#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n")
	a := info.audio
	fmt.Fprintf(&b, "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aac\",NAME=\"Audio\",DEFAULT=YES,AUTOSELECT=YES,URI=\"a%s.m3u8\"\n", a.Itag)
	for _, v := range info.video {
		fmt.Fprintf(&b, "#EXT-X-STREAM-INF:BANDWIDTH=%d,CODECS=\"%s,%s\",RESOLUTION=%dx%d,AUDIO=\"aac\"",
			v.bitrate()+a.bitrate(), v.codecs(), a.codecs(), width(v.Size), height(v.Size))
		if v.FPS > 0 {
			fmt.Fprintf(&b, ",FRAME-RATE=%d.000", v.FPS)
		}
		fmt.Fprintf(&b, "\n%s.m3u8\n", v.Itag)
	}
	w.Header().Set("Content-Type", "application/vnd.apple.mpegurl")
	w.Header().Set("Cache-Control", "no-store")
	w.Write(b.Bytes())
}

func writeMedia(w http.ResponseWriter, f *watchFormat, segs []segment, name string) {
	initStart, initEnd, _ := byteRange(f.Init)
	longest := 1.0
	for _, s := range segs {
		longest = math.Max(longest, s.seconds)
	}
	var b bytes.Buffer
	fmt.Fprintf(&b, "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:%d\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-INDEPENDENT-SEGMENTS\n", int(math.Ceil(longest)))
	fmt.Fprintf(&b, "#EXT-X-MAP:URI=\"%s\",BYTERANGE=\"%d@%d\"\n", name, initEnd-initStart+1, initStart)
	for _, s := range segs {
		fmt.Fprintf(&b, "#EXTINF:%.3f,\n#EXT-X-BYTERANGE:%d@%d\n%s\n", s.seconds, s.length, s.offset, name)
	}
	b.WriteString("#EXT-X-ENDLIST\n")
	w.Header().Set("Content-Type", "application/vnd.apple.mpegurl")
	w.Header().Set("Cache-Control", "no-store")
	w.Write(b.Bytes())
}

// proxy streams an upstream file, passing the Range through so seeking works.
func proxy(w http.ResponseWriter, r *http.Request, upstream, mime string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		http.Error(w, "GET only", http.StatusMethodNotAllowed)
		return
	}
	req, err := http.NewRequestWithContext(r.Context(), r.Method, upstream, nil)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	if rg := r.Header.Get("Range"); rg != "" {
		req.Header.Set("Range", rg)
	}
	resp, err := streamHTTP.Do(req)
	if err != nil {
		if r.Context().Err() == nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
		}
		return
	}
	defer resp.Body.Close()
	for _, h := range []string{"Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified"} {
		if v := resp.Header.Get(h); v != "" {
			w.Header().Set(h, v)
		}
	}
	ct := resp.Header.Get("Content-Type")
	if mime != "" && (ct == "" || strings.HasPrefix(ct, "application/octet-stream")) {
		ct = mime
	}
	if ct != "" {
		w.Header().Set("Content-Type", ct)
	}
	w.Header().Set("Cache-Control", "private, max-age=3600")
	w.WriteHeader(resp.StatusCode)
	if r.Method == http.MethodHead {
		return
	}
	buf := make([]byte, 64<<10)
	io.CopyBuffer(w, resp.Body, buf)
}

// Storyboards: YouTube's sheets of small frames across a video, which Invidious lists as
// WebVTT, one cue per frame pointing at a spot on a sheet it proxies. They're what the seek
// bar's preview shows. The sheets come through here too, so the page stays same-origin.

type sbCue struct {
	Start float64 `json:"s"`
	End   float64 `json:"e"`
	URL   string  `json:"u"`
	X     int     `json:"x"`
	Y     int     `json:"y"`
}

type storyboardInfo struct {
	W    int     `json:"w"`
	H    int     `json:"h"`
	Cues []sbCue `json:"cues"`
	at   time.Time
}

var (
	sbMu    sync.Mutex
	sbCache = map[string]*storyboardInfo{}
)

var sbTime = regexp.MustCompile(`^(\d+):(\d{2}):(\d{2})\.(\d{3})\s+-->\s+(\d+):(\d{2}):(\d{2})\.(\d{3})`)

// parseStoryboard reads Invidious's storyboard WebVTT; sheet URLs become "sb?u=<path>".
func parseStoryboard(vtt string) *storyboardInfo {
	sb := &storyboardInfo{Cues: []sbCue{}}
	secs := func(m []string, i int) float64 {
		h, _ := strconv.Atoi(m[i])
		mi, _ := strconv.Atoi(m[i+1])
		se, _ := strconv.Atoi(m[i+2])
		ms, _ := strconv.Atoi(m[i+3])
		return float64(h*3600+mi*60+se) + float64(ms)/1000
	}
	lines := strings.Split(strings.ReplaceAll(vtt, "\r", ""), "\n")
	for i := 0; i+1 < len(lines); i++ {
		m := sbTime.FindStringSubmatch(strings.TrimSpace(lines[i]))
		if m == nil {
			continue
		}
		ref, frag, _ := strings.Cut(strings.TrimSpace(lines[i+1]), "#xywh=")
		if u, err := url.Parse(ref); err == nil && u.IsAbs() {
			ref = u.RequestURI()
		}
		var x, y, w, h int
		if !strings.HasPrefix(ref, "/sb/") || strings.Contains(ref, "..") {
			continue
		}
		if n, _ := fmt.Sscanf(frag, "%d,%d,%d,%d", &x, &y, &w, &h); n != 4 {
			continue
		}
		sb.W, sb.H = w, h
		sb.Cues = append(sb.Cues, sbCue{Start: secs(m, 1), End: secs(m, 5), URL: "sb?u=" + url.QueryEscape(ref), X: x, Y: y})
	}
	return sb
}

// GET /api/watch/yt/{id}/storyboard → {w, h, cues: [{s, e, u, x, y}]} (no cues: none to show)
func (s *server) storyboard(w http.ResponseWriter, r *http.Request, id string) {
	sbMu.Lock()
	sb := sbCache[id]
	sbMu.Unlock()
	if sb == nil || time.Since(sb.at) > watchTTL {
		base, err := s.invidious()
		if err != nil {
			apiError(w, http.StatusConflict, err.Error())
			return
		}
		sb = &storyboardInfo{Cues: []sbCue{}}
		for _, h := range []string{"90", "45"} {
			resp, err := quickHTTP.Get(base + "/api/v1/storyboards/" + id + "?height=" + h)
			if err != nil {
				break
			}
			body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
			resp.Body.Close()
			if resp.StatusCode == http.StatusOK {
				if sb = parseStoryboard(string(body)); len(sb.Cues) > 0 {
					break
				}
			}
		}
		sb.at = time.Now()
		sbMu.Lock()
		for k, old := range sbCache {
			if time.Since(old.at) > watchTTL {
				delete(sbCache, k)
			}
		}
		sbCache[id] = sb
		sbMu.Unlock()
	}
	w.Header().Set("Cache-Control", "private, max-age=3600")
	writeJSON(w, http.StatusOK, sb)
}

// GET /api/watch/yt/{id}/sb?u=/sb/… — a storyboard sheet, from Invidious.
func (s *server) proxyStoryboard(w http.ResponseWriter, r *http.Request) {
	ref := r.URL.Query().Get("u")
	if !strings.HasPrefix(ref, "/sb/") || strings.Contains(ref, "..") {
		http.NotFound(w, r)
		return
	}
	base, err := s.invidious()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	proxy(w, r, base+ref, "image/jpeg")
}

func (s *server) proxyCaptions(w http.ResponseWriter, r *http.Request, id string) {
	base, err := s.invidious()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	label := r.URL.Query().Get("label")
	resp, err := quickHTTP.Get(base + "/api/v1/captions/" + id + "?label=" + url.QueryEscape(label))
	if err != nil {
		apiError(w, http.StatusBadGateway, err.Error())
		return
	}
	defer resp.Body.Close()
	w.Header().Set("Content-Type", "text/vtt; charset=utf-8")
	w.Header().Set("Cache-Control", "private, max-age=3600")
	w.WriteHeader(resp.StatusCode)
	io.Copy(w, io.LimitReader(resp.Body, 8<<20))
}

// endregion

// region Torrents

func (s *server) torrServer() (string, error) {
	if s.stack.torrServer != "" {
		return s.stack.torrServer, nil
	}
	base := baseURL(s.setting("torrServerURL"))
	if base == "" {
		return "", errors.New("Set TorrServer's address in Settings first.")
	}
	return base, nil
}

type tsFile struct {
	ID     int    `json:"id"`
	Path   string `json:"path"`
	Length int64  `json:"length"`
}

type tsTorrent struct {
	Hash      string   `json:"hash"`
	Title     string   `json:"title"`
	Name      string   `json:"name"`
	FileStats []tsFile `json:"file_stats"`
}

func torrPost(base string, body any, out any) error {
	b, _ := json.Marshal(body)
	resp, err := quickHTTP.Post(base+"/torrents", "application/json", bytes.NewReader(b))
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		return fmt.Errorf("TorrServer: HTTP %d", resp.StatusCode)
	}
	if out == nil {
		return nil
	}
	return json.NewDecoder(resp.Body).Decode(out)
}

var videoExt = regexp.MustCompile(`(?i)\.(mkv|mp4|m4v|avi|mov|webm|ts|m2ts|wmv|mpg|mpeg)$`)
var sampleName = regexp.MustCompile(`(?i)(^|[/._ -])sample([/._ -]|$)`)

// POST /api/torrent/open {magnet} → {hash, title, files, primary} once TorrServer has the
// file list, which can take a while on a thin swarm.
func (s *server) handleTorrentOpen(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		apiError(w, http.StatusMethodNotAllowed, "POST only")
		return
	}
	base, err := s.torrServer()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	var in struct {
		Magnet string `json:"magnet"`
		// For a season pack found by an episode search: the episode to start on.
		Season  int `json:"season"`
		Episode int `json:"episode"`
		// The episode counted from the show's first, for packs whose files say "Bölüm 131".
		Absolute int `json:"absolute"`
	}
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&in) != nil || !strings.HasPrefix(in.Magnet, "magnet:") {
		apiError(w, http.StatusBadRequest, "That isn't a magnet link.")
		return
	}
	var added tsTorrent
	if err := torrPost(base, map[string]any{"action": "add", "link": in.Magnet, "save_to_db": false}, &added); err != nil || added.Hash == "" {
		apiError(w, http.StatusBadGateway, "TorrServer didn't take the magnet.")
		return
	}
	deadline := time.Now().Add(50 * time.Second)
	for time.Now().Before(deadline) && r.Context().Err() == nil {
		var t tsTorrent
		if err := torrPost(base, map[string]any{"action": "get", "hash": added.Hash}, &t); err == nil && len(t.FileStats) > 0 {
			primary := primaryFile(t.FileStats, episodeRef{Season: in.Season, Episode: in.Episode, Absolute: in.Absolute})
			title := t.Title
			if title == "" {
				title = t.Name
			}
			writeJSON(w, http.StatusOK, map[string]any{"hash": strings.ToLower(added.Hash), "title": title, "files": t.FileStats, "primary": primary})
			return
		}
		time.Sleep(time.Second)
	}
	apiError(w, http.StatusGatewayTimeout, "No peers sent the file list yet. Try again in a minute, or pick a release with more seeders.")
}

// primaryFile picks what to play: the asked-for episode when there is one (in a season pack),
// else the biggest video that isn't a sample.
func primaryFile(files []tsFile, ep episodeRef) int {
	pick := func(ok func(tsFile) bool) int {
		id, biggest := -1, int64(0)
		for _, f := range files {
			if videoExt.MatchString(f.Path) && !sampleName.MatchString(f.Path) && f.Length > biggest && ok(f) {
				id, biggest = f.ID, f.Length
			}
		}
		return id
	}
	if ep.Season > 0 && ep.Episode > 0 {
		if id := pick(func(f tsFile) bool {
			ok, pack := matchEpisode(path.Base(f.Path), ep)
			return ok && !pack
		}); id >= 0 {
			return id
		}
	}
	return pick(func(tsFile) bool { return true })
}

var hashPattern = regexp.MustCompile(`^[0-9a-fA-F]{40}$`)

// GET /api/torrent/stream/{hash}/{index}
func (s *server) handleTorrentStream(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/api/torrent/stream/")
	hash, idx, _ := strings.Cut(rest, "/")
	idx, _, _ = strings.Cut(idx, "/")
	index, err := strconv.Atoi(idx)
	if !hashPattern.MatchString(hash) || err != nil {
		http.NotFound(w, r)
		return
	}
	base, err := s.torrServer()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	u := fmt.Sprintf("%s/stream/video?link=%s&index=%d&play", base, hash, index)
	proxy(w, r, u, "")
}

// endregion
