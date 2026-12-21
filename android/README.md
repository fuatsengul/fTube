# fTube for Android TV

The Google TV port of fTube, built first for a **TCL 55A300W NXTVISION**. The full plan is in
[`../docs/android-tv-port-plan.md`](../docs/android-tv-port-plan.md).

<p align="center">
  <img src="../docs/screenshots/tv-home.jpg" alt="Home" width="49%">
  <img src="../docs/screenshots/tv-movies.jpg" alt="Movies" width="49%">
</p>

**Status:** feature parity with the tvOS app, running on the Google TV emulator and two TCL Google TVs.
The Google TV interface uses a D-pad and the TV’s keyboard and voice input.

- **Profiles:** "Who's watching?", kids profiles, PINs, the profile editor, daily screen time with
  the sleeping-animal screen, and the picker again after 10 minutes away.
- **Navigation** — The slim rail highlights the current tab. At the top level, press Back or
  Left at the edge to open the menu. Move with Up and Down, then press Right or OK to
  open a tab. Back closes the menu and **Exit fTube** leaves the app. Within a tab,
  Right or OK enters a filter’s results. Back returns to the filter.
  A dot beside Torrents indicates queue activity. Open Torrents for details.
- **Home** — Adult profiles open on Continue Watching when there are unfinished videos.
  The preview follows the first row and scrolls away when you move down to Movies,
  Shows, Recently Watched or Saved. Long-press a video and choose **Reset Playback Position** to start over across
  devices while keeping history, saves and likes. Recommendations live under **For You**.
  Kids retain their curated Home.
- **Movies and Shows** — Open the dedicated sidebar tabs for the full synced household lists,
  even without TorrServer. Filter movies by watched status or shows by episode activity.
  The sync server’s TMDb key enables Trending, Top Rated, voice or keyboard search and
  episode guides. Open a title to add it to the shared list or confirm removal. In Shows,
  select a season and hold OK on an episode to toggle its watched status for this profile.
  **Find releases** needs Prowlarr and TorrServer. For a season pack, select an episode
  first so fTube can match the correct video file.
- **Trailers and ratings** — Select **Watch trailer** on a movie to play a linked YouTube
  trailer through Invidious. Hold OK for more trailers or a search. If there is no linked
  trailer, select a search result yourself. Trailers stay out of history and Continue Watching.
  Movie and show details display IMDb ratings from the sync server and TMDb classifications
  in order of preference (SE, US, GB). For Rotten Tomatoes critics' scores, enter your
  [MDBList key](https://docs.mdblist.com/docs/api) in **Options → Ratings → Save & Test**.
  The household shares this setting. The TV sends the title type and TMDb ID to MDBList
  when opening details and caches scores for six hours. Leave the key blank to disable.
- **Search:** YouTube only. The search bar opens the TV's own keyboard (its voice key, and typing
  from the Google TV phone app, work too); results update above the keyboard as you type. Also a
  mic button and recent searches.
- **Library:** channel pages, follow and kids approval, long-press menus, hiding.
- **Torrents:** its own tab. **Streaming** at the top lists this TV's queue (state, buffer
  progress, speed, peers) and anything else TorrServer is holding, such as a stream another TV
  started. Below that are a Prowlarr search, which runs on the keyboard's Search key rather than
  per keystroke, and its own recent searches. Movies, Shows and Torrents search eligible
  Prowlarr indexers independently. The first matching result starts a short wait for
  other sources. **Check all** gives slower indexers the full 15-second search window.
  Press Back to cancel or choose **Retry** after a timeout. OpenSubtitles is in the player.
- **Send from phone:** the remote server.
- **Sync across TVs:** with an [ftube-sync](../sync-server/README.md) server (Options → Sync
  Across TVs), every TV shares profiles, libraries, kids' screen time (one daily budget across
  all TVs) and the server addresses and keys. Give each TV a distinct name under **This TV**.
  Open the same server in a browser and select the same profile to share progress and recent
  searches. The YouTube and Torrents tabs keep separate lists.
- **Move to TV** — Open fTube on the other TV with the same sync server. In the adult
  player, choose **Move to TV**, then choose the room. Confirm before replacing existing
  playback. fTube pauses here and checks that the destination plays the same video on
  the same profile near your position. If the move cannot be confirmed, check the
  destination before resuming here. Private playback is excluded. Update both TVs and
  the sync server for file selection in multi-file torrents.
- **Player:** writes its own DASH manifest so it can choose between AV1, VP9 and H.264, and
  between SDR and HDR. It has Quality, Audio and Subtitles menus, subtitle timing, SponsorBlock,
  and skip steps of 10/30/60/120 s. The stats overlay is under Options → Playback → Playback
  statistics.

## Build and run

Requirements: JDK 21 (`brew install openjdk@21`) and the Android SDK in `~/Library/Android/sdk`
with platform 37.2. `local.properties` points at the SDK and holds your default server:

```properties
sdk.dir=/Users/you/Library/Android/sdk
ftube.defaultServer=http://192.168.1.118:3000
```

```bash
scripts/emulator.sh &              # Google TV emulator (API 31, 2 GB RAM)
scripts/deploy.sh --emulator       # release build → emulator
scripts/deploy.sh                  # release build → the TV (IP in scripts/tv.txt)
scripts/provision.sh [--emulator]  # servers and keys from ~/.ftube/provision.env
./gradlew :app:testDebugUnitTest   # playback and sync tests
```

For the TV itself: `scripts/debloat.sh` turns off TCL's and Google's ad and tracking apps.
`scripts/replace-launcher.sh` swaps Google TV's home screen for an ad-free launcher you've
installed (TV Launcher by default). Both take `--undo`.

fTube keeps listening while another app is on screen: a foreground service holds the sync
server's command channel open (so the TV stays online on the web page) and the `:8090` link
receiver up, and it starts at boot and after an update. A link or "Play on this TV" brings fTube to
the front, which Android only allows with Display over other apps. Grant that once per TV, and on
TCL firmware with an auto-start list, allow boot start too:

```bash
adb shell appops set com.futube.app SYSTEM_ALERT_WINDOW allow
adb shell cmd appops set com.futube.app AUTO_START allow     # TCL, where the operation exists
adb shell dumpsys deviceidle whitelist +com.futube.app       # keep the network in idle
```

To play a video directly over adb. It plays once a profile is chosen, and `--ez autoprofile true`
picks the first profile for you:

```bash
adb shell am start -n com.futube.app/.MainActivity --ez autoprofile true --es videoId NNS5Piu-EII
```

Secrets never live in the repo. `scripts/provision.sh` reads them from `~/.ftube/provision.env`
(one `provisionX=value` per line) and sends them to a fresh install as intent extras. By hand it
looks like this, and any subset works:

```bash
adb shell am start -n com.futube.app/.MainActivity \
  --es provisionServerURL http://192.168.1.118:3000 \
  --es provisionTorrServerURL … --es provisionProwlarrURL … --es provisionProwlarrKey … \
  --es provisionOpenSubtitlesKey … --es provisionOpenSubtitlesUser … --es provisionOpenSubtitlesPassword … \
  --es provisionTMDbKey … --es provisionSyncURL http://192.168.1.118:3100 --es provisionSyncToken …
```

With sync, a new TV needs only `provisionSyncURL` and `provisionSyncToken`: it picks up the
servers and keys from the family. `../sync-server/deploy.sh` adds both to `provision.env`.

To see why a quality is or isn't offered: `adb logcat -s EventLogger` lists every track with its
`supported=` verdict. `adb shell setprop log.tag.fTubeLoad DEBUG` logs each segment fetch.

**Signing:** release builds are signed with `~/.ftube/ftube-release.jks`, which
`scripts/make-keystore.sh` creates. **Back up `~/.ftube`.** Without that key, updates can't
install over the app, and uninstalling wipes all data. The debug build installs as a separate app
(`com.futube.app.debug`).

## When the TV arrives

1. **Network:** plug in Ethernet if you can. 4K HDR streams run at 25–30 Mbps. Then give the TV a
   fixed IP in the router (DHCP reservation).
2. **Developer mode:** Settings → System → About → click *Android TV OS build* 7 times. Then
   Settings → System → Developer options → turn on **USB debugging**. If there is also a
   *Wireless debugging* entry, turn that on too.
3. **Connect:** `echo <tv-ip> > scripts/tv.txt`, then run `scripts/deploy.sh`. The TV asks
   *Allow USB debugging?*: tick **Always allow** and run the script again. If the TV only offers
   Wireless debugging, run `adb pair <ip>:<pair-port>` with the code it shows, then
   `adb connect <ip>:<port>`.
4. **Probe:** `scripts/probe.sh` saves `probe/<model>-<date>.txt` with the Android version, SoC,
   RAM, UI resolution and density, display modes, HDR and decoders. fTube's own view of the
   decoders is under **Options → Playback → This TV**.
5. **Go/no-go playback tests.** Turn on Options → Playback → Playback statistics and watch the
   overlay. Dropped frames should stay at 0.

   | Test | How |
   |---|---|
   | 4K60 HDR | `--es videoId NNS5Piu-EII`. Expect `AV1 HDR` or `VP9 HDR`, 3840×2160, a hardware decoder (not `c2.android.*`) |
   | 4K60 SDR | the same video with Options → Playback → HDR Off |
   | 1080p H.264 | Options → Playback → Video codec → H.264 |
   | Live | any live stream from Search (plays over HLS) |
   | 24 fps film trailer | check for judder; try Settings → Display & Sound → Advanced → *Match content frame rate* |
   | Proxy | Options → Playback → Proxy On, replay the 4K video |

6. **Remote navigation** — Check the release build with enough titles to scroll.

   | Remote sequence | Expected result |
   |---|---|
   | Home → Down twice → Up twice | The preview scrolls away and returns. The focused row stays readable. |
   | Movies → a filter → immediately press Right | The highlighted filter opens. OK also enters its grid. |
   | Choose a poster several rows down → Back → Right | Focus returns to the same poster if it is still available. |
   | Back to filters → Back to menu → Back | The menu closes and focus returns to the filter. |
   | History → Clear history | Cancel has initial focus. Press Back to dismiss. |
   | Empty Channels page → Left | The menu opens even when there are no channel tiles. |

Send me the probe file and the stats-overlay numbers, and the codec defaults get tuned for this
TV.
