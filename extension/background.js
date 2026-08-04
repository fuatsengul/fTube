// Talks to fTube on the Apple TV.
//
// Every request to the TV happens *here*, in the background context, rather than in a content
// script. A page on https://youtube.com can't POST to http://192.168.x.x without tripping mixed
// content and Chrome's private-network rules; the extension background context, holding an
// explicit host permission, can.

const api = globalThis.browser ?? globalThis.chrome;

const DEFAULT_PORT = 8090;

// MARK: - Settings

async function endpoint() {
  const { address } = await api.storage.sync.get("address");
  return normalize(address);
}

// Accepts "192.168.1.42", "192.168.1.42:8090" or a full URL, and returns a base URL.
function normalize(address) {
  if (!address) return null;
  let text = address.trim().replace(/\/+$/, "");
  if (!text) return null;
  if (!/^https?:\/\//i.test(text)) text = `http://${text}`;
  try {
    const url = new URL(text);
    if (!url.port && url.protocol === "http:") url.port = DEFAULT_PORT;
    return url.origin;
  } catch {
    return null;
  }
}

// MARK: - Sending

async function play(rawURL) {
  const base = await endpoint();
  if (!base) {
    return { ok: false, error: "Set your Apple TV's address in the extension first." };
  }
  try {
    const response = await fetch(`${base}/play`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ url: rawURL }),
    });
    const result = await response.json().catch(() => ({}));
    if (response.ok) return { ok: true, videoId: result.videoId };
    return { ok: false, error: result.error || `fTube said ${response.status}.` };
  } catch {
    // The most common cause by far, given the app can't run in the background.
    return { ok: false, error: "Couldn't reach fTube. Is it open on the Apple TV?" };
  }
}

// MARK: - Context menu

api.runtime.onInstalled.addListener(() => {
  api.contextMenus.create({
    id: "ftube-play-link",
    title: "Play on fTube",
    contexts: ["link"],
    targetUrlPatterns: ["*://*.youtube.com/*", "*://youtu.be/*"],
  });
  api.contextMenus.create({
    id: "ftube-play-page",
    title: "Play this on fTube",
    contexts: ["page"],
    documentUrlPatterns: ["*://*.youtube.com/watch*", "*://*.youtube.com/shorts/*"],
  });
});

api.contextMenus.onClicked.addListener(async (info, tab) => {
  const target = info.linkUrl || info.pageUrl || tab?.url;
  if (!target) return;
  const result = await play(target);
  notify(result);
});

function notify(result) {
  // Context-menu clicks have no UI of their own, so say something either way.
  api.notifications?.create({
    type: "basic",
    iconUrl: "icon128.png",
    title: result.ok ? "Playing on fTube" : "fTube",
    message: result.ok ? (result.videoId ?? "Sent to the Apple TV.") : result.error,
  });
}

// MARK: - Popup

api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (message?.type !== "play") return;
  play(message.url).then(sendResponse);
  return true; // keep the message channel open for the async reply
});
