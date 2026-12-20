package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// newTestServer is a server with two profiles (an adult, "mom", and a kid) and a few records.
func newTestServer(t *testing.T) (*server, *http.ServeMux) {
	t.Helper()
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	now := time.Now().UnixMilli()
	rec := func(ns, key, value string) *Record {
		return &Record{NS: ns, Key: key, Value: json.RawMessage(value), UpdatedAt: now}
	}
	if _, err := store.Apply([]*Record{
		rec("profile", "mom", `{"id":"mom","name":"Mom","kind":"ADULT"}`),
		rec("profile", "kid", `{"id":"kid","name":"Kid","kind":"CHILD"}`),
		rec("setting", "prowlarrAPIKey", `"secret"`),
		rec("setting", "subtitleLanguages", `["tr","en"]`),
		rec("history", "mom/v1", `{"watchedAt":1}`),
		rec("history", "dad/v2", `{"watchedAt":2}`),
		rec("searches", "dad", `{"terms":["x"]}`),
		rec("show", "63639", `{"tmdbId":63639,"name":"The Expanse","year":"2015"}`),
	}, "test"); err != nil {
		t.Fatal(err)
	}
	s := &server{store: store, devices: OpenDevices(dir), members: OpenMembers(dir), token: "owner", dir: dir}
	mux := http.NewServeMux()
	mux.HandleFunc("/v1/sync", s.handleSync)
	mux.HandleFunc("/v1/nowplaying", s.requireOwner(s.handleNowPlaying))
	mux.HandleFunc("/api/me", s.requireAuth(s.handleMe))
	mux.HandleFunc("/api/signin", s.handleSignIn)
	mux.HandleFunc("/api/members", s.requireOwner(s.handleMembers))
	mux.HandleFunc("/api/members/", s.requireOwner(s.handleMembers))
	mux.HandleFunc("/api/devices/", s.requireAuth(s.handleDevice))
	mux.HandleFunc("/api/watched", s.requireAuth(s.handleWatched))
	return s, mux
}

func call(t *testing.T, mux http.Handler, method, path, token string, body any) (int, map[string]any) {
	t.Helper()
	var b []byte
	if body != nil {
		b, _ = json.Marshal(body)
	}
	req := httptest.NewRequest(method, path, bytes.NewReader(b))
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	var out map[string]any
	json.Unmarshal(rec.Body.Bytes(), &out)
	return rec.Code, out
}

func signIn(t *testing.T, mux http.Handler, profile string) string {
	t.Helper()
	code, inv := call(t, mux, "POST", "/api/members/invite", "owner", map[string]string{"profile": profile, "origin": "http://192.168.1.118:3100/whatever"})
	if code != 200 {
		t.Fatalf("invite: %d %v", code, inv)
	}
	if !strings.HasPrefix(inv["url"].(string), "http://192.168.1.118:3100/#signin=") {
		t.Errorf("link %v", inv["url"])
	}
	if qr, _ := inv["qr"].(map[string]any); qr == nil || len(qr["modules"].(string)) != int(qr["size"].(float64)*qr["size"].(float64)) {
		t.Errorf("qr %v", inv["qr"])
	}
	code, out := call(t, mux, "POST", "/api/signin", "", map[string]string{"code": inv["code"].(string), "device": "iPhone · Safari"})
	if code != 200 || out["profile"] != profile {
		t.Fatalf("signin: %d %v", code, out)
	}
	// The link works once.
	if code, _ := call(t, mux, "POST", "/api/signin", "", map[string]string{"code": inv["code"].(string)}); code != http.StatusGone {
		t.Errorf("second use: %d", code)
	}
	return out["token"].(string)
}

func TestMemberSignIn(t *testing.T) {
	_, mux := newTestServer(t)
	if code, _ := call(t, mux, "POST", "/api/members/invite", "", map[string]string{"profile": "mom", "origin": "http://x"}); code != 401 {
		t.Errorf("invite without a token: %d", code)
	}
	if code, _ := call(t, mux, "POST", "/api/members/invite", "owner", map[string]string{"profile": "nobody", "origin": "http://x"}); code != 400 {
		t.Errorf("invite for a missing profile: %d", code)
	}
	if code, _ := call(t, mux, "POST", "/api/members/invite", "owner", map[string]string{"profile": "mom", "origin": "javascript:alert(1)"}); code != 400 {
		t.Errorf("invite with a bad origin: %d", code)
	}
	if code, _ := call(t, mux, "POST", "/api/signin", "", map[string]string{"code": "made-up"}); code != http.StatusGone {
		t.Errorf("made-up code: %d", code)
	}
	tok := signIn(t, mux, "mom")
	if _, me := call(t, mux, "GET", "/api/me", tok, nil); me["role"] != "member" || me["profile"] != "mom" || me["device"] != "iPhone · Safari" {
		t.Errorf("me = %v", me)
	}
	if _, me := call(t, mux, "GET", "/api/me", "owner", nil); me["role"] != "owner" {
		t.Errorf("owner me = %v", me)
	}
	// Members can't manage members, and the list never shows token hashes.
	if code, _ := call(t, mux, "GET", "/api/members", tok, nil); code != 403 {
		t.Errorf("member listing members: %d", code)
	}
	_, list := call(t, mux, "GET", "/api/members", "owner", nil)
	ms := list["members"].([]any)
	if len(ms) != 1 || ms[0].(map[string]any)["tokenSha"] != nil {
		t.Errorf("members = %v", list)
	}
	// Signing the device out ends its token.
	id := ms[0].(map[string]any)["id"].(string)
	if code, out := call(t, mux, "DELETE", "/api/members/"+id, "owner", nil); code != 200 || out["revoked"] != 1.0 {
		t.Errorf("revoke: %d %v", code, out)
	}
	if code, _ := call(t, mux, "GET", "/api/me", tok, nil); code != 401 {
		t.Errorf("revoked token still works: %d", code)
	}
}

func TestMemberSync(t *testing.T) {
	s, mux := newTestServer(t)
	tok := signIn(t, mux, "mom")
	now := time.Now().UnixMilli()
	changes := []map[string]any{
		{"ns": "history", "key": "mom/v9", "value": map[string]any{"watchedAt": 9}, "updatedAt": now},
		{"ns": "history", "key": "dad/v9", "value": map[string]any{"watchedAt": 9}, "updatedAt": now},
		{"ns": "setting", "key": "prowlarrAPIKey", "value": "stolen", "updatedAt": now},
		{"ns": "profile", "key": "mom", "value": map[string]any{"id": "mom", "name": "Mom", "kind": "ADULT", "pin": ""}, "updatedAt": now},
		{"ns": "show", "key": "1", "value": map[string]any{"tmdbId": 1}, "updatedAt": now},
	}
	code, out := call(t, mux, "POST", "/v1/sync", tok, map[string]any{"device": "web-mom", "since": 0, "changes": changes})
	if code != 200 || out["accepted"] != 2.0 {
		t.Fatalf("member sync: %d accepted %v", code, out["accepted"])
	}
	if s.store.Get("history", "dad/v9") != nil || s.store.Get("show", "1") == nil {
		t.Error("member wrote another profile's record, or couldn't add to the show list")
	}
	if v := s.store.Get("setting", "prowlarrAPIKey"); string(v.Value) != `"secret"` {
		t.Error("member changed a setting")
	}
	seen := map[string]bool{}
	for _, r := range out["changes"].([]any) {
		m := r.(map[string]any)
		seen[m["ns"].(string)+"/"+m["key"].(string)] = true
	}
	for _, want := range []string{"history/mom/v1", "history/mom/v9", "profile/mom", "profile/kid", "setting/subtitleLanguages", "show/63639"} {
		if !seen[want] {
			t.Errorf("member doesn't see %s", want)
		}
	}
	for _, hidden := range []string{"history/dad/v2", "searches/dad", "setting/prowlarrAPIKey"} {
		if seen[hidden] {
			t.Errorf("member sees %s", hidden)
		}
	}
	// A kid can't change the household lists.
	kid := signIn(t, mux, "kid")
	_, out = call(t, mux, "POST", "/v1/sync", kid, map[string]any{"device": "web-kid", "since": 0, "changes": []map[string]any{
		{"ns": "show", "key": "2", "value": map[string]any{"tmdbId": 2}, "updatedAt": now},
		{"ns": "screenUsed", "key": "kid/2026-12-19/web-kid", "value": map[string]any{"seconds": 60}, "updatedAt": now},
	}})
	if out["accepted"] != 1.0 || s.store.Get("show", "2") != nil {
		t.Errorf("kid sync accepted %v", out["accepted"])
	}
	// Deleting the profile ends its sign-ins.
	call(t, mux, "POST", "/v1/sync", "owner", map[string]any{"device": "owner", "since": 0, "changes": []map[string]any{
		{"ns": "profile", "key": "kid", "deleted": true, "updatedAt": now + 1},
	}})
	if code, _ := call(t, mux, "GET", "/api/me", kid, nil); code != 401 {
		t.Errorf("deleted profile's token: %d", code)
	}
}

func TestMemberTVs(t *testing.T) {
	s, mux := newTestServer(t)
	tok := signIn(t, mux, "mom")
	if code, _ := call(t, mux, "DELETE", "/api/devices/tv1", tok, nil); code != 403 {
		t.Errorf("member forgetting a TV: %d", code)
	}
	if code, _ := call(t, mux, "POST", "/v1/nowplaying", tok, map[string]any{"device": "tv1"}); code != 403 {
		t.Errorf("member posting as a TV: %d", code)
	}
	// A member's play command goes out as their own profile.
	done := make(chan []Command, 1)
	go func() { done <- s.devices.Poll("tv1", "TV", "", 2*time.Second, nil, nil) }()
	time.Sleep(50 * time.Millisecond)
	code, out := call(t, mux, "POST", "/api/devices/tv1/play", tok, map[string]any{"kind": "magnet", "magnet": "magnet:?xt=urn:btih:abc", "profile": "dad"})
	if code != 200 {
		t.Fatalf("play: %d %v", code, out)
	}
	if cmds := <-done; len(cmds) != 1 || cmds[0].Profile != "mom" {
		t.Errorf("commands = %+v", cmds)
	}
}
