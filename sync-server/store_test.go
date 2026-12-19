package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func rec(ns, key, value string, at int64) *Record {
	return &Record{NS: ns, Key: key, Value: json.RawMessage(value), UpdatedAt: at}
}

func TestLastWriterWins(t *testing.T) {
	s, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if n, _ := s.Apply([]*Record{rec("profile", "a", `{"name":"A"}`, 100)}, "tv1"); n != 1 {
		t.Fatalf("first write: accepted %d", n)
	}
	// Older loses, equal keeps what's there, newer wins.
	if n, _ := s.Apply([]*Record{rec("profile", "a", `{"name":"old"}`, 50)}, "tv2"); n != 0 {
		t.Fatalf("older write accepted")
	}
	if n, _ := s.Apply([]*Record{rec("profile", "a", `{"name":"same"}`, 100)}, "tv2"); n != 0 {
		t.Fatalf("tie accepted")
	}
	if n, _ := s.Apply([]*Record{rec("profile", "a", `{"name":"B"}`, 200)}, "tv2"); n != 1 {
		t.Fatalf("newer write rejected")
	}
	got, _, seq := s.Since(0, 100)
	if len(got) != 1 || string(got[0].Value) != `{"name":"B"}` || got[0].Device != "tv2" || seq != 2 {
		t.Fatalf("got %+v seq %d", got, seq)
	}
	// A deletion is a record too, so devices that were off learn about it.
	del := &Record{NS: "profile", Key: "a", Deleted: true, UpdatedAt: 300}
	if n, _ := s.Apply([]*Record{del}, "tv1"); n != 1 {
		t.Fatal("delete rejected")
	}
	got, _, _ = s.Since(2, 100)
	if len(got) != 1 || !got[0].Deleted || got[0].Value != nil {
		t.Fatalf("tombstone: %+v", got)
	}
}

func TestSincePages(t *testing.T) {
	s, _ := OpenStore(t.TempDir())
	var batch []*Record
	for i := 0; i < 5; i++ {
		batch = append(batch, rec("history", string(rune('a'+i)), `{}`, int64(10+i)))
	}
	s.Apply(batch, "tv")
	page, more, _ := s.Since(0, 3)
	if len(page) != 3 || !more || page[2].Seq != 3 {
		t.Fatalf("first page %d more=%v", len(page), more)
	}
	page, more, _ = s.Since(page[2].Seq, 3)
	if len(page) != 2 || more {
		t.Fatalf("second page %d more=%v", len(page), more)
	}
}

func TestPersistsAcrossRestartsAndCompaction(t *testing.T) {
	dir := t.TempDir()
	s, _ := OpenStore(dir)
	s.Apply([]*Record{rec("a", "1", `1`, 1), rec("a", "2", `2`, 1)}, "tv")
	s.journal.Close() // simulate a crash: no compaction on the way out

	s, err := OpenStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if n, seq := s.Stats(); n != 2 || seq != 2 {
		t.Fatalf("after replay: %d records, seq %d", n, seq)
	}
	s.Apply([]*Record{rec("a", "1", `3`, 5)}, "tv")
	if err := s.Close(); err != nil { // compacts
		t.Fatal(err)
	}
	if info, _ := os.Stat(filepath.Join(dir, "journal.jsonl")); info.Size() != 0 {
		t.Fatalf("journal not emptied: %d bytes", info.Size())
	}

	s, _ = OpenStore(dir)
	got, _, seq := s.Since(0, 10)
	if len(got) != 2 || seq != 3 {
		t.Fatalf("after compaction: %d records, seq %d", len(got), seq)
	}
	if string(got[1].Value) != `3` {
		t.Fatalf("latest value lost: %s", got[1].Value)
	}
}

func TestTornJournalLineIsIgnored(t *testing.T) {
	dir := t.TempDir()
	s, _ := OpenStore(dir)
	s.Apply([]*Record{rec("a", "1", `1`, 1)}, "tv")
	s.journal.WriteString(`{"ns":"a","key":"2","val`)
	s.journal.Close()
	s, err := OpenStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if n, _ := s.Stats(); n != 1 {
		t.Fatalf("records %d", n)
	}
}

func TestRejectsBadRecords(t *testing.T) {
	s, _ := OpenStore(t.TempDir())
	for _, r := range []*Record{
		{NS: "", Key: "k", Value: json.RawMessage(`1`), UpdatedAt: 1},
		{NS: "n", Key: "k", Value: json.RawMessage(`{`), UpdatedAt: 1},
		{NS: "n", Key: "k", Value: json.RawMessage(`1`)},
		{NS: "n", Key: "k", UpdatedAt: 1},
	} {
		if _, err := s.Apply([]*Record{r}, "tv"); err == nil {
			t.Errorf("accepted %+v", r)
		}
	}
}
