const api = globalThis.browser ?? globalThis.chrome;

const videoBox = document.getElementById("video");
const addressField = document.getElementById("address");
const sendButton = document.getElementById("send");
const status = document.getElementById("status");

let currentURL = null;

// A light check so the popup can say what it found. The Apple TV does the authoritative
// parse — this only decides what to show and whether to enable the button.
function videoID(url) {
  try {
    const parsed = new URL(url);
    const valid = (id) => /^[A-Za-z0-9_-]{11}$/.test(id ?? "");

    const v = parsed.searchParams.get("v");
    if (valid(v)) return v;

    const segments = parsed.pathname.split("/").filter(Boolean);
    if (parsed.hostname.endsWith("youtu.be") && valid(segments[0])) return segments[0];

    const index = segments.findIndex((s) => ["shorts", "embed", "live", "v"].includes(s));
    if (index >= 0 && valid(segments[index + 1])) return segments[index + 1];
  } catch {
    // not a URL we can read
  }
  return null;
}

async function init() {
  const { address } = await api.storage.sync.get("address");
  if (address) addressField.value = address;

  const [tab] = await api.tabs.query({ active: true, currentWindow: true });
  currentURL = tab?.url ?? null;
  const id = currentURL ? videoID(currentURL) : null;

  if (id) {
    videoBox.textContent = tab.title || id;
    sendButton.disabled = false;
  } else {
    videoBox.innerHTML = '<span class="muted">No YouTube video on this tab.</span>';
    sendButton.disabled = true;
  }
  if (!address) addressField.focus();
}

addressField.addEventListener("change", () => {
  api.storage.sync.set({ address: addressField.value.trim() });
});

sendButton.addEventListener("click", async () => {
  await api.storage.sync.set({ address: addressField.value.trim() });
  sendButton.disabled = true;
  status.textContent = "Sending…";
  status.className = "";

  const result = await api.runtime.sendMessage({ type: "play", url: currentURL });

  if (result?.ok) {
    status.textContent = "Playing on the Apple TV.";
    status.className = "ok";
    setTimeout(() => window.close(), 900);
  } else {
    status.textContent = result?.error ?? "Something went wrong.";
    status.className = "err";
    sendButton.disabled = false;
  }
});

init();
