<p align="center">
  <img src="docs/banner.png" alt="fTube" width="640">
</p>

<h1 align="center">fTube</h1>

<p align="center">A clean, ad‑free YouTube front‑end for Apple TV, powered by <a href="https://invidious.io">Invidious</a> and <a href="https://mpv.io">mpv</a>.</p>

---

fTube is a small, native tvOS app that browses and plays YouTube content through an
[Invidious](https://invidious.io) instance — **no ads, no tracking, no Google account**. It was
built for a specific itch: a simple, good‑looking Apple TV client with the parts I actually use,
inspired by the interfaces of [Swiftfin](https://github.com/jellyfin/Swiftfin) and
[Yattee](https://github.com/yattee/yattee).

> **Honest status:** This is a personal hobby project, built quickly and iteratively. It works
> well on my setup (an original **Apple TV HD**, self‑hosted Invidious), but it is not a polished,
> feature‑complete product. It has rough edges, assumes you can point it at a working Invidious
> instance, and comes with no warranty. PRs and issues welcome, but don't expect roadmap‑level
> support.

## Features

- **Tabbed interface** (Swiftfin‑style): Home, Channels, Search, History, Saved, Options.
- **Viewer profiles** — several people share one Apple TV without sharing a watch history.
  Each profile keeps its own history, saved list, followed channels and recommendations, and can
  be locked with its own PIN.
- **Kids profiles** — a child profile only sees channels a parent has approved, on Home, in the
  Channels tab, and in search (search is scoped to the allowlist, so it can't surface anything
  else). Options is hidden, and a **daily screen‑time budget** counts down only while a video is
  actually playing — browsing or walking away costs nothing. When it runs out, a sleeping animal
  says goodnight.
- **Personalized Home** — no account required. It builds rows from *your* watch history:
  "Continue Watching", "Recommended for You" (ranked by how often videos co‑occur across your
  watches), "Because you watched …", and new uploads from channels you follow.
- **Continue where you left off** — playback position is remembered per profile, resumed
  automatically, and shown as a progress bar on each card.
- **Search** YouTube via Invidious and play with one click — straight into playback, no detail
  page. Uses tvOS's native search (keyboard beside results).
- **Channels** — follow/unfollow channels and browse their videos.
- **History & Saved** — long‑press any video to Save it, follow its channel, or approve that
  channel for kids.
- **Real 1080p playback via mpv.** YouTube serves regular videos as *separate* video + audio
  streams (DASH), which `AVPlayer` can't combine reliably. fTube uses
  [MPVKit](https://github.com/mpvkit/MPVKit) (libmpv) and feeds it the best **H.264 1080p video +
  AAC audio**, which mpv muxes on the fly. Live streams play via native HLS.
- **Custom player controls** — a lock/unlock scrub bar (click to scrub with the remote, click to
  set), accelerating seek, and tap‑to‑skip (double‑tap either side of the touch surface to jump
  10s, keep tapping to escalate to 30/60/120).
- **Quality, audio and subtitle selection** — quality listed with **resolution · fps · codec**,
  audio language for videos with dubs (original selected by default), and subtitle tracks.
- **Now Playing** — publishes to `MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`, so playback
  appears in Control Centre and on the iPhone Remote (mpv doesn't do this for free the way
  `AVPlayer` does).

## Requirements

- **Xcode 26+** and the **tvOS 17+** SDK.
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`) — the Xcode
  project is generated from [`project.yml`](project.yml).
- An **Invidious instance** — a public one (see Options) or, for the most reliable playback, your
  own [self‑hosted server](https://docs.invidious.io/installation/).
- An Apple TV (tested on **Apple TV HD**, A8, 1080p) or the tvOS Simulator. Note: mpv renders via
  MoltenVK/Vulkan and **does not display video in the tvOS Simulator** — test playback on a device.

## Building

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

## Configuration

Open **Options** in the app and set your Invidious server (a few public presets are provided).
There's also a resolution cap, a "proxy through server" toggle (off = play directly from YouTube's
CDN, usually faster on a home network), and version info. On tvOS, settings and history are stored
in `UserDefaults` — the durable local store on that platform.

## Architecture (brief)

- **UI:** SwiftUI, one `TabView` with five tabs; a shared `PlaybackCoordinator` presents the player
  full‑screen from any tab.
- **API:** a small self‑contained [Invidious REST client](futube/Services/InvidiousAPI.swift)
  (`/trending`, `/search`, `/videos/{id}`, `/channels/{id}/videos`) — no third‑party networking.
- **Playback:** [MPVKit](https://github.com/mpvkit/MPVKit) (libmpv + FFmpeg) rendered into a
  `CAMetalLayer` via MoltenVK; the minimal Metal player is adapted from MPVKit's tvOS demo.
- **Storage:** profiles, per‑profile history / saved / followed channels / resume positions, and
  parental settings in `UserDefaults` — the only durable local store on tvOS (files written to
  Application Support are purgeable there).

## Credits & inspiration

- **[Invidious](https://invidious.io)** — the API that makes this possible.
- **[MPVKit](https://github.com/mpvkit/MPVKit)** / **[mpv](https://mpv.io)** — the playback engine.
- **[Swiftfin](https://github.com/jellyfin/Swiftfin)** — UI/interaction inspiration.
- **[Yattee](https://github.com/yattee/yattee)** — the reference for an Invidious client and for
  using mpv on Apple platforms.

## How it was built

fTube was designed and written collaboratively with **[Claude Code](https://claude.com/claude-code)**
(Anthropic's Claude, Opus 4.8) — from the initial Invidious client and SwiftUI interface through the
switch to mpv/MPVKit for reliable 1080p playback, the custom player controls, and this release. It
was very much a pair‑programming effort: a human deciding what to build and how it should feel, and
Claude doing much of the implementation, debugging, and on‑device iteration.

## License

**[PolyForm Noncommercial License 1.0.0](LICENSE)** — you may use, modify, and share fTube freely
for any **non‑commercial** purpose. You may **not** use it (or works based on it) for commercial
purposes, including building commercial apps. See [LICENSE](LICENSE) for the exact terms.

> **Dependency note (please read):** fTube depends on **MPVKit‑GPL** (libmpv/FFmpeg), which is
> **GPL‑licensed**. This repository contains only fTube's own source code (MPVKit is fetched
> separately via Swift Package Manager). If you distribute a **built binary** that links MPVKit‑GPL,
> GPL terms apply to that combined work and can interact with the non‑commercial terms above — so
> if you plan to redistribute builds, review the GPL and MPVKit's license first. Building for your
> own personal use is unaffected.

## Disclaimer

fTube is not affiliated with, endorsed by, or connected to YouTube, Google, or Invidious. It is an
independent client for personal use. You are responsible for how you use it and for complying with
the terms of any service or Invidious instance you connect to.
