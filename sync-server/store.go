package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"sync"
)

// Record is one synced value: a profile, a history entry, a resume point, a kid's minutes on one
// TV on one day. The server doesn't interpret values; it keeps, per (ns, key), the version with
// the latest UpdatedAt and hands out changes in the order it accepted them.
type Record struct {
	NS        string          `json:"ns"`
	Key       string          `json:"key"`
	Value     json.RawMessage `json:"value,omitempty"`
	Deleted   bool            `json:"deleted,omitempty"`
	UpdatedAt int64           `json:"updatedAt"` // ms since epoch, the client's (skew-corrected) clock
	Device    string          `json:"device,omitempty"`
	Seq       int64           `json:"seq"` // assigned by the server
}

func (r *Record) id() string { return r.NS + "\x00" + r.Key }

// newer reports whether r should replace old. Strictly newer only: a tie keeps what's stored,
// so a device re-sending what it already has never churns the change feed.
func (r *Record) newer(old *Record) bool {
	return old == nil || r.UpdatedAt > old.UpdatedAt
}

const (
	maxKeyLen   = 512
	maxValueLen = 1 << 20
)

func (r *Record) validate() error {
	switch {
	case r.NS == "" || len(r.NS) > 64:
		return errors.New("bad ns")
	case r.Key == "" || len(r.Key) > maxKeyLen:
		return errors.New("bad key")
	case len(r.Value) > maxValueLen:
		return errors.New("value too large")
	case r.UpdatedAt <= 0:
		return errors.New("updatedAt missing")
	case !r.Deleted && len(r.Value) == 0:
		return errors.New("value missing")
	case len(r.Value) > 0 && !json.Valid(r.Value):
		return errors.New("value is not JSON")
	}
	return nil
}

// Store is an in-memory last-writer-wins map with a change feed, persisted as a snapshot plus
// an append-only journal. A household's worth of data is a few MB, so a scan per request is fine.
type Store struct {
	mu      sync.Mutex
	dir     string
	records map[string]*Record
	seq     int64
	journal *os.File
	pending int           // journal lines since the last snapshot
	changed chan struct{} // closed on each committed batch
}

const compactEvery = 5000

func OpenStore(dir string) (*Store, error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	s := &Store{dir: dir, records: map[string]*Record{}, changed: make(chan struct{})}
	if err := s.loadSnapshot(); err != nil {
		return nil, fmt.Errorf("snapshot: %w", err)
	}
	if err := s.replayJournal(); err != nil {
		return nil, fmt.Errorf("journal: %w", err)
	}
	f, err := os.OpenFile(s.path("journal.jsonl"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err != nil {
		return nil, err
	}
	s.journal = f
	return s, nil
}

func (s *Store) path(name string) string { return filepath.Join(s.dir, name) }

type snapshot struct {
	Seq     int64     `json:"seq"`
	Records []*Record `json:"records"`
}

func (s *Store) loadSnapshot() error {
	data, err := os.ReadFile(s.path("snapshot.json"))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	var snap snapshot
	if err := json.Unmarshal(data, &snap); err != nil {
		return err
	}
	s.seq = snap.Seq
	for _, r := range snap.Records {
		s.records[r.id()] = r
	}
	return nil
}

func (s *Store) replayJournal() error {
	f, err := os.Open(s.path("journal.jsonl"))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer f.Close()
	reader := bufio.NewReaderSize(f, 1<<20)
	for {
		line, err := reader.ReadBytes('\n')
		if len(bytes.TrimSpace(line)) > 0 {
			var r Record
			// A torn final line (power cut mid-write) is dropped; every earlier line is intact.
			if json.Unmarshal(line, &r) == nil && r.Seq > 0 {
				if r.Seq > s.seq {
					s.seq = r.Seq
				}
				s.records[r.id()] = &r
				s.pending++
			}
		}
		if err == io.EOF {
			return nil
		}
		if err != nil {
			return err
		}
	}
}

// Apply merges incoming changes and returns how many were accepted.
func (s *Store) Apply(changes []*Record, device string) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(changes) == 0 {
		return 0, nil
	}
	var buf bytes.Buffer
	staged := make(map[string]*Record)
	accepted := 0
	for _, in := range changes {
		if in == nil {
			return 0, errors.New("null record")
		}
		if err := in.validate(); err != nil {
			return 0, fmt.Errorf("%s/%s: %w", in.NS, in.Key, err)
		}
		old := staged[in.id()]
		if old == nil {
			old = s.records[in.id()]
		}
		if !in.newer(old) {
			continue
		}
		r := &Record{NS: in.NS, Key: in.Key, UpdatedAt: in.UpdatedAt, Device: device, Seq: s.seq + int64(accepted) + 1, Deleted: in.Deleted}
		if !in.Deleted {
			r.Value = append(json.RawMessage(nil), in.Value...)
		}
		staged[r.id()] = r
		line, _ := json.Marshal(r)
		buf.Write(line)
		buf.WriteByte('\n')
		accepted++
	}
	if accepted == 0 {
		return 0, nil
	}
	if _, err := s.journal.Write(buf.Bytes()); err != nil {
		return 0, err
	}
	if err := s.journal.Sync(); err != nil {
		return 0, err
	}
	for id, r := range staged {
		s.records[id] = r
	}
	s.seq += int64(accepted)
	close(s.changed)
	s.changed = make(chan struct{})
	s.pending += accepted
	if s.pending >= compactEvery {
		if err := s.compactLocked(); err != nil {
			return accepted, err
		}
	}
	return accepted, nil
}

// Watch returns a wake-up signal, never record data. Checking the cursor and subscribing
// under one lock covers a write that raced the previous poll's response.
func (s *Store) Watch(since int64) <-chan struct{} {
	s.mu.Lock()
	defer s.mu.Unlock()
	if since == s.seq {
		return s.changed
	}
	ready := make(chan struct{})
	close(ready)
	return ready
}

// Only called with changes the caller is allowed to write (and therefore read).
func (s *Store) pastWinners(batch []*Record, since int64) []*Record {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []*Record
	for _, in := range batch {
		if r := s.records[in.id()]; r != nil && r.Seq <= since && !in.newer(r) {
			out = append(out, r)
		}
	}
	return out
}

// Since returns up to limit records changed after seq, oldest first, and whether more remain.
func (s *Store) Since(seq int64, limit int) ([]*Record, bool, int64) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []*Record
	for _, r := range s.records {
		if r.Seq > seq {
			out = append(out, r)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Seq < out[j].Seq })
	more := false
	if len(out) > limit {
		out, more = out[:limit], true
	}
	return out, more, s.seq
}

// Get returns a copy of the current record for (ns, key), or nil.
func (s *Store) Get(ns, key string) *Record {
	s.mu.Lock()
	defer s.mu.Unlock()
	r := s.records[ns+"\x00"+key]
	if r == nil || r.Deleted {
		return nil
	}
	c := *r
	return &c
}

// All returns copies of the live records in a namespace.
func (s *Store) All(ns string) []*Record {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []*Record
	for _, r := range s.records {
		if r.NS == ns && !r.Deleted {
			c := *r
			out = append(out, &c)
		}
	}
	return out
}

func (s *Store) Stats() (records int, seq int64) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.records), s.seq
}

// compactLocked writes every current record to a fresh snapshot and empties the journal.
func (s *Store) compactLocked() error {
	snap := snapshot{Seq: s.seq, Records: make([]*Record, 0, len(s.records))}
	for _, r := range s.records {
		snap.Records = append(snap.Records, r)
	}
	sort.Slice(snap.Records, func(i, j int) bool { return snap.Records[i].Seq < snap.Records[j].Seq })
	data, err := json.Marshal(snap)
	if err != nil {
		return err
	}
	tmp := s.path("snapshot.json.tmp")
	f, err := os.Create(tmp)
	if err != nil {
		return err
	}
	if _, err := f.Write(data); err != nil {
		f.Close()
		return err
	}
	if err := f.Sync(); err != nil {
		f.Close()
		return err
	}
	f.Close()
	if err := os.Rename(tmp, s.path("snapshot.json")); err != nil {
		return err
	}
	if err := s.journal.Truncate(0); err != nil {
		return err
	}
	if _, err := s.journal.Seek(0, io.SeekStart); err != nil {
		return err
	}
	s.pending = 0
	return nil
}

func (s *Store) Close() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.pending > 0 {
		if err := s.compactLocked(); err != nil {
			return err
		}
	}
	return s.journal.Close()
}
