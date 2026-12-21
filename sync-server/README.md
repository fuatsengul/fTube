# ftube-sync

A small server that keeps the TVs in a house in step. Every fTube install pointed at it shares:

- profiles (with PINs), the kids' approved channels and the "kids may search" switch
- each profile's history, resume points, saved and liked videos, followed and blocked
  channels, hidden videos and recent searches
- kids' screen time: the daily limit, and minutes used today across all TVs, so 45 minutes
  means 45 minutes in total, not 45 per TV
- household settings: the Invidious, TorrServer and Prowlarr addresses, the API keys and
  OpenSubtitles login, subtitle languages and SponsorBlock choices. Picture, codec and
  "Send from Phone" stay per TV.

<p align="center">
  <img src="../docs/screenshots/web-home.jpg" alt="The web app" width="49%">
  <img src="../docs/screenshots/web-remote.jpg" alt="Remote control for a TV" width="49%">
</p>

It also serves a **web page for the household** at `http://<host>:3100`: search YouTube,
movies and shows (TMDb) and torrents (Prowlarr), keep a list of movies and shows to watch,
browse each profile's history, half-watched videos and saved videos, manage profiles, kids'
limits and approved channels, edit the household settings, and **play anything on a TV**.
It also **plays videos itself** — YouTube and torrents, in the browser — and hands over to a TV
mid-video, or the other way round: both write the same history and resume points.
Sign in with the sync token, or open `http://<host>:3100/#token=<token>` once on a phone.
On an iPhone, "Add to Home Screen" makes it an app of its own (full screen, its own icon).

On movie pages, **Watch trailer** plays a linked YouTube trailer locally through Invidious.
**Find trailers** or **More trailers** lets adults choose a search result. Trailer plays
stay out of history and Continue Watching. Movie and show pages label IMDb scores and show
the first available certification from Sweden, the US or the UK. For Rotten Tomatoes
critics' scores, the owner can add a personal [MDBList API key](https://docs.mdblist.com/docs/api)
in **Settings → Keys** or on the TV in **Options → Ratings**. The server sends the title type
and TMDb ID when fetching scores for a details page. No key means no MDBList requests.

The server is one static Go binary. Its data is a JSON snapshot plus an append-only journal in
one directory; a household's worth is a few MB.

## Running it: everything in one install

The server can run everything else fTube needs, behind it:

| Service | What for | Reached |
| --- | --- | --- |
| [Invidious](https://invidious.io) + its companion and Postgres | YouTube | `/api/v1/…`, `/videoplayback`, `/companion/…` |
| [TorrServer](https://github.com/YouROK/TorrServer) | torrent streaming | `/ts/…` |
| [Prowlarr](https://prowlarr.com) | torrent search | `/prowlarr/…` (searches and downloads only) |
| [FlareSolverr](https://github.com/FlareSolverr/FlareSolverr) | sites behind Cloudflare | inside only |

Only port 3100 (and TorrServer's BitTorrent port, 6881) is open to the network. The services'
own web pages can't be reached: the server passes on just the calls the TVs make, and the
**Settings** page of the web app runs them: each service's health, the torrent sites (switch
on and off, log in, route through FlareSolverr, test, remove, add from Prowlarr's list of
about 500) and TorrServer's cache. The server also points every TV at itself through the
household settings, so TVs switch over without being touched.

On the machine that will host it (Linux with Docker and git):

```sh
git clone https://github.com/fuatsengul/fTube.git
fTube/sync-server/stack/install.sh --language tr     # the language asked of YouTube; default en
```

That writes `~/ftube/.env` with fresh keys (never printed), builds Invidious and its companion
from source with fTube's patches (`stack/invidious/`: titles as their authors wrote them and
non-English dates; `stack/companion/`: playback fixes not yet released upstream), builds the
server, starts it all and adds a set of public torrent sites. Running it again updates
everything and keeps the data and keys. Options are listed at the top of
[`stack/install.sh`](stack/install.sh); among them:

- `--import-prowlarr URL KEY` and `--import-torrserver URL` copy the sites and cache settings
  of a Prowlarr and TorrServer you already run (`deploy.sh --import` takes them from
  `~/.ftube/provision.env`).
- `--also-port 3000` answers on a second port too, for TVs still set to an older Invidious at
  the same address.

From a checkout on another machine, `deploy.sh` copies `sync-server` to the host and runs the
installer there, into `~/ftube-sync`:

```sh
sync-server/deploy.sh root@192.168.1.118 --import   # or put the host in sync-server/host.txt
```

If `~/.ftube/provision.env` exists, the server's address, token and service addresses are
written into it, and `android/scripts/provision.sh` passes them to each TV. Nothing secret is
printed.

Memory: about 1.2 GB for everything at rest (FlareSolverr's browser and Prowlarr are the
largest); the server itself is capped at 256 MB, which leaves room for ffmpeg.

Back up by copying `data/`, `prowlarr/` and `.env`. Stop the containers first, or copy
`snapshot.json` and `journal.jsonl` together.

### The server alone

With Invidious, Prowlarr and TorrServer running elsewhere, the server alone is
`docker compose up -d` in `sync-server` (the `docker-compose.yml` there; put `FTUBE_SYNC_TOKEN`
in `.env`), or without Docker: `FTUBE_SYNC_TOKEN=… ./ftube-sync -addr :3100 -data ./data`.
Their addresses then go in **Settings → Servers**.

## Connecting the TVs

Both apps sync once they have the server's address and token (Options → Sync Across TVs).
`deploy.sh` saves both into `~/.ftube/provision.env`; from there:

- Android TV: `android/scripts/provision.sh [tv-ip]`
- Apple TV: `scripts/deploy.sh --provision` (installs, then launches with the settings and
  names the TV after its name in Xcode)

When a TV joins, what the server already has wins; the TV only adds what's missing.

## Bringing over the Apple TV's older data

Before the tvOS app synced, its data was copied over with an import script. To do that for
another Apple TV, download its container in Xcode (Devices → fTube → Download Container…),
then run:

```sh
python3 -I sync-server/import-tvos.py \
  "…/AppData/Library/Preferences/com.futube.app.plist" http://192.168.1.118:3100
```

Imported data never overrides a change made on a TV, so running it again later is safe. Run
it again to bring across newer Apple TV watches.

## Protocol

Everything is a **record**: `{ns, key, value, deleted, updatedAt, device, seq}`.

| ns | key | value |
|---|---|---|
| `profile` | profile id | `{id, name, kind, colorIndex, symbol, pin?}` |
| `approved` | channel id | `{channel}` |
| `family` | `childSearchEnabled` | `{value}` |
| `setting` | setting name, e.g. `prowlarrURL` | the value |
| `history` | `profile/videoId` | `{video, watchedAt}` (video carries up to 8 related) |
| `resume` | `profile/videoId` | `{seconds}` |
| `saved`, `liked` | `profile/videoId` | `{video}` |
| `followed`, `blockedChannel` | `profile/channelId` | `{channel}` |
| `blockedVideo` | `profile/videoId` | `{on: true}` |
| `searches`, `torrentSearches` | profile id | `{terms}` (whole list) |
| `screenLimit` | profile id | `{minutes}` |
| `screenUsed` | `profile/day/device` | `{seconds}`: that TV's own total that day |
| `screenReset` | `profile/day` | `{seconds}`: how much of the day's total a parent forgave |
| `movie`, `show` | TMDb id | `{tmdbId, title\|name, year, posterPath, backdropPath, overview, addedAt}`: the household's watch list |
| `mediaWatched` | `profile/movie:<id>` or `profile/tv:<id>:s<n>e<m>` | `{on: true}` |

The server doesn't look inside values. For each `(ns, key)` it keeps the record with the
latest `updatedAt` (ms, the client's clock corrected by the server's `now`). Only a strictly
newer record replaces the stored one: on a tie, the stored record stays. Deletions are
records with `deleted: true` and no value, so TVs that were off still hear about them. Each
accepted record gets the next `seq`.

One endpoint does everything:

```
POST /v1/sync            Authorization: Bearer <token>
{"device": "<install id>", "since": <seq>, "changes": [records…]}
→ {"seq": <cursor>, "now": <server ms>, "accepted": n, "changes": [records after since], "more": bool}
```

The server first applies `changes`, then returns up to 2000 records with `seq > since`, oldest
first. Next time, send the returned `seq` as `since`, and repeat while `more` is true.
`GET /v1/status` reports the record count and latest seq without a token.

If a local write loses to a record at or before the cursor, the response can include
`conflicts` containing the winning records, including deletions. This lets a client correct
a pending edit even if it already passed that record while pulling another page.

### Live updates

Google TV and the web page send the last known `syncSeq` on their existing long polls
(`/v1/commands` and `/api/devices`). A committed batch wakes those requests and the
response includes the current `syncSeq`. This is a hint to call `/v1/sync`. Only the sync
response advances the client's cursor. Clients without the parameter keep their original
polling behavior. Update the server first, then the Google TV apps. No migration is needed.

How the TVs use it:

- **Outbox.** Each local change is queued in a file-backed outbox and pushed on the next sync.
  Google TV batches changes for 350 ms, syncs when the app backgrounds and checks every
  20 s as a fallback. It also syncs before handling a play command. Pending local edits stay
  visible until the server responds.
- **Joining.** The first sync with a server pulls everything first. A fresh TV's untouched
  default profiles ("Profile 1", "Profile 2", "Kids", never used) are dropped. A local profile
  with the same name and kind as a family profile is merged into it. The TV then uploads what
  the server doesn't have, dated `1` so the server's copies always win.
- **Screen time** is a grow-only counter. Each TV only ever writes its own `screenUsed` record,
  so two TVs never overwrite each other. Used today = sum of all TVs' seconds − `screenReset`.

## Web page and Play on TV

The page in `web/` is built into the binary. It is a sync client itself (each browser has
its own device id, `web-…`): it reads and writes the same records as the TVs through
`/v1/sync`. The sync button in the header shows connection problems and retries on click.
Failed edits stay in memory while the tab is open. The page retries when connectivity returns
and checks every 15 s while visible. Keep the tab open until changes are synced.

Searches submitted on the web under YouTube and Torrents appear on Google TV under the
same profile and tab. Remove a term with × on the web or a long press on TV. Each list
keeps 20 terms. **History → In progress** shows all resumable items. Resetting playback
position only clears the resume point.

To work on the page without rebuilding, run `./ftube-sync -web ./web` to serve files from disk.
Run `go test ./...` for server tests and `node --test web_sync_test.mjs` for web client tests.

Searches go through the server so the API keys never reach the browser. All of these need
the Bearer token, and use the household settings (`setting/serverURL`, `prowlarrURL`,
`prowlarrAPIKey`, `tmdbAPIKey`):

```
GET  /api/youtube/search?q=&page=          Invidious search → {videos, channels}
GET  /api/youtube/channel?id=&continuation=  a channel and its videos
GET  /api/youtube/video?id=                 one video (for a pasted link)
GET  /api/torrents/search?q=&cat=movies|tv  Prowlarr releases, best seeded first → {releases, episode?, slow, failed}
                                            (see "Torrent search" below)
GET  /api/torrents/resolve?id=              {magnet, infoHash} for a release that came with `resolve`
                                            instead of a magnet (a .torrent download)
GET  /api/tmdb/<path>?query=&page=…         TMDb, read-only paths only
GET  /api/devices[?since=<version>]         TVs: {devices: [{id, name, model, lastSeen, online, playing?}], version, now};
                                            with since, waits up to 25 s for a change (the page's live list)
POST /api/devices/<id>/play                 {kind: "youtube"|"magnet", videoId|magnet, title?, profile?, startSeconds?, fileIndex?, media?}
POST /api/devices/<id>/control              {action: play|pause|toggle|seek|skip|stop, seconds?}  (seek: to, skip: by)
                                            {action: audio|subtitle|quality, track}  (an id from the TV's tracks)
                                            {action: delay, seconds}  (subtitle timing, absolute)
                                            {action: subtitle, fileId | upload, language?, label?}  (a file the TV fetches here)
                                            {action: volume, volume?: 0–100, muted?}
DELETE /api/devices/<id>                    forget a TV
GET  /api/discover?type=movie|tv&sort=&from=&to=&min=&genre=&votes=&page=
                                            IMDb's films/series: sort popular (votes) | rating | newest | oldest;
                                            years from–to, min rating, one genre, min votes (default 25k for
                                            rating, else 2k); 30 a page with TMDb ids and posters
                                            → {results: [{imdbId, title, year, endYear?, runtime?, genres, rating,
                                               votes, tmdbId?, posterPath?}], total, page, pages, genres, updated}
GET  /api/imdb?ids=tt…,tt…                  IMDb ratings (up to 100): {tt…: {rating, votes}}
```

### Family members' sign-ins

The token is the household owner's: the TVs and the owner's browsers use it. Everyone else in
the family can have their own sign-in on their own phone or computer, tied to their profile:
Family → a profile → **Sign in a phone** shows a QR code (and the link) that signs a device in
as that profile when scanned, with nothing to type. The link works once, within 24 hours; the
device stays signed in until it's signed out on the Family page (or its profile is deleted).

```
POST   /api/members/invite {profile, origin}  owner → {code, url: <origin>/#signin=<code>, expires, qr: {size, modules}}
POST   /api/signin {code, device}             no token → {token, profile}   (the code is used up)
GET    /api/members                           owner → {members: [{id, profile, name, created, lastSeen}], invites: [{profile, expires}]}
DELETE /api/members/<id>  |  /api/members?profile=<id>   owner: sign a device (or all of a profile's) out
GET    /api/me                                → {role: "owner"} | {role: "member", profile, device, id}
```

A member's token works wherever the owner's does, except that through `/v1/sync` it only sees
and changes its own profile's records (history, resume, saved, liked, followed, searches,
screen time, watched marks) plus the shared movie and show lists (read-only for a kid's
profile); it never receives settings other than `subtitleLanguages` (the rest hold keys) and
can't change profiles, family rules or settings. It plays on the TVs as its own profile only,
and can't forget a TV or act as one (`/v1/commands`, `/v1/nowplaying`). Tokens are stored as
SHA-256 hashes in `members.json` in the data directory.

### Watched episodes and films

Each profile's watched marks are `mediaWatched` records (`<profile>/tv:<id>:s<n>e<m>`,
`<profile>/movie:<id>`, TMDb ids). Besides marking by hand (an episode, a whole season, a
film), they're set when a film or episode is 90% through:

- on a TV: `/v1/nowplaying` reports the torrent's file. When the web page sent it to the TV, the
  play command's `media: {type, id, season?, episode?, pack?}` said what it is; otherwise the
  release name is matched against the household's movie and show lists ("Greys.Anatomy.S05E01"
  is Grey's Anatomy on the list);
- in a browser: `POST /api/watched {profile, media?, fileName, title}` → `{key}`, worked out the
  same way. A member always marks for their own profile.

In both cases a season pack's file name settles which episode is on. The show page shows how
much of each season a profile has seen and the next episode to watch; Home has an "Up next" row.

### Torrent search

Each enabled Prowlarr indexer that searches the asked-for categories is queried on its own,
and the search returns after at most 15 s with whatever has come back; the indexers that
hadn't answered are listed in `slow`, the ones that errored in `failed` (Prowlarr keeps late
answers, so searching again usually has them). Punctuation is dropped from the query first:
"Fullmetal Alchemist: Brotherhood" finds nothing on some indexers.

An episode search (`Name S01E05`) also asks for `Name S01` and `Name`, and keeps from those
only releases that contain the episode: season packs, ranges like `S01-S03` or `- 01 ~ 64`,
"complete" sets, and anime numbered from the first episode (`Name - 05`, for season 1). These
come back with `pack: true` where they hold more than the episode, and the response carries
`episode: {season, episode}`; passing those to `/api/torrent/open` makes `primary` the
episode's file. A season search (`Name S02`) keeps packs only from its second query.

Releases offered only as a .torrent download (LimeTorrents, for one) have an empty `magnet`
and a `resolve` id; the download link holds Prowlarr's API key, so it stays on the server.

While a TV has fTube open it long-polls for commands:

```
GET /v1/commands?device=<install id>&name=<TV name>&model=<model>   Bearer token, waits up to 25 s
→ {"commands": [{id, kind, videoId|magnet, title, profile, startSeconds}, …]}   (empty on timeout)
```

While its player is open, a TV also reports what's playing, at once on a pause, seek or new
video and otherwise every 15 s (the page moves the position along in between):

```
POST /v1/nowplaying  {device, playing: {title, subtitle, thumbnailUrl, video, profile,
                                        position, duration, paused, buffering, live, tracks?,
                                        volume?, muted?, stream?} | null}
```

`volume` is 0–100: the Android TV's media volume (or ExoPlayer's where the system's is fixed),
mpv's on the Apple TV, whose own volume belongs to the TV or receiver. `stream` is what's on
screen, `{width, height, codec, fps, hdr, audio}` (e.g. 3840, 1600, "HEVC", 23.976, "HDR10",
"E-AC-3 5.1"); both are sent again at once when they change.

`tracks` is the player's menus, sent again at once whenever they change (a choice made on the
TV, a track list that has just loaded):

```
{audio?: [{id, title, language?, codec?, channels?}], audioSelected?,
 qualities?: [{id, title}], quality?,
 subtitles: [{id, title, language?, kind: file|youtube|opensubtitles|added, forced?}],
 subtitle: <id> | "off", delay, delayable, search}
```

Ids: `a<n>`/`s<n>` for the file's own audio/subtitle tracks (counted from 0 in file order, as
`audioTrack`/`subtitleTrack` are remembered), `ya<n>`/`yt<n>` for YouTube's audio tracks and
captions, `q<n>` for qualities, `os<file id>` and `up<id>` for subtitle files. `delayable` is
false where the player can't shift the subtitle showing (ExoPlayer only shifts files);
`search` means the TV can take an OpenSubtitles file or an added one. The server passes
`tracks` through as the TV sends it.

That drives the page's remote (a bar on every page, a remote sheet, the TVs page): play/pause,
±10/30 s, seeking (with preview frames, and for a torrent what TorrServer has of the file
along the bar, plus its speed and peers), volume and mute, what's on screen, stop, and "Watch here", which stops the TV and carries on in the browser
from the same second, with the TV's audio and subtitle choice and timing. "Audio &
subtitles" shows the TV's menus: quality, audio, subtitles and their timing, and for a torrent
an OpenSubtitles search and adding a file, as in the page's own player. Remote buttons reach
the TV as `{kind: "control", action, …}` commands, which the TV handles as if chosen in its own
menus, so a choice is remembered for the item the same way. A private (incognito) watch shows
up only as "Private video".

Switching between a TV and the browser doesn't restart a torrent: both read it through the same
TorrServer, neither removes it when its player closes, and TorrServer keeps it, with what it
has downloaded, while anything is reading. The ffmpeg repackaging an MKV for a browser holds the
torrent open for up to 3 minutes after that player closes. TorrServer closes a torrent nobody has read for
`TorrentDisconnectTimeout` (30 s by default), and with "remove cache on drop" on, the pieces
it had go with it.

A TV counts as online while it is polling or for 45 s after its last poll. On a command, the
TV switches to the given profile and plays the video. A magnet is added to its torrent queue
and starts by itself once TorrServer has the file list. Each TV's name comes from
Options → Sync Across TVs → This TV (default: the name set in Android's settings).

### Watching in the browser

```
GET  /api/watch/yt/<id>/info            {lengthSeconds, qualities, captions}
GET  /api/watch/yt/<id>/master.m3u8     HLS built from Invidious's fMP4 streams: H.264 up to
                                        1080p + AAC; byte-range segments from each file's sidx
GET  /api/watch/yt/<id>/<itag>.m3u8     one rendition; /<itag> proxies its bytes (Range passes through)
GET  /api/watch/yt/<id>/captions?label= WebVTT
POST /api/torrent/open                  {magnet, season?, episode?} → TorrServer → {hash, title, files, primary}
GET  /api/torrent/stream/<hash>/<index> the file, through TorrServer (Range passes through)
GET  /api/torrent/media/<hash>/<index>  an MKV's tracks: {duration, video, width, height,
                                        audio: [{codec, language, name, default, channels}],
                                        subtitles: [{codec, language, name, default, forced, text}],
                                        hls, reason}
GET  /api/torrent/hls/<hash>/<index>/a<audio>-<player>/index.m3u8   the MKV as HLS
                                        …/<n>.ts      segment n (MPEG-TS)
                                        …/sub<n>.vtt  text subtitle track n, as far as it's read
GET  /api/torrent/progress/<hash>/<index>  what TorrServer has of the file: {state, speed, upload, peers,
                                        seeders, totalPeers, size, have, ranges: [[from, to]…], readers}
                                        (fractions of the file, from its cache's completed pieces)
GET  /api/torrent/active                {downloads: [{hash, title, state, speed, upload, peers, seeders,
                                        size, have}]}: the torrents TorrServer is working on
GET  /api/torrent/thumb/<hash>/<index>?t=  a 320-wide JPEG near t: the segment's keyframe for an MKV,
                                        else every 10 s; ffmpeg reads only that part of the torrent,
                                        one at a time, 800 kept in memory (X-Frame-At: its time)
GET  /api/watch/yt/<id>/storyboard      YouTube's preview sheets: {w, h, cues: [{s, e, u, x, y}]}
                                        (u is relative: …/sb?u=… proxies the sheet from Invidious)
```

The page's player has its own controls: a seek bar with preview frames (YouTube's storyboards,
or frames the server takes from a torrent) that shows what's buffered here and what TorrServer
has of a torrent, ±10 s, volume (remembered; iPhones use their buttons), picture in picture,
full screen (the `<video>`'s own on an iPhone), and YouTube's keys (space/k, j/l, arrows, m, f,
c, 0–9). On a phone, double-tapping either side skips 10 s.

### Browse

The Movies and Shows pages browse IMDb's own lists (`catalog.go`): once a week the server
downloads `title.basics` and `title.ratings` from [IMDb's datasets](https://developer.imdb.com/non-commercial-datasets/)
(~210 MB, gzip, streamed), keeps films, series and mini-series with 1,000+ votes (~63k titles,
5 MB as `imdb-titles.json`) and every rating (`imdb-ratings.bin`, for `/api/imdb`), in the data
folder. A title's TMDb id and poster are looked up when it's first shown (`/find`, with the
TMDb key) and kept in `imdb-tmdb.json`. `FTUBE_SYNC_NO_IMDB=1` turns it off.

The `<video>` element can't send a header, so these GETs also accept the token from the
`ftube_token` cookie (path `/api/`, SameSite=Strict) that the page sets. Nothing that changes
data accepts the cookie. Safari plays the HLS natively; other browsers use the bundled
[hls.js](web/vendor/hls.js.LICENSE). Live streams and VP9/AV1-only videos are TV-only.

An MKV doesn't go to the `<video>` as it is: Safari can't open MKV at all, the others play only
its first audio track, none decode AC3, E-AC3, DTS or TrueHD, and none show the subtitles in it.
The server reads the file's header and Cues index through TorrServer (a few small range reads,
`mkv.go`), then serves it as HLS (`remux.go`): ffmpeg copies the H.264 or HEVC video, takes the
chosen audio track (AAC and MP3 are copied, anything else becomes stereo AAC), and cuts MPEG-TS
segments exactly at keyframes from the index, so the playlist exists before any segment does.
Text subtitle tracks (SRT, ASS, WebVTT) come out alongside as WebVTT, read as ffmpeg gets
there; picture subtitles (PGS, VobSub) stay TV-only. A seek outside what ffmpeg will soon
reach starts a new ffmpeg there. Each player gets its own (`<player>` is the page's random id);
one pauses (SIGSTOP) when it's 10 segments ahead of its player, stops after 3 idle minutes, and
at most 3 run. Video isn't re-encoded, so a session costs a few percent of a CPU and ~25–40 MB.
Other files still go to the `<video>` directly, and an MKV whose video a browser can't decode
(MPEG-4 ASP, 10-bit H.264…) or that has no index too.

The player writes history when playback starts and a resume point every 10 s (not in the
first 20 s or last 45 s, like the TVs), and counts a kid's screen time as its own device.
"Play on TV" from the player sends YouTube with `startSeconds`; a torrent's resume point is
synced first and the TV picks it up. For a multi-file torrent the page also sends
`fileIndex` so Google TV opens the selected file. With no index it chooses the largest
non-sample video.

The page is a PWA (`manifest.webmanifest`, icons in `web/icons/`). There's no service worker:
browsers only allow one over HTTPS. Over plain HTTP, iOS still opens a Home Screen copy full
screen; Android's Chrome only installs real apps from HTTPS, so there it's a shortcut that
opens in Chrome (put the server behind HTTPS, e.g. Tailscale or a reverse proxy, to change that).

### Subtitles

```
GET  /api/subtitles/search?q=&lang=tr,en&hash=<infoHash>&index=<file>
                                  → {results: [{id, language, release, downloads,
                                     hearingImpaired, hashMatch}], hashed}
GET  /api/subtitles/os/<file id>.srt|.vtt   an OpenSubtitles file, downloaded once and kept
POST /api/subtitles                         body: an .srt or .vtt (≤ 4 MB) → {id}
GET  /api/subtitles/up/<id>.srt|.vtt        a file someone added
```

OpenSubtitles goes through the server with the synced `openSubtitlesAPIKey` (and username and
password, if set). With `hash` and `index`, the search also tries the file's OpenSubtitles
hash, read through TorrServer, for exact-timing matches. Every file is kept in
`<data>/subtitles/` as UTF-8 SRT: Windows-1254 (common for Turkish) is converted, a WebVTT
upload becomes SRT, `{\an8}`-style tags are dropped. It is served as WebVTT on request. An
added file's id is the first 20 hex characters of the SHA-256 of that cleaned-up SRT, so adding
the same file twice gives the same id.

The choice is kept with the torrent, in the `video.torrent` of the item's `history`, `saved`
and `liked` records, so it follows the item between the page and every TV:

| field | |
|---|---|
| `subtitleFileId` | the OpenSubtitles file id |
| `subtitleUpload` | an added file's id; wins over `subtitleFileId` |
| `subtitleLanguage` | ISO 639-1 |
| `subtitleTrack` | one of the file's own subtitle tracks, counting its subtitle tracks from 0 in file order |
| `subtitleDelay` | seconds; positive shows the subtitle later (mpv's `sub-delay`) |
| `audioTrack` | the file's audio track, counting its audio tracks from 0 in file order |

`subtitleFileId`, `subtitleUpload` and `subtitleTrack` are alternatives: choosing one clears the
others and the delay. Counting tracks by position works because ffmpeg (`0:a:N`), mpv and
ExoPlayer all list a Matroska file's tracks in the file's order; the page and both TVs choose
the remembered tracks when the file opens, before falling back to a preferred language.

A TV loads a remembered subtitle from its own cache first, then from the server (an added file
is only there), and only then from OpenSubtitles directly. A TV that starts a torrent from
search, its queue or a Play on TV command keeps the fields already stored for that item.
