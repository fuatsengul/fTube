package main

// Matroska torrents in the browser, as HLS.
//
// A <video> element plays an MKV in Chrome and Firefox only, and even there it plays the first
// audio track, can't decode AC3, E-AC3, DTS or TrueHD (most film releases), and ignores the
// subtitles inside. So the server repackages it: ffmpeg copies the video, picks the chosen
// audio track (converting it to AAC unless it already is), and writes MPEG-TS segments. Every
// browser plays that: Safari natively, the rest through hls.js. Text subtitles in the file come
// out as WebVTT alongside.
//
// Segments start on keyframes read from the file's Cues index (see mkv.go), so the playlist is
// exact before a single segment exists, and a seek starts a fresh ffmpeg at that segment. One
// ffmpeg runs per player; it's paused when it gets well ahead of the player and stopped when
// the player has gone quiet. Video isn't re-encoded, so this costs the server very little.

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"log"
	"math"
	"net/http"
	"os"
	"os/exec"
	"path"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

// region Media info

type mediaTrack struct {
	Codec    string `json:"codec"`
	Language string `json:"language,omitempty"`
	Name     string `json:"name,omitempty"`
	Default  bool   `json:"default,omitempty"`
	Forced   bool   `json:"forced,omitempty"`
	Channels int    `json:"channels,omitempty"`
	// Subtitles: text, which a browser can show (not pictures, as on Blu-ray and DVD).
	Text bool `json:"text,omitempty"`
}

type mediaInfo struct {
	Duration  float64      `json:"duration"`
	Video     string       `json:"video"`
	Width     int          `json:"width,omitempty"`
	Height    int          `json:"height,omitempty"`
	Audio     []mediaTrack `json:"audio"`
	Subtitles []mediaTrack `json:"subtitles"`
	// HLS: the server can serve it as HLS; Reason says why not.
	HLS    bool   `json:"hls"`
	Reason string `json:"reason,omitempty"`

	url    string
	starts []float64 // segment start times, seconds
	at     time.Time
}

var mkvCodecNames = map[string]string{
	"V_MPEG4/ISO/AVC": "h264", "V_MPEGH/ISO/HEVC": "hevc", "V_AV1": "av1", "V_VP9": "vp9", "V_VP8": "vp8",
	"V_MPEG4/ISO/ASP": "mpeg4", "V_MPEG4/ISO/SP": "mpeg4", "V_MPEG2": "mpeg2", "V_MPEG1": "mpeg1", "V_MS/VFW/FOURCC": "vfw",
	"A_AAC": "aac", "A_AC3": "ac3", "A_EAC3": "eac3", "A_DTS": "dts", "A_TRUEHD": "truehd", "A_FLAC": "flac",
	"A_OPUS": "opus", "A_VORBIS": "vorbis", "A_MPEG/L3": "mp3", "A_MPEG/L2": "mp2",
	"S_TEXT/UTF8": "srt", "S_TEXT/ASS": "ass", "S_TEXT/SSA": "ssa", "S_ASS": "ass", "S_SSA": "ssa", "S_TEXT/WEBVTT": "webvtt",
	"S_HDMV/PGS": "pgs", "S_VOBSUB": "vobsub", "S_DVBSUB": "dvb", "S_HDMV/TEXTST": "textst",
}

func mkvCodecName(t *mkvTrack) string {
	id := t.Codec
	if n, ok := mkvCodecNames[id]; ok {
		if n == "h264" && len(t.Private) > 1 && t.Private[1] != 66 && t.Private[1] != 77 && t.Private[1] != 88 && t.Private[1] != 100 {
			return "h264-hi" // High 10 and up: no browser decodes these
		}
		return n
	}
	for prefix, n := range map[string]string{"A_AAC/": "aac", "A_DTS/": "dts", "A_PCM/": "pcm", "A_REAL/": "real", "V_REAL/": "real"} {
		if strings.HasPrefix(id, prefix) {
			return n
		}
	}
	return strings.ToLower(id)
}

// segmentStarts groups keyframes into segments of at least five seconds.
func segmentStarts(keys []float64, duration float64) []float64 {
	starts := []float64{0}
	for _, k := range keys {
		if k-starts[len(starts)-1] >= 5 && duration-k >= 1 {
			starts = append(starts, k)
		}
	}
	return starts
}

func describeMKV(m *mkvFile, haveFFmpeg bool) *mediaInfo {
	info := &mediaInfo{Duration: m.Duration, Audio: []mediaTrack{}, Subtitles: []mediaTrack{}}
	if v := m.video(); v != nil {
		info.Video, info.Width, info.Height = mkvCodecName(v), v.Width, v.Height
	}
	for _, t := range m.ofType(2) {
		info.Audio = append(info.Audio, mediaTrack{Codec: mkvCodecName(&t), Language: t.Language, Name: t.Name, Default: t.Default, Channels: t.Channels})
	}
	for _, t := range m.ofType(17) {
		c := mkvCodecName(&t)
		text := c == "srt" || c == "ass" || c == "ssa" || c == "webvtt"
		info.Subtitles = append(info.Subtitles, mediaTrack{Codec: c, Language: t.Language, Name: t.Name, Default: t.Default, Forced: t.Forced, Text: text})
	}
	switch {
	case !haveFFmpeg:
		info.Reason = "ffmpeg isn't installed on the server"
	case info.Video != "h264" && info.Video != "hevc":
		info.Reason = "browsers can't play this video format (" + info.Video + ")"
	case m.Duration <= 0:
		info.Reason = "the file doesn't say how long it is"
	case len(m.Keyframes) < 2:
		info.Reason = "the file has no keyframe index"
	default:
		info.HLS = true
		info.starts = segmentStarts(m.Keyframes, m.Duration)
	}
	return info
}

// rangeReader reads a file through HTTP range requests.
type rangeReader struct {
	ctx context.Context
	url string
}

func (r rangeReader) ReadAt(p []byte, off int64) (int, error) {
	req, err := http.NewRequestWithContext(r.ctx, http.MethodGet, r.url, nil)
	if err != nil {
		return 0, err
	}
	req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", off, off+int64(len(p))-1))
	resp, err := streamHTTP.Do(req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusPartialContent {
		return 0, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return io.ReadFull(resp.Body, p)
}

type mediaProbe struct {
	done chan struct{}
	info *mediaInfo
	err  error
}

var (
	mediaMu    sync.Mutex
	mediaCache = map[string]*mediaProbe{}
)

// media reads (once, then from memory) what a torrent's MKV file holds.
func (s *server) media(ctx context.Context, hash string, index int) (*mediaInfo, error) {
	key := fmt.Sprintf("%s/%d", hash, index)
	mediaMu.Lock()
	p := mediaCache[key]
	if p != nil {
		select {
		case <-p.done:
			if p.err != nil || time.Since(p.info.at) > 30*time.Minute {
				p = nil
			}
		default:
		}
	}
	if p == nil {
		p = &mediaProbe{done: make(chan struct{})}
		mediaCache[key] = p
		for k := range mediaCache {
			if len(mediaCache) <= 32 {
				break
			}
			if k != key {
				delete(mediaCache, k)
			}
		}
		go func() {
			defer close(p.done)
			// Not tied to this request: a second request waits for the same read.
			c, cancel := context.WithTimeout(context.Background(), 45*time.Second)
			defer cancel()
			p.info, p.err = s.readMedia(c, hash, index)
		}()
	}
	mediaMu.Unlock()
	select {
	case <-p.done:
		return p.info, p.err
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func (s *server) readMedia(ctx context.Context, hash string, index int) (*mediaInfo, error) {
	base, err := s.torrServer()
	if err != nil {
		return nil, err
	}
	var t tsTorrent
	if err := torrPost(base, map[string]any{"action": "get", "hash": hash}, &t); err != nil {
		return nil, err
	}
	var size int64 = -1
	for _, f := range t.FileStats {
		if f.ID == index {
			if !strings.EqualFold(path.Ext(f.Path), ".mkv") {
				return nil, errors.New("not a Matroska file")
			}
			size = f.Length
		}
	}
	if size < 0 {
		return nil, errors.New("no such file in the torrent")
	}
	u := fmt.Sprintf("%s/stream/video?link=%s&index=%d&play", base, hash, index)
	m, err := readMKV(rangeReader{ctx, u}, size)
	if err != nil {
		return nil, err
	}
	info := describeMKV(m, remux.ffmpeg != "")
	info.url, info.at = u, time.Now()
	return info, nil
}

// GET /api/torrent/media/{hash}/{index} → mediaInfo
func (s *server) handleTorrentMedia(w http.ResponseWriter, r *http.Request) {
	hash, index, ok := hashAndIndex(strings.TrimPrefix(r.URL.Path, "/api/torrent/media/"))
	if !ok {
		http.NotFound(w, r)
		return
	}
	info, err := s.media(r.Context(), hash, index)
	if err != nil {
		apiError(w, http.StatusBadGateway, "Couldn't read the file: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, info)
}

func hashAndIndex(p string) (string, int, bool) {
	hash, idx, _ := strings.Cut(p, "/")
	idx, _, _ = strings.Cut(idx, "/")
	index, err := strconv.Atoi(idx)
	return strings.ToLower(hash), index, err == nil && index >= 0 && hashPattern.MatchString(hash)
}

// endregion

// region HLS

// Each player asks for its own variant, "a<audio track>-<player id>", so two browsers watching
// the same file don't fight over one ffmpeg.
var variantPattern = regexp.MustCompile(`^a(\d{1,2})-([A-Za-z0-9]{4,16})$`)
var hlsFilePattern = regexp.MustCompile(`^(?:(\d{1,6})\.ts|sub(\d{1,2})\.vtt|index\.m3u8)$`)

// GET /api/torrent/hls/{hash}/{index}/{variant}/index.m3u8 | {n}.ts | sub{n}.vtt
func (s *server) handleTorrentHLS(w http.ResponseWriter, r *http.Request) {
	parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/torrent/hls/"), "/")
	if len(parts) != 4 {
		http.NotFound(w, r)
		return
	}
	hash, index, ok := hashAndIndex(parts[0] + "/" + parts[1])
	v := variantPattern.FindStringSubmatch(parts[2])
	f := hlsFilePattern.FindStringSubmatch(parts[3])
	if !ok || v == nil || f == nil {
		http.NotFound(w, r)
		return
	}
	audio, _ := strconv.Atoi(v[1])
	key := strings.Join(parts[:3], "/")
	info, err := s.media(r.Context(), hash, index)
	if err != nil {
		apiError(w, http.StatusBadGateway, "Couldn't read the file: "+err.Error())
		return
	}
	if !info.HLS {
		apiError(w, http.StatusUnprocessableEntity, info.Reason)
		return
	}
	if audio >= len(info.Audio) && len(info.Audio) > 0 {
		http.NotFound(w, r)
		return
	}
	switch {
	case parts[3] == "index.m3u8":
		w.Header().Set("Content-Type", "application/vnd.apple.mpegurl")
		w.Header().Set("Cache-Control", "no-cache")
		w.Write(info.playlist())
	case f[1] != "":
		n, _ := strconv.Atoi(f[1])
		if n >= len(info.starts) {
			http.NotFound(w, r)
			return
		}
		file, err := remux.segment(r.Context(), key, n, func(n int) (*remuxSession, error) { return remux.start(key, info, audio, n) })
		if err != nil {
			if r.Context().Err() == nil {
				apiError(w, http.StatusBadGateway, err.Error())
			}
			return
		}
		fh, err := os.Open(file)
		if err != nil {
			apiError(w, http.StatusBadGateway, "segment went missing")
			return
		}
		defer fh.Close()
		w.Header().Set("Content-Type", "video/mp2t")
		w.Header().Set("Cache-Control", "private, max-age=600")
		st, _ := fh.Stat()
		http.ServeContent(w, r, "", st.ModTime(), fh)
	default:
		n, _ := strconv.Atoi(f[2])
		w.Header().Set("Content-Type", "text/vtt; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		w.Write(remux.subtitles(key, n))
	}
}

func (m *mediaInfo) playlist() []byte {
	var b bytes.Buffer
	longest := 0.0
	durs := make([]float64, len(m.starts))
	for i, t := range m.starts {
		end := m.Duration
		if i+1 < len(m.starts) {
			end = m.starts[i+1]
		}
		durs[i] = end - t
		longest = math.Max(longest, durs[i])
	}
	fmt.Fprintf(&b, "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:%d\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n", int(math.Ceil(longest)))
	for i, d := range durs {
		fmt.Fprintf(&b, "#EXTINF:%.3f,\n%d.ts\n", d, i)
	}
	b.WriteString("#EXT-X-ENDLIST\n")
	return b.Bytes()
}

func (m *mediaInfo) textSubtitles() []int {
	var out []int
	for i, t := range m.Subtitles {
		if t.Text {
			out = append(out, i)
		}
	}
	return out
}

// ffmpegArgs remuxes from segment n on, with the given audio track.
func (m *mediaInfo) ffmpegArgs(audio, n int, dir string) []string {
	sec := func(t float64) string { return strconv.FormatFloat(t, 'f', 3, 64) }
	args := []string{"-hide_banner", "-nostdin", "-loglevel", "error",
		"-reconnect", "1", "-reconnect_on_network_error", "1", "-reconnect_delay_max", "4", "-rw_timeout", "60000000"}
	if n > 0 {
		args = append(args, "-ss", sec(m.starts[n]))
	}
	args = append(args, "-i", m.url, "-copyts",
		"-map", "0:v:0", "-map", fmt.Sprintf("0:a:%d?", audio), "-c:v", "copy")
	if audio < len(m.Audio) && (m.Audio[audio].Codec == "aac" || m.Audio[audio].Codec == "mp3") {
		args = append(args, "-c:a", "copy")
	} else {
		args = append(args, "-c:a", "aac", "-ac", "2", "-b:a", "192k")
	}
	// Cut points, counted from this session's start; ffmpeg cuts at the first keyframe at or
	// after each, which is the keyframe itself.
	var cuts []string
	for _, t := range m.starts[n+1:] {
		cuts = append(cuts, sec(t-m.starts[n]-0.001))
	}
	args = append(args, "-copypriorss", "0", "-avoid_negative_ts", "disabled", "-muxdelay", "0", "-muxpreload", "0",
		"-f", "segment", "-segment_format", "mpegts", "-segment_start_number", strconv.Itoa(n),
		"-segment_list", filepath.Join(dir, "list.csv"), "-segment_list_type", "csv")
	if len(cuts) > 0 {
		args = append(args, "-segment_times", strings.Join(cuts, ","))
	} else {
		args = append(args, "-segment_time", "1000000")
	}
	args = append(args, filepath.Join(dir, "%d.ts"))
	for _, i := range m.textSubtitles() {
		args = append(args, "-map", fmt.Sprintf("0:s:%d", i), "-c:s", "webvtt", "-flush_packets", "1",
			"-f", "webvtt", filepath.Join(dir, fmt.Sprintf("sub%d.vtt", i)))
	}
	return args
}

const (
	remuxMaxSessions = 3
	remuxAhead       = 10 // segments ready beyond the player's before ffmpeg is paused…
	remuxResume      = 5  // …and resumed when it's this close
	remuxKeepBehind  = 15 // segments kept behind the player, for short seeks back
	remuxIdle        = 3 * time.Minute
)

type remuxSession struct {
	key    string
	dir    string
	first  int
	cmd    *exec.Cmd
	exited chan struct{}
	err    error // why ffmpeg stopped, once exited is closed

	mu     sync.Mutex
	ready  int // segments first..ready-1 are complete
	want   int // the last segment asked for
	floor  int // segments below this are deleted
	paused bool
	killed bool
	used   time.Time
	stderr bytes.Buffer
}

type remuxer struct {
	mu       sync.Mutex
	sessions map[string]*remuxSession
	root     string
	ffmpeg   string
}

var remux = newRemuxer()

func newRemuxer() *remuxer {
	ff, _ := exec.LookPath("ffmpeg")
	root := filepath.Join(os.TempDir(), fmt.Sprintf("ftube-remux-%d", os.Getpid()))
	os.RemoveAll(root) // what a previous run in this container left
	os.MkdirAll(root, 0o700)
	r := &remuxer{sessions: map[string]*remuxSession{}, root: root, ffmpeg: ff}
	go func() {
		for range time.Tick(30 * time.Second) {
			r.mu.Lock()
			for k, s := range r.sessions {
				if time.Since(s.lastUsed()) > remuxIdle {
					r.dropLocked(k)
				}
			}
			r.mu.Unlock()
		}
	}()
	return r
}

// segment returns segment n's file once it's ready, starting or restarting ffmpeg if the
// player has moved somewhere the current one won't reach soon.
func (r *remuxer) segment(ctx context.Context, key string, n int, start func(int) (*remuxSession, error)) (string, error) {
	r.mu.Lock()
	s := r.sessions[key]
	if s != nil && !s.reaches(n) {
		r.dropLocked(key)
		s = nil
	}
	if s == nil {
		var err error
		if s, err = start(n); err != nil {
			r.mu.Unlock()
			return "", err
		}
		r.sessions[key] = s
		for len(r.sessions) > remuxMaxSessions {
			oldest, when := "", time.Now()
			for k, o := range r.sessions {
				if t := o.lastUsed(); k != key && t.Before(when) {
					oldest, when = k, t
				}
			}
			r.dropLocked(oldest)
		}
	}
	s.touch(n)
	r.mu.Unlock()

	deadline := time.After(90 * time.Second)
	tick := time.NewTicker(100 * time.Millisecond)
	defer tick.Stop()
	for {
		s.mu.Lock()
		ready := n < s.ready
		s.mu.Unlock()
		if ready {
			return filepath.Join(s.dir, fmt.Sprintf("%d.ts", n)), nil
		}
		select {
		case <-s.exited:
			s.refresh()
			s.mu.Lock()
			ready := n < s.ready
			s.mu.Unlock()
			if ready {
				return filepath.Join(s.dir, fmt.Sprintf("%d.ts", n)), nil
			}
			return "", fmt.Errorf("the conversion stopped: %v", s.err)
		case <-ctx.Done():
			return "", ctx.Err()
		case <-deadline:
			return "", errors.New("the torrent is too slow right now")
		case <-tick.C:
		}
	}
}

// subtitles is what ffmpeg has written of a text subtitle track so far.
func (r *remuxer) subtitles(key string, track int) []byte {
	r.mu.Lock()
	s := r.sessions[key]
	r.mu.Unlock()
	if s != nil {
		if b, err := os.ReadFile(filepath.Join(s.dir, fmt.Sprintf("sub%d.vtt", track))); err == nil {
			return b
		}
	}
	return []byte("WEBVTT\n\n")
}

func (r *remuxer) start(key string, info *mediaInfo, audio, n int) (*remuxSession, error) {
	if r.ffmpeg == "" {
		return nil, errors.New("ffmpeg isn't installed on the server")
	}
	dir, err := os.MkdirTemp(r.root, "s")
	if err != nil {
		return nil, err
	}
	s := &remuxSession{key: key, dir: dir, first: n, ready: n, want: n, floor: n, used: time.Now(), exited: make(chan struct{})}
	s.cmd = exec.Command(r.ffmpeg, info.ffmpegArgs(audio, n, dir)...)
	s.cmd.Stderr = &capped{b: &s.stderr, max: 4096}
	if err := s.cmd.Start(); err != nil {
		os.RemoveAll(dir)
		return nil, err
	}
	log.Printf("remux %s: from segment %d (%.0fs)", shortKey(key), n, info.starts[n])
	go func() {
		err := s.cmd.Wait()
		s.mu.Lock()
		s.err = err
		if err != nil && !s.killed {
			log.Printf("remux %s: ffmpeg: %v: %s", shortKey(key), err, strings.TrimSpace(s.stderr.String()))
		}
		s.mu.Unlock()
		close(s.exited)
	}()
	go s.watch()
	return s, nil
}

func shortKey(key string) string {
	if i := strings.Index(key, "/"); i > 8 {
		return key[:8] + key[i:]
	}
	return key
}

func (r *remuxer) dropLocked(key string) {
	s := r.sessions[key]
	if s == nil {
		return
	}
	delete(r.sessions, key)
	s.mu.Lock()
	s.killed = true
	s.mu.Unlock()
	s.cmd.Process.Kill() // works on a paused process too
	go func() {
		<-s.exited
		os.RemoveAll(s.dir)
	}()
}

// reaches: whether this session has segment n, or will have it shortly.
func (s *remuxSession) reaches(n int) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	select {
	case <-s.exited:
		return n >= s.floor && n < s.ready
	default:
		return n >= s.floor && n <= s.ready+2
	}
}

func (s *remuxSession) lastUsed() time.Time {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.used
}

func (s *remuxSession) touch(n int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.want, s.used = n, time.Now()
	if s.paused && s.ready-1-s.want < remuxResume {
		s.paused = false
		s.cmd.Process.Signal(syscall.SIGCONT)
	}
}

// watch follows ffmpeg's progress: pauses it when it's far enough ahead, and deletes segments
// the player has long passed.
func (s *remuxSession) watch() {
	tick := time.NewTicker(250 * time.Millisecond)
	defer tick.Stop()
	for {
		select {
		case <-s.exited:
			return
		case <-tick.C:
		}
		s.refresh()
		s.mu.Lock()
		if !s.paused && !s.killed && s.ready-1-s.want >= remuxAhead {
			s.paused = true
			s.cmd.Process.Signal(syscall.SIGSTOP)
		}
		for ; s.floor < s.want-remuxKeepBehind; s.floor++ {
			os.Remove(filepath.Join(s.dir, fmt.Sprintf("%d.ts", s.floor)))
		}
		s.mu.Unlock()
	}
}

// refresh reads ffmpeg's segment list, which gains a line as each segment is finished.
func (s *remuxSession) refresh() {
	b, err := os.ReadFile(filepath.Join(s.dir, "list.csv"))
	if err != nil {
		return
	}
	done := bytes.Count(b, []byte{'\n'})
	s.mu.Lock()
	if s.first+done > s.ready {
		s.ready = s.first + done
	}
	s.mu.Unlock()
}

// capped keeps the first max bytes written to it.
type capped struct {
	b   *bytes.Buffer
	max int
}

func (c *capped) Write(p []byte) (int, error) {
	if room := c.max - c.b.Len(); room > 0 {
		c.b.Write(p[:min(len(p), room)])
	}
	return len(p), nil
}

// endregion
