# Play on fTube — browser extension

Sends the YouTube video you're looking at to fTube on your Apple TV. Works in Chrome and
Firefox from the same folder.

## Install

**Chrome / Edge / Brave**

1. Go to `chrome://extensions`
2. Turn on **Developer mode** (top right)
3. **Load unpacked** → pick this `extension/` folder

**Firefox**

1. Go to `about:debugging#/runtime/this-firefox`
2. **Load Temporary Add-on…** → pick `manifest.json` in this folder

Firefox unloads temporary add-ons when it restarts. To make it stick, sign it through
[addons.mozilla.org](https://addons.mozilla.org/developers/) or use Firefox Developer Edition
with `xpinstall.signatures.required` set to false.

## Setup

Open fTube on the Apple TV, go to **Options → Send from Phone or Browser**, and it shows an
address like `192.168.1.42:8090`. Click the extension's toolbar icon and type that in — it's
remembered from then on.

## Use

- **Toolbar button** on any YouTube page → *Play on Apple TV*
- **Right-click a YouTube link** anywhere → *Play on fTube*
- **Right-click a watch page** → *Play this on fTube*

Links with a timestamp (`?t=90`) start at that point.

## Notes

**fTube has to be open on the TV.** tvOS suspends apps that aren't on screen, so the app can't
listen for links in the background. If you want the TV to wake and launch fTube by itself, point
the extension at a [pyatv](https://pyatv.dev) relay instead of the TV — the address is just a URL
and the relay speaks the same `/play` API.

**Why the requests come from the background script.** A page on `https://youtube.com` can't POST
to `http://192.168.x.x` — that's mixed content, and Chrome's private-network rules block it too.
The extension's background context, holding a host permission, can. That's also why `host_permissions`
is `http://*/*`: your Apple TV's address is configured at runtime, so it can't be listed literally.

**No YouTube page access.** The extension never injects a content script. It reads the active
tab's URL when you click it (`activeTab`) and nothing else.
