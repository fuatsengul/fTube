package main

import (
	"strings"
	"testing"
)

func TestNormalizeSubtitle(t *testing.T) {
	// Windows-1254 with CRLF and an ASS override tag.
	raw := []byte("1\r\n00:00:01,000 --> 00:00:02,500\r\n{\\an8}\xdeu \xe7ocuk \xc7a\xf0r\xfd\r\n")
	got := string(normalizeSubtitle(raw))
	want := "1\n00:00:01,000 --> 00:00:02,500\nŞu çocuk Çağrı\n"
	if got != want {
		t.Fatalf("got %q want %q", got, want)
	}
	vtt := "WEBVTT\n\nNOTE hi\n\n00:01.000 --> 00:02.000 align:start\nHello\n\n1\n00:00:03.000 --> 00:00:04.250\n<i>Bye</i>\n"
	got = string(normalizeSubtitle([]byte(vtt)))
	want = "1\n00:00:01,000 --> 00:00:02,000\nHello\n\n2\n00:00:03,250 --> 00:00:04,250\n<i>Bye</i>\n"
	want = strings.Replace(want, "00:00:03,250", "00:00:03,000", 1)
	if got != want {
		t.Fatalf("vtt: got %q want %q", got, want)
	}
	back := string(srtToVTT([]byte("1\n0:00:01,5 --> 00:00:02,000\nHi\n")))
	if !strings.HasPrefix(back, "WEBVTT\n\n") || !strings.Contains(back, "00:00:01.500 --> 00:00:02.000") {
		t.Fatalf("srtToVTT: %q", back)
	}
}
