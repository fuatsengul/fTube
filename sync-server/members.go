package main

// Family members' own sign-ins.
//
// The household token (FTUBE_SYNC_TOKEN) is the owner's: the TVs and the owner's browsers use it,
// and it can do everything. A family member is signed in to one profile on their own phone or
// computer by a one-time link, which the Family page also shows as a QR code. Redeeming it gives
// that device a token of its own, which:
//   - reads and writes only its profile's history, lists, marks and screen time, plus the
//     household's movie and show lists (read-only for a kid);
//   - never sees the household settings, which hold the API keys, and can't change profiles,
//     family rules or settings, or forget a TV;
//   - plays on the TVs as its own profile only;
//   - stops working when the owner signs it out, or when its profile is deleted.

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"rsc.io/qr"
)

const (
	inviteTTL     = 24 * time.Hour
	lastSeenEvery = 10 * time.Minute // how often a member's last-seen time is written to disk
)

type member struct {
	ID       string `json:"id"`
	Profile  string `json:"profile"`
	Name     string `json:"name"`               // the device, as its browser describes itself
	TokenSHA string `json:"tokenSha,omitempty"` // SHA-256 of the token: the token itself is never stored
	Created  int64  `json:"created"`
	LastSeen int64  `json:"lastSeen"`
}

type invite struct {
	CodeSHA string `json:"codeSha"`
	Profile string `json:"profile"`
	Expires int64  `json:"expires"`
}

// Members keeps the member sign-ins and the links not yet used, in members.json.
type Members struct {
	mu      sync.Mutex
	path    string
	members []*member
	invites []*invite
	saved   time.Time
}

func OpenMembers(dir string) *Members {
	m := &Members{path: filepath.Join(dir, "members.json")}
	if data, err := os.ReadFile(m.path); err == nil {
		var f struct {
			Members []*member `json:"members"`
			Invites []*invite `json:"invites"`
		}
		if err := json.Unmarshal(data, &f); err != nil {
			log.Printf("members.json: %v", err)
		}
		m.members, m.invites = f.Members, f.Invites
	}
	return m
}

func (m *Members) saveLocked() {
	now := time.Now().UnixMilli()
	live := m.invites[:0]
	for _, in := range m.invites {
		if in.Expires > now {
			live = append(live, in)
		}
	}
	m.invites = live
	data, err := json.MarshalIndent(map[string]any{"members": m.members, "invites": m.invites}, "", " ")
	if err != nil {
		return
	}
	tmp := m.path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil || os.Rename(tmp, m.path) != nil {
		log.Printf("save members: %v", err)
	}
	m.saved = time.Now()
}

func randomToken(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

func sha(s string) string {
	h := sha256.Sum256([]byte(s))
	return hex.EncodeToString(h[:])
}

// Invite makes a one-time sign-in code for a profile.
func (m *Members) Invite(profile string) (code string, expires int64) {
	code = randomToken(16)
	expires = time.Now().Add(inviteTTL).UnixMilli()
	m.mu.Lock()
	defer m.mu.Unlock()
	m.invites = append(m.invites, &invite{CodeSHA: sha(code), Profile: profile, Expires: expires})
	m.saveLocked()
	return code, expires
}

var errInvite = errors.New("this sign-in link has expired or was already used: ask for a new one")

// Redeem uses up a code and signs a device in: the token is returned once and only its hash kept.
func (m *Members) Redeem(code, name string) (string, *member, error) {
	h := sha(code)
	now := time.Now().UnixMilli()
	m.mu.Lock()
	defer m.mu.Unlock()
	for i, in := range m.invites {
		if subtle.ConstantTimeCompare([]byte(in.CodeSHA), []byte(h)) != 1 {
			continue
		}
		m.invites = append(m.invites[:i], m.invites[i+1:]...)
		if in.Expires <= now {
			m.saveLocked()
			return "", nil, errInvite
		}
		token := randomToken(32)
		mem := &member{ID: randomToken(9), Profile: in.Profile, Name: name, TokenSHA: sha(token), Created: now, LastSeen: now}
		m.members = append(m.members, mem)
		m.saveLocked()
		return token, mem, nil
	}
	return "", nil, errInvite
}

// Lookup finds the member a token belongs to, noting that it was seen.
func (m *Members) Lookup(token string) *member {
	if token == "" {
		return nil
	}
	h := sha(token)
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, mem := range m.members {
		if subtle.ConstantTimeCompare([]byte(mem.TokenSHA), []byte(h)) == 1 {
			mem.LastSeen = time.Now().UnixMilli()
			if time.Since(m.saved) > lastSeenEvery {
				m.saveLocked()
			}
			c := *mem
			return &c
		}
	}
	return nil
}

func (m *Members) List() ([]member, []invite) {
	m.mu.Lock()
	defer m.mu.Unlock()
	now := time.Now().UnixMilli()
	members := []member{}
	for _, mem := range m.members {
		c := *mem
		c.TokenSHA = ""
		members = append(members, c)
	}
	sort.Slice(members, func(i, j int) bool { return members[i].LastSeen > members[j].LastSeen })
	invites := []invite{}
	for _, in := range m.invites {
		if in.Expires > now {
			invites = append(invites, invite{Profile: in.Profile, Expires: in.Expires})
		}
	}
	return members, invites
}

// Revoke signs a member's device out; with a profile instead, every device of that profile and
// its unused links.
func (m *Members) Revoke(id, profile string) int {
	m.mu.Lock()
	defer m.mu.Unlock()
	n := 0
	keep := m.members[:0]
	for _, mem := range m.members {
		if (id != "" && mem.ID == id) || (profile != "" && mem.Profile == profile) {
			n++
			continue
		}
		keep = append(keep, mem)
	}
	m.members = keep
	if profile != "" {
		live := m.invites[:0]
		for _, in := range m.invites {
			if in.Profile != profile {
				live = append(live, in)
			}
		}
		m.invites = live
	}
	m.saveLocked()
	return n
}

// region Who's asking

// caller is who made a request: the owner (the household token) or a signed-in member.
type caller struct {
	owner  bool
	member *member
	child  bool // the member's profile is a kid's
}

func (s *server) caller(r *http.Request) *caller {
	if s.token == "" {
		return &caller{owner: true}
	}
	return s.callerFor(strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer "))
}

func (s *server) callerFor(token string) *caller {
	if token == "" {
		return nil
	}
	if subtle.ConstantTimeCompare([]byte(token), []byte(s.token)) == 1 {
		return &caller{owner: true}
	}
	if s.members == nil {
		return nil
	}
	mem := s.members.Lookup(token)
	if mem == nil {
		return nil
	}
	p := s.store.Get("profile", mem.Profile)
	if p == nil {
		return nil // the profile was deleted
	}
	var v struct {
		Kind string `json:"kind"`
	}
	json.Unmarshal(p.Value, &v)
	return &caller{member: mem, child: v.Kind == "CHILD"}
}

func (s *server) requireOwner(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c := s.caller(r)
		if c == nil {
			apiError(w, http.StatusUnauthorized, "Wrong or missing token.")
			return
		}
		if !c.owner {
			apiError(w, http.StatusForbidden, "Only the household's owner can do that.")
			return
		}
		h(w, r)
	}
}

// Per-profile namespaces: keys are "<profile>" or "<profile>/…".
var profileNS = map[string]bool{
	"history": true, "resume": true, "saved": true, "liked": true, "followed": true, "searches": true,
	"torrentSearches": true, "blockedVideo": true, "blockedChannel": true, "screenUsed": true, "mediaWatched": true,
}

// The household settings a member's browser may see: none of them hold a key or address.
var memberSettings = map[string]bool{"subtitleLanguages": true}

func ownsKey(profile, key string) bool {
	return key == profile || strings.HasPrefix(key, profile+"/")
}

func (c *caller) canRead(r *Record) bool {
	switch {
	case c.owner:
		return true
	case r.NS == "setting":
		return memberSettings[r.Key]
	case profileNS[r.NS]:
		return ownsKey(c.member.Profile, r.Key)
	}
	return true // profiles, family rules, approved channels, the movie and show lists
}

func (c *caller) canWrite(r *Record) bool {
	switch {
	case c.owner:
		return true
	case profileNS[r.NS]:
		return ownsKey(c.member.Profile, r.Key)
	case r.NS == "movie" || r.NS == "show":
		return !c.child
	}
	return false
}

// endregion

// region Endpoints

// GET /api/me → {role: "owner"|"member", profile?, device?}
func (s *server) handleMe(w http.ResponseWriter, r *http.Request) {
	c := s.caller(r)
	if c.owner {
		writeJSON(w, http.StatusOK, map[string]any{"role": "owner"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"role": "member", "profile": c.member.Profile, "device": c.member.Name, "id": c.member.ID})
}

// POST /api/signin {code, device} → {token, profile}. No token needed: the code is the proof.
func (s *server) handleSignIn(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		apiError(w, http.StatusMethodNotAllowed, "POST only")
		return
	}
	var in struct {
		Code   string `json:"code"`
		Device string `json:"device"`
	}
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&in) != nil || in.Code == "" || len(in.Code) > 64 {
		apiError(w, http.StatusBadRequest, "No sign-in code.")
		return
	}
	token, mem, err := s.members.Redeem(in.Code, trim(in.Device, 60))
	if err == nil && s.store.Get("profile", mem.Profile) == nil {
		s.members.Revoke(mem.ID, "")
		err = errors.New("that profile no longer exists")
	}
	if err != nil {
		apiError(w, http.StatusGone, err.Error())
		return
	}
	log.Printf("signed in: %s on %q", mem.Profile, mem.Name)
	writeJSON(w, http.StatusOK, map[string]string{"token": token, "profile": mem.Profile})
}

// GET    /api/members                 → {members, invites}
// POST   /api/members/invite {profile, origin} → {code, url, expires, qr: {size, modules}}
// DELETE /api/members/<id>  or  /api/members?profile=<id>
func (s *server) handleMembers(w http.ResponseWriter, r *http.Request) {
	rest := strings.Trim(strings.TrimPrefix(r.URL.Path, "/api/members"), "/")
	switch {
	case r.Method == http.MethodGet && rest == "":
		members, invites := s.members.List()
		writeJSON(w, http.StatusOK, map[string]any{"members": members, "invites": invites})
	case r.Method == http.MethodPost && rest == "invite":
		var in struct {
			Profile string `json:"profile"`
			Origin  string `json:"origin"`
		}
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&in) != nil || s.store.Get("profile", in.Profile) == nil {
			apiError(w, http.StatusBadRequest, "No such profile.")
			return
		}
		u, err := url.Parse(in.Origin)
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
			apiError(w, http.StatusBadRequest, "Bad address.")
			return
		}
		code, expires := s.members.Invite(in.Profile)
		link := u.Scheme + "://" + u.Host + "/#signin=" + code
		writeJSON(w, http.StatusOK, map[string]any{"code": code, "url": link, "expires": expires, "qr": qrModules(link)})
	case r.Method == http.MethodDelete && rest == "" && r.URL.Query().Get("profile") != "":
		writeJSON(w, http.StatusOK, map[string]int{"revoked": s.members.Revoke("", r.URL.Query().Get("profile"))})
	case r.Method == http.MethodDelete && rest != "":
		writeJSON(w, http.StatusOK, map[string]int{"revoked": s.members.Revoke(rest, "")})
	default:
		apiError(w, http.StatusNotFound, "Unknown action.")
	}
}

// qrModules is the QR code for text as rows of "0" and "1", for the page to draw: no quiet zone.
func qrModules(text string) map[string]any {
	code, err := qr.Encode(text, qr.M)
	if err != nil {
		return nil
	}
	var b strings.Builder
	for y := 0; y < code.Size; y++ {
		for x := 0; x < code.Size; x++ {
			if code.Black(x, y) {
				b.WriteByte('1')
			} else {
				b.WriteByte('0')
			}
		}
	}
	return map[string]any{"size": code.Size, "modules": b.String()}
}

// endregion
