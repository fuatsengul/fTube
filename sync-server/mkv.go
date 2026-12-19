package main

// Reading what a Matroska file holds without reading the file: its tracks, its length and its
// keyframes, from the header and the Cues index (which mkvmerge and ffmpeg both write, one entry
// per video keyframe). That's a few small reads, even through a torrent, and it's what lets the
// browser player cut the file into HLS segments that start exactly where ffmpeg can cut.

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math"
	"sort"
	"strings"
)

const (
	ebmlSegment     = 0x18538067
	ebmlSeekHead    = 0x114D9B74
	ebmlSeek        = 0x4DBB
	ebmlSeekID      = 0x53AB
	ebmlSeekPos     = 0x53AC
	ebmlInfo        = 0x1549A966
	ebmlTimescale   = 0x2AD7B1
	ebmlDuration    = 0x4489
	ebmlTracks      = 0x1654AE6B
	ebmlTrackEntry  = 0xAE
	ebmlTrackNumber = 0xD7
	ebmlTrackType   = 0x83
	ebmlCodecID     = 0x86
	ebmlCodecPriv   = 0x63A2
	ebmlLanguage    = 0x22B59C
	ebmlLanguageBCP = 0x22B59D
	ebmlName        = 0x536E
	ebmlFlagDefault = 0x88
	ebmlFlagForced  = 0x55AA
	ebmlVideo       = 0xE0
	ebmlPixelWidth  = 0xB0
	ebmlPixelHeight = 0xBA
	ebmlAudio       = 0xE1
	ebmlChannels    = 0x9F
	ebmlCues        = 0x1C53BB6B
	ebmlCuePoint    = 0xBB
	ebmlCueTime     = 0xB3
	ebmlCueTrackPos = 0xB7
	ebmlCueTrack    = 0xF7
	ebmlCluster     = 0x1F43B675
)

type mkvTrack struct {
	Number   uint64
	Type     uint64 // 1 video, 2 audio, 17 subtitle
	Codec    string // Matroska's CodecID: V_MPEG4/ISO/AVC, A_AC3, S_TEXT/UTF8…
	Private  []byte // the start of CodecPrivate, for the H.264 profile
	Language string
	Name     string
	Default  bool
	Forced   bool
	Channels int
	Width    int
	Height   int
}

type mkvFile struct {
	Duration  float64 // seconds
	Tracks    []mkvTrack
	Keyframes []float64 // seconds, ascending: the video track's cue points
}

func (f *mkvFile) video() *mkvTrack {
	for i := range f.Tracks {
		if f.Tracks[i].Type == 1 {
			return &f.Tracks[i]
		}
	}
	return nil
}

// ofType is the file's tracks of one type in file order: the order ffmpeg's "0:a:N", mpv's
// track ids and ExoPlayer's groups all count in.
func (f *mkvFile) ofType(t uint64) []mkvTrack {
	var out []mkvTrack
	for _, tr := range f.Tracks {
		if tr.Type == t {
			out = append(out, tr)
		}
	}
	return out
}

// ebmlID reads an element ID, which keeps its length marker.
func ebmlID(b []byte) (uint32, int, error) {
	if len(b) == 0 || b[0] == 0 {
		return 0, 0, errors.New("bad element id")
	}
	n := 1
	for m := byte(0x80); n <= 4 && b[0]&m == 0; m >>= 1 {
		n++
	}
	if n > 4 || len(b) < n {
		return 0, 0, errors.New("bad element id")
	}
	var id uint32
	for _, c := range b[:n] {
		id = id<<8 | uint32(c)
	}
	return id, n, nil
}

// ebmlSize reads an element size; all ones means "unknown" (a live-written Segment or Cluster).
func ebmlSize(b []byte) (size uint64, n int, unknown bool, err error) {
	if len(b) == 0 || b[0] == 0 {
		return 0, 0, false, errors.New("bad element size")
	}
	n = 1
	for m := byte(0x80); b[0]&m == 0; m >>= 1 {
		n++
	}
	if len(b) < n {
		return 0, 0, false, errors.New("bad element size")
	}
	size = uint64(b[0]) & (0xFF >> n)
	allOnes := size == 0xFF>>n
	for _, c := range b[1:n] {
		size = size<<8 | uint64(c)
		allOnes = allOnes && c == 0xFF
	}
	return size, n, allOnes, nil
}

// ebmlHeader reads an element's ID and size; hdr is how many bytes they took.
func ebmlHeader(b []byte) (id uint32, size uint64, hdr int, unknown bool, err error) {
	id, n, err := ebmlID(b)
	if err != nil {
		return
	}
	size, m, unknown, err := ebmlSize(b[n:])
	return id, size, n + m, unknown, err
}

// ebmlChildren calls fn for each element in a master element's body.
func ebmlChildren(b []byte, fn func(id uint32, data []byte)) {
	for len(b) > 0 {
		id, size, hdr, unknown, err := ebmlHeader(b)
		if err != nil {
			return
		}
		end := uint64(len(b))
		if !unknown && uint64(hdr)+size < end {
			end = uint64(hdr) + size
		}
		fn(id, b[hdr:end])
		b = b[end:]
	}
}

func ebmlUint(b []byte) uint64 {
	var v uint64
	for _, c := range b {
		v = v<<8 | uint64(c)
	}
	return v
}

func ebmlFloat(b []byte) float64 {
	switch len(b) {
	case 4:
		return float64(math.Float32frombits(binary.BigEndian.Uint32(b)))
	case 8:
		return math.Float64frombits(binary.BigEndian.Uint64(b))
	}
	return 0
}

func ebmlString(b []byte) string { return strings.TrimRight(string(b), "\x00") }

// readMKV reads a Matroska file's header, tracks and cues from r, which is size bytes long.
func readMKV(r io.ReaderAt, size int64) (*mkvFile, error) {
	read := func(off int64, n int) ([]byte, error) {
		if off >= size {
			return nil, io.ErrUnexpectedEOF
		}
		if rest := size - off; int64(n) > rest {
			n = int(rest)
		}
		b := make([]byte, n)
		got, err := r.ReadAt(b, off)
		if got == n {
			return b, nil
		}
		if err == nil {
			err = io.ErrUnexpectedEOF
		}
		return nil, err
	}
	head, err := read(0, 64<<10)
	if err != nil {
		return nil, err
	}
	// The EBML header, then the Segment.
	id, sz, hdr, _, err := ebmlHeader(head)
	if err != nil || id != 0x1A45DFA3 {
		return nil, errors.New("not a Matroska file")
	}
	pos := int64(hdr) + int64(sz)
	if pos+12 > int64(len(head)) {
		return nil, errors.New("not a Matroska file")
	}
	id, _, hdr, _, err = ebmlHeader(head[pos:])
	if err != nil || id != ebmlSegment {
		return nil, errors.New("no Matroska segment")
	}
	segData := pos + int64(hdr)

	// Top-level elements by position: walk from the start until the first Cluster, then follow
	// the SeekHead for the rest (Cues usually sits at the end of the file).
	found := map[uint32]int64{}
	var seekHeads []int64
	at := segData
	for i := 0; i < 64 && at < size; i++ {
		b := head
		off := at
		if at+12 > int64(len(head)) {
			if b, err = read(at, 12); err != nil {
				break
			}
			off = 0
		}
		eid, esz, ehdr, unknown, err := ebmlHeader(b[off:])
		if err != nil || eid == ebmlCluster || unknown {
			break
		}
		if eid == ebmlSeekHead {
			seekHeads = append(seekHeads, at)
		} else if _, ok := found[eid]; !ok {
			found[eid] = at
		}
		at += int64(ehdr) + int64(esz)
	}
	element := func(at int64, limit int) (uint32, []byte, error) {
		b, err := read(at, 16<<10)
		if err != nil {
			return 0, nil, err
		}
		eid, esz, ehdr, _, err := ebmlHeader(b)
		if err != nil {
			return 0, nil, err
		}
		if esz > uint64(limit) {
			return 0, nil, fmt.Errorf("element %x too large", eid)
		}
		if uint64(len(b)) < uint64(ehdr)+esz {
			if b, err = read(at, ehdr+int(esz)); err != nil {
				return 0, nil, err
			}
		}
		return eid, b[ehdr : uint64(ehdr)+esz], nil
	}
	for i := 0; i < len(seekHeads) && i < 4; i++ {
		eid, body, err := element(seekHeads[i], 1<<20)
		if err != nil || eid != ebmlSeekHead {
			continue
		}
		ebmlChildren(body, func(id uint32, seek []byte) {
			if id != ebmlSeek {
				return
			}
			var target uint32
			var where int64 = -1
			ebmlChildren(seek, func(id uint32, v []byte) {
				switch id {
				case ebmlSeekID:
					target = uint32(ebmlUint(v))
				case ebmlSeekPos:
					where = segData + int64(ebmlUint(v))
				}
			})
			if where < segData || where >= size {
				return
			}
			if target == ebmlSeekHead {
				seekHeads = append(seekHeads, where)
			} else if _, ok := found[target]; !ok && target != 0 {
				found[target] = where
			}
		})
	}

	f := &mkvFile{}
	scale := 1_000_000.0 // ns per tick
	if at, ok := found[ebmlInfo]; ok {
		if _, body, err := element(at, 1<<20); err == nil {
			var dur float64
			ebmlChildren(body, func(id uint32, v []byte) {
				switch id {
				case ebmlTimescale:
					if s := ebmlUint(v); s > 0 {
						scale = float64(s)
					}
				case ebmlDuration:
					dur = ebmlFloat(v)
				}
			})
			f.Duration = dur * scale / 1e9
		}
	}
	at, ok := found[ebmlTracks]
	if !ok {
		return nil, errors.New("no track list")
	}
	_, body, err := element(at, 4<<20)
	if err != nil {
		return nil, err
	}
	ebmlChildren(body, func(id uint32, entry []byte) {
		if id != ebmlTrackEntry {
			return
		}
		t := mkvTrack{Default: true, Language: "eng", Channels: 1}
		bcp := ""
		ebmlChildren(entry, func(id uint32, v []byte) {
			switch id {
			case ebmlTrackNumber:
				t.Number = ebmlUint(v)
			case ebmlTrackType:
				t.Type = ebmlUint(v)
			case ebmlCodecID:
				t.Codec = ebmlString(v)
			case ebmlCodecPriv:
				t.Private = append([]byte(nil), v[:min(len(v), 16)]...)
			case ebmlLanguage:
				t.Language = ebmlString(v)
			case ebmlLanguageBCP:
				bcp = ebmlString(v)
			case ebmlName:
				t.Name = ebmlString(v)
			case ebmlFlagDefault:
				t.Default = ebmlUint(v) != 0
			case ebmlFlagForced:
				t.Forced = ebmlUint(v) != 0
			case ebmlVideo:
				ebmlChildren(v, func(id uint32, v []byte) {
					switch id {
					case ebmlPixelWidth:
						t.Width = int(ebmlUint(v))
					case ebmlPixelHeight:
						t.Height = int(ebmlUint(v))
					}
				})
			case ebmlAudio:
				ebmlChildren(v, func(id uint32, v []byte) {
					if id == ebmlChannels {
						t.Channels = int(ebmlUint(v))
					}
				})
			}
		})
		if bcp != "" {
			t.Language = bcp
		}
		if t.Codec != "" && (t.Type == 1 || t.Type == 2 || t.Type == 17) {
			f.Tracks = append(f.Tracks, t)
		}
	})
	if v := f.video(); v != nil {
		if at, ok := found[ebmlCues]; ok {
			if _, body, err := element(at, 32<<20); err == nil {
				f.Keyframes = cueTimes(body, v.Number, scale)
			}
		}
	}
	return f, nil
}

// cueTimes is the cue points that point into the given track, in seconds.
func cueTimes(cues []byte, track uint64, scale float64) []float64 {
	var out []float64
	ebmlChildren(cues, func(id uint32, point []byte) {
		if id != ebmlCuePoint {
			return
		}
		var t uint64
		hit := false
		ebmlChildren(point, func(id uint32, v []byte) {
			switch id {
			case ebmlCueTime:
				t = ebmlUint(v)
			case ebmlCueTrackPos:
				ebmlChildren(v, func(id uint32, v []byte) {
					if id == ebmlCueTrack && ebmlUint(v) == track {
						hit = true
					}
				})
			}
		})
		if hit {
			out = append(out, float64(t)*scale/1e9)
		}
	})
	sort.Float64s(out)
	// Drop repeats (a cue per track position can repeat a time).
	n := 0
	for i, t := range out {
		if i == 0 || t-out[n-1] > 1e-6 {
			out[n] = t
			n++
		}
	}
	return out[:n]
}
