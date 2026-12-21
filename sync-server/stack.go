package main

// The all-in-one install (stack/docker-compose.yml). Invidious and its companion, TorrServer,
// Prowlarr and FlareSolverr run next to this server on a private Docker network, and this
// server is the only way in. It passes on just the parts of their APIs the TVs use, so none of
// their own web pages can be reached. It points the TVs at itself through the household
// settings. It also lets the owner run Prowlarr's indexers and TorrServer's cache from the web
// page (/api/admin/…).
//
// Without the FTUBE_*_URL variables none of this is switched on, and the server finds those
// services through the household settings, as it always has.

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

type stack struct {
	public       string // how the TVs reach this server, e.g. http://192.168.1.118:3100
	invidious    string // the services' own addresses on the private network
	companion    string
	torrServer   string
	prowlarr     string // with Prowlarr's URL base: http://prowlarr:9696/prowlarr
	prowlarrKey  string
	flareSolverr string
	peerPort     int    // TorrServer's BitTorrent port, published on the host
	cachePath    string // where TorrServer keeps pieces, inside its container
}

func loadStack() stack {
	peer, _ := strconv.Atoi(os.Getenv("FTUBE_TORRSERVER_PEER_PORT"))
	return stack{
		public:       baseURL(os.Getenv("FTUBE_PUBLIC_URL")),
		invidious:    baseURL(os.Getenv("FTUBE_INVIDIOUS_URL")),
		companion:    baseURL(os.Getenv("FTUBE_COMPANION_URL")),
		torrServer:   baseURL(os.Getenv("FTUBE_TORRSERVER_URL")),
		prowlarr:     baseURL(os.Getenv("FTUBE_PROWLARR_URL")),
		prowlarrKey:  strings.TrimSpace(os.Getenv("FTUBE_PROWLARR_KEY")),
		flareSolverr: baseURL(os.Getenv("FTUBE_FLARESOLVERR_URL")),
		peerPort:     peer,
		cachePath:    strings.TrimSpace(os.Getenv("FTUBE_TORRSERVER_CACHE_PATH")),
	}
}

func (st stack) enabled() bool {
	return st.invidious != "" || st.torrServer != "" || st.prowlarr != ""
}

// prowlarrConn is the Prowlarr this server searches: its own, or the household's.
func (s *server) prowlarrConn() (base, key string, err error) {
	if s.stack.prowlarr != "" {
		return s.stack.prowlarr, s.stack.prowlarrKey, nil
	}
	base, key = baseURL(s.setting("prowlarrURL")), s.setting("prowlarrAPIKey")
	if base == "" || key == "" {
		return "", "", errors.New("Prowlarr isn't set up: add its address and API key in Settings.")
	}
	return base, key, nil
}

// region The TVs' way in

// invidiousPaths are what the TVs ask of Invidious: its API, and the thumbnails, storyboards,
// manifests and video it hands out as paths on itself. Not its web pages.
var invidiousPaths = []string{"/api/v1/", "/api/manifest/", "/vi/", "/ggpht/", "/sb/", "/videoplayback", "/latest_version", "/companion/"}

// torrServerPaths are TorrServer's endpoints the TVs use, under /ts/. Its settings and web
// page stay inside.
var torrServerPaths = map[string]bool{"echo": true, "torrents": true, "stream": true, "play": true, "ffp": true, "cache": true, "viewed": true}

// prowlarrPaths are the TVs' Prowlarr calls, under /prowlarr/ (its URL base): the indexer list,
// searches, and the .torrent downloads its search results link to. GET only; Prowlarr checks
// the key itself.
var prowlarrPaths = regexp.MustCompile(`^/prowlarr/(api/v1/(search|indexer|system/status)|\d+/download)$`)

func (s *server) mountStack(mux *http.ServeMux) {
	st := s.stack
	if st.invidious != "" {
		p := passOn(st.invidious, "")
		for _, path := range invidiousPaths {
			mux.Handle(path, p)
		}
	}
	if st.torrServer != "" {
		p := passOn(st.torrServer, "/ts")
		mux.Handle("/ts/", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			first, _, _ := strings.Cut(strings.TrimPrefix(r.URL.Path, "/ts/"), "/")
			if !torrServerPaths[first] {
				http.NotFound(w, r)
				return
			}
			p.ServeHTTP(w, r)
		}))
	}
	if st.prowlarr != "" {
		u, _ := url.Parse(st.prowlarr)
		p := passOn(u.Scheme+"://"+u.Host, "")
		mux.Handle("/prowlarr/", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Method != http.MethodGet || !prowlarrPaths.MatchString(r.URL.Path) {
				http.NotFound(w, r)
				return
			}
			p.ServeHTTP(w, r)
		}))
	}
}

// passOn proxies to target, dropping strip from the front of the path. The caller's Host goes
// along, so links a service builds (Invidious's companion redirect, Prowlarr's download URLs)
// point back here rather than at a name only the private network knows. Bytes are passed on
// as they come: these carry video.
func passOn(target, strip string) http.Handler {
	to, err := url.Parse(target)
	if err != nil {
		log.Fatalf("bad service address %q: %v", target, err)
	}
	return &httputil.ReverseProxy{
		Rewrite: func(pr *httputil.ProxyRequest) {
			pr.Out.URL.Path = strings.TrimPrefix(pr.In.URL.Path, strip)
			pr.Out.URL.RawPath = ""
			pr.SetURL(to)
			pr.Out.Host = pr.In.Host
			pr.SetXForwarded()
		},
		FlushInterval: -1,
		ErrorHandler: func(w http.ResponseWriter, r *http.Request, err error) {
			if r.Context().Err() == nil {
				log.Printf("pass on %s%s: %v", to.Host, r.URL.Path, err)
			}
			http.Error(w, "service unavailable", http.StatusBadGateway)
		},
	}
}

// endregion

// region Setting up

// managedSettings are the household settings this server owns in a stack: the TVs reach the
// services through it, so these aren't the owner's to edit.
func (st stack) managedSettings() map[string]string {
	m := map[string]string{}
	if st.public == "" {
		return m
	}
	if st.invidious != "" {
		m["serverURL"] = st.public
	}
	if st.torrServer != "" {
		m["torrServerURL"] = st.public + "/ts"
	}
	if st.prowlarr != "" {
		m["prowlarrURL"] = st.public + "/prowlarr"
		m["prowlarrAPIKey"] = st.prowlarrKey
	}
	return m
}

// bootstrap points the TVs here and sets the services up the way the stack needs them. It
// keeps trying while they start, and is safe to run on every start.
func (s *server) bootstrap() {
	s.publishSettings()
	go retry("Prowlarr", func() error { return s.setUpProwlarr() })
	go retry("TorrServer", func() error { return s.setUpTorrServer() })
}

func retry(what string, f func() error) {
	delay := 2 * time.Second
	for start := time.Now(); ; {
		err := f()
		if err == nil {
			return
		}
		if time.Since(start) > 15*time.Minute {
			log.Printf("set up %s: giving up: %v", what, err)
			return
		}
		time.Sleep(delay)
		if delay < 30*time.Second {
			delay *= 2
		}
	}
}

// publishSettings writes the managed settings into the household's, so every TV picks up the
// new addresses on its next sync.
func (s *server) publishSettings() {
	var changes []*Record
	now := time.Now().UnixMilli()
	for name, value := range s.stack.managedSettings() {
		if s.setting(name) == value {
			continue
		}
		v, _ := json.Marshal(value)
		changes = append(changes, &Record{NS: "setting", Key: name, Value: v, UpdatedAt: now})
	}
	if len(changes) == 0 {
		return
	}
	if n, err := s.store.Apply(changes, "server"); err != nil {
		log.Printf("publish settings: %v", err)
	} else {
		log.Printf("pointed the TVs at %s (%d settings)", s.stack.public, n)
	}
}

const flareTag = "flaresolverr"

// setUpProwlarr gives Prowlarr FlareSolverr as a proxy for the indexers tagged for it.
func (s *server) setUpProwlarr() error {
	if s.stack.prowlarr == "" {
		return nil
	}
	if err := s.prowlarrDo("GET", "/api/v1/system/status", nil, nil); err != nil {
		return err
	}
	if s.stack.flareSolverr == "" {
		return nil
	}
	tag, err := s.flareTag(true)
	if err != nil {
		return err
	}
	var proxies []map[string]any
	if err := s.prowlarrDo("GET", "/api/v1/indexerproxy", nil, &proxies); err != nil {
		return err
	}
	for _, p := range proxies {
		if p["implementation"] == "FlareSolverr" {
			return nil
		}
	}
	var schemas []map[string]any
	if err := s.prowlarrDo("GET", "/api/v1/indexerproxy/schema", nil, &schemas); err != nil {
		return err
	}
	for _, p := range schemas {
		if p["implementation"] != "FlareSolverr" {
			continue
		}
		p["name"] = "FlareSolverr"
		p["tags"] = []int{tag}
		setField(p, "host", s.stack.flareSolverr+"/")
		setField(p, "requestTimeout", 60)
		if err := s.prowlarrDo("POST", "/api/v1/indexerproxy?forceSave=true", p, nil); err != nil {
			return err
		}
		log.Print("Prowlarr: FlareSolverr added for indexers tagged " + flareTag)
		return nil
	}
	return errors.New("this Prowlarr has no FlareSolverr proxy")
}

// flareTag is the id of the tag that sends an indexer through FlareSolverr, or -1.
func (s *server) flareTag(create bool) (int, error) {
	var tags []struct {
		ID    int    `json:"id"`
		Label string `json:"label"`
	}
	if err := s.prowlarrDo("GET", "/api/v1/tag", nil, &tags); err != nil {
		return -1, err
	}
	for _, t := range tags {
		if t.Label == flareTag {
			return t.ID, nil
		}
	}
	if !create {
		return -1, nil
	}
	var made struct {
		ID int `json:"id"`
	}
	err := s.prowlarrDo("POST", "/api/v1/tag", map[string]string{"label": flareTag}, &made)
	return made.ID, err
}

// setUpTorrServer keeps its pieces on the stack's disk and its BitTorrent port on the one the
// host publishes.
func (s *server) setUpTorrServer() error {
	if s.stack.torrServer == "" {
		return nil
	}
	cur, err := s.torrSettings()
	if err != nil {
		return err
	}
	want := map[string]any{}
	if s.stack.cachePath != "" && (cur["TorrentsSavePath"] != s.stack.cachePath || cur["UseDisk"] != true) {
		want["TorrentsSavePath"], want["UseDisk"] = s.stack.cachePath, true
	}
	if s.stack.peerPort > 0 && fmt.Sprint(cur["PeersListenPort"]) != strconv.Itoa(s.stack.peerPort) {
		want["PeersListenPort"] = s.stack.peerPort
	}
	if len(want) == 0 {
		return nil
	}
	for k, v := range want {
		cur[k] = v
	}
	log.Printf("TorrServer: set %d settings", len(want))
	return s.torrSetSettings(cur)
}

// endregion

// region Talking to the services

// prowlarrDo calls this stack's Prowlarr. Its validation errors ("Unable to access 1337x.to,
// blocked by CloudFlare Protection.") come back as the error's text.
func (s *server) prowlarrDo(method, path string, body, out any) error {
	if s.stack.prowlarr == "" {
		return errors.New("this server has no Prowlarr of its own")
	}
	var rd io.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	req, err := http.NewRequest(method, s.stack.prowlarr+path, rd)
	if err != nil {
		return err
	}
	req.Header.Set("X-Api-Key", s.stack.prowlarrKey)
	req.Header.Set("Accept", "application/json")
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := slowHTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		return prowlarrError(resp)
	}
	if out == nil {
		io.Copy(io.Discard, resp.Body)
		return nil
	}
	return json.NewDecoder(resp.Body).Decode(out)
}

func prowlarrError(resp *http.Response) error {
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	var list []struct {
		Message   string `json:"errorMessage"`
		IsWarning bool   `json:"isWarning"`
	}
	if json.Unmarshal(body, &list) == nil && len(list) > 0 {
		msgs := []string{}
		for _, m := range list {
			if !m.IsWarning && m.Message != "" {
				msgs = append(msgs, firstLine(m.Message))
			}
		}
		if len(msgs) > 0 {
			return errors.New(strings.Join(msgs, " "))
		}
	}
	var one struct {
		Message string `json:"message"`
	}
	if json.Unmarshal(body, &one) == nil && one.Message != "" {
		return errors.New(firstLine(one.Message))
	}
	return fmt.Errorf("Prowlarr: HTTP %d", resp.StatusCode)
}

func firstLine(s string) string {
	s, _, _ = strings.Cut(strings.TrimSpace(s), "\n")
	return s
}

// setField sets one of a Prowlarr object's settings ({fields: [{name, value}]}).
func setField(obj map[string]any, name string, value any) bool {
	fields, _ := obj["fields"].([]any)
	for _, f := range fields {
		if m, ok := f.(map[string]any); ok && m["name"] == name {
			m["value"] = value
			return true
		}
	}
	return false
}

func (s *server) torrSettings() (map[string]any, error) {
	return torrSettingsAt(s.stack.torrServer)
}

func torrSettingsAt(base string) (map[string]any, error) {
	resp, err := quickHTTP.Post(base+"/settings", "application/json", strings.NewReader(`{"action":"get"}`))
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		return nil, fmt.Errorf("TorrServer: HTTP %d", resp.StatusCode)
	}
	var m map[string]any
	return m, json.NewDecoder(resp.Body).Decode(&m)
}

func (s *server) torrSetSettings(m map[string]any) error {
	b, _ := json.Marshal(map[string]any{"action": "set", "sets": m})
	resp, err := quickHTTP.Post(s.stack.torrServer+"/settings", "application/json", bytes.NewReader(b))
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		return fmt.Errorf("TorrServer: HTTP %d", resp.StatusCode)
	}
	return nil
}

// endregion

// region Owner's API: status

type serviceStatus struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	OK      bool     `json:"ok"`
	Version string   `json:"version,omitempty"`
	Detail  string   `json:"detail,omitempty"`
	Notes   []string `json:"notes,omitempty"`
}

// GET /api/admin/status → {stack, public, managed: [setting], services: [{id, name, ok, version?, detail?, notes?}]}
func (s *server) handleAdminStatus(w http.ResponseWriter, r *http.Request) {
	st := s.stack
	managed := []string{}
	for k := range st.managedSettings() {
		managed = append(managed, k)
	}
	sort.Strings(managed)
	out := map[string]any{"stack": st.enabled(), "public": st.public, "managed": managed}
	if !st.enabled() {
		out["services"] = []serviceStatus{}
		writeJSON(w, http.StatusOK, out)
		return
	}
	var mu sync.Mutex
	var wg sync.WaitGroup
	list := []serviceStatus{}
	check := func(id, name string, f func(*serviceStatus) error) {
		wg.Add(1)
		go func() {
			defer wg.Done()
			ss := serviceStatus{ID: id, Name: name}
			if err := f(&ss); err != nil {
				ss.Detail = firstLine(err.Error())
			} else {
				ss.OK = true
			}
			mu.Lock()
			list = append(list, ss)
			mu.Unlock()
		}()
	}
	if st.invidious != "" {
		check("invidious", "Invidious", func(ss *serviceStatus) error {
			var stats struct {
				Software struct {
					Version string `json:"version"`
				} `json:"software"`
			}
			resp, err := quickHTTP.Get(st.invidious + "/api/v1/stats")
			if err != nil {
				return err
			}
			defer resp.Body.Close()
			if resp.StatusCode >= 500 {
				return fmt.Errorf("HTTP %d", resp.StatusCode)
			}
			if json.NewDecoder(resp.Body).Decode(&stats) == nil {
				ss.Version = stats.Software.Version
			}
			return nil
		})
	}
	if st.companion != "" {
		check("companion", "Invidious companion", func(ss *serviceStatus) error {
			resp, err := quickHTTP.Get(st.companion + "/healthz")
			if err != nil {
				return err
			}
			resp.Body.Close()
			if resp.StatusCode/100 != 2 {
				return fmt.Errorf("HTTP %d", resp.StatusCode)
			}
			return nil
		})
	}
	if st.torrServer != "" {
		check("torrserver", "TorrServer", func(ss *serviceStatus) error {
			resp, err := quickHTTP.Get(st.torrServer + "/echo")
			if err != nil {
				return err
			}
			defer resp.Body.Close()
			b, _ := io.ReadAll(io.LimitReader(resp.Body, 100))
			ss.Version = strings.TrimSpace(string(b))
			return nil
		})
	}
	if st.prowlarr != "" {
		check("prowlarr", "Prowlarr", func(ss *serviceStatus) error {
			var status struct {
				Version string `json:"version"`
			}
			if err := s.prowlarrDo("GET", "/api/v1/system/status", nil, &status); err != nil {
				return err
			}
			ss.Version = status.Version
			var health []struct {
				Source  string `json:"source"`
				Type    string `json:"type"`
				Message string `json:"message"`
			}
			if s.prowlarrDo("GET", "/api/v1/health", nil, &health) == nil {
				for _, h := range health {
					// Which hosts it answers to matters for a Prowlarr on the network; this one is
					// reached only through the ftube server, which keeps the TVs' Host.
					if h.Type != "notice" && h.Source != "AllowedHostsCheck" && !strings.Contains(h.Message, "Allowed Hosts") {
						ss.Notes = append(ss.Notes, h.Message)
					}
				}
			}
			return nil
		})
	}
	if st.flareSolverr != "" {
		check("flaresolverr", "FlareSolverr", func(ss *serviceStatus) error {
			var v struct {
				Version string `json:"version"`
			}
			if err := getJSON(quickHTTP, st.flareSolverr+"/", nil, &v); err != nil {
				return err
			}
			ss.Version = v.Version
			return nil
		})
	}
	wg.Wait()
	order := map[string]int{"invidious": 0, "companion": 1, "torrserver": 2, "prowlarr": 3, "flaresolverr": 4}
	sort.Slice(list, func(i, j int) bool { return order[list[i].ID] < order[list[j].ID] })
	out["services"] = list
	writeJSON(w, http.StatusOK, out)
}

// endregion

// region Owner's API: TorrServer

// torrEditable are the TorrServer settings the web page may change. Where pieces are kept and
// the BitTorrent port belong to the install.
var torrEditable = map[string]bool{
	"CacheSize": true, "PreloadCache": true, "ReaderReadAHead": true, "RemoveCacheOnDrop": true,
	"TorrentDisconnectTimeout": true, "ConnectionsLimit": true, "DownloadRateLimit": true,
	"UploadRateLimit": true, "DisableUpload": true, "ForceEncrypt": true, "RetrackersMode": true,
	"EnableIPv6": true, "DisableDHT": true, "DisablePEX": true, "DisableUTP": true, "DisableTCP": true,
	"DisableUPNP": true, "ResponsiveMode": true,
}

// GET /api/admin/torrserver → {settings: {name: value}} (the editable ones)
// PUT /api/admin/torrserver {name: value…} → the same, after the change
func (s *server) handleAdminTorrServer(w http.ResponseWriter, r *http.Request) {
	if s.stack.torrServer == "" {
		apiError(w, http.StatusNotFound, "This server doesn't run TorrServer itself.")
		return
	}
	cur, err := s.torrSettings()
	if err != nil {
		apiError(w, http.StatusBadGateway, "TorrServer: "+err.Error())
		return
	}
	if r.Method == http.MethodPut {
		var in map[string]any
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&in) != nil {
			apiError(w, http.StatusBadRequest, "Send the settings as JSON.")
			return
		}
		for k, v := range in {
			if !torrEditable[k] {
				apiError(w, http.StatusBadRequest, k+" can't be changed here.")
				return
			}
			if k == "CacheSize" {
				n, ok := v.(float64)
				if !ok || n < 64<<20 || n > 1<<40 {
					apiError(w, http.StatusBadRequest, "The cache must be between 64 MB and 1 TB.")
					return
				}
			}
			cur[k] = v
		}
		if err := s.torrSetSettings(cur); err != nil {
			apiError(w, http.StatusBadGateway, err.Error())
			return
		}
		log.Printf("TorrServer settings changed: %d", len(in))
	}
	out := map[string]any{}
	for k, v := range cur {
		if torrEditable[k] {
			out[k] = v
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"settings": out, "cachePath": cur["TorrentsSavePath"]})
}

// endregion

// region Owner's API: indexers

type indexerView struct {
	ID             int          `json:"id"`
	Name           string       `json:"name"`
	DefinitionName string       `json:"definitionName"`
	Enable         bool         `json:"enable"`
	Privacy        string       `json:"privacy"`
	Language       string       `json:"language,omitempty"`
	Description    string       `json:"description,omitempty"`
	FlareSolverr   bool         `json:"flaresolverr"`
	Failing        string       `json:"failing,omitempty"`
	Fields         []fieldView  `json:"fields,omitempty"`
	Stats          *indexerStat `json:"stats,omitempty"`
}

// fieldView is a setting an indexer needs from the owner: a login, a cookie, an API key.
// Secrets are never sent back, only whether one is set.
type fieldView struct {
	Name   string `json:"name"`
	Label  string `json:"label"`
	Type   string `json:"type"` // textbox, password, checkbox
	Value  any    `json:"value,omitempty"`
	Set    bool   `json:"set,omitempty"`
	Help   string `json:"help,omitempty"`
	Secret bool   `json:"secret,omitempty"`
}

type indexerStat struct {
	Queries    int `json:"queries"`
	Failed     int `json:"failed"`
	AvgMillis  int `json:"avgMs"`
	GrabsTotal int `json:"grabs"`
}

var secretField = regexp.MustCompile(`(?i)pass|cookie|key|token|secret`)

// ownerFields are an indexer's settings worth showing: logins and keys, not the advanced ones.
func ownerFields(obj map[string]any) []fieldView {
	out := []fieldView{}
	fields, _ := obj["fields"].([]any)
	for _, f := range fields {
		m, _ := f.(map[string]any)
		if m == nil || m["advanced"] == true || m["hidden"] == "hidden" {
			continue
		}
		name, _ := m["name"].(string)
		typ, _ := m["type"].(string)
		label, _ := m["label"].(string)
		help, _ := m["helpText"].(string)
		if typ != "textbox" && typ != "password" && typ != "checkbox" {
			continue
		}
		if strings.HasPrefix(name, "baseSettings.") || strings.HasPrefix(name, "torrentBaseSettings.") || name == "baseUrl" {
			continue
		}
		fv := fieldView{Name: name, Label: label, Type: typ, Help: help}
		if typ == "password" || secretField.MatchString(name) {
			fv.Secret, fv.Type = true, "password"
			v, _ := m["value"].(string)
			fv.Set = v != ""
		} else {
			fv.Value = m["value"]
		}
		out = append(out, fv)
	}
	return out
}

func hasTag(obj map[string]any, tag int) bool {
	tags, _ := obj["tags"].([]any)
	for _, t := range tags {
		if n, ok := t.(float64); ok && int(n) == tag {
			return true
		}
	}
	return false
}

func setTag(obj map[string]any, tag int, on bool) {
	tags, _ := obj["tags"].([]any)
	kept := []any{}
	for _, t := range tags {
		if n, ok := t.(float64); !ok || int(n) != tag {
			kept = append(kept, t)
		}
	}
	if on {
		kept = append(kept, float64(tag))
	}
	obj["tags"] = kept
}

func str(m map[string]any, k string) string { v, _ := m[k].(string); return v }

func num(m map[string]any, k string) int { v, _ := m[k].(float64); return int(v) }

// GET /api/admin/indexers → {indexers: [indexerView], flaresolverr: bool}
func (s *server) handleAdminIndexers(w http.ResponseWriter, r *http.Request) {
	var list []map[string]any
	if err := s.prowlarrDo("GET", "/api/v1/indexer", nil, &list); err != nil {
		apiError(w, http.StatusBadGateway, err.Error())
		return
	}
	var statuses []struct {
		IndexerID int    `json:"indexerId"`
		Until     string `json:"disabledTill"`
	}
	s.prowlarrDo("GET", "/api/v1/indexerstatus", nil, &statuses)
	failing := map[int]string{}
	for _, st := range statuses {
		failing[st.IndexerID] = st.Until
	}
	var stats struct {
		Indexers []struct {
			ID      int `json:"indexerId"`
			Queries int `json:"numberOfQueries"`
			Failed  int `json:"numberOfFailedQueries"`
			Avg     int `json:"averageResponseTime"`
			Grabs   int `json:"numberOfGrabs"`
		} `json:"indexers"`
	}
	s.prowlarrDo("GET", "/api/v1/indexerstats", nil, &stats)
	statOf := map[int]*indexerStat{}
	for _, st := range stats.Indexers {
		statOf[st.ID] = &indexerStat{Queries: st.Queries, Failed: st.Failed, AvgMillis: st.Avg, GrabsTotal: st.Grabs}
	}
	tag, _ := s.flareTag(false)
	out := []indexerView{}
	for _, ix := range list {
		id := num(ix, "id")
		v := indexerView{
			ID: id, Name: str(ix, "name"), DefinitionName: str(ix, "definitionName"), Enable: ix["enable"] == true,
			Privacy: str(ix, "privacy"), Language: str(ix, "language"), Description: str(ix, "description"),
			FlareSolverr: tag >= 0 && hasTag(ix, tag), Fields: ownerFields(ix), Stats: statOf[id],
		}
		if until, ok := failing[id]; ok {
			v.Failing = "failing"
			if until != "" {
				v.Failing = "paused after failures until " + until
			}
		}
		out = append(out, v)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Enable != out[j].Enable {
			return out[i].Enable
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	writeJSON(w, http.StatusOK, map[string]any{"indexers": out, "flaresolverr": s.stack.flareSolverr != ""})
}

// Prowlarr's list of every site it knows, kept a while: it's a few MB.
var catalogCache struct {
	sync.Mutex
	list []map[string]any
	at   time.Time
}

func (s *server) indexerSchemas() ([]map[string]any, error) {
	catalogCache.Lock()
	defer catalogCache.Unlock()
	if catalogCache.list != nil && time.Since(catalogCache.at) < 6*time.Hour {
		return catalogCache.list, nil
	}
	var list []map[string]any
	if err := s.prowlarrDo("GET", "/api/v1/indexer/schema", nil, &list); err != nil {
		return nil, err
	}
	catalogCache.list, catalogCache.at = list, time.Now()
	return list, nil
}

func (s *server) schemaFor(definition string) (map[string]any, error) {
	list, err := s.indexerSchemas()
	if err != nil {
		return nil, err
	}
	for _, x := range list {
		if strings.EqualFold(str(x, "definitionName"), definition) {
			// A deep copy: the cached one is shared.
			b, _ := json.Marshal(x)
			var c map[string]any
			json.Unmarshal(b, &c)
			return c, nil
		}
	}
	return nil, fmt.Errorf("Prowlarr doesn't know %q.", definition)
}

// GET /api/admin/indexers/catalog → {sites: [{definitionName, name, description, language, privacy, login, fields?}]}
// Torrent sites only; "login" when it needs an account, and then the fields to fill.
func (s *server) handleAdminCatalog(w http.ResponseWriter, r *http.Request) {
	list, err := s.indexerSchemas()
	if err != nil {
		apiError(w, http.StatusBadGateway, err.Error())
		return
	}
	type site struct {
		Definition  string      `json:"definitionName"`
		Name        string      `json:"name"`
		Description string      `json:"description,omitempty"`
		Language    string      `json:"language,omitempty"`
		Privacy     string      `json:"privacy"`
		Login       bool        `json:"login"`
		Fields      []fieldView `json:"fields,omitempty"`
	}
	out := []site{}
	for _, x := range list {
		if str(x, "protocol") != "torrent" {
			continue
		}
		login, fields := false, ownerFields(x)
		for _, f := range fields {
			if f.Secret || f.Name == "username" {
				login = true
			}
		}
		if !login {
			fields = nil
		}
		out = append(out, site{str(x, "definitionName"), str(x, "name"), str(x, "description"), str(x, "language"), str(x, "privacy"), login, fields})
	}
	sort.Slice(out, func(i, j int) bool { return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name) })
	writeJSON(w, http.StatusOK, map[string]any{"sites": out})
}

type indexerChange struct {
	Definition   string         `json:"definitionName"`
	Enable       *bool          `json:"enable"`
	FlareSolverr *bool          `json:"flaresolverr"`
	Fields       map[string]any `json:"fields"`
}

func (s *server) applyChange(obj map[string]any, in indexerChange) error {
	if in.Enable != nil {
		obj["enable"] = *in.Enable
	}
	for name, v := range in.Fields {
		if sv, ok := v.(string); ok && sv == "" {
			continue // a blank secret keeps the one that's set
		}
		if !setField(obj, name, v) {
			return fmt.Errorf("%s has no setting %q.", str(obj, "name"), name)
		}
	}
	if in.FlareSolverr != nil {
		tag, err := s.flareTag(*in.FlareSolverr)
		if err != nil {
			return err
		}
		if tag >= 0 {
			setTag(obj, tag, *in.FlareSolverr)
		}
	}
	return nil
}

var cloudflare = regexp.MustCompile(`(?i)cloudflare`)

// POST /api/admin/indexers {definitionName, fields?, flaresolverr?} → the new indexerView.
// Prowlarr tries the site first; one behind Cloudflare is tried again through FlareSolverr.
func (s *server) handleAdminAddIndexer(w http.ResponseWriter, r *http.Request) {
	var in indexerChange
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&in) != nil || in.Definition == "" {
		apiError(w, http.StatusBadRequest, "Say which site to add.")
		return
	}
	id, err := s.addIndexer(in, false)
	if err != nil {
		apiError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"id": id})
}

func (s *server) addIndexer(in indexerChange, force bool) (int, error) {
	obj, err := s.schemaFor(in.Definition)
	if err != nil {
		return 0, err
	}
	var profiles []struct {
		ID int `json:"id"`
	}
	if err := s.prowlarrDo("GET", "/api/v1/appprofile", nil, &profiles); err != nil {
		return 0, err
	}
	if len(profiles) > 0 {
		obj["appProfileId"] = profiles[0].ID
	}
	obj["enable"], obj["priority"] = true, 25
	if err := s.applyChange(obj, in); err != nil {
		return 0, err
	}
	// Prowlarr saves a Cloudflare-fronted site without complaint and fails its searches later,
	// so it's tried first, and goes through FlareSolverr when Cloudflare stands in the way.
	if s.stack.flareSolverr != "" && in.FlareSolverr == nil {
		if err := s.prowlarrDo("POST", "/api/v1/indexer/test", obj, nil); err != nil && cloudflare.MatchString(err.Error()) {
			on := true
			in.FlareSolverr = &on
			if e := s.applyChange(obj, in); e != nil {
				return 0, e
			}
		}
	}
	path := "/api/v1/indexer"
	if force {
		path += "?forceSave=true"
	}
	var made struct {
		ID int `json:"id"`
	}
	if err := s.prowlarrDo("POST", path, obj, &made); err != nil {
		return 0, err
	}
	log.Printf("Prowlarr: added %s", str(obj, "name"))
	return made.ID, nil
}

var indexerPath = regexp.MustCompile(`^/api/admin/indexers/(\d+)(/test)?$`)

// PUT /api/admin/indexers/{id} {enable?, flaresolverr?, fields?}
// POST /api/admin/indexers/{id}/test
// DELETE /api/admin/indexers/{id}
func (s *server) handleAdminIndexer(w http.ResponseWriter, r *http.Request) {
	m := indexerPath.FindStringSubmatch(r.URL.Path)
	if m == nil {
		http.NotFound(w, r)
		return
	}
	id := m[1]
	if r.Method == http.MethodDelete && m[2] == "" {
		if err := s.prowlarrDo("DELETE", "/api/v1/indexer/"+id, nil, nil); err != nil {
			apiError(w, http.StatusBadGateway, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
		return
	}
	var obj map[string]any
	if err := s.prowlarrDo("GET", "/api/v1/indexer/"+id, nil, &obj); err != nil {
		apiError(w, http.StatusBadGateway, err.Error())
		return
	}
	switch {
	case r.Method == http.MethodPost && m[2] != "":
		if err := s.prowlarrDo("POST", "/api/v1/indexer/test", obj, nil); err != nil {
			writeJSON(w, http.StatusOK, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})
	case r.Method == http.MethodPut && m[2] == "":
		var in indexerChange
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&in) != nil {
			apiError(w, http.StatusBadRequest, "Send the change as JSON.")
			return
		}
		if err := s.applyChange(obj, in); err != nil {
			apiError(w, http.StatusBadRequest, err.Error())
			return
		}
		// Switching a site off never needs it to answer first.
		path := "/api/v1/indexer/" + id
		if in.Enable != nil && !*in.Enable {
			path += "?forceSave=true"
		}
		if err := s.prowlarrDo("PUT", path, obj, nil); err != nil {
			apiError(w, http.StatusBadGateway, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
	default:
		apiError(w, http.StatusMethodNotAllowed, "Not a method this takes.")
	}
}

// defaultIndexers are what a new install starts with: public sites that answered from a home
// network in Europe in December 2026, plus Cloudflare-fronted ones through FlareSolverr.
var defaultIndexers = []string{
	"Knaben", "yts", "limetorrents", "magnetdownload", "TorrentsCSV", "SubsPlease", "nekobt",
	"1337x", "eztv", "kickasstorrents-to", "torrentdownloads",
}

// POST /api/admin/setup {defaults?: bool, import?: {prowlarrURL, prowlarrKey, torrServerURL}}
// → {added: [name], skipped: [name], failed: {name: error}, torrServer: n}
// Fills a new install: indexers copied from another Prowlarr (and TorrServer's settings from
// another TorrServer), or the default list. Sites it already has are left alone.
func (s *server) handleAdminSetup(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Defaults bool `json:"defaults"`
		Import   *struct {
			ProwlarrURL   string `json:"prowlarrURL"`
			ProwlarrKey   string `json:"prowlarrKey"`
			TorrServerURL string `json:"torrServerURL"`
		} `json:"import"`
	}
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&in) != nil {
		apiError(w, http.StatusBadRequest, "Send what to set up as JSON.")
		return
	}
	var have []map[string]any
	if err := s.prowlarrDo("GET", "/api/v1/indexer", nil, &have); err != nil {
		apiError(w, http.StatusBadGateway, err.Error())
		return
	}
	exists := map[string]bool{}
	for _, ix := range have {
		exists[strings.ToLower(str(ix, "definitionName"))] = true
	}
	added, skipped, failed := []string{}, []string{}, map[string]string{}
	add := func(change indexerChange, name string, force bool) {
		if exists[strings.ToLower(change.Definition)] {
			skipped = append(skipped, name)
			return
		}
		if _, err := s.addIndexer(change, force); err != nil {
			failed[name] = err.Error()
			return
		}
		exists[strings.ToLower(change.Definition)] = true
		added = append(added, name)
	}
	torr := 0
	if imp := in.Import; imp != nil {
		if imp.ProwlarrURL != "" {
			var theirs []map[string]any
			from := baseURL(imp.ProwlarrURL)
			if err := getJSON(slowHTTP, from+"/api/v1/indexer", map[string]string{"X-Api-Key": imp.ProwlarrKey}, &theirs); err != nil {
				apiError(w, http.StatusBadGateway, "The other Prowlarr: "+err.Error())
				return
			}
			for _, ix := range theirs {
				on := ix["enable"] == true
				change := indexerChange{Definition: str(ix, "definitionName"), Enable: &on, Fields: map[string]any{}}
				for _, f := range ownerFields(ix) {
					if raw := fieldValue(ix, f.Name); raw != nil && raw != "" {
						change.Fields[f.Name] = raw
					}
				}
				// Saved even when it doesn't answer today: it was on the old list for a reason.
				add(change, str(ix, "name"), true)
			}
		}
		if imp.TorrServerURL != "" && s.stack.torrServer != "" {
			theirs, err := torrSettingsAt(baseURL(imp.TorrServerURL))
			if err != nil {
				apiError(w, http.StatusBadGateway, "The other TorrServer: "+err.Error())
				return
			}
			cur, err := s.torrSettings()
			if err != nil {
				apiError(w, http.StatusBadGateway, "TorrServer: "+err.Error())
				return
			}
			for k, v := range theirs {
				if torrEditable[k] && fmt.Sprint(cur[k]) != fmt.Sprint(v) {
					cur[k] = v
					torr++
				}
			}
			if torr > 0 {
				if err := s.torrSetSettings(cur); err != nil {
					apiError(w, http.StatusBadGateway, err.Error())
					return
				}
			}
		}
	}
	if in.Defaults {
		for _, def := range defaultIndexers {
			add(indexerChange{Definition: def}, def, false)
		}
	}
	log.Printf("setup: added %d indexers, %d failed, %d TorrServer settings", len(added), len(failed), torr)
	writeJSON(w, http.StatusOK, map[string]any{"added": added, "skipped": skipped, "failed": failed, "torrServer": torr})
}

func fieldValue(obj map[string]any, name string) any {
	fields, _ := obj["fields"].([]any)
	for _, f := range fields {
		if m, ok := f.(map[string]any); ok && m["name"] == name {
			return m["value"]
		}
	}
	return nil
}

// endregion
