// ftube-sync keeps fTube's profiles, libraries and kids' screen time in step across the TVs in
// a house. Each TV pushes what changed and pulls what the others changed; see README.md for the
// protocol.
package main

import (
	"context"
	"embed"
	"encoding/json"
	"errors"
	"flag"
	"io/fs"
	"log"
	"mime"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

const (
	maxBody   = 32 << 20
	pageLimit = 2000
)

type syncRequest struct {
	Device  string    `json:"device"`
	Since   int64     `json:"since"`
	Changes []*Record `json:"changes"`
}

type syncResponse struct {
	// Seq is the cursor to send as `since` next time: the last record returned, or the store's
	// latest when nothing more is pending.
	Seq       int64     `json:"seq"`
	Now       int64     `json:"now"` // server clock, ms, so devices can correct their own
	Accepted  int       `json:"accepted"`
	Changes   []*Record `json:"changes"`
	More      bool      `json:"more"`
	Conflicts []*Record `json:"conflicts,omitempty"`
}

//go:embed web
var webFiles embed.FS

type server struct {
	store   *Store
	devices *Devices
	members *Members
	token   string
	dir     string // the data directory
	stack   stack  // the services this server fronts in the all-in-one install (stack.go)
}

// authorized is any caller: the owner's token or a family member's (see members.go).
func (s *server) authorized(r *http.Request) bool { return s.caller(r) != nil }

func (s *server) handleSync(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return
	}
	who := s.caller(r)
	if who == nil {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	var req syncRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody)).Decode(&req); err != nil {
		http.Error(w, "bad request: "+err.Error(), http.StatusBadRequest)
		return
	}
	if req.Device == "" || len(req.Device) > 64 {
		http.Error(w, "device missing", http.StatusBadRequest)
		return
	}
	if !who.owner {
		// A member's device only changes its own profile's records; anything else is dropped
		// rather than refused, so one stray change can't wedge its queue.
		kept := req.Changes[:0]
		for _, c := range req.Changes {
			if c != nil && who.canWrite(c) {
				kept = append(kept, c)
			}
		}
		if n := len(req.Changes) - len(kept); n > 0 {
			log.Printf("sync %s: dropped %d changes a member may not make", req.Device, n)
		}
		req.Changes = kept
	}
	accepted, err := s.store.Apply(req.Changes, req.Device)
	if err != nil {
		log.Printf("sync from %s: %v", req.Device, err)
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	// A client may have skipped a remote value while a local edit was pending. If that
	// edit loses, return the winning record even if the cursor has already passed it.
	var conflicts []*Record
	if accepted < len(req.Changes) {
		conflicts = s.store.pastWinners(req.Changes, req.Since)
	}
	changes, more, latest := s.store.Since(req.Since, pageLimit)
	cursor := latest
	if more {
		cursor = changes[len(changes)-1].Seq
	}
	if !who.owner {
		visible := []*Record{}
		for _, c := range changes {
			if who.canRead(c) {
				visible = append(visible, c)
			}
		}
		changes = visible
	}
	if changes == nil {
		changes = []*Record{}
	}
	if accepted > 0 || len(changes) > 0 {
		log.Printf("sync %s: since %d, took %d/%d, sent %d", req.Device, req.Since, accepted, len(req.Changes), len(changes))
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(syncResponse{
		Seq: cursor, Now: time.Now().UnixMilli(), Accepted: accepted, Changes: changes, More: more, Conflicts: conflicts,
	})
}

func (s *server) handleStatus(w http.ResponseWriter, r *http.Request) {
	records, seq := s.store.Stats()
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]any{
		"service": "ftube-sync", "records": records, "seq": seq, "now": time.Now().UnixMilli(),
		"auth": s.token != "",
	})
}

func main() {
	addr := flag.String("addr", envOr("FTUBE_SYNC_ADDR", ":3100"), "listen address")
	dir := flag.String("data", envOr("FTUBE_SYNC_DATA", "./data"), "data directory")
	webDir := flag.String("web", "", "serve the web UI from this directory instead of the built-in copy (development)")
	flag.Parse()

	store, err := OpenStore(*dir)
	if err != nil {
		log.Fatalf("open store: %v", err)
	}
	srv := &server{store: store, devices: OpenDevices(*dir), members: OpenMembers(*dir), token: os.Getenv("FTUBE_SYNC_TOKEN"), dir: *dir, stack: loadStack()}
	if srv.token == "" {
		log.Print("warning: FTUBE_SYNC_TOKEN is not set; anyone on the network can read and write")
	}
	if os.Getenv("FTUBE_SYNC_NO_IMDB") == "" {
		imdb.start(*dir)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/v1/sync", srv.handleSync)
	mux.HandleFunc("/v1/status", srv.handleStatus)
	mux.HandleFunc("/v1/commands", srv.requireOwner(srv.handleCommands))
	mux.HandleFunc("/v1/nowplaying", srv.requireOwner(srv.handleNowPlaying))
	// Family members' own sign-ins (members.go).
	mux.HandleFunc("/api/me", srv.requireAuth(srv.handleMe))
	mux.HandleFunc("/api/signin", srv.handleSignIn)
	mux.HandleFunc("/api/watched", srv.requireAuth(srv.handleWatched))
	mux.HandleFunc("/api/members", srv.requireOwner(srv.handleMembers))
	mux.HandleFunc("/api/members/", srv.requireOwner(srv.handleMembers))
	mux.HandleFunc("/api/youtube/search", srv.requireAuth(srv.handleYouTubeSearch))
	mux.HandleFunc("/api/youtube/channel", srv.requireAuth(srv.handleYouTubeChannel))
	mux.HandleFunc("/api/youtube/video", srv.requireAuth(srv.handleYouTubeVideo))
	mux.HandleFunc("/api/torrents/search", srv.requireAuth(srv.handleTorrentSearch))
	mux.HandleFunc("/api/torrents/resolve", srv.requireAuth(srv.handleTorrentResolve))
	mux.HandleFunc("/api/tmdb/", srv.requireAuth(srv.handleTMDb))
	mux.HandleFunc("/api/devices", srv.requireAuth(srv.handleDevices))
	mux.HandleFunc("/api/devices/", srv.requireAuth(srv.handleDevice))
	// Watching in the browser. The <video> element can't send a header, so these also take the
	// token from a cookie — for reading only, which keeps the cookie useless for forging changes.
	mux.HandleFunc("/api/watch/yt/", srv.requireMediaAuth(srv.handleWatchYouTube))
	mux.HandleFunc("/api/torrent/stream/", srv.requireMediaAuth(srv.handleTorrentStream))
	mux.HandleFunc("/api/torrent/open", srv.requireAuth(srv.handleTorrentOpen))
	mux.HandleFunc("/api/torrent/media/", srv.requireAuth(srv.handleTorrentMedia))
	mux.HandleFunc("/api/torrent/hls/", srv.requireMediaAuth(srv.handleTorrentHLS))
	mux.HandleFunc("/api/torrent/thumb/", srv.requireMediaAuth(srv.handleTorrentThumb))
	mux.HandleFunc("/api/torrent/progress/", srv.requireAuth(srv.handleTorrentProgress))
	mux.HandleFunc("/api/torrent/active", srv.requireAuth(srv.handleTorrentActive))
	// Browsing films and series by IMDb's ratings.
	mux.HandleFunc("/api/discover", srv.requireAuth(srv.handleDiscover))
	mux.HandleFunc("/api/imdb", srv.requireAuth(srv.handleIMDbRatings))
	mux.HandleFunc("GET /api/ratings", srv.requireAuth(srv.handleRatings))
	// Subtitle files are read by <track> elements too; adding one needs the header.
	mux.HandleFunc("GET /api/admin/status", srv.requireOwner(srv.handleAdminStatus))
	mux.HandleFunc("/api/admin/torrserver", srv.requireOwner(srv.handleAdminTorrServer))
	mux.HandleFunc("GET /api/admin/indexers", srv.requireOwner(srv.handleAdminIndexers))
	mux.HandleFunc("POST /api/admin/indexers", srv.requireOwner(srv.handleAdminAddIndexer))
	mux.HandleFunc("GET /api/admin/indexers/catalog", srv.requireOwner(srv.handleAdminCatalog))
	mux.HandleFunc("/api/admin/indexers/", srv.requireOwner(srv.handleAdminIndexer))
	mux.HandleFunc("POST /api/admin/setup", srv.requireOwner(srv.handleAdminSetup))
	srv.mountStack(mux)

	mux.HandleFunc("/api/subtitles/search", srv.requireAuth(srv.handleSubtitleSearch))
	mux.HandleFunc("/api/subtitles", srv.requireAuth(srv.handleSubtitles))
	mux.HandleFunc("/api/subtitles/", srv.requireMediaAuth(srv.handleSubtitles))
	// The web UI: static files, no secrets in them; it asks for the token itself.
	web, _ := fs.Sub(webFiles, "web")
	if *webDir != "" {
		web = os.DirFS(*webDir)
	}
	// The image has no mime.types, and Go's own table lacks the web app manifest.
	_ = mime.AddExtensionType(".webmanifest", "application/manifest+json")
	static := http.FileServer(http.FS(web))
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-cache")
		static.ServeHTTP(w, r)
	})
	httpServer := &http.Server{Addr: *addr, Handler: mux, ReadHeaderTimeout: 10 * time.Second}

	if srv.stack.enabled() {
		srv.bootstrap()
	}
	go func() {
		records, seq := store.Stats()
		log.Printf("ftube-sync on %s, data in %s: %d records, seq %d", *addr, *dir, records, seq)
		if err := httpServer.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("listen: %v", err)
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGINT, syscall.SIGTERM)
	<-stop
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	httpServer.Shutdown(ctx)
	if err := store.Close(); err != nil {
		log.Printf("close: %v", err)
	}
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
