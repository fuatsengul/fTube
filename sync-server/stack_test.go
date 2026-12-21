package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// echoService answers every request with the path and Host it was asked for.
func echoService(name string) *httptest.Server {
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		io.WriteString(w, name+" "+r.Method+" "+r.URL.RequestURI()+" host="+r.Host)
	}))
}

func TestStackPassesOnOnlyTheTVsPaths(t *testing.T) {
	inv, ts, pr := echoService("invidious"), echoService("torrserver"), echoService("prowlarr")
	defer inv.Close()
	defer ts.Close()
	defer pr.Close()
	s := &server{stack: stack{invidious: inv.URL, torrServer: ts.URL, prowlarr: pr.URL + "/prowlarr", prowlarrKey: "k"}}
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "ftube") })
	mux.HandleFunc("/api/youtube/search", func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "ftube api") })
	s.mountStack(mux)
	front := httptest.NewServer(mux)
	defer front.Close()

	cases := []struct {
		method, path, want string
	}{
		{"GET", "/api/v1/videos/abc?local=true", "invidious GET /api/v1/videos/abc?local=true"},
		{"GET", "/vi/abc/hqdefault.jpg", "invidious GET /vi/abc/hqdefault.jpg"},
		{"GET", "/videoplayback?id=1", "invidious GET /videoplayback?id=1"},
		{"GET", "/companion/api/manifest/dash/id/abc", "invidious GET /companion/api/manifest/dash/id/abc"},
		{"GET", "/api/youtube/search", "ftube api"},
		{"GET", "/feed/popular", "ftube"}, // Invidious's own pages stay inside
		{"GET", "/preferences", "ftube"},
		{"GET", "/ts/echo", "torrserver GET /echo"},
		{"POST", "/ts/torrents", "torrserver POST /torrents"},
		{"GET", "/ts/stream/Film.mkv?link=x&index=1&play", "torrserver GET /stream/Film.mkv?link=x&index=1&play"},
		{"POST", "/ts/settings", "404"},
		{"GET", "/ts/", "404"},
		{"GET", "/prowlarr/api/v1/search?query=x", "prowlarr GET /prowlarr/api/v1/search?query=x"},
		{"GET", "/prowlarr/api/v1/indexer", "prowlarr GET /prowlarr/api/v1/indexer"},
		{"GET", "/prowlarr/12/download?apikey=k&link=y", "prowlarr GET /prowlarr/12/download?apikey=k&link=y"},
		{"DELETE", "/prowlarr/api/v1/indexer", "404"},
		{"GET", "/prowlarr/api/v1/config/host", "404"},
		{"GET", "/prowlarr/", "404"},
	}
	for _, c := range cases {
		req, _ := http.NewRequest(c.method, front.URL+c.path, nil)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		body, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		got := string(body)
		if resp.StatusCode == 404 {
			got = "404"
		}
		if !strings.HasPrefix(got, c.want) {
			t.Errorf("%s %s → %q, want %q", c.method, c.path, got, c.want)
		}
		// The TVs' Host goes along, so links the service makes point back at this server.
		if strings.Contains(got, "host=") && !strings.HasSuffix(got, "host="+strings.TrimPrefix(front.URL, "http://")) {
			t.Errorf("%s %s: Host not kept: %q", c.method, c.path, got)
		}
	}
}

func TestStackPointsTheTVsAtItself(t *testing.T) {
	s := &server{store: openTestStore(t), stack: stack{
		public: "http://10.0.0.2:3100", invidious: "http://invidious:3000", torrServer: "http://torrserver:8090",
		prowlarr: "http://prowlarr:9696/prowlarr", prowlarrKey: "abc",
	}}
	// What a TV had before: its own addresses. The stack's replace them.
	old, _ := json.Marshal("http://10.0.0.9:3000")
	s.store.Apply([]*Record{{NS: "setting", Key: "serverURL", Value: old, UpdatedAt: 5}}, "tv")
	s.publishSettings()
	want := map[string]string{
		"serverURL": "http://10.0.0.2:3100", "torrServerURL": "http://10.0.0.2:3100/ts",
		"prowlarrURL": "http://10.0.0.2:3100/prowlarr", "prowlarrAPIKey": "abc",
	}
	for k, v := range want {
		if got := s.setting(k); got != v {
			t.Errorf("setting %s = %q, want %q", k, got, v)
		}
	}
	_, seq := s.store.Stats()
	s.publishSettings() // nothing changed: nothing written
	if _, again := s.store.Stats(); again != seq {
		t.Errorf("publishing the same settings again wrote %d records", again-seq)
	}
}

func openTestStore(t *testing.T) *Store {
	s, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	return s
}
