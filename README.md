<p align="center">
  <img src="docs/banner.png" alt="fTube" width="640">
</p>

<h1 align="center">fTube</h1>

<p align="center">Ad‑free YouTube, a shared movie and show list, and torrent streaming for every TV in the house:
Apple TV, Google TV and the browser, kept in step by a small self‑hosted server.</p>

<p align="center">
  <img src="docs/screenshots/tv-home.jpg" alt="fTube Home on Google TV" width="880">
</p>

---

fTube started as a small tvOS client for [Invidious](https://invidious.io): **no ads, no
tracking, no Google account**. It now has three front ends that share one household:

| | What it is | Docs |
|---|---|---|
| **Apple TV** | Native SwiftUI app, playback through [mpv](https://mpv.io) | [below](#apple-tv-app) |
| **Google TV / Android TV** | Kotlin + Compose for TV app, playback through Media3 ExoPlayer | [`android/`](android/README.md) |
| **Web app and sync server** | One Go binary. It syncs the TVs, serves a web app for phones and computers (player, TV remote, family admin) and runs the searches | [`sync-server/`](sync-server/README.md) |
| **Browser extension** | Sends the YouTube page you're on to a TV | [`extension/`](extension/README.md) |

> **Honest status:** fTube is a personal hobby project, built quickly and iteratively for one
> household. It runs every day on an original **Apple TV HD** and two **TCL Google TVs**, against a
> self‑hosted Invidious, Prowlarr and TorrServer. It isn't a polished product. It assumes you can
> run those services yourself, and it comes with no warranty. Issues and PRs are welcome, but
> there's no roadmap.

## Screenshots

**Google TV**

<p align="center">
  <img src="docs/screenshots/tv-profiles.jpg" alt="Who's watching? profile picker" width="49%">
  <img src="docs/screenshots/tv-foryou.jpg" alt="For You: continue watching, recommendations, channels" width="49%">
  <img src="docs/screenshots/tv-movies.jpg" alt="The household's movie list" width="49%">
  <img src="docs/screenshots/tv-movie.jpg" alt="Movie details with IMDb rating and certification" width="49%">
  <img src="docs/screenshots/tv-releases.jpg" alt="Torrent releases from Prowlarr" width="49%">
  <img src="docs/screenshots/tv-player.jpg" alt="Player controls with Move to TV" width="49%">
  <img src="docs/screenshots/tv-kids.jpg" alt="A kids profile: approved channels only, with a screen-time countdown" width="49%">
  <img src="docs/screenshots/tv-goodnight.jpg" alt="Screen time used up: the sleeping animal" width="49%">
</p>

**Web app** (desktop and phone)

<p align="center">
  <img src="docs/screenshots/web-home.jpg" alt="Web Home" width="49%">
  <img src="docs/screenshots/web-player.jpg" alt="Watching in the browser" width="49%">
  <img src="docs/screenshots/web-remote.jpg" alt="Remote control for a TV" width="49%">
  <img src="docs/screenshots/web-family.jpg" alt="Family: screen time, profiles and phone sign-ins" width="49%">
  <img src="docs/screenshots/web-movie.jpg" alt="Movie page" width="49%">
  <img src="docs/screenshots/web-search.jpg" alt="YouTube search" width="49%">
</p>
<p align="center">
  <img src="docs/screenshots/phone-home.jpg" alt="Web app on a phone" width="24%">
  <img src="docs/screenshots/phone-show.jpg" alt="A show on a phone, with seasons" width="24%">
</p>

<sub>The household in these screenshots is made up. Videos and posters are Blender open movies
(CC BY, © Blender Foundation) and public‑domain classics, with artwork from TMDb.</sub>

## Features

### YouTube without the noise

- **No ads, no account, no tracking.** Everything goes through your Invidious instance.
- **[SponsorBlock](https://sponsor.ajay.app)** skips sponsors, self‑promotion and other segments
  the community has flagged. It uses the hash‑prefix API, so the server never learns which video
  you're watching.
- **A Home page built from your own history**, with no YouTube account: Continue Watching,
  Recommended for You (videos that come up together across your watches), Because You
  Watched …, and new uploads from channels you follow.
- **Resume anywhere.** Positions are kept per profile and shown as progress bars. They follow you
  from TV to TV and into the browser.
- Channels, history, saved, likes, and long‑press menus to hide a video or a whole channel.
- **Search** with the TV's keyboard and voice input on Google TV, or the native search screen on
  tvOS.

### Playback

- **Google TV:** fTube writes its own DASH manifest, so it can pick **AV1, VP9 or H.264** and
  **HDR or SDR**, up to 4K60, using the TV's hardware decoders. There are Quality, Audio
  (dubs) and Subtitles menus, subtitle timing, 10/30/60/120 s skip steps and an optional stats
  overlay.
- **Apple TV:** [MPVKit](https://github.com/mpvkit/MPVKit) (libmpv) muxes the best H.264 1080p
  video with AAC audio on the fly. YouTube serves those as separate streams, which `AVPlayer`
  can't combine reliably. The app has a lock/unlock scrub bar, tap‑to‑skip and Now Playing in
  Control Centre.
- **Move to TV** (Google TV) hands what you're watching to another room at the same
  position, and checks that the other TV really took over before this one lets go.

### Movies and shows

- **One household list** of movies and shows, kept on the sync server and shared by every TV
  and browser.
- **Discover** with TMDb's Trending, Top Rated and search, or browse IMDb's own film and series
  lists in the web app.
- **IMDb ratings** and age ratings on every title. Rotten Tomatoes scores need an optional
  [MDBList](https://docs.mdblist.com/docs/api) key.
- **Trailers** play from YouTube through Invidious and stay out of your history.
- **Watched marks per profile** for films, episodes and whole seasons. They're set
  automatically at 90%, and Home has an Up Next row.

### Torrent streaming

- **[Prowlarr](https://prowlarr.com) search** queries each indexer on its own with a time cap,
  so one slow indexer can't stall the rest. It also finds season packs and anime batches for an
  episode.
- **[TorrServer](https://github.com/YouROK/TorrServer)** streams the file while it downloads,
  so playback starts in seconds. In a season pack, fTube picks the right episode file.
- **Subtitles from [OpenSubtitles](https://www.opensubtitles.com)**, or your own SRT/VTT,
  with timing adjustment. Choices for the audio track and embedded subtitles are saved with the
  item.
- **In the browser too.** The server repackages MKV files as HLS with ffmpeg, so they play in
  Safari and Chrome.

### For families

- **Profiles** ("Who's watching?") with optional PINs. Each profile has its own history, lists
  and recommendations. After 10 minutes away, fTube asks again.
- **Kids profiles** only see channels a parent has approved. Search is off unless a parent turns
  it on, and Options are hidden.
- **Daily screen time** counts down only while a video is playing, and it's **one budget across
  every TV and browser**. When it runs out, a sleeping animal says goodnight. Parents can add
  15 minutes or reset the day from the web app.
- **Phone sign‑ins by QR code:** each family member can use the web app on their own phone. It
  sees only their profile and can't change settings.

### Around the house

- **Sync across TVs** through [ftube-sync](sync-server/README.md). Profiles, PINs, history,
  resume points, lists, screen time, server addresses and API keys are set once, and every TV
  picks them up.
- **Web app** at `http://<server>:3100`. It searches YouTube, movies, shows and torrents, plays
  any of them in the browser or on a TV, and manages family settings. On iPhone, Add to Home
  Screen gives it its own icon.
- **TV remote:** the web app shows what each TV is playing and controls it: play/pause, seek,
  volume, audio and subtitle tracks, and subtitle timing.
- **Send from phone:** each TV runs a small web page on port `8090`. Paste a YouTube link there,
  or use the [Chrome/Firefox extension](extension/README.md). Links with `?t=` start at that
  time.
- **Always reachable on Google TV:** a background service keeps the TV online and listening
  while other apps are on screen. A link brings fTube to the front. tvOS suspends background
  apps, so the Apple TV only answers while fTube is open.

### Google TV setup helpers

[`android/scripts/`](android/scripts) builds and installs over adb. `provision.sh` sends servers
and keys to a fresh install, and the secrets stay out of the repo. Optional extras for TCL and
other Google TVs: `debloat.sh` turns off ad and tracking apps, and `replace-launcher.sh` swaps
the home screen for an ad‑free launcher. Both have `--undo`.

### What runs where

| | Apple TV | Google TV | Web app |
|---|:-:|:-:|:-:|
| YouTube via Invidious | ✓ | ✓ | ✓ |
| SponsorBlock | ✓ | ✓ | n/a |
| Profiles, kids profiles, shared screen time | ✓ | ✓ | ✓ |
| Sync, resume across devices | ✓ | ✓ | ✓ |
| Prowlarr + TorrServer streaming | ✓ | ✓ | ✓ |
| OpenSubtitles, subtitle timing | ✓ | ✓ | ✓ |
| Remote control from the web app | ✓ | ✓ | n/a |
| Movies and Shows tabs, trailers, IMDb ratings, watched marks | n/a | ✓ | ✓ |
| 4K, HDR, AV1/VP9 | n/a (H.264 1080p) | ✓ | n/a (H.264 1080p) |
| Move to TV | n/a | ✓ | Play on TV |
| Listens while another app is on screen | n/a | ✓ | n/a |

## What you need

- **[ftube-sync](sync-server/README.md)**, the server: one install with Docker that also runs
  Invidious, TorrServer, Prowlarr and FlareSolverr behind it, set up from its web page. It's
  needed for more than one TV, for the web app and for torrents. About 1.2 GB of RAM.
- Or, for YouTube on one TV, just an **[Invidious](https://docs.invidious.io/installation/)
  instance**. A public one works, but a self‑hosted one is far more reliable.
- API keys from **TMDb**, **OpenSubtitles** and **MDBList** for posters, subtitles and ratings.

```mermaid
flowchart LR
  ATV[Apple TV app] & GTV[Google TV app] & WEB[Browsers and phones] <--> SYNC
  subgraph SYNC[ftube-sync :3100]
    direction TB
    INV[Invidious + companion]
    PROW[Prowlarr + FlareSolverr]
    TS[TorrServer]
  end
  ATV & GTV & SYNC --> API[TMDb · OpenSubtitles · MDBList]
  SYNC --> IMDB[IMDb datasets]
```

## Google TV app

See **[android/README.md](android/README.md)**. In short, with JDK 21 and the Android SDK:

```bash
cd android
scripts/deploy.sh                  # release build → the TV in scripts/tv.txt
scripts/provision.sh               # servers and keys from ~/.ftube/provision.env
```

Requires Android 10 or later. It's tested on a Realtek‑based TCL (Android 12) and a MediaTek
TCL 55A300W (Android 14, no Google sign‑in, sideloaded).

## Sync server and web app

See **[sync-server/README.md](sync-server/README.md)**. On the server, with Docker:

```sh
git clone https://github.com/fuatsengul/fTube.git
fTube/sync-server/stack/install.sh        # the server, Invidious, TorrServer, Prowlarr, FlareSolverr
```

Or from a checkout elsewhere: `sync-server/deploy.sh root@your-server`.

## Apple TV app

### Requirements

- **Xcode 26+** and the **tvOS 17+** SDK.
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`). The Xcode
  project is generated from [`project.yml`](project.yml).
- An Apple TV (tested on **Apple TV HD**, A8, 1080p) or the tvOS Simulator. mpv renders via
  MoltenVK/Vulkan and **doesn't display video in the Simulator**, so test playback on a device.

### Building

```bash
brew install xcodegen
git clone https://github.com/fuatsengul/fTube.git
cd fTube
xcodegen generate          # creates ftube.xcodeproj from project.yml
open ftube.xcodeproj       # then set your Signing Team and run on your Apple TV
```

To build to a device from the command line, set your Apple Developer **Team ID** in
[`project.yml`](project.yml) (`DEVELOPMENT_TEAM`) or pass it to `xcodebuild`, then:

```bash
xcodebuild -scheme ftube -destination 'platform=tvOS,name=Your Apple TV' -allowProvisioningUpdates build
```

### Redeploying (the 7‑day problem)

A **free** Apple developer account signs apps with a provisioning profile that expires after
**7 days**. A paid account gets a year. When it expires, the app stays installed but won't
launch, and the only fix is to re‑sign and reinstall from a Mac.
[`scripts/deploy.sh`](scripts/deploy.sh) does that in one step. It finds your signing team and
your Apple TV, builds Release, installs over the network and launches the app.

```bash
./scripts/deploy.sh              # build, install, launch
./scripts/deploy.sh --dry-run    # just check tooling, team and device
./scripts/deploy.sh --provision  # also hand it the sync server from ~/.ftube/provision.env
```

For a double‑click version, symlink the wrapper to your Desktop:

```bash
ln -s "$PWD/scripts/Deploy fTube.command" ~/Desktop/
```

Reinstalling over the top is an **upgrade**. The bundle id doesn't change, so profiles, history,
saved videos and settings survive. Deleting the app on the Apple TV first would wipe all of it.
The team id comes from `$FTUBE_TEAM_ID`, then `scripts/team.txt` (gitignored), then your
keychain.

### Configuration

Open **Options** and set your Invidious server (a few public presets are provided). Options also
has a resolution cap, "proxy through server" (off means play straight from YouTube's CDN,
usually faster at home), SponsorBlock categories, torrent streaming (TorrServer, Prowlarr,
TMDb), subtitles (OpenSubtitles, preferred languages), Send from Phone, Sync Across TVs and
parental controls. On tvOS, settings and history are stored in `UserDefaults`, the durable
local store on that platform.

## Architecture (brief)

- **tvOS** ([`ftube/`](ftube)): SwiftUI, one `TabView`, with a shared `PlaybackCoordinator`
  presenting the player from any tab. Search wraps UIKit's `UISearchContainerViewController` to
  give the on‑screen keyboard a working focus environment. Small self‑contained clients for
  [Invidious](ftube/Services/InvidiousAPI.swift),
  [SponsorBlock](ftube/Services/SponsorBlock.swift), Prowlarr, TorrServer, TMDb and
  OpenSubtitles, with no third‑party networking. [`RemoteServer`](ftube/Services/RemoteServer.swift)
  is about 200 lines of HTTP/1.1 on `Network.framework`, advertised over Bonjour as
  `_ftube._tcp`.
- **Google TV** ([`android/`](android)): Kotlin, Compose for TV, Media3 ExoPlayer with a
  generated DASH manifest. A foreground service keeps sync and the `:8090` receiver alive in the
  background. The release APK is about 5 MB.
- **Sync** ([`sync-server/`](sync-server)): every change is a record `{ns, key, value,
  updatedAt}`, and the newest record wins. A file‑backed outbox on each TV and long polls carry
  live updates. Data is a JSON snapshot plus an append‑only journal, a few MB for a household.
  The web app is vanilla JS embedded in the binary. ffmpeg handles MKV‑to‑HLS and seek
  previews.

## Credits

- **[Invidious](https://invidious.io)**: the API that makes this possible.
- **[MPVKit](https://github.com/mpvkit/MPVKit)** / **[mpv](https://mpv.io)** and
  **[Media3 ExoPlayer](https://developer.android.com/media/media3)**: the playback engines.
- **[SponsorBlock](https://sponsor.ajay.app)**: the community‑submitted segment database.
- **[TorrServer](https://github.com/YouROK/TorrServer)**, **[Prowlarr](https://prowlarr.com)**,
  **[TMDb](https://www.themoviedb.org)** (this product uses the TMDb API but is not endorsed or
  certified by TMDb), **[IMDb datasets](https://developer.imdb.com/non-commercial-datasets/)**,
  **[OpenSubtitles](https://www.opensubtitles.com)**, **[MDBList](https://mdblist.com)** and
  **[hls.js](https://github.com/video-dev/hls.js)**.
- **[Swiftfin](https://github.com/jellyfin/Swiftfin)**: UI and interaction inspiration.
- **[Yattee](https://github.com/yattee/yattee)**: the reference for an Invidious client and for
  using mpv on Apple platforms.

## How it was built

fTube was designed and written with **[Claude Code](https://claude.com/claude-code)**
(Anthropic's Claude, Opus 4.8 and 5). That covers the Invidious client, the SwiftUI interface,
the switch to mpv, the Google TV port, the sync server and the web app. It was a
pair‑programming effort. A human decided what to build and how it should feel. Claude did much
of the implementation, debugging and on‑device testing.

## License

**[PolyForm Noncommercial License 1.0.0](LICENSE)**. You may use, modify and share fTube freely
for any **non‑commercial** purpose. You may **not** use it (or works based on it) for commercial
purposes, including building commercial apps. See [LICENSE](LICENSE) for the exact terms.

> **Dependency note (please read):** the tvOS app depends on **MPVKit‑GPL** (libmpv/FFmpeg),
> which is **GPL‑licensed**. This repository contains only fTube's own source code (MPVKit is
> fetched separately via Swift Package Manager). If you distribute a **built binary** that links
> MPVKit‑GPL, GPL terms apply to that combined work and can interact with the non‑commercial
> terms above. If you plan to redistribute builds, review the GPL and MPVKit's license first.
> Building for your own personal use is unaffected.

## Disclaimer

fTube is not affiliated with, endorsed by, or connected to YouTube, Google, Apple, Invidious,
TMDb, IMDb or any torrent project. It is an independent client for personal use. It doesn't host,
index or distribute any content. Torrent search uses whatever indexers *you* configure in your
own Prowlarr. You are responsible for what you watch and for complying with the law and with
the terms of any service you connect to.
