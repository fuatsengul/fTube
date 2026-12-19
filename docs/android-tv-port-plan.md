# fTube for Android TV: port plan

Target: **TCL 55A300W NXTVISION 4K QLED (2024)**, running **Google TV**, so the port is a native
Android TV app. From TCL's spec sheet: 120 Hz panel (144 Hz VRR), Dolby Vision IQ / HDR10+ /
HDR10 / HLG, Wi-Fi 5, **Ethernet**, USB 3.0 + 2.0, Dolby Atmos passthrough, and a voice remote.
TCL doesn't publish the SoC, RAM or Android version; `android/scripts/probe.sh` records them when
the TV arrives.

**Status (2026-12-16):** the Mac side of Phase 0 is done, and Phase 1 runs on the Google TV
emulator. See [`android/README.md`](../android/README.md) for the checklist for the day the TV
arrives.

The tvOS app stays the reference implementation. This plan ports its features. It doesn't copy its
workarounds, because most of them came from Apple TV limits that this TV doesn't have.

---

## 1. What changes, and why it's mostly good news

| tvOS limit we worked around | On the TCL |
|---|---|
| A8 can't decode VP9/AV1, so the app was capped at **H.264 1080p**, and mpv had to mux separate video and audio streams | Hardware VP9 (and probably AV1) decoding. Media3 ExoPlayer plays a **DASH manifest fTube writes itself** from `adaptiveFormats`, with adaptive bitrate, **4K, 60fps and HDR** (see §2.1) |
| `AVPlayer` couldn't play DASH, so we bundled MPVKit (51 MB, GPL) | ExoPlayer is the standard Android player and is Apache-2.0. **No mpv** for YouTube playback |
| Free Apple account, so **builds expire every 7 days** | Sideloaded APK signed with our own keystore, so it **never expires**. Install once with `adb` |
| `UserDefaults` was the only durable store, so there was a ~1 MB budget and related videos got trimmed | Room (SQLite) plus DataStore. No size ceiling and nothing gets purged |
| The remote server only answered while fTube was on screen | A foreground service can keep `:8090` listening while another app is open |
| HDMI black flash from Match Frame Rate | Built-in panel, no HDMI link. Frame-rate switching is fast, and we control it per video |

**What gets worse:** the TCL remote has **no touch surface**. Swipe-to-scrub and double-tap-to-skip
have to be redesigned for a plain D-pad. Budget TV SoCs are also **slow at UI** (this TV is the new
"A8" for UI work), so the A8 lesson still holds: measure scrolling on the device early, using
release builds.

The 144 Hz figure is VRR for gaming. YouTube tops out at 60fps, so for us the useful features are
4K, HDR and frame-rate matching to 24/25/30/50/60.

---

## 2. Stack decisions

| Area | Choice | Rejected |
|---|---|---|
| Language | **Kotlin**, native | Kotlin Multiplatform shared with Swift (too heavy for one app); Flutter or React Native (weak TV focus handling and player integration) |
| UI | **Jetpack Compose for TV** (`androidx.tv:tv-material`), single activity | Leanback (in maintenance mode). Fallback: a `RecyclerView` grid if Compose janks on this SoC (the same escape hatch as the A8 `UICollectionView` move) |
| Player | **Media3 ExoPlayer** on a **client-written DASH manifest** (§2.1), HLS for live, `MediaSession` | The server's `/api/manifest/dash` (see §2.1). libmpv stays only as a later option for torrents (§4, Phase 7) |
| Networking | OkHttp + kotlinx.serialization | — |
| Images | Coil, with explicit decode size and a disk cache | — |
| Storage | **Room** for library data, **DataStore** for settings | — |
| Remote server | Small embedded HTTP server (NanoHTTPD or Ktor CIO) + `NsdManager` advertising `_ftube._tcp` | — |
| Build and deploy | Gradle, release build with R8 and a Baseline Profile, `adb` over the network | Play Store |

### 2.1 Why fTube writes its own DASH manifest

This was checked against the home server on 2026-12-16. The server runs Invidious with
**companion**, and `/api/manifest/dash/id/{id}` redirects to `/companion/…`. There, **any
`local=` parameter returns HTTP 500**, so proxying is impossible, and the manifest lists **only
MP4**: AV1 and H.264 video plus AAC audio, with **no VP9**. A TV without AV1 hardware would then
be stuck at 1080p H.264.

`/api/v1/videos/{id}` returns every stream with its `init`/`index` byte ranges and `colorInfo`.
Those ranges are all a `SegmentBase` manifest needs, so `StreamPlanner` + `DashManifestWriter`:
- pick **one codec family** the TV decodes in hardware (Auto: highest resolution first, then
  AV1 → VP9 → H.264), and HDR only if the display supports it;
- write explicit codec strings (`vp09.02.51.10…` rather than YouTube's bare `vp9.2`), so
  ExoPlayer can check the 10-bit profile against the decoder;
- keep one representation per height (highest fps), and one audio set per language, with the
  original as `main`;
- work the same for direct and proxied (`local=true`) URLs.

Verified on the emulator: VP9 1080p60 starts in about 1.3 s and switches quality by segment,
both direct and proxied.

**Repo layout:** add `ftube/android/` (a Gradle project) to this repo. Reuse `extension/` and the
remote-page HTML. Application id `com.futube.app`.

---

## 3. Feature map (tvOS → Android)

| tvOS | Android |
|---|---|
| `RootTabView` (top `TabView`) | Compose TV top `TabRow`: Profile · Home · Channels · Search · Saved · History · Options |
| `VideoGridCollection` / `VideoCell` | Compose lazy rows and grids + Coil; focus scale and progress bar on the card |
| `TVSearchContainer` (system keyboard) | Search screen with the system IME, Invidious suggestions, **voice search from the remote mic** (`SpeechRecognizer`) |
| `InvidiousAPI` | 1:1 port. Keep `resolveURL` for relative `local=true` URLs. Add the DASH manifest URL builder |
| `DirectPlayerView.bestSource()` + mpv `loadfile … audio-file=` | Deleted. ExoPlayer chooses tracks from the manifest. `DefaultTrackSelector` applies the resolution cap and codec preference. Fallback: `MergingMediaSource` (video-only + audio-only) if a manifest fails |
| `MPVPlayerScreen` transport | Compose overlay: play/pause, ±10 s with **hold-to-accelerate on left/right**, Quality (res · fps · codec), Audio (dubs, original by default), Subtitles (Invidious WebVTT through `SubtitleConfiguration`) |
| Live detection from `liveNow` | Same rule. HLS only when `isLive` |
| `SponsorBlock` (hash prefix) | 1:1 port, skip toast, paused while scrubbing or live |
| `NowPlaying` | Media3 `MediaSession`. Assistant "pause/play" and remote media keys come free |
| Idle-timer disable | `keepScreenOn` while playing |
| `Library` / `ProfileStore` (UserDefaults) | Room tables: profiles, history, saved, followed, resume, blocked, watched dates, search history, approved channels. **No related-video trimming** |
| Home recommender (co-occurrence, "Because you watched", followed uploads) | 1:1 logic port |
| Profiles, PIN, Kids allowlist, `ScreenTime` | 1:1 logic port. Screen time counts only while playing |
| `RemoteServer` (`GET /`, `GET /status`, `POST /play`, `?t=`, incognito) | Same API on `:8090`, so **the browser extensions work unchanged**. Never on kids profiles |
| `YouTubeLink` | 1:1 port + unit tests |
| Torrents (Prowlarr, TorrServer, queue, OpenSubtitles, TMDb) | Phase 7 (see below) |
| Top Shelf image | Launcher banner (320×180) + optional Google TV **Watch Next** row (Continue Watching on the TV home screen) |

---

## 4. Phases

Each phase ends with something running on the TV. **De-risk playback and UI performance first.**

### Phase 0: Setup and device probe
- ✅ **Mac:** JDK 21 (Homebrew), SDK command-line tools, platform 37.2, build-tools, and a Google
  TV emulator (API 31, 2 GB RAM). Release keystore in `~/.ftube` (**back it up**). Android
  Studio is optional; it's worth installing for the profiler once the TV is here.
- ✅ Server manifest checked (findings in §2.1).
- ⏳ **TV:** Settings → System → About → click *Android TV OS build* 7× to unlock Developer options.
  Enable USB/network debugging. Give the TV a **DHCP reservation** so its IP stays fixed.
- `adb connect <tv-ip>:5555` and accept the prompt on the TV.
- `android/scripts/probe.sh` records: Android API level, RAM, CPU, `MediaCodecList` (VP9 Profile 2
  HDR? AV1? HEVC?), display modes and HDR capabilities. **The results set** `minSdk`, the default
  codec preference and the quality cap.

### Phase 1: Skeleton and playback spike (go/no-go)
Built and running on the emulator (✅). The exit criteria below still need the real TV (⏳).
- Gradle project, Compose for TV, launcher banner, `LEANBACK_LAUNCHER` intent.
- Minimal Invidious client: trending, search, video details.
- ExoPlayer on the DASH manifest, direct and proxied.
- `android/scripts/deploy.sh`: `assembleRelease` → `adb install -r` → `am start`.
- **Exit criteria:** on the TV, a **4K60 VP9** video, an **HDR** video and a 1080p H.264 video
  play without dropped frames, and seeking works. A 50-card trending grid scrolls smoothly in a
  **release** build. If the grid janks, switch the grids to `RecyclerView` now, before more UI
  gets built on top.

### Phase 2: Browsing parity
- All tabs. Room-backed library, resume positions, progress bars.
- Long-press context menu (Save, Follow, Hide, Approve for kids). Build it lazily, not on every
  render (the A8 `.contextMenu` lesson).
- Home recommender rows. Channels with continuation paging. Search history and suggestions.

### Phase 3: Player parity and TV polish
- Transport overlay with D-pad seek acceleration (10 s → 30 → 60 → 120).
- Quality, audio and subtitle pickers. SponsorBlock. `MediaSession`.
- Options: resolution cap (now up to 2160), codec preference (AV1 / VP9 / H.264), HDR on/off,
  **match frame rate** (`setVideoChangeFrameRateStrategy`), direct vs proxy.
- Tuning knobs to try on the device: tunneled playback (common on MediaTek TVs) and buffer sizes.

### Phase 4: Profiles, kids and screen time
- Profile picker, PINs, kids allowlist (Home, Channels, scoped search), daily budget and the
  goodnight screen. Options hidden on kids profiles.

### Phase 5: Phone push
- The `:8090` server with the same endpoints and page, plus `_ftube._tcp` advertising.
- Optional foreground service so pushes work while another app is open. To let a push **bring
  fTube to the front**, grant overlay permission once via
  `adb shell appops set com.futube.app SYSTEM_ALERT_WINDOW allow`. That's possible because we
  sideload.

### Phase 6: Move the Apple TV data across
- tvOS: add `GET /export` to `RemoteServer`, returning JSON for profiles, history, saved,
  followed, resume, blocked, approved channels and settings. Leave out the API keys and passwords.
- Android: Options → *Import from Apple TV* (enter its IP), one time only. Decide whether PINs
  migrate or get set again.

### Phase 7: Torrents
- Prowlarr results in combined search, TorrServer streaming, the background queue and banner,
  OpenSubtitles and TMDb.
- ExoPlayer plays MKV over TorrServer's HTTP stream. Test AC3/EAC3 passthrough, **DTS/TrueHD**
  (probably needs the Media3 FFmpeg audio decoder) and **ASS subtitles** (ExoPlayer's support is
  weak). If those fall short, add **libmpv (mpv-android)** as a second engine for torrents only.

### Phase 8: Making it *the* video app (stretch)
- Google TV **Watch Next** integration, so Continue Watching appears on the home screen.
- Pin fTube first in the Apps row.
- Remap the remote's **YouTube button** to fTube, either with an accessibility-service key
  mapper or with Button Mapper.
- Optionally hide the stock YouTube app (`pm disable-user`). This is reversible.

---

## 5. Risks

| Risk | Mitigation |
|---|---|
| Compose for TV is janky on a budget SoC | Measure in Phase 1 with release builds and a Baseline Profile. `RecyclerView` fallback |
| The TV reports AV1 but stutters at 4K60 | Codec preference setting. Default from the Phase 0 probe and Phase 1 tests |
| Google TV kills background apps on low RAM | Save state, restore on relaunch, foreground service for the remote server |
| **Losing the signing keystore** means no in-place upgrade (uninstall = data loss) | Back up the keystore and its passwords outside the repo on day one |
| No touch surface on the remote | D-pad seek design in Phase 3. Media keys through `MediaSession` |
| Invidious or YouTube stream breakage | Unchanged from today: the user's own server, direct/proxy toggle |
| Two apps to maintain if the Apple TV stays in use | Logic ports 1:1 and keeps the same names, so fixes carry across |

---

## 6. What carries over unchanged
- The Invidious server, the Chrome/Firefox extensions, the remote web page and its HTTP contract.
- SponsorBlock's privacy approach, the recommender logic, profile and kids rules, and
  `YouTubeLink` parsing.
- About 10.8k lines of Swift get rewritten in Kotlin. The service and model layers port almost line
  for line. The UI is new.
