# fTube for Android TV

The Google TV port of fTube, built first for a **TCL 55A300W NXTVISION**. The full plan is in
[`../docs/android-tv-port-plan.md`](../docs/android-tv-port-plan.md).

**Status:** feature parity with the tvOS app, running on the Google TV emulator and a TCL Google TV.
It started as a point-for-point copy of the tvOS layout; Search and Torrents now differ on purpose:

- **Profiles:** "Who's watching?", kids profiles, PINs, the profile editor, daily screen time with
  the sleeping-animal screen, and the picker again after 10 minutes away.
- **Shell:** the sidebar (Back at the top level, or Left at the content's edge), with Home,
  Channels, Search, Torrents (when TorrServer is set), Saved, History and Options.
- **Home:** Recently Watched, Recommended, "Because you watched" and channel categories.
- **Search:** YouTube only. The search bar opens the TV's own keyboard (its voice key, and typing
  from the Google TV phone app, work too); results update above the keyboard as you type. Also a
  mic button and recent searches.
- **Library:** channel pages, follow and kids approval, long-press menus, hiding.
- **Torrents:** its own tab. **Streaming** at the top lists this TV's queue (state, buffer
  progress, speed, peers) and anything else TorrServer is holding, such as a stream another TV
  started. Below that are a Prowlarr search, which runs on the keyboard's Search key rather than
  per keystroke, and its own recent searches. OpenSubtitles in the player.
- **Send from phone:** the remote server.
- **Sync across TVs:** with an [ftube-sync](../sync-server/README.md) server (Options → Sync
  Across TVs), every TV shares profiles, libraries, kids' screen time (one daily budget across
  all TVs) and the server addresses and keys.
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
./gradlew :app:testDebugUnitTest   # stream-planner / manifest tests
```

For the TV itself: `scripts/debloat.sh` turns off TCL's and Google's ad and tracking apps.
`scripts/replace-launcher.sh` swaps Google TV's home screen for an ad-free launcher you've
installed (Projectivy by default). Both take `--undo`.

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

6. **UI speed:** scroll Home quickly with the D-pad in the release build. If it stutters, the grids
   move to `RecyclerView` before more UI goes on top (see the plan, Phase 1).

Send me the probe file and the stats-overlay numbers, and the codec defaults get tuned for this
TV.
