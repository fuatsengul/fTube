package main

// What TorrServer is doing, for the web page: how a torrent is transferring and which parts of
// a file it holds (the player's and the remote's seek bars shade them), the torrents it has
// open, and preview frames for scrubbing through a torrent.

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"os/exec"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// region Progress

type tsStatus struct {
	Hash          string   `json:"hash"`
	Title         string   `json:"title"`
	Name          string   `json:"name"`
	Stat          int      `json:"stat"`
	StatString    string   `json:"stat_string"`
	DownloadSpeed float64  `json:"download_speed"`
	UploadSpeed   float64  `json:"upload_speed"`
	ActivePeers   int      `json:"active_peers"`
	TotalPeers    int      `json:"total_peers"`
	Seeders       int      `json:"connected_seeders"`
	Preloaded     int64    `json:"preloaded_bytes"`
	Size          int64    `json:"torrent_size"`
	Files         []tsFile `json:"file_stats"`
}

type tsPiece struct {
	Length    int64 `json:"Length"`
	Size      int64 `json:"Size"`
	Completed bool  `json:"Completed"`
}

type tsCache struct {
	Capacity     int64              `json:"Capacity"`
	Filled       int64              `json:"Filled"`
	PiecesLength int64              `json:"PiecesLength"`
	PiecesCount  int                `json:"PiecesCount"`
	Pieces       map[string]tsPiece `json:"Pieces"`
	Readers      []struct {
		Start  int `json:"Start"`
		End    int `json:"End"`
		Reader int `json:"Reader"`
	} `json:"Readers"`
}

// Progress is one file of a torrent as the page shows it. Ranges and readers are fractions of
// the file: the stretches TorrServer holds, and where its readers (players) are.
type Progress struct {
	State      string       `json:"state"`
	Speed      float64      `json:"speed"`
	Upload     float64      `json:"upload"`
	Peers      int          `json:"peers"`
	Seeders    int          `json:"seeders"`
	TotalPeers int          `json:"totalPeers"`
	Size       int64        `json:"size"`
	Have       int64        `json:"have"`
	Ranges     [][2]float64 `json:"ranges"`
	Readers    []float64    `json:"readers"`
}

// fileProgress works out what TorrServer holds of one file. Pieces run across the whole
// torrent, the files one after another in id order, so a piece at a file's edge counts for the
// part that's in the file.
func fileProgress(st *tsStatus, c *tsCache, index int) Progress {
	p := Progress{State: st.StatString, Speed: st.DownloadSpeed, Upload: st.UploadSpeed, Peers: st.ActivePeers,
		Seeders: st.Seeders, TotalPeers: st.TotalPeers, Ranges: [][2]float64{}, Readers: []float64{}}
	files := append([]tsFile(nil), st.Files...)
	sort.Slice(files, func(i, j int) bool { return files[i].ID < files[j].ID })
	var offset, length int64 = 0, -1
	for _, f := range files {
		if f.ID == index {
			length = f.Length
			break
		}
		offset += f.Length
	}
	if length <= 0 {
		return p
	}
	p.Size = length
	if c == nil || c.PiecesLength <= 0 {
		return p
	}
	pl := c.PiecesLength
	first, last := offset/pl, (offset+length-1)/pl
	frac := func(b int64) float64 { return math.Round(float64(b-offset)/float64(length)*1e4) / 1e4 }
	clip := func(b int64) int64 { return max(offset, min(b, offset+length)) }
	have := make([]int64, 0, len(c.Pieces))
	for k, piece := range c.Pieces {
		n, err := strconv.ParseInt(k, 10, 64)
		if err != nil || n < first || n > last || !piece.Completed {
			continue
		}
		have = append(have, n)
	}
	sort.Slice(have, func(i, j int) bool { return have[i] < have[j] })
	// Runs of whole pieces, then joined across gaps too small to see.
	gap := int64(math.Max(1, float64(last-first+1)/500))
	for i := 0; i < len(have); {
		j := i
		for j+1 < len(have) && have[j+1]-have[j] <= gap {
			j++
		}
		start, end := clip(have[i]*pl), clip((have[j]+1)*pl)
		p.Ranges = append(p.Ranges, [2]float64{frac(start), frac(end)})
		i = j + 1
	}
	for _, n := range have {
		p.Have += clip((n+1)*pl) - clip(n*pl)
	}
	for _, r := range c.Readers {
		if b := int64(r.Reader) * pl; b >= offset && b < offset+length {
			p.Readers = append(p.Readers, frac(b))
		}
	}
	return p
}

// GET /api/torrent/progress/{hash}/{index}
func (s *server) handleTorrentProgress(w http.ResponseWriter, r *http.Request) {
	hash, index, ok := hashAndIndex(strings.TrimPrefix(r.URL.Path, "/api/torrent/progress/"))
	if !ok {
		http.NotFound(w, r)
		return
	}
	base, err := s.torrServer()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	var st tsStatus
	if err := torrPost(base, map[string]any{"action": "get", "hash": hash}, &st); err != nil {
		apiError(w, http.StatusBadGateway, "TorrServer: "+err.Error())
		return
	}
	// The cache only exists while the torrent is open; without it there's still the rate.
	var c tsCache
	if cachePost(base, hash, &c) != nil {
		c = tsCache{}
	}
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, fileProgress(&st, &c, index))
}

func cachePost(base, hash string, out *tsCache) error {
	b := fmt.Sprintf(`{"action":"get","hash":%q}`, hash)
	resp, err := quickHTTP.Post(base+"/cache", "application/json", strings.NewReader(b))
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		return fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return json.NewDecoder(resp.Body).Decode(out)
}

// Download is a torrent TorrServer has open, for the page's list.
type Download struct {
	Hash    string  `json:"hash"`
	Title   string  `json:"title"`
	State   string  `json:"state"`
	Speed   float64 `json:"speed"`
	Upload  float64 `json:"upload"`
	Peers   int     `json:"peers"`
	Seeders int     `json:"seeders"`
	Size    int64   `json:"size"`
	Have    int64   `json:"have"`
}

// GET /api/torrent/active — the torrents TorrServer is working on now.
func (s *server) handleTorrentActive(w http.ResponseWriter, r *http.Request) {
	base, err := s.torrServer()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	var list []tsStatus
	if err := torrPost(base, map[string]any{"action": "list"}, &list); err != nil {
		apiError(w, http.StatusBadGateway, "TorrServer: "+err.Error())
		return
	}
	out := []Download{}
	var mu sync.Mutex
	var wg sync.WaitGroup
	for _, t := range list {
		// TorrServer's states: 0 added, 1 getting info, 2 preloading, 3 working, 4 closed, 5 in db.
		if t.Stat < 1 || t.Stat > 3 {
			continue
		}
		d := Download{Hash: t.Hash, Title: t.Title, State: t.StatString, Speed: t.DownloadSpeed, Upload: t.UploadSpeed,
			Peers: t.ActivePeers, Seeders: t.Seeders, Size: t.Size}
		if d.Title == "" {
			d.Title = t.Name
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			var c tsCache
			if cachePost(base, d.Hash, &c) == nil {
				for _, piece := range c.Pieces {
					if piece.Completed {
						d.Have += piece.Size
					}
				}
			}
			mu.Lock()
			out = append(out, d)
			mu.Unlock()
		}()
	}
	wg.Wait()
	sort.Slice(out, func(i, j int) bool {
		return out[i].Speed > out[j].Speed || out[i].Speed == out[j].Speed && out[i].Title < out[j].Title
	})
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, map[string]any{"downloads": out})
}

// endregion

// region Preview frames

// A frame of a torrent's video for the seek bar's preview: the keyframe the server's
// repackaging would start a segment on (an MKV) or one every 10 s, read with ffmpeg straight
// from TorrServer. Only the piece of the file around it is downloaded. One at a time, since a
// player is usually waiting on the same small machine; kept in memory once made.

const thumbKeep = 800

type thumbCache struct {
	mu    sync.Mutex
	order []string
	data  map[string][]byte
	busy  chan struct{}
}

var thumbs = &thumbCache{data: map[string][]byte{}, busy: make(chan struct{}, 1)}

func (c *thumbCache) get(key string) []byte {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.data[key]
}

func (c *thumbCache) put(key string, b []byte) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if _, ok := c.data[key]; !ok {
		c.order = append(c.order, key)
	}
	c.data[key] = b
	for len(c.order) > thumbKeep {
		delete(c.data, c.order[0])
		c.order = c.order[1:]
	}
}

// thumbAt picks the time a preview for t shows: a segment start for an MKV, else t to 10 s.
func thumbAt(starts []float64, t float64) (float64, int) {
	if len(starts) > 0 {
		i := sort.SearchFloat64s(starts, t+0.001) - 1
		i = max(0, min(i, len(starts)-1))
		return starts[i], i
	}
	b := int(math.Max(0, t) / 10)
	return float64(b * 10), b
}

// GET /api/torrent/thumb/{hash}/{index}?t=<seconds> → JPEG
func (s *server) handleTorrentThumb(w http.ResponseWriter, r *http.Request) {
	hash, index, ok := hashAndIndex(strings.TrimPrefix(r.URL.Path, "/api/torrent/thumb/"))
	t, err := strconv.ParseFloat(r.URL.Query().Get("t"), 64)
	if !ok || err != nil || t < 0 || math.IsNaN(t) || math.IsInf(t, 0) {
		http.NotFound(w, r)
		return
	}
	if remux.ffmpeg == "" {
		apiError(w, http.StatusNotImplemented, "No ffmpeg on the server.")
		return
	}
	base, err := s.torrServer()
	if err != nil {
		apiError(w, http.StatusConflict, err.Error())
		return
	}
	src := fmt.Sprintf("%s/stream/video?link=%s&index=%d&play", base, hash, index)
	var starts []float64
	if info, err := s.media(r.Context(), hash, index); err == nil {
		starts = info.starts
	}
	at, bucket := thumbAt(starts, t)
	key := fmt.Sprintf("%s/%d/%d", hash, index, bucket)
	img := thumbs.get(key)
	if img == nil {
		select {
		case thumbs.busy <- struct{}{}:
		case <-r.Context().Done():
			return
		}
		img = thumbs.get(key) // made while waiting
		if img == nil {
			img, err = frameAt(r.Context(), src, at, len(starts) > 0)
			if err == nil {
				thumbs.put(key, img)
			}
		}
		<-thumbs.busy
		if err != nil {
			if r.Context().Err() == nil {
				apiError(w, http.StatusBadGateway, "No preview: "+err.Error())
			}
			return
		}
	}
	w.Header().Set("Content-Type", "image/jpeg")
	w.Header().Set("Cache-Control", "private, max-age=86400")
	w.Header().Set("X-Frame-At", strconv.FormatFloat(at, 'f', 3, 64))
	w.Write(img)
}

// frameAt reads one frame at `at`. On a keyframe (exact) it's the first frame ffmpeg finds
// there; otherwise ffmpeg starts from the keyframe before and decodes up to it.
func frameAt(ctx context.Context, src string, at float64, exact bool) ([]byte, error) {
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	args := []string{"-hide_banner", "-loglevel", "error", "-nostdin"}
	if exact {
		args = append(args, "-noaccurate_seek")
	}
	args = append(args, "-ss", strconv.FormatFloat(at, 'f', 3, 64), "-i", src,
		"-map", "0:v:0", "-frames:v", "1", "-vf", "scale=320:-2:flags=bilinear,format=yuvj420p",
		"-q:v", "7", "-f", "mjpeg", "pipe:1")
	var out, stderr bytes.Buffer
	cmd := exec.CommandContext(ctx, remux.ffmpeg, args...)
	cmd.Stdout, cmd.Stderr = &out, &stderr
	if err := cmd.Run(); err != nil {
		if ctx.Err() != nil {
			return nil, errors.New("timed out")
		}
		msg := strings.TrimSpace(stderr.String())
		if i := strings.LastIndexByte(msg, '\n'); i >= 0 {
			msg = msg[i+1:]
		}
		if len(msg) > 160 {
			msg = msg[:160]
		}
		return nil, errors.New(msg)
	}
	if out.Len() == 0 {
		return nil, errors.New("no frame there")
	}
	return out.Bytes(), nil
}

// endregion
