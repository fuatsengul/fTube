package main

import (
	"encoding/json"
	"os"
	"sort"
	"sync"
	"time"
)

// Command is something the web UI asks a TV to do, delivered through the TV's long poll.
type Command struct {
	ID           string  `json:"id"`
	Kind         string  `json:"kind"` // "youtube" | "magnet" | "control"
	VideoID      string  `json:"videoId,omitempty"`
	Magnet       string  `json:"magnet,omitempty"`
	Title        string  `json:"title,omitempty"`
	Profile      string  `json:"profile,omitempty"`
	StartSeconds float64 `json:"startSeconds,omitempty"`
	FileIndex    *int    `json:"fileIndex,omitempty"` // a specific file in a multi-file torrent
	// For "control": play, pause, toggle, seek (to Seconds), skip (by Seconds) or stop; and the
	// track menus: audio, subtitle or quality (Track, an id from the TV's own report), delay
	// (the subtitle timing, Seconds), or subtitle with an OpenSubtitles file (FileID) or one
	// added on the web page (Upload), which the TV fetches from here.
	Action   string  `json:"action,omitempty"`
	Seconds  float64 `json:"seconds,omitempty"`
	Track    string  `json:"track,omitempty"`
	FileID   int64   `json:"fileId,omitempty"`
	Upload   string  `json:"upload,omitempty"`
	Language string  `json:"language,omitempty"`
	Label    string  `json:"label,omitempty"`
	// For "volume": the player's volume, 0–100, and/or muting it.
	Volume *float64 `json:"volume,omitempty"`
	Muted  *bool    `json:"muted,omitempty"`
}

// NowPlaying is what a TV's player reports while it's open, for the web page's remote.
// Position is as of At (server time); the page moves it along itself while not paused.
type NowPlaying struct {
	Title     string          `json:"title"`
	Subtitle  string          `json:"subtitle,omitempty"`
	Thumbnail string          `json:"thumbnailUrl,omitempty"`
	Video     json.RawMessage `json:"video,omitempty"` // the library's video, to carry on elsewhere
	Profile   string          `json:"profile,omitempty"`
	Position  float64         `json:"position"`
	Duration  float64         `json:"duration"`
	Paused    bool            `json:"paused"`
	Buffering bool            `json:"buffering,omitempty"`
	Live      bool            `json:"live,omitempty"`
	// The player's audio, subtitle and quality menus as the TV shows them, with what's chosen,
	// so the web page's remote can offer the same. Passed through as the TV sends it.
	Tracks json.RawMessage `json:"tracks,omitempty"`
	// The player's volume (0–100) and whether it's muted; nil where the TV can't say.
	Volume *float64 `json:"volume,omitempty"`
	Muted  bool     `json:"muted,omitempty"`
	// What's on screen: {width, height, codec, fps, hdr, audio}, as the TV sends it.
	Stream json.RawMessage `json:"stream,omitempty"`
	At     int64           `json:"at"`
}

// Device is a TV that has talked to the server. Names and models are kept on disk so a TV that's
// off still shows up in the web UI; whether it's listening right now is only known in memory.
type Device struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Model    string `json:"model,omitempty"`
	LastSeen int64  `json:"lastSeen"`
	Online   bool   `json:"online"`
	// Only while online; never written to disk.
	Playing *NowPlaying `json:"playing,omitempty"`
}

type deviceState struct {
	Device
	queue   []Command
	wake    chan struct{}
	polling int
	playing *NowPlaying
}

// Devices tracks TVs and hands them commands. A TV in front holds a long poll open, so a
// command sent from the web UI reaches it within a moment.
type Devices struct {
	mu   sync.Mutex
	path string
	all  map[string]*deviceState
	// version counts changes the web page shows (what's playing, a TV coming on), and
	// changed is closed and replaced on each, waking pages waiting in Wait.
	version uint64
	changed chan struct{}
}

const onlineWindow = 45 * time.Second

func OpenDevices(dir string) *Devices {
	d := &Devices{path: dir + "/devices.json", all: map[string]*deviceState{}, changed: make(chan struct{})}
	if data, err := os.ReadFile(d.path); err == nil {
		var list []Device
		if json.Unmarshal(data, &list) == nil {
			for _, dev := range list {
				dev.Online = false
				d.all[dev.ID] = &deviceState{Device: dev, wake: make(chan struct{}, 1)}
			}
		}
	}
	return d
}

func (d *Devices) saveLocked() {
	list := make([]Device, 0, len(d.all))
	for _, s := range d.all {
		list = append(list, s.Device)
	}
	if data, err := json.Marshal(list); err == nil {
		tmp := d.path + ".tmp"
		if os.WriteFile(tmp, data, 0o644) == nil {
			os.Rename(tmp, d.path)
		}
	}
}

func (d *Devices) bumpLocked() {
	d.version++
	close(d.changed)
	d.changed = make(chan struct{})
}

func (d *Devices) state(id string) *deviceState {
	s := d.all[id]
	if s == nil {
		s = &deviceState{Device: Device{ID: id}, wake: make(chan struct{}, 1)}
		d.all[id] = s
	}
	return s
}

// Poll registers a TV as listening and waits up to wait for commands.
func (d *Devices) Poll(id, name, model string, wait time.Duration, done, library <-chan struct{}) []Command {
	d.mu.Lock()
	s := d.state(id)
	changed := (name != "" && name != s.Name) || (model != "" && model != s.Model)
	cameOn := !d.onlineLocked(s)
	if name != "" {
		s.Name = name
	}
	if model != "" {
		s.Model = model
	}
	s.LastSeen = time.Now().UnixMilli()
	if changed {
		d.saveLocked()
	}
	if changed || cameOn {
		d.bumpLocked()
	}
	s.polling++
	d.mu.Unlock()

	defer func() {
		d.mu.Lock()
		s.polling--
		s.LastSeen = time.Now().UnixMilli()
		d.mu.Unlock()
	}()

	timer := time.NewTimer(wait)
	defer timer.Stop()
	for {
		d.mu.Lock()
		if len(s.queue) > 0 {
			out := s.queue
			s.queue = nil
			d.mu.Unlock()
			return out
		}
		d.mu.Unlock()
		select {
		case <-s.wake:
		case <-library:
			return nil
		case <-timer.C:
			return nil
		case <-done:
			return nil
		}
	}
}

// Send queues a command for a TV if it's listening, and reports whether it was.
func (d *Devices) Send(id string, cmd Command) bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	s := d.all[id]
	if s == nil || !d.onlineLocked(s) {
		return false
	}
	s.queue = append(s.queue, cmd)
	select {
	case s.wake <- struct{}{}:
	default:
	}
	return true
}

// Report records what a TV is playing (nil: nothing).
func (d *Devices) Report(id string, np *NowPlaying) {
	d.mu.Lock()
	defer d.mu.Unlock()
	s := d.state(id)
	if np != nil {
		np.At = time.Now().UnixMilli()
	}
	if np == nil && s.playing == nil {
		return
	}
	s.playing = np
	d.bumpLocked()
}

// Wait returns once the version moves past since, or after wait.
func (d *Devices) Wait(since uint64, wait time.Duration, done, library <-chan struct{}) {
	d.mu.Lock()
	if d.version != since {
		d.mu.Unlock()
		return
	}
	ch := d.changed
	d.mu.Unlock()
	timer := time.NewTimer(wait)
	defer timer.Stop()
	select {
	case <-ch:
	case <-library:
	case <-timer.C:
	case <-done:
	}
}

func (d *Devices) onlineLocked(s *deviceState) bool {
	return s.polling > 0 || time.Since(time.UnixMilli(s.LastSeen)) < onlineWindow
}

// List returns every TV, and the version it reflects.
func (d *Devices) List() ([]Device, uint64) {
	d.mu.Lock()
	defer d.mu.Unlock()
	out := make([]Device, 0, len(d.all))
	for _, s := range d.all {
		dev := s.Device
		dev.Online = d.onlineLocked(s)
		if dev.Online {
			dev.Playing = s.playing
		}
		out = append(out, dev)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Online != out[j].Online {
			return out[i].Online
		}
		return out[i].Name < out[j].Name
	})
	return out, d.version
}

// Forget removes a TV from the list (an old install).
func (d *Devices) Forget(id string) {
	d.mu.Lock()
	defer d.mu.Unlock()
	delete(d.all, id)
	d.saveLocked()
	d.bumpLocked()
}
