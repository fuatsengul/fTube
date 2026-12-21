// fTube web: the household's library, search and "play on TV", in a browser.
//
// It's a sync client like the TVs: it pulls every record from /v1/sync, keeps them in memory,
// and writes changes back as records (device "web"). Searches go through the server, which holds
// the keys. See ../README.md for the record vocabulary.

// region Basics

const $ = (sel, el = document) => el.querySelector(sel);
const ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ESC[c]);
const enc = encodeURIComponent;

const ICONS = {
  reset: '<path d="M4 10a8 8 0 1 1 1 7M4 4v6h6M12 8v5l3 2"/>',
  sync: '<path d="M20 11a8 8 0 0 0-14-4L4 9m0-5v5h5m-5 4a8 8 0 0 0 14 4l2-2m0 5v-5h-5"/>',
  home: '<path d="M3 11l9-8 9 8v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/>',
  film: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M7 4v16M17 4v16M3 9h4M3 15h4M17 9h4M17 15h4"/>',
  tv: '<rect x="3" y="5" width="18" height="12" rx="2"/><path d="M8 21h8M12 17v4"/>',
  shows: '<rect x="3" y="7" width="18" height="13" rx="2"/><path d="M8 3l4 4 4-4"/>',
  users: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c0-3.6 2.9-6 6.5-6s6.5 2.4 6.5 6"/><circle cx="17" cy="9" r="2.5"/><path d="M16 14.2c3 .2 5.5 2.3 5.5 5.8"/>',
  history: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  channel: '<rect x="3" y="3" width="18" height="18" rx="4"/><circle cx="12" cy="10" r="3"/><path d="M7 19c.8-2.6 2.7-4 5-4s4.2 1.4 5 4"/>',
  sliders: '<path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12"/><circle cx="16" cy="6" r="2"/><circle cx="10" cy="12" r="2"/><circle cx="18" cy="18" r="2"/>',
  more: '<circle cx="5" cy="12" r="1.5"/><circle cx="12" cy="12" r="1.5"/><circle cx="19" cy="12" r="1.5"/>',
  play: '<path d="M8 5v14l11-7z" fill="currentColor" stroke="none"/>',
  pause: '<path d="M7 5h3.5v14H7zM13.5 5H17v14h-3.5z" fill="currentColor" stroke="none"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  check: '<path d="M5 12.5l4.5 4.5L19 7"/>',
  x: '<path d="M6 6l12 12M18 6L6 18"/>',
  bookmark: '<path d="M6 3h12v18l-6-4.5L6 21z"/>',
  bookmarkOn: '<path d="M6 3h12v18l-6-4.5L6 21z" fill="currentColor"/>',
  like: '<path d="M7 10v11H4V10zM7 10l4-7c1.7 0 2.7 1.2 2.3 2.9L12.6 9H19a2 2 0 0 1 2 2.3l-1.3 7.5A2.5 2.5 0 0 1 17.2 21H7"/>',
  likeOn: '<path d="M7 10v11H4V10zM7 10l4-7c1.7 0 2.7 1.2 2.3 2.9L12.6 9H19a2 2 0 0 1 2 2.3l-1.3 7.5A2.5 2.5 0 0 1 17.2 21H7z" fill="currentColor"/>',
  magnet: '<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',
  shield: '<path d="M12 3l8 3v6c0 4.5-3.4 8.3-8 9-4.6-.7-8-4.5-8-9V6z"/><path d="M8.5 12l2.5 2.5 4.5-5"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5h4"/>',
  back: '<path d="M15 5l-7 7 7 7"/>',
  cast: '<path d="M3 8V6a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-6"/><path d="M3 12a8 8 0 0 1 8 8M3 16a4 4 0 0 1 4 4"/><circle cx="3.5" cy="19.5" r=".8" fill="currentColor"/>',
  device: '<rect x="6" y="2" width="12" height="20" rx="2.5"/><path d="M11 18h2"/>',
  minimize: '<path d="M6 9l6 6 6-6"/>',
  expand: '<path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"/>',
  chevron: '<path d="M7 10l5 5 5-5"/>',
  stop: '<rect x="6" y="6" width="12" height="12" rx="1.5" fill="currentColor" stroke="none"/>',
  back10: '<path d="M4 12a8 8 0 1 0 2.3-5.6"/><path d="M4 4v4h4"/><text x="12" y="15.5" font-size="7.5" font-weight="700" text-anchor="middle" fill="currentColor" stroke="none" font-family="system-ui">10</text>',
  fwd30: '<path d="M20 12a8 8 0 1 1-2.3-5.6"/><path d="M20 4v4h-4"/><text x="12" y="15.5" font-size="7.5" font-weight="700" text-anchor="middle" fill="currentColor" stroke="none" font-family="system-ui">30</text>',
  cc: '<rect x="3" y="5" width="18" height="14" rx="3"/><path d="M10.5 10.2a2.3 2.3 0 1 0 0 3.6M16.5 10.2a2.3 2.3 0 1 0 0 3.6"/>',
  upload: '<path d="M12 16V4M7 9l5-5 5 5M5 20h14"/>',
  remote: '<rect x="7" y="2" width="10" height="20" rx="3"/><circle cx="12" cy="8" r="2"/><path d="M10 14h4M10 17h4"/>',
  qr: '<path d="M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h2v2h-2zM18 18h2v2h-2zM14 18h2v2h-2zM18 14h2v2h-2z"/>',
  fwd10: '<path d="M20 12a8 8 0 1 1-2.3-5.6"/><path d="M20 4v4h-4"/><text x="12" y="15.5" font-size="7.5" font-weight="700" text-anchor="middle" fill="currentColor" stroke="none" font-family="system-ui">10</text>',
  vol: '<path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/>',
  volLow: '<path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z"/><path d="M15.5 9a4 4 0 0 1 0 6"/>',
  volOff: '<path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z"/><path d="M16 9.5l5 5M21 9.5l-5 5"/>',
  pip: '<rect x="3" y="5" width="18" height="14" rx="2"/><rect x="12" y="11.5" width="6.5" height="5" rx="1" fill="currentColor" stroke="none"/>',
  shrink: '<path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5"/>',
  download: '<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',
};
const icon = (name, cls = '') =>
  `<svg class="ic ${cls}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICONS[name] || ''}</svg>`;

function uuid() {
  const b = crypto.getRandomValues(new Uint8Array(16));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  const h = [...b].map((x) => x.toString(16).padStart(2, '0')).join('');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

const dur = (s) => {
  s = Math.round(s || 0);
  if (s <= 0) return '';
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
  return h ? `${h}:${String(m).padStart(2, '0')}:${String(sec).padStart(2, '0')}` : `${m}:${String(sec).padStart(2, '0')}`;
};
const size = (b) => {
  if (!b) return '';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  let i = 0;
  while (b >= 1024 && i < u.length - 1) { b /= 1024; i++; }
  return `${b.toFixed(b < 10 && i > 2 ? 1 : 0)} ${u[i]}`;
};
const minutes = (s) => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;
const today = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};
const dayLabel = (ms) => {
  const d = new Date(ms), t = new Date();
  const start = (x) => new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime();
  const diff = Math.round((start(t) - start(d)) / 86400000);
  if (diff === 0) return 'Today';
  if (diff === 1) return 'Yesterday';
  if (diff < 7) return d.toLocaleDateString(undefined, { weekday: 'long' });
  return d.toLocaleDateString(undefined, { day: 'numeric', month: 'long', year: d.getFullYear() === t.getFullYear() ? undefined : 'numeric' });
};
const ago = (ms) => {
  const s = Math.max(0, (Date.now() - ms) / 1000);
  if (s < 60) return 'just now';
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  return `${Math.floor(s / 86400)} d ago`;
};

let toastTimer;
function toast(msg, isError = false) {
  const el = $('#toast');
  el.textContent = msg;
  el.className = `show ${isError ? 'error' : ''}`;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (el.className = ''), isError ? 5000 : 2600);
}

// endregion

// region Server and records

/** Who this browser is signed in as: the household's owner (the token the TVs use), or a family
 *  member on their own profile, signed in by a link from the Family page. */
let me = (() => { try { return JSON.parse(localStorage.getItem('ftube.me') || 'null'); } catch { return null; } })();
const isMember = () => me?.role === 'member';
function setMe(v) {
  me = v;
  if (v) localStorage.setItem('ftube.me', JSON.stringify(v));
  else localStorage.removeItem('ftube.me');
}

const auth = {
  get token() { return localStorage.getItem('ftube.token') || ''; },
  set token(v) {
    if (v !== auth.token) resetSync();
    if (v) localStorage.setItem('ftube.token', v);
    else { localStorage.removeItem('ftube.token'); setMe(null); }
    setMediaCookie();
  },
};

/** How this device names itself in the Family page's list: "iPhone · Safari". */
function deviceLabel() {
  const ua = navigator.userAgent;
  const os = /iPhone/.test(ua) ? 'iPhone'
    : /iPad/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) ? 'iPad'
    : /Android/.test(ua) ? (/Mobile/.test(ua) ? 'Android phone' : 'Android tablet')
    : /Mac OS X/.test(ua) ? 'Mac' : /Windows/.test(ua) ? 'Windows PC' : /CrOS/.test(ua) ? 'Chromebook' : /Linux/.test(ua) ? 'Linux' : 'Browser';
  const browser = /Edg\//.test(ua) ? 'Edge' : /Firefox\/|FxiOS/.test(ua) ? 'Firefox' : /CriOS|Chrome\//.test(ua) ? 'Chrome' : /Safari\//.test(ua) ? 'Safari' : '';
  return browser ? `${os} · ${browser}` : os;
}

// The <video> element can't send the token as a header, so the streams under /api/watch and
// /api/torrent/stream also accept it from this cookie (for reading only).
function setMediaCookie() {
  const t = auth.token;
  document.cookie = t ? `ftube_token=${encodeURIComponent(t)}; path=/api/; max-age=31536000; SameSite=Strict`
    : 'ftube_token=; path=/api/; max-age=0; SameSite=Strict';
}

/** This browser's own id: names its share of a kid's screen time, like a TV's install id. */
const deviceId = localStorage.getItem('ftube.device') || (() => {
  const id = `web-${Math.random().toString(36).slice(2, 10)}`;
  localStorage.setItem('ftube.device', id);
  return id;
})();

async function api(path, { method = 'GET', body, token = auth.token } = {}) {
  const res = await fetch(path, {
    method,
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  if (res.status === 401 && token === auth.token) {
    auth.token = '';
    render();
    throw new Error('Signed out: the token was rejected.');
  }
  const text = await res.text();
  let data;
  try { data = text ? JSON.parse(text) : {}; } catch { data = { error: text.trim() }; }
  if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
  return data;
}

const db = {
  records: new Map(), pending: new Map(), cursor: 0, offset: 0, ready: false,
  syncing: null, error: '', lastSuccess: 0, session: 0,
};

function resetSync() {
  db.session++;
  db.records.clear();
  db.pending.clear();
  db.cursor = db.offset = db.lastSuccess = 0;
  db.ready = false;
  db.error = '';
  cache.clear();
}

function syncButton() {
  const count = db.pending.size;
  const label = db.error ? (count ? `${count} waiting` : 'Retry sync') : db.syncing ? 'Syncing' : 'Synced';
  const detail = db.error || (db.lastSuccess ? `Last synced at ${new Date(db.lastSuccess).toLocaleTimeString()}` : label);
  return `<button class="sync-btn ${db.error ? 'failed' : ''}" data-act="sync" title="${esc(detail)} · Sync now"
    aria-label="${label}. Sync now">${icon('sync')}<span>${label}</span></button>`;
}

function paintSync() {
  const btn = $('.sync-btn');
  if (btn) btn.outerHTML = syncButton();
}

const recordId = (r) => `${r.ns}/${r.key}`;
function ingest(r) {
  db.records.set(recordId(r), r);
  if (r.ns === 'setting' && r.key === 'mdbListAPIKey') {
    for (const k of cache.keys()) if (k.startsWith('ratings:')) cache.delete(k);
  }
}

async function syncNow() {
  const session = db.session;
  while (db.syncing) await db.syncing.catch(() => {});
  if (!auth.token || session !== db.session) return;
  const batch = [...db.pending.values()];
  db.syncing = (async () => {
    let since = db.cursor, first = true, res;
    let dirty = !db.ready;
    do {
      const sent = Date.now();
      res = await api('/v1/sync', { method: 'POST', body: { device: deviceId, since, changes: first ? batch : [] } });
      if (session !== db.session) return;
      if (!Array.isArray(res.changes) || !Number.isSafeInteger(res.seq) || !Number.isFinite(res.now)) {
        throw new Error('Invalid sync response');
      }
      db.offset = res.now - (sent + Date.now()) / 2;
      if (first) {
        // A second click while this request was in flight belongs to the next batch.
        for (const r of batch) if (db.pending.get(recordId(r)) === r) db.pending.delete(recordId(r));
        first = false;
      }
      for (const r of [...(res.conflicts || []), ...res.changes]) {
        if (db.pending.has(recordId(r))) continue;
        ingest(r);
        dirty = true;
      }
      since = res.seq;
    } while (res.more);
    db.cursor = since;
    db.ready = true;
    db.error = '';
    db.lastSuccess = Date.now();
    if (dirty) {
      changed();
      if (pl.open) renderPlayerBar();
    }
  })();
  paintSync();
  try {
    await db.syncing;
  } catch (e) {
    if (session === db.session) {
      db.error = e.message;
      if (!db.ready) changed();
    }
    throw e;
  } finally {
    db.syncing = null;
    paintSync();
  }
}

const now = () => Math.round(Date.now() + db.offset);

async function write(changes) {
  if (!auth.token || !db.ready) return;
  for (const r of changes) {
    const previous = db.records.get(recordId(r));
    if (previous?.device === deviceId) r.updatedAt = Math.max(r.updatedAt, previous.updatedAt + 1);
    r.device = deviceId;
    db.pending.set(recordId(r), r);
    ingest(r);
  }
  changed();
  try {
    await syncNow();
    return changes.every((r) => !db.pending.has(recordId(r)));
  } catch (e) {
    if (auth.token) toast('Sync interrupted. Keep this tab open to retry.', true);
    return false;
  }
}
const put = (ns, key, value) => write([{ ns, key, value, updatedAt: now() }]);
const del = (ns, key) => write([{ ns, key, deleted: true, updatedAt: now() }]);
const putMany = (list) => write(list.map(([ns, key, value]) => ({ ns, key, value, updatedAt: now() })));
const delMany = (list) => write(list.map(([ns, key]) => ({ ns, key, deleted: true, updatedAt: now() })));

function get(ns, key) {
  const r = db.records.get(`${ns}/${key}`);
  return r && !r.deleted ? r.value : undefined;
}
/** Live records of a namespace (optionally under a key prefix), newest change first. */
function all(ns, prefix = '') {
  const out = [];
  for (const r of db.records.values()) {
    if (r.ns === ns && !r.deleted && r.key.startsWith(prefix)) out.push(r);
  }
  return out.sort((a, b) => b.updatedAt - a.updatedAt || b.seq - a.seq);
}
const setting = (name) => get('setting', name) ?? '';

// endregion

// region Family model

const PALETTE = ['#e6382f', '#338cf2', '#f2a626', '#4dbf73', '#a659e6', '#f273a6'];
const SYMBOLS = {
  'person.fill': '👤', 'person.crop.circle.fill': '🙂', 'face.smiling.fill': '😊', 'star.fill': '⭐',
  'bolt.fill': '⚡', 'leaf.fill': '🍃', 'flame.fill': '🔥', 'moon.fill': '🌙', 'teddybear.fill': '🧸',
  'pawprint.fill': '🐾', 'gamecontroller.fill': '🎮', 'balloon.fill': '🎈', 'sun.max.fill': '☀️',
  'fish.fill': '🐟', 'bird.fill': '🐦', 'heart.fill': '❤️',
};
const ADULT_SYMBOLS = ['person.fill', 'person.crop.circle.fill', 'face.smiling.fill', 'star.fill', 'bolt.fill', 'leaf.fill', 'flame.fill', 'moon.fill'];
const CHILD_SYMBOLS = ['teddybear.fill', 'pawprint.fill', 'gamecontroller.fill', 'balloon.fill', 'sun.max.fill', 'fish.fill', 'bird.fill', 'heart.fill'];

function profiles() {
  return all('profile').map((r) => r.value)
    .sort((a, b) => (a.kind === b.kind ? a.name.localeCompare(b.name) : a.kind === 'CHILD' ? 1 : -1));
}
function currentProfile() {
  const list = profiles();
  if (isMember()) return list.find((p) => p.id === me.profile);
  const id = localStorage.getItem('ftube.profile');
  return list.find((p) => p.id === id) || list.find((p) => p.kind !== 'CHILD') || list[0];
}
const avatar = (p, cls = '') =>
  `<span class="avatar ${cls}" style="--c:${PALETTE[((p.colorIndex % 6) + 6) % 6]}">${SYMBOLS[p.symbol] || esc(p.name[0] || '?')}</span>`;

function watchHistory(pid) {
  return all('history', `${pid}/`).map((r) => r.value).filter((v) => v?.video)
    .sort((a, b) => b.watchedAt - a.watchedAt);
}
function resumeMap(pid) {
  const m = new Map();
  for (const r of all('resume', `${pid}/`)) m.set(r.key.slice(pid.length + 1), r.value.seconds);
  return m;
}
const saved = (pid) => all('saved', `${pid}/`).map((r) => r.value.video).filter(Boolean);
const followed = (pid) => all('followed', `${pid}/`).map((r) => r.value.channel).filter(Boolean);
const isSaved = (pid, id) => !!get('saved', `${pid}/${id}`);
const liked = (pid) => all('liked', `${pid}/`).map((r) => r.value.video).filter(Boolean);
const isLiked = (pid, id) => !!get('liked', `${pid}/${id}`);
const isFollowing = (pid, id) => !!get('followed', `${pid}/${id}`);
const approved = () => all('approved').map((r) => r.value.channel).filter(Boolean);
const watchedMark = (pid, id) => !!get('mediaWatched', `${pid}/${id}`);

/** The episode to watch next: the one after the furthest marked, if it has aired. */
function nextEpisode(pid, d) {
  const marks = all('mediaWatched', `${pid}/tv:${d.id}:`)
    .map((r) => r.key.match(/:s(\d+)e(\d+)$/)).filter(Boolean).map((m) => [Number(m[1]), Number(m[2])]);
  const seasons = (d.seasons || []).filter((x) => x.season_number > 0 && x.episode_count > 0)
    .sort((a, b) => a.season_number - b.season_number);
  if (!seasons.length) return null;
  let season = seasons[0].season_number, episode = 1;
  if (marks.length) {
    const [ms, me] = marks.reduce((a, b) => (b[0] > a[0] || (b[0] === a[0] && b[1] > a[1]) ? b : a));
    const cur = seasons.find((x) => x.season_number === ms);
    if (cur && me < cur.episode_count) { season = ms; episode = me + 1; } else {
      const next = seasons.find((x) => x.season_number > ms);
      if (!next) return null;
      season = next.season_number;
      episode = 1;
    }
  }
  const last = d.last_episode_to_air;
  if (last && (season > last.season_number || (season === last.season_number && episode > last.episode_number))) return null;
  return { season, episode, started: marks.length > 0 };
}

/** Shows this profile has been marking, most recent first. */
function showsInProgress(pid) {
  const ids = [];
  for (const r of all('mediaWatched', `${pid}/tv:`)) {
    const id = r.key.split(':')[1];
    if (id && !ids.includes(id)) ids.push(id);
  }
  return ids;
}

function upNextCard(d, n) {
  return `<a class="poster" href="#/show/${d.id}?season=${n.season}&find=e${n.episode}">
    <div class="pimg">${d.poster_path ? `<img src="${img(d.poster_path)}" loading="lazy" alt="">` : `<div class="noimg">${icon('shows')}</div>`}
      <span class="badge next">S${n.season} · E${n.episode}</span></div>
    <div class="ptitle">${esc(d.name)}</div><div class="sub">${n.started ? 'Next episode' : 'First episode'}</div></a>`;
}

function screenTime(pid) {
  const day = today();
  const used = all('screenUsed', `${pid}/${day}/`).reduce((s, r) => s + (r.value.seconds || 0), 0);
  const forgiven = get('screenReset', `${pid}/${day}`)?.seconds || 0;
  return { day, total: used, forgiven, used: Math.max(0, used - forgiven), limit: get('screenLimit', pid)?.minutes || 0 };
}

// endregion

// region Async data for pages

const cache = new Map();
function useAsync(key, fn) {
  let e = cache.get(key);
  if (!e) {
    e = { status: 'loading' };
    cache.set(key, e);
    fn().then((data) => Object.assign(e, { status: 'ok', data }))
      .catch((err) => Object.assign(e, { status: 'error', error: err.message }))
      .finally(() => scheduleRender());
  }
  return e;
}
const asyncView = (e, ok, loadingText = 'Loading…') =>
  e.status === 'loading' ? `<div class="state"><span class="spinner"></span>${esc(loadingText)}</div>`
  : e.status === 'error' ? `<div class="state error">${esc(e.error)}</div>`
  : ok(e.data);

const tmdb = (path, params = {}) => api(`/api/tmdb/${path}?${new URLSearchParams(params)}`);
const img = (path, w = 'w342') => (path ? `https://image.tmdb.org/t/p/${w}${path}` : '');

// endregion

// region Play on TV

let items = new Map(), itemSeq = 0;
const reg = (obj) => { const id = `i${++itemSeq}`; items.set(id, obj); return id; };

// The TV list stays live: the page long-polls it, so what each TV is playing shows (and moves
// along) without reloading. `skew` is the server's clock minus this one's.
const tvs = { list: [], loaded: 0, version: null, skew: 0 };
function applyDevices(res) {
  tvs.list = res.devices || [];
  tvs.loaded = Date.now();
  tvs.version = res.version ?? null;
  if (res.now) tvs.skew = res.now - Date.now();
  devicesChanged();
}
async function loadTVs() {
  try { applyDevices(await api('/api/devices')); } catch (e) { toast(e.message, true); }
}
let watchingTVs = false;
async function watchTVs() {
  if (watchingTVs) return;
  watchingTVs = true;
  try {
    let hint = db.cursor;
    while (auth.token && !document.hidden) {
      try {
        const session = db.session;
        const res = await api(`/api/devices${tvs.version != null ? `?since=${tvs.version}&syncSeq=${hint}` : ''}`);
        if (session !== db.session) continue;
        applyDevices(res);
        // Keep polling TV controls even if a library update fails. Only /v1/sync
        // advances the real cursor, so a failed update is safe to retry.
        if (res.syncSeq != null && res.syncSeq !== hint) {
          hint = res.syncSeq;
          if (hint !== db.cursor) syncNow().catch(() => {});
        }
      } catch {
        await new Promise((ok) => setTimeout(ok, 5000));
      }
    }
  } finally { watchingTVs = false; }
}

let pendingPlay = null;
/** A release some indexers only offer as a .torrent download gets its magnet when it's played. */
async function withMagnet(item) {
  const r = item?.release;
  if (!r || r.magnet || !r.resolve) return item;
  try {
    const d = await api(`/api/torrents/resolve?id=${enc(r.resolve)}`);
    Object.assign(r, { magnet: d.magnet, infoHash: d.infoHash });
    return item;
  } catch (e) {
    toast(e.message, true);
    return null;
  }
}
function payloadFor(item) {
  if (item.release) return { kind: 'magnet', magnet: item.release.magnet, title: item.release.title, ...(item.media ? { media: item.media } : {}) };
  const v = item.video;
  if (v.torrent?.magnet) return { kind: 'magnet', magnet: v.torrent.magnet, title: v.title, fileIndex: v.torrent.fileIndex };
  return { kind: 'youtube', videoId: v.id };
}
async function openPlaySheet(item, extra = {}) {
  rm.dev = null;
  pendingPlay = { ...extra, item, payload: { ...payloadFor(item), ...(extra.payload || {}) }, title: item.release?.title || item.video?.title || '' };
  renderSheet();
  await loadTVs();
  if (pendingPlay) renderSheet();
}
function renderSheet() {
  const el = $('#sheet');
  if (!pendingPlay && rm.dev) return renderRemotePanel(true);
  if (!pendingPlay) { el.innerHTML = ''; el.className = ''; return; }
  const last = localStorage.getItem('ftube.tv');
  const list = [...tvs.list].sort((a, b) => (b.online - a.online) || ((b.id === last) - (a.id === last)));
  const p = pendingPlay.fromPlayer ? profiles().find((x) => x.id === pl.pid) : currentProfile();
  el.className = 'open';
  el.innerHTML = `<div class="scrim" data-act="closeSheet"></div>
    <div class="panel">
      <div class="panel-head"><div><div class="eyebrow">Play on…</div><div class="panel-title">${esc(pendingPlay.title)}</div></div>
        <button class="icon-btn" data-act="closeSheet" aria-label="Close">${icon('x')}</button></div>
      ${pendingPlay.fromPlayer ? '' : `<div class="tv-list here"><button class="tv-row" data-act="watchHere">
          ${icon('device')}<span class="grow"><b>This device</b><small>Watch here, and carry on on a TV whenever you like</small></span>
          <span class="pill">${icon('play')} Watch</span></button></div>`}
      ${!tvs.loaded ? '<div class="state"><span class="spinner"></span>Finding TVs…</div>'
      : list.length === 0 ? '<div class="state">No TVs yet. Set up sync on a TV (Options → Sync Across TVs) and it appears here while fTube is open.</div>'
      : `<div class="tv-list">${list.map((t) => `
        <button class="tv-row ${t.online ? '' : 'off'}" data-act="send" data-dev="${esc(t.id)}" ${t.online ? '' : 'disabled'}>
          ${icon('tv')}<span class="grow"><b>${esc(t.name || 'TV')}</b><small>${t.online ? 'fTube is open' : `off · seen ${ago(t.lastSeen)}`}</small></span>
          ${t.online ? `<span class="pill">${icon('play')} Play</span>` : ''}
        </button>`).join('')}</div>`}
      ${p ? `<div class="note">Plays as ${avatar(p, 'xs')} <b>${esc(p.name)}</b>: the TV switches to this profile.</div>` : ''}
    </div>`;
}
async function sendToTV(devId) {
  const tv = tvs.list.find((t) => t.id === devId);
  const body = { ...pendingPlay.payload, profile: pendingPlay.fromPlayer ? pl.pid : currentProfile()?.id };
  const fromPlayer = pendingPlay.fromPlayer;
  pendingPlay = null;
  renderSheet();
  try {
    // A resume point written just before (a hand-off) has to be on the server first.
    if (fromPlayer) {
      const t = Math.floor(pl.video.currentTime || 0);
      if (body.kind === 'youtube') body.startSeconds = t;
      else if (t >= 20) put('resume', `${pl.pid}/${pl.current.id}`, { seconds: t });
    }
    while (db.syncing) await db.syncing;
    if (db.pending.size) await syncNow();
    await api(`/api/devices/${enc(devId)}/play`, { method: 'POST', body });
    localStorage.setItem('ftube.tv', devId);
    toast(`Sent to ${tv?.name || 'the TV'}`);
    if (fromPlayer) closePlayer();
    rm.dismissed = '';
  } catch (e) { toast(e.message, true); }
}

// endregion

// region Cards

function videoCard(v, { removable, continuing } = {}) {
  const p = currentProfile();
  const id = reg({ video: v });
  const isTorrent = !!v.torrent;
  const position = p && get('resume', `${p.id}/${v.id}`)?.seconds;
  const progress = canContinue(v, position) && v.lengthSeconds > 0 ? position / v.lengthSeconds : null;
  const duration = progress ? `${Math.ceil((v.lengthSeconds - Math.round(position)) / 60)} min left` : dur(v.lengthSeconds);
  return `<article class="card">
    <div class="thumb" data-act="watch" data-item="${id}">${v.thumbnailUrl ? `<img src="${esc(v.thumbnailUrl)}" loading="lazy" alt="">` : `<div class="noimg">${icon(isTorrent ? 'magnet' : 'play')}</div>`}
      ${v.lengthSeconds ? `<span class="dur">${duration}</span>` : v.isLive ? '<span class="dur live">LIVE</span>' : ''}
      ${progress != null ? `<div class="prog"><i style="width:${Math.min(100, progress * 100).toFixed(1)}%"></i></div>` : ''}
      <button class="fab" data-act="watch" data-item="${id}" aria-label="Watch">${icon('play')}</button>
      <button class="cast" data-act="play" data-item="${id}" title="Play on a TV" aria-label="Play on a TV">${icon('cast')}</button>
    </div>
    <div class="meta">
      <div class="title" title="${esc(v.title)}" data-act="watch" data-item="${id}">${esc(v.title)}</div>
      <div class="sub">${isTorrent ? `${icon('magnet', 'tiny')} Torrent` : v.authorId ? `<a href="#/channel/${esc(v.authorId)}">${esc(v.author)}</a>` : esc(v.author)}${v.publishedText ? ` · ${esc(v.publishedText)}` : ''}</div>
    </div>
    <div class="card-actions">
      ${p ? `<button class="icon-btn ${isLiked(p.id, v.id) ? 'on' : ''}" data-act="toggleLike" data-item="${id}" title="${isLiked(p.id, v.id) ? 'Liked' : 'Like'}">${icon(isLiked(p.id, v.id) ? 'likeOn' : 'like')}</button>` : ''}
      ${p ? `<button class="icon-btn ${isSaved(p.id, v.id) ? 'on' : ''}" data-act="toggleSave" data-item="${id}" title="${isSaved(p.id, v.id) ? 'Saved' : 'Save'}">${icon(isSaved(p.id, v.id) ? 'bookmarkOn' : 'bookmark')}</button>` : ''}
      ${continuing && p?.kind !== 'CHILD' ? `<button class="icon-btn" data-act="resetProgress" data-item="${id}" title="Reset playback position" aria-label="Reset playback position">${icon('reset')}</button>` : ''}
      ${removable ? `<button class="icon-btn" data-act="forget" data-item="${id}" title="Remove from history">${icon('x')}</button>` : ''}
    </div>
  </article>`;
}

const grid = (cards, cls = '') => `<div class="grid ${cls}">${cards.join('')}</div>`;
const row = (title, cards, link) => cards.length === 0 ? '' : `<section class="row">
  <div class="row-head"><h2>${esc(title)}</h2>${link ? `<a href="${link}">See all</a>` : ''}</div>
  <div class="scroller">${cards.join('')}</div></section>`;

function channelChip(ch) {
  const p = currentProfile();
  return `<a class="chip-channel" href="#/channel/${esc(ch.id)}">
    ${ch.thumbnailUrl ? `<img src="${esc(ch.thumbnailUrl)}" loading="lazy" alt="">` : `<span class="noimg">${icon('channel')}</span>`}
    <span><b>${esc(ch.name)}</b>${ch.subCountText ? `<small>${esc(ch.subCountText)}</small>` : ''}${p && isFollowing(p.id, ch.id) ? '<small class="ok">Following</small>' : ''}</span></a>`;
}

function posterCard(m, type) {
  // m: a TMDb result or a library record value
  const id = m.tmdbId ?? m.id;
  const title = m.title ?? m.name;
  const year = m.year ?? (m.release_date || m.first_air_date || '').slice(0, 4);
  const poster = m.posterPath ?? m.poster_path;
  const inLib = !!get(type === 'tv' ? 'show' : 'movie', String(id));
  const p = currentProfile();
  const watched = p && type === 'movie' && watchedMark(p.id, `movie:${id}`);
  return `<a class="poster" href="#/${type === 'tv' ? 'show' : 'movie'}/${id}">
    <div class="pimg">${poster ? `<img src="${img(poster)}" loading="lazy" alt="">` : `<div class="noimg">${icon(type === 'tv' ? 'shows' : 'film')}</div>`}
      ${inLib ? `<span class="badge lib">${icon('check', 'tiny')} Library</span>` : ''}${watched ? '<span class="badge seen">Watched</span>' : ''}</div>
    <div class="ptitle">${esc(title)}</div><div class="sub">${esc(year)}${type === 'tv' ? ' · Series' : ''}</div></a>`;
}

const QUALITY = [
  [/2160p|\b4k\b|\buhd\b/, '4K'], [/1080p/, '1080p'], [/720p/, '720p'], [/\b(480p|576p|dvdrip)\b/, 'SD'],
  [/\b(dv|dovi)\b|dolby.?vision/, 'DV'], [/hdr10\+|\bhdr/, 'HDR'],
  [/x265|h\.?265|hevc/, 'HEVC'], [/\bav1\b/, 'AV1'], [/x264|h\.?264|\bavc\b/, 'H.264'],
  [/remux/, 'Remux'], [/blu-?ray|bdrip|brrip/, 'BluRay'], [/web-?dl|webrip|\bweb\b/, 'WEB'],
  [/\b(cam|hdcam|ts|telesync|hdts)\b/, 'CAM'], [/\b(tr|tur|turkish)\b|türkçe|dublaj/, 'TR'],
];
const qualityTags = (t) => {
  const s = t.toLowerCase(), out = [];
  for (const [re, tag] of QUALITY) {
    if (re.test(s) && !(tag === '1080p' && out.includes('4K')) && !(tag === '720p' && (out.includes('4K') || out.includes('1080p')))) out.push(tag);
  }
  return out;
};

function releaseRow(r, episode, media) {
  // An episode search's hint goes along, so a season pack opens on that episode; and what the
  // release is, so finishing it marks the film or episode watched.
  const id = reg({
    release: r, episode: episode?.episode ? episode : undefined,
    media: media && { ...media, pack: !!r.pack || (media.type === 'tv' && !media.episode) },
  });
  const tags = [...(r.pack ? ['Pack'] : []), ...qualityTags(r.title)];
  return `<div class="release">
    <div class="grow"><div class="rtitle">${esc(r.title)}</div>
      <div class="tags">${tags.map((t) => `<span class="tag ${t === 'CAM' ? 'bad' : t === '4K' || t === 'DV' || t === 'HDR' ? 'hi' : t === 'Pack' ? 'pack' : ''}">${t}</span>`).join('')}
        <span class="sub">${size(r.size)} · <b class="${r.seeders > 20 ? 'ok' : r.seeders > 3 ? '' : 'bad'}">${r.seeders} seed${r.seeders === 1 ? '' : 's'}</b>${r.indexer ? ` · ${esc(r.indexer)}` : ''}</span></div></div>
    <button class="btn primary sm" data-act="play" data-item="${id}">${icon('play')} Play</button></div>`;
}

function releasesView(query, cat, media) {
  const key = `rel:${cat}:${query}`;
  // The TMDb id lets the server also search by the original title ("Çekiç ve Gül" for "The
  // Hammer and the Rose") and count a Turkish show's episodes from the first ("Bölüm 80").
  const params = { q: query, cat, ...(media?.id ? { tmdb: `${media.type}:${media.id}` } : {}) };
  const e = useAsync(key, () => api(`/api/torrents/search?${new URLSearchParams(params)}`));
  return asyncView(e, (d) => d.releases.length === 0
    ? '<div class="state">No streamable releases found.</div>'
    : `<div class="releases">${d.releases.slice(0, 60).map((r) => releaseRow(r, d.episode, media)).join('')}</div>`, 'Asking every indexer… this can take a little while')
    + indexerNote(e.status === 'ok' ? e.data : null, key);
}

/** Names the indexers a search went without (too slow to wait for, or failing), with a way to
 *  ask again: Prowlarr keeps what a slow one sends late, so a second search usually has it. */
function indexerNote(d, key) {
  if (!d || (!d.slow?.length && !d.failed?.length)) return '';
  const parts = [];
  if (d.slow?.length) parts.push(`${esc(d.slow.join(', '))} didn't answer in time`);
  if (d.failed?.length) parts.push(`${esc(d.failed.join(', '))} failed`);
  return `<p class="sub indexer-note">${parts.join(' · ')}. <button class="link-btn" data-act="searchAgain" data-key="${esc(key)}">Search again</button></p>`;
}

// endregion

// region Pages

const NAV = [
  ['home', 'Home', 'home'], ['search', 'Search', 'search'], ['movies', 'Movies', 'film'], ['shows', 'Shows', 'shows'],
  ['channels', 'Channels', 'channel'], ['history', 'History', 'history'], ['saved', 'Saved', 'bookmark'],
  ['family', 'Family', 'users'],
  ['tvs', 'TVs', 'tv'], ['settings', 'Settings', 'sliders'],
];
const MOBILE_NAV = ['home', 'search', 'movies', 'shows', 'more'];
/** A family member's device has no Family page: profiles and family rules are the owner's. */
const navShown = ([n]) => !(isMember() && n === 'family');

function route() {
  const [path, query] = location.hash.replace(/^#\/?/, '').split('?');
  const parts = path.split('/').filter(Boolean);
  return { name: parts[0] || 'home', parts, q: new URLSearchParams(query || '') };
}

function shell(r, content) {
  const p = currentProfile();
  const active = (n) => (r.name === n || (n === 'movies' && r.name === 'movie') || (n === 'shows' && r.name === 'show') || (n === 'channels' && r.name === 'channel') ? 'active' : '');
  const moreActive = ['channels', 'channel', 'history', 'family', 'tvs', 'settings', 'more', 'saved'].includes(r.name) ? 'active' : '';
  return `<div class="layout">
    <aside class="side">
      <a class="brand" href="#/home"><span class="logo">${icon('play')}</span>fTube</a>
      <nav>${NAV.filter(navShown).map(([n, label, ic]) => `<a class="${active(n)}" href="#/${n}">${icon(ic)}${label}</a>`).join('')}</nav>
    </aside>
    <main>
      <header class="top">
        <a class="brand top-brand" href="#/home"><span class="logo">${icon('play')}</span>fTube</a>
        <div class="top-actions">${syncButton()}${remoteButton()}${accountMenu(p)}</div>
      </header>
      <div class="page">${content}</div>
    </main>
    <nav class="bottom">${MOBILE_NAV.map((n) => {
      if (n === 'more') return `<a class="${moreActive}" href="#/more">${icon('more')}<span>More</span></a>`;
      const [, label, ic] = NAV.find((x) => x[0] === n);
      return `<a class="${active(n)}" href="#/${n}">${icon(ic)}<span>${label}</span></a>`;
    }).join('')}</nav>
  </div>`;
}

let acctOpen = false;
function accountMenu(p) {
  const list = profiles();
  if (isMember()) {
    return p ? `<div class="acct ${acctOpen ? 'open' : ''}">
      <button class="acct-btn" data-act="acctMenu" aria-haspopup="menu" aria-expanded="${acctOpen}">
        ${avatar(p, 'sm')}<span class="acct-name">${esc(p.name)}</span>${icon('chevron', 'chev')}</button>
      <div class="acct-menu" role="menu">
        <div class="eyebrow">Signed in as</div>
        <div class="acct-item on">${avatar(p, 'sm')}<span class="grow">${esc(p.name)}<small class="dev">${esc(me.device || 'This device')}</small></span></div>
        <button class="acct-item link" data-act="signOut">${icon('x')}<span class="grow">Sign out of this device</span></button>
      </div></div>` : '';
  }
  if (!list.length) return '';
  return `<div class="acct ${acctOpen ? 'open' : ''}">
    <button class="acct-btn" data-act="acctMenu" aria-haspopup="menu" aria-expanded="${acctOpen}" title="Switch profile">
      ${p ? avatar(p, 'sm') : ''}<span class="acct-name">${esc(p?.name || 'Profile')}</span>${icon('chevron', 'chev')}</button>
    <div class="acct-menu" role="menu">
      <div class="eyebrow">Watching as</div>
      ${list.map((x) => `<button class="acct-item ${x.id === p?.id ? 'on' : ''}" role="menuitemradio" aria-checked="${x.id === p?.id}" data-act="profile" data-id="${esc(x.id)}">
        ${avatar(x, 'sm')}<span class="grow">${esc(x.name)}${x.kind === 'CHILD' ? '<small>Kid</small>' : ''}</span>${x.id === p?.id ? icon('check') : ''}</button>`).join('')}
      <a class="acct-item link" href="#/family">${icon('users')}<span class="grow">Manage profiles</span></a>
    </div></div>`;
}

function kidBanner(p) {
  const st = screenTime(p.id);
  if (!st.limit) return '';
  const left = Math.max(0, st.limit * 60 - st.used);
  return `<div class="kid-banner">${icon('clock')}<span><b>${minutes(left)}</b> of ${st.limit} min left today</span><a href="#/family">Manage</a></div>`;
}

function canContinue(video, seconds) {
  return !video.isLive && Number.isFinite(seconds) && seconds >= 20 &&
    (!video.lengthSeconds || seconds <= video.lengthSeconds - 45);
}

function visibleHistory(p) {
  const allowed = p.kind === 'CHILD' ? new Set(approved().map((ch) => ch.id)) : null;
  return watchHistory(p.id).filter(({ video: v }) =>
    (!allowed || allowed.has(v.authorId)) &&
    !get('blockedVideo', `${p.id}/${v.id}`) && !get('blockedChannel', `${p.id}/${v.authorId}`));
}

function pageHome() {
  const p = currentProfile();
  if (!p) return '<div class="state">No profiles yet. Connect a TV to the sync server and they appear here.</div>';
  const hist = visibleHistory(p);
  const resume = resumeMap(p.id);
  const cont = hist.filter((h) => canContinue(h.video, resume.get(h.video.id))).slice(0, 20);
  const sv = saved(p.id);
  const movies = all('movie').map((r) => r.value).filter((m) => !watchedMark(p.id, `movie:${m.tmdbId}`)).slice(0, 20);
  const shows = all('show').map((r) => r.value).slice(0, 20);
  const body = [
    p.kind === 'CHILD' ? kidBanner(p) : '',
    row('Continue watching', cont.map((h) => videoCard(h.video, { continuing: true })), '#/history?f=continue'),
    row('Up next', showsInProgress(p.id).slice(0, 12).map((id) => {
      const e = useAsync(`tmdb:tv:${id}`, () => tmdb(`tv/${id}`, { append_to_response: 'external_ids,content_ratings' }));
      const n = e.data && nextEpisode(p.id, e.data);
      return n ? upNextCard(e.data, n) : '';
    }).filter(Boolean), '#/shows'),
    row('Saved', sv.slice(0, 20).map((v) => videoCard(v)), '#/saved'),
    p.kind === 'CHILD' ? '' : row('Movies to watch', movies.map((m) => posterCard(m, 'movie')), '#/movies'),
    p.kind === 'CHILD' ? '' : row('Shows', shows.map((m) => posterCard(m, 'tv')), '#/shows'),
    row('Recently watched', hist.slice(0, 20).map((h) => videoCard(h.video)), '#/history'),
  ].join('');
  return body.trim() ? body : `<div class="empty"><h2>Nothing here yet</h2><p>Watch something on a TV, or <a href="#/search">search</a> and play it from here.</p></div>`;
}

function pageSaved(r) {
  const p = currentProfile();
  const showLiked = r.q.get('f') === 'liked';
  const list = !p ? [] : showLiked ? liked(p.id) : saved(p.id);
  const tabs = `<div class="tabs">
    <a class="${showLiked ? '' : 'on'}" href="#/saved">Saved</a>
    <a class="${showLiked ? 'on' : ''}" href="#/saved?f=liked">Liked</a></div>`;
  const empty = showLiked ? 'Nothing liked yet. Use the thumbs-up on a video, here or on a TV.' : 'Nothing saved yet.';
  return `<h1>Saved</h1>${tabs}${list.length ? grid(list.map((v) => videoCard(v))) : `<div class="state">${empty}</div>`}`;
}

function searchNamespace(tab) {
  return tab === 'youtube' ? 'searches' : tab === 'torrents' ? 'torrentSearches' : null;
}

function editRecent(tab, term, remove = false) {
  const pid = currentProfile()?.id, ns = searchNamespace(tab);
  if (!pid || !ns) return;
  const old = get(ns, pid)?.terms || [];
  const text = term.trim();
  if (!remove && text.length < 2) return;
  const terms = remove ? old.filter((t) => t !== term)
    : [text, ...old.filter((t) => !text.toLowerCase().startsWith(t.trim().toLowerCase()))].slice(0, 20);
  if (terms.length === old.length && terms.every((t, i) => t === old[i])) return;
  return put(ns, pid, { terms });
}

function recentSearches(tab) {
  const pid = currentProfile()?.id, ns = searchNamespace(tab);
  const recent = pid && ns ? get(ns, pid)?.terms || [] : [];
  return recent.length ? `<h3 class="muted">Recent searches</h3><div class="recent">${recent.map((t) =>
    `<div><a href="#/search?${new URLSearchParams({ q: t, tab })}" data-recent="${esc(t)}">${icon('history', 'tiny')} ${esc(t)}</a>
      <button class="icon-btn" data-act="removeRecent" data-term="${esc(t)}" aria-label="Remove ${esc(t)} from recent searches">${icon('x', 'tiny')}</button></div>`).join('')}</div>` : '';
}

function pageSearch(r) {
  const q = r.q.get('q') || '';
  const tab = r.q.get('tab') || 'youtube';
  const cat = r.q.get('cat') || 'all';
  const tabs = [['youtube', 'YouTube'], ['media', 'Movies & Shows'], ['torrents', 'Torrents']];
  let results = '';
  if (q && tab === 'youtube') {
    const e = useAsync(`yt:${q}`, () => api(`/api/youtube/search?q=${enc(q)}`));
    results = asyncView(e, (d) => `${d.channels.length ? `<div class="chips">${d.channels.slice(0, 6).map(channelChip).join('')}</div>` : ''}
      ${d.videos.length ? grid(d.videos.map((v) => videoCard(v))) : '<div class="state">No videos found.</div>'}`);
  } else if (q && tab === 'media') {
    const e = useAsync(`tmdb:${q}`, () => tmdb('search/multi', { query: q }));
    results = asyncView(e, (d) => {
      const list = d.results.filter((x) => x.media_type === 'movie' || x.media_type === 'tv');
      return list.length ? grid(list.map((x) => posterCard(x, x.media_type)), 'posters') : '<div class="state">No movies or shows found.</div>';
    });
  } else if (q && tab === 'torrents') {
    results = `<div class="seg">${[['all', 'All'], ['movies', 'Movies'], ['tv', 'TV']].map(([c, l]) =>
      `<a class="${c === cat ? 'on' : ''}" href="#/search?${new URLSearchParams({ q, tab, cat })}">${l}</a>`).join('')}</div>${releasesView(q, cat)}`;
  } else {
    results = `<div id="recents">${recentSearches(tab)}</div>`;
  }
  return `<form class="searchbar" data-form="search">
      ${icon('search')}<input name="q" value="${esc(q)}" placeholder="Search YouTube, movies, shows or torrents" autocomplete="off" enterkeyhint="search" ${q ? '' : 'autofocus'}>
      <input type="hidden" name="tab" value="${esc(tab)}">
    </form>
    <div class="tabs">${tabs.map(([t, l]) => `<a class="${t === tab ? 'on' : ''}" href="#/search?${new URLSearchParams(q ? { q, tab: t } : { tab: t })}">${l}</a>`).join('')}</div>
    ${results}`;
}

function libTabs(type, browsing) {
  const base = type === 'tv' ? 'shows' : 'movies';
  return `<div class="seg"><a class="${browsing ? '' : 'on'}" href="#/${base}">${type === 'tv' ? 'My shows' : 'My movies'}</a><a class="${browsing ? 'on' : ''}" href="#/${base}?browse=1">Browse</a></div>`;
}

/** A teaser of the IMDb catalogue's best, when it's ready. */
function topRatedRow(type) {
  const e = useAsync(`discover:type=${type}&sort=rating:1`, () => api(`/api/discover?type=${type}&sort=rating&page=1`));
  if (e.status !== 'ok' || !e.data.results.length) return '';
  return `<div class="row-head"><h3 class="muted">Top rated on IMDb</h3><a href="#/${type === 'tv' ? 'shows' : 'movies'}?browse=1&sort=rating">See all</a></div>
    <div class="scroller">${e.data.results.slice(0, 20).map((m) => discoverCard(m, type)).join('')}</div>`;
}

function pageMovies(r) {
  if (r.q.has('browse')) return pageBrowse(r, 'movie');
  const p = currentProfile();
  const lib = all('movie').map((x) => x.value);
  const unwatched = lib.filter((m) => !p || !watchedMark(p.id, `movie:${m.tmdbId}`));
  const watched = lib.filter((m) => p && watchedMark(p.id, `movie:${m.tmdbId}`));
  const trending = useAsync('tmdb:trending:movie', () => tmdb('trending/movie/week'));
  return `<div class="page-head"><h1>Movies</h1>${libTabs('movie', false)}<a class="btn" href="#/search?tab=media">${icon('plus')} Add</a></div>
    ${lib.length === 0 ? '<div class="empty"><p>Your movie list is empty. Search for a film and add it, or browse IMDb\'s by year and rating; each one can then be played on any TV from its page.</p></div>' : ''}
    ${unwatched.length ? `<h3 class="muted">To watch</h3>${grid(unwatched.map((m) => posterCard(m, 'movie')), 'posters')}` : ''}
    ${watched.length ? `<h3 class="muted">Watched</h3>${grid(watched.map((m) => posterCard(m, 'movie')), 'posters')}` : ''}
    <h3 class="muted">Trending this week</h3>
    ${asyncView(trending, (d) => `<div class="scroller">${d.results.slice(0, 20).map((m) => posterCard(m, 'movie')).join('')}</div>`)}
    ${topRatedRow('movie')}`;
}

function pageShows(r) {
  if (r.q.has('browse')) return pageBrowse(r, 'tv');
  const lib = all('show').map((x) => x.value);
  const trending = useAsync('tmdb:trending:tv', () => tmdb('trending/tv/week'));
  return `<div class="page-head"><h1>Shows</h1>${libTabs('tv', false)}<a class="btn" href="#/search?tab=media">${icon('plus')} Add</a></div>
    ${lib.length ? grid(lib.map((m) => posterCard(m, 'tv')), 'posters') : '<div class="empty"><p>No shows yet. Add one to follow its seasons and mark episodes as you go.</p></div>'}
    <h3 class="muted">Trending this week</h3>
    ${asyncView(trending, (d) => `<div class="scroller">${d.results.slice(0, 20).map((m) => posterCard(m, 'tv')).join('')}</div>`)}
    ${topRatedRow('tv')}`;
}

// Browse: IMDb's films and series (the server keeps their list), filtered by year, rating,
// genre and votes and sorted, with TMDb's posters. The filters are in the address, so a page
// can be bookmarked; "More" adds pages below.
const browse = { pages: new Map(), genres: null, custom: '' };
const BROWSE_SORTS = [['', 'Popular'], ['rating', 'Top rated'], ['newest', 'Newest'], ['oldest', 'Oldest']];
const BROWSE_YEARS = [['', 'Any year'], ['2025-', '2025 on'], ['2020-', '2020s'], ['2010-2019', '2010s'], ['2000-2009', '2000s'], ['1990-1999', '1990s'],
  ['1980-1989', '1980s'], ['1970-1979', '1970s'], ['1960-1969', '1960s'], ['-1959', 'Before 1960']];
const BROWSE_MIN = [['', 'Any rating'], ['6', 'IMDb 6+'], ['7', 'IMDb 7+'], ['7.5', 'IMDb 7.5+'], ['8', 'IMDb 8+'], ['8.5', 'IMDb 8.5+'], ['9', 'IMDb 9+']];
const BROWSE_VOTES = [['', 'Any votes'], ['10000', '10k+ votes'], ['50000', '50k+ votes'], ['100000', '100k+ votes'], ['500000', '500k+ votes']];
const BROWSE_FIELDS = ['sort', 'from', 'to', 'min', 'genre', 'votes'];

function browseKey(r, type) {
  const q = new URLSearchParams({ type });
  for (const k of BROWSE_FIELDS) if (r.q.get(k)) q.set(k, r.q.get(k));
  return q.toString();
}

/** Sets filters in the address without a trip to the top of the page. */
function setBrowse(changes) {
  const r = route();
  const q = new URLSearchParams({ browse: '1' });
  for (const k of BROWSE_FIELDS) {
    const v = k in changes ? changes[k] : r.q.get(k);
    if (v) q.set(k, v);
  }
  history.replaceState(history.state, '', `#/${r.name}?${q}`);
  lastRoute = location.hash;
  render();
}

function pageBrowse(r, type) {
  const key = browseKey(r, type);
  const pages = browse.pages.get(key) || 1;
  const loaded = [];
  let tail = null;
  for (let n = 1; n <= pages; n++) {
    const e = useAsync(`discover:${key}:${n}`, () => api(`/api/discover?${key}&page=${n}`));
    if (e.status !== 'ok') { tail = e; break; }
    loaded.push(e.data);
  }
  if (loaded[0]) browse.genres = loaded[0].genres;
  const last = loaded[loaded.length - 1];
  const results = loaded.flatMap((d) => d.results);
  const from = r.q.get('from') || '', to = r.q.get('to') || '';
  const years = `${from}-${to}`;
  const decade = browse.custom === r.name ? 'custom' : years === '-' ? '' : BROWSE_YEARS.some(([v]) => v === years) ? years : 'custom';
  const sel = (name, opts, value) => `<select name="${name}" data-change="browse">${opts.map(([v, l]) => `<option value="${esc(v)}" ${v === value ? 'selected' : ''}>${esc(l)}</option>`).join('')}</select>`;
  const genres = [['', 'All genres'], ...(browse.genres || []).filter((g) => !['Adult', 'Short', 'Talk-Show', 'Game-Show', 'News', 'Reality-TV'].includes(g)).map((g) => [g, g])];
  return `<div class="page-head"><h1>${type === 'tv' ? 'Shows' : 'Movies'}</h1>${libTabs(type, true)}</div>
    <div class="browse-f">
      <div class="seg">${BROWSE_SORTS.map(([v, l]) => `<a class="${(r.q.get('sort') || '') === v ? 'on' : ''}" href="#" data-act="browseSort" data-sort="${v}">${l}</a>`).join('')}</div>
      <div class="browse-sel">
        ${sel('years', [...BROWSE_YEARS, ['custom', 'Years…']], decade)}
        ${decade === 'custom' ? `<span class="browse-yrs"><input name="from" data-change="browse" type="number" inputmode="numeric" min="1890" max="2100" placeholder="From" value="${esc(from)}">–<input name="to" data-change="browse" type="number" inputmode="numeric" min="1890" max="2100" placeholder="To" value="${esc(to)}"></span>` : ''}
        ${sel('min', BROWSE_MIN, r.q.get('min') || '')}
        ${sel('genre', genres, r.q.get('genre') || '')}
        ${sel('votes', BROWSE_VOTES, r.q.get('votes') || '')}
        ${BROWSE_FIELDS.some((k) => r.q.get(k)) ? `<a class="btn sm" href="#" data-act="browseReset">${icon('x')} Clear</a>` : ''}
      </div>
    </div>
    ${last ? `<p class="sub">${last.total.toLocaleString()} ${type === 'tv' ? 'series' : 'films'}${(r.q.get('sort') || '') === 'rating' && !r.q.get('votes') ? ' with 25k+ votes' : ''} · IMDb ratings from ${new Date(last.updated).toLocaleDateString()}</p>` : ''}
    ${results.length ? grid(results.map((m) => discoverCard(m, type)), 'posters') : last ? '<div class="state">Nothing matches. Loosen a filter.</div>' : ''}
    ${tail ? asyncView(tail, () => '', 'Loading…') : last && last.page < last.pages ? `<div class="load-more"><button class="btn" data-act="browseMore" data-key="${esc(key)}">More</button></div>` : ''}`;
}

function discoverCard(m, type) {
  const page = type === 'tv' ? 'show' : 'movie';
  const href = m.tmdbId ? `#/${page}/${m.tmdbId}` : `#/search?${new URLSearchParams({ q: `${m.title} ${m.year || ''}`.trim(), tab: 'media' })}`;
  const inLib = m.tmdbId && !!get(page, String(m.tmdbId));
  const p = currentProfile();
  const watched = p && type === 'movie' && m.tmdbId && watchedMark(p.id, `movie:${m.tmdbId}`);
  const years = type !== 'tv' || !m.year ? String(m.year || '') : !m.endYear ? `${m.year}–` : m.endYear !== m.year ? `${m.year}–${m.endYear}` : String(m.year);
  return `<a class="poster" href="${href}" title="${esc(m.genres.join(', '))}">
    <div class="pimg">${m.posterPath ? `<img src="${img(m.posterPath)}" loading="lazy" alt="">` : `<div class="noimg">${icon(type === 'tv' ? 'shows' : 'film')}<span>${esc(m.title)}</span></div>`}
      <span class="badge imdb">★ ${m.rating.toFixed(1)}</span>${inLib ? `<span class="badge lib">${icon('check', 'tiny')} Library</span>` : ''}${watched ? '<span class="badge seen">Watched</span>' : ''}</div>
    <div class="ptitle">${esc(m.title)}</div><div class="sub">${esc(years)}<span class="votes"> · ${count(m.votes)} votes</span></div></a>`;
}

function ageRating(d) {
  const regions = d.content_ratings?.results ?? d.release_dates?.results ?? [];
  const rank = (v) => v.type === 3 ? 0 : v.type === 2 ? 1 : 2;
  for (const country of ['SE', 'US', 'GB']) {
    const row = regions.find((r) => r.iso_3166_1 === country);
    if (!row) continue;
    const dates = [...(row.release_dates ?? [])].sort((a, b) => rank(a) - rank(b));
    const code = [row.rating, ...dates.map((v) => v.certification)].map((s) => s?.trim())
      .find((s) => s && !/^(NR|N\/A|NOT RATED|UNRATED)$/i.test(s));
    if (code) return `${country} ${code}`;
  }
  return '';
}

function allowTrailer(p, id, authorId) {
  return p && p.kind !== 'CHILD' && /^[a-zA-Z0-9_-]{11}$/.test(id) &&
    !get('blockedVideo', `${p.id}/${id}`) && (!authorId || !get('blockedChannel', `${p.id}/${authorId}`));
}

function movieTrailer(d, p) {
  const officialName = (v) => /^Official Trailer$/i.test(v.name);
  return (d.videos?.results ?? []).filter((v) =>
    v.site === 'YouTube' && v.type === 'Trailer' && allowTrailer(p, v.key))
    .sort((a, b) => !!b.official - !!a.official || officialName(b) - officialName(a) ||
      (b.published_at || '').localeCompare(a.published_at || ''))[0];
}

function trailerButton(id, label) {
  return `<button class="btn" data-act="trailer" data-video="${esc(id)}">${icon('play')} ${esc(label)}</button>`;
}

function trailerSearch(query, p) {
  const q = `${query} official trailer`;
  const e = useAsync(`yt:${q}`, () => api(`/api/youtube/search?q=${enc(q)}`));
  return `<section class="block"><h2>YouTube trailers</h2>${asyncView(e, (data) => {
    const clips = data.videos.filter((v) => allowTrailer(p, v.id, v.authorId) &&
      !v.isLive && v.lengthSeconds > 0 && v.lengthSeconds <= 600 && /trailer/i.test(v.title));
    return clips.length ? `<div class="btns">${clips.slice(0, 8).map((v) => trailerButton(v.id, v.title)).join('')}</div>`
      : '<p class="sub">No trailers found.</p>';
  })}</section>`;
}

function titleRatings(d, type) {
  const imdbId = d.imdb_id || d.external_ids?.imdb_id;
  const ir = /^tt\d+$/.test(imdbId) ? useAsync(`imdb:${imdbId}`, () => api(`/api/imdb?ids=${enc(imdbId)}`)) : null;
  const rating = ir?.data?.[imdbId];
  const kind = type === 'tv' ? 'show' : 'movie';
  const extra = useAsync(`ratings:${kind}:${d.id}`, () => api(`/api/ratings?type=${kind}&id=${enc(d.id)}`)).data;
  const score = rating?.rating ?? extra?.imdb;
  const age = ageRating(d);
  const badges = [];
  if (score > 0 && score <= 10) {
    const label = `IMDb <b>${score.toFixed(1)}/10</b>`;
    badges.push(ir ? `<a class="imdb" href="https://www.imdb.com/title/${imdbId}/" target="_blank" rel="noopener">${label}${rating?.votes ? ` <small> · ${count(rating.votes)} votes</small>` : ''}</a>`
      : `<span class="imdb">${label}</span>`);
  } else if (d.vote_average) badges.push(`<span>TMDb <b>${d.vote_average.toFixed(1)}/10</b></span>`);
  if (extra?.critics != null) badges.push(`<span>Rotten Tomatoes <b>${esc(extra.critics)}%</b></span>`);
  if (age) badges.push(`<span>Age <b>${esc(age)}</b></span>`);
  return badges.length ? `<div class="ratings">${badges.join('')}</div>` : '';
}

function heroHead(d, type) {
  const title = d.title ?? d.name;
  const year = (d.release_date || d.first_air_date || '').slice(0, 4);
  const inLib = !!get(type === 'tv' ? 'show' : 'movie', String(d.id));
  const p = currentProfile();
  const trailer = type === 'movie' ? movieTrailer(d, p) : null;
  const facts = type === 'tv'
    ? [year, `${d.number_of_seasons} season${d.number_of_seasons === 1 ? '' : 's'}`, d.status]
    : [year, d.runtime ? `${Math.floor(d.runtime / 60)}h ${d.runtime % 60}m` : '', (d.genres || []).map((g) => g.name).slice(0, 3).join(', ')];
  return `<section class="hero" ${d.backdrop_path ? `style="--hero:url('${img(d.backdrop_path, 'w1280')}')"` : ''}>
    <div class="hero-in">
      ${d.poster_path ? `<img class="hero-poster" src="${img(d.poster_path)}" alt="">` : ''}
      <div class="grow">
        <h1>${esc(title)}</h1>
        <div class="facts">${facts.filter(Boolean).map(esc).join(' · ')}</div>
        ${titleRatings(d, type)}
        <p class="overview">${esc(d.overview)}</p>
        <div class="btns">
          <button class="btn ${inLib ? '' : 'primary'}" data-act="${type === 'tv' ? 'toggleShow' : 'toggleMovie'}" data-id="${d.id}">${icon(inLib ? 'check' : 'plus')} ${inLib ? 'In library' : 'Add to library'}</button>
          ${type === 'movie' && p && p.kind !== 'CHILD' ? (trailer ? trailerButton(trailer.key, 'Watch trailer') : '') +
            `<a class="btn" href="#/movie/${d.id}?trailers=1">${icon('search')} ${trailer ? 'More trailers' : 'Find trailers'}</a>` : ''}
          ${type === 'movie' && p ? `<button class="btn ${watchedMark(p.id, `movie:${d.id}`) ? 'on' : ''}" data-act="toggleWatched" data-key="movie:${d.id}">${icon('check')} ${watchedMark(p.id, `movie:${d.id}`) ? 'Watched' : 'Mark watched'}</button>` : ''}
          ${type === 'tv' && p ? (() => {
            const n = nextEpisode(p.id, d);
            return n ? `<a class="btn primary" href="#/show/${d.id}?season=${n.season}&find=e${n.episode}">${icon('search')} ${n.started ? 'Next' : 'Start'}: S${n.season} E${n.episode}</a>` : '';
          })() : ''}
        </div>
      </div>
    </div></section>`;
}

function pageMovie(r) {
  const id = r.parts[1];
  const e = useAsync(`tmdb:movie:${id}`, () => tmdb(`movie/${id}`, { append_to_response: 'videos,release_dates' }));
  return asyncView(e, (d) => {
    const year = (d.release_date || '').slice(0, 4);
    const query = `${d.title} ${year}`.trim();
    const search = r.q.get('find') === '1';
    const p = currentProfile();
    return `${heroHead(d, 'movie')}
      ${r.q.has('trailers') && p && p.kind !== 'CHILD' ? trailerSearch(query, p) : ''}
      <section class="block"><div class="row-head"><h2>Releases</h2>
        ${search ? `<span class="sub">“${esc(query)}”</span>` : ''}</div>
        ${search ? releasesView(query, 'movies', { type: 'movie', id: Number(id) }) : `<a class="btn primary" href="#/movie/${id}?find=1">${icon('search')} Find releases</a><p class="sub">Searches Prowlarr. Pick one and it streams through TorrServer on the TV you choose.</p>`}
      </section>`;
  });
}

function pageShow(r) {
  const id = r.parts[1];
  const p = currentProfile();
  const e = useAsync(`tmdb:tv:${id}`, () => tmdb(`tv/${id}`, { append_to_response: 'external_ids,content_ratings' }));
  return asyncView(e, (d) => {
    const seasons = (d.seasons || []).filter((s) => s.season_number > 0);
    // Open on the season this profile was last marking episodes in, else the first.
    const marks = p ? all('mediaWatched', `${p.id}/tv:${id}:`) : [];
    const lastMarked = marks.length ? Number(marks[0].key.match(/:s(\d+)e/)?.[1]) : 0;
    const sn = Number(r.q.get('season') || lastMarked || seasons[0]?.season_number || 1);
    const se = useAsync(`tmdb:tv:${id}:s${sn}`, () => tmdb(`tv/${id}/season/${sn}`));
    const find = r.q.get('find');   // "" | "s" (season pack) | "eN"
    const pad = (n) => String(n).padStart(2, '0');
    const findQuery = find === 's' ? `${d.name} S${pad(sn)}` : find ? `${d.name} S${pad(sn)}E${pad(find.slice(1))}` : '';
    return `${heroHead(d, 'tv')}
      <section class="block">
        <div class="seg">${seasons.map((s) => `<a class="${s.season_number === sn ? 'on' : ''}" href="#/show/${id}?season=${s.season_number}">S${s.season_number}</a>`).join('')}</div>
        ${findQuery ? `<div class="row-head"><h2>Releases</h2><span class="sub">“${esc(findQuery)}”</span><a href="#/show/${id}?season=${sn}">Back to episodes</a></div>${releasesView(findQuery, 'tv', { type: 'tv', id: Number(id), season: sn, episode: find === 's' ? 0 : Number(find.slice(1)) })}`
        : asyncView(se, (s) => `
          ${(() => {
            const aired = (s.episodes || []).filter((ep) => !ep.air_date || new Date(ep.air_date) <= new Date());
            const seen = p ? aired.filter((ep) => watchedMark(p.id, `tv:${id}:s${sn}e${ep.episode_number}`)).length : 0;
            const all = aired.length > 0 && seen === aired.length;
            return `<div class="row-head"><h2>${esc(s.name)}</h2>${p && aired.length ? `<span class="sub">${seen} of ${aired.length} watched</span>` : ''}
              <span class="row-btns">${p && aired.length ? `<button class="btn sm ${all ? 'on' : ''}" data-act="markSeason" data-show="${id}" data-season="${sn}" data-eps="${aired.map((ep) => ep.episode_number).join(',')}" data-on="${all ? '' : 1}">${icon('check')} ${all ? 'Season watched' : 'Mark season watched'}</button>` : ''}
              <a class="btn sm" href="#/show/${id}?season=${sn}&find=s">${icon('search')} Season pack</a></span></div>
              ${p && seen ? `<div class="meter season-meter"><i style="width:${(seen / aired.length) * 100}%"></i></div>` : ''}`;
          })()}
          <div class="episodes">${(s.episodes || []).map((ep) => {
            const key = `tv:${id}:s${sn}e${ep.episode_number}`;
            const seen = p && watchedMark(p.id, key);
            const aired = !ep.air_date || new Date(ep.air_date) <= new Date();
            return `<div class="episode ${seen ? 'seen' : ''}">
              ${ep.still_path ? `<img src="${img(ep.still_path, 'w300')}" loading="lazy" alt="">` : '<div class="noimg"></div>'}
              <div class="grow"><div class="rtitle">${ep.episode_number}. ${esc(ep.name)}</div>
                <div class="sub">${esc(ep.air_date || '')}${ep.runtime ? ` · ${ep.runtime} min` : ''}</div>
                <p class="ep-overview">${esc(ep.overview || '')}</p></div>
              <div class="ep-actions">
                ${p ? `<button class="icon-btn ${seen ? 'on' : ''}" data-act="toggleWatched" data-key="${key}" title="${seen ? 'Watched' : 'Mark watched'}">${icon('check')}</button>` : ''}
                ${aired ? `<a class="btn sm" href="#/show/${id}?season=${sn}&find=e${ep.episode_number}">${icon('search')} Find</a>` : '<span class="sub">Not aired</span>'}
              </div></div>`;
          }).join('')}</div>`)}
      </section>`;
  });
}

function pageChannel(r) {
  const id = r.parts[1];
  const p = currentProfile();
  const more = r.q.get('more') ? Number(r.q.get('more')) : 0;
  const e = useAsync(`ch:${id}`, () => api(`/api/youtube/channel?id=${enc(id)}`));
  return asyncView(e, (d) => {
    const ch = d.channel || { id, name: d.videos[0]?.author || 'Channel' };
    const following = p && isFollowing(p.id, id);
    const isApproved = approved().some((c) => c.id === id);
    const hasKids = profiles().some((x) => x.kind === 'CHILD');
    const pages = [d.videos];
    let cont = d.continuation;
    for (let i = 1; i <= more && cont; i++) {
      const pe = useAsync(`ch:${id}:${i}`, ((c) => () => api(`/api/youtube/channel?id=${enc(id)}&continuation=${enc(c)}`))(cont));
      if (pe.status !== 'ok') break;
      pages.push(pe.data.videos);
      cont = pe.data.continuation;
    }
    const chId = reg({ channel: ch });
    return `<section class="channel-head">
        ${ch.thumbnailUrl ? `<img src="${esc(ch.thumbnailUrl)}" alt="">` : ''}
        <div class="grow"><h1>${esc(ch.name)}</h1><div class="sub">${esc(ch.subCountText || '')}</div></div>
        <div class="btns">
          ${p ? `<button class="btn ${following ? 'on' : 'primary'}" data-act="toggleFollow" data-item="${chId}">${icon(following ? 'check' : 'plus')} ${following ? 'Following' : 'Follow'}</button>` : ''}
          ${hasKids ? `<button class="btn ${isApproved ? 'on' : ''}" data-act="toggleApprove" data-item="${chId}">${icon('shield')} ${isApproved ? 'Approved for kids' : 'Approve for kids'}</button>` : ''}
        </div></section>
      ${grid(pages.flat().map((v) => videoCard(v)))}
      ${cont ? `<div class="center"><a class="btn" href="#/channel/${id}?more=${more + 1}">Load more</a></div>` : ''}`;
  });
}

function pageChannels() {
  const p = currentProfile();
  const list = p ? followed(p.id) : [];
  return `<h1>Channels</h1>
    ${list.length ? `<div class="chips wide">${list.map(channelChip).join('')}</div>` : `<div class="state">${p ? esc(p.name) : 'This profile'} doesn't follow any channels yet.</div>`}`;
}

function pageHistory(r) {
  const p = currentProfile();
  if (!p) return '';
  const filter = r.q.get('f') || 'all';
  const resume = resumeMap(p.id);
  const hist = filter === 'continue'
    ? visibleHistory(p).filter((h) => canContinue(h.video, resume.get(h.video.id)))
    : watchHistory(p.id).filter((h) => filter === 'all' || (filter === 'torrents') === !!h.video.torrent);
  const groups = [];
  for (const h of hist) {
    const label = dayLabel(h.watchedAt);
    if (!groups.length || groups[groups.length - 1].label !== label) groups.push({ label, items: [] });
    groups[groups.length - 1].items.push(h);
  }
  return `<div class="page-head"><h1>History</h1>
      <div class="seg">${[['all', 'All'], ['continue', 'In progress'], ['youtube', 'YouTube'], ['torrents', 'Torrents']].map(([f, l]) => `<a class="${f === filter ? 'on' : ''}" href="#/history?f=${f}">${l}</a>`).join('')}</div></div>
    ${groups.length ? groups.map((g) => `<h3 class="muted">${esc(g.label)}</h3>${grid(g.items.map((h) => videoCard(h.video, {
      removable: filter !== 'continue', continuing: filter === 'continue',
    })))}`).join('') : '<div class="state">No history.</div>'}`;
}

function pageFamily() {
  if (isMember()) return '<h1>Family</h1><div class="state">Profiles and family rules are managed from the household\'s own sign-in.</div>';
  const list = profiles();
  const mem = useAsync('members', () => api('/api/members'));
  const signedIn = (pid) => (mem.data?.members || []).filter((m) => m.profile === pid);
  const pending = (pid) => (mem.data?.invites || []).filter((i) => i.profile === pid);
  const kids = list.filter((p) => p.kind === 'CHILD');
  const kidsSearch = get('family', 'childSearchEnabled')?.value ?? true;
  const ap = approved();
  return `<h1>Family</h1>
    ${kids.length ? `<section class="block"><h2>Screen time today</h2>${kids.map((k) => {
      const st = screenTime(k.id);
      const pct = st.limit ? Math.min(100, (st.used / (st.limit * 60)) * 100) : 0;
      return `<div class="kid">
        <div class="kid-top">${avatar(k)}<div class="grow"><b>${esc(k.name)}</b>
          <div class="sub">${st.limit ? `${minutes(st.used)} used of ${st.limit} min · ${minutes(Math.max(0, st.limit * 60 - st.used))} left` : `${minutes(st.used)} watched · no limit`}</div></div>
          <select data-change="limit" data-id="${esc(k.id)}">${[0, 15, 30, 45, 60, 90, 120, 180].map((m) => `<option value="${m}" ${m === st.limit ? 'selected' : ''}>${m ? `${m} min a day` : 'No limit'}</option>`).join('')}</select></div>
        ${st.limit ? `<div class="meter ${pct >= 100 ? 'out' : pct > 80 ? 'low' : ''}"><i style="width:${pct}%"></i></div>
        <div class="btns"><button class="btn sm" data-act="bonus" data-id="${esc(k.id)}">${icon('plus')} 15 minutes</button>
          <button class="btn sm" data-act="freshDay" data-id="${esc(k.id)}">Fresh day</button></div>` : ''}
      </div>`;
    }).join('')}<p class="sub">Playback on all TVs and browsers counts toward the same daily limit.</p></section>` : ''}

    <section class="block"><div class="row-head"><h2>Profiles</h2><button class="btn sm" data-act="addProfile">${icon('plus')} Add</button></div>
      <div class="profile-list">${list.map((p) => `<div class="profile-row">${avatar(p)}<div class="grow"><b>${esc(p.name)}</b><div class="sub">${p.kind === 'CHILD' ? 'Kids' : 'Adult'}${p.pin ? ' · PIN' : ''}</div>
          ${signedIn(p.id).map((m) => `<div class="member-dev">${icon('device', 'tiny')}<span>${esc(m.name || 'A device')} · ${m.lastSeen ? `active ${ago(m.lastSeen)}` : 'signed in'}</span>
            <button class="link-btn" data-act="revokeMember" data-id="${esc(m.id)}" data-name="${esc(`${p.name}'s ${m.name || 'device'}`)}">Sign out</button></div>`).join('')}
          ${pending(p.id).length ? `<div class="member-dev sub">${pending(p.id).length === 1 ? 'A sign-in link is' : `${pending(p.id).length} sign-in links are`} waiting to be used</div>` : ''}</div>
        <div class="profile-btns"><button class="btn sm" data-act="inviteProfile" data-id="${esc(p.id)}" title="Show a QR code that signs a phone in as ${esc(p.name)}">${icon('qr')} Sign in a phone</button>
        <button class="btn sm" data-act="editProfile" data-id="${esc(p.id)}">Edit</button></div></div>`).join('')}</div>
      <p class="sub">“Sign in a phone” shows a QR code: scanning it signs that phone or computer in as the profile, with nothing to type. It sees only that profile's history and lists, and can't change settings or other profiles.</p></section>

    ${kids.length ? `<section class="block"><h2>Kids' channels</h2>
      <p class="sub">Kids profiles only see channels approved here. Approve from any channel's page.</p>
      ${ap.length ? `<div class="chips wide">${ap.map((c) => `<div class="chip-wrap">${channelChip(c)}<button class="icon-btn" data-act="unapprove" data-id="${esc(c.id)}" title="Remove">${icon('x')}</button></div>`).join('')}</div>` : '<div class="state">None yet.</div>'}
      <label class="switch"><input type="checkbox" data-change="kidsSearch" ${kidsSearch ? 'checked' : ''}><span></span>Kids may search (within approved channels)</label>
    </section>` : ''}`;
}

function profileEditor(p) {
  const isNew = !p;
  p = p || { id: uuid(), name: '', kind: 'ADULT', colorIndex: profiles().length % 6, symbol: 'person.fill' };
  const symbols = p.kind === 'CHILD' ? CHILD_SYMBOLS : ADULT_SYMBOLS;
  return `<form class="editor" data-form="profile" data-id="${esc(p.id)}" data-new="${isNew ? 1 : ''}">
    <h2>${isNew ? 'New profile' : `Edit ${esc(p.name)}`}</h2>
    <label>Name<input name="name" value="${esc(p.name)}" required maxlength="24"></label>
    <label>Kind<select name="kind"><option value="ADULT" ${p.kind !== 'CHILD' ? 'selected' : ''}>Adult</option><option value="CHILD" ${p.kind === 'CHILD' ? 'selected' : ''}>Kids</option></select></label>
    <div class="picker">${PALETTE.map((c, i) => `<label class="swatch" style="--c:${c}"><input type="radio" name="colorIndex" value="${i}" ${i === p.colorIndex ? 'checked' : ''}><span></span></label>`).join('')}</div>
    <div class="picker">${[...new Set([p.symbol, ...symbols])].map((s) => `<label class="sym"><input type="radio" name="symbol" value="${s}" ${s === p.symbol ? 'checked' : ''}><span>${SYMBOLS[s] || '?'}</span></label>`).join('')}</div>
    <label>PIN (4 digits, empty for none)<input name="pin" value="${esc(p.pin || '')}" inputmode="numeric" pattern="\\d{4}" maxlength="4"></label>
    <div class="btns"><button class="btn primary" type="submit">Save</button><button class="btn" type="button" data-act="closeSheet">Cancel</button>
      ${isNew ? '' : `<button class="btn danger" type="button" data-act="deleteProfile" data-id="${esc(p.id)}">Delete</button>`}</div>
  </form>`;
}

function pageTVs() {
  if (!tvs.loaded) { loadTVs(); return '<h1>TVs</h1><div class="state"><span class="spinner"></span>Finding TVs…</div>'; }
  const list = tvs.list;
  return `<h1>TVs</h1>
    ${list.length ? `<div class="tv-list">${list.map((t) => {
      const np = t.online && t.playing;
      const who = np && profiles().find((x) => x.id === np.profile);
      return `<div class="tv-row ${t.online ? '' : 'off'} ${np ? 'playing' : ''}">
        ${np ? `<span class="tv-thumb">${thumbFor(np) ? `<img src="${esc(thumbFor(np))}" alt="">` : icon('tv')}</span>` : icon('tv')}
        <span class="grow"><b>${esc(t.name || 'TV')}</b>
          ${np ? `<small class="np">${icon(np.paused ? 'pause' : 'play', 'tiny')} ${esc(np.title)}${who ? ` · ${esc(who.name)}` : ''}</small>
            <small class="np-time" data-tvpos="${esc(t.id)}">${remoteTimes(np)}</small>`
          : `<small>${esc(t.model || '')} · ${t.online ? '<span class="ok">fTube is open</span>' : `seen ${ago(t.lastSeen)}`}</small>`}</span>
        ${t.online ? `<button class="btn sm" data-act="rmOpen" data-dev="${esc(t.id)}">${icon('remote')} Remote</button>`
          : isMember() ? '' : `<button class="btn sm" data-act="forgetTV" data-dev="${esc(t.id)}">Forget</button>`}</div>`;
    }).join('')}</div>`
      : '<div class="state">No TVs have connected yet.</div>'}
    <p class="sub">A TV shows as open while fTube is on screen; then it can be sent things to play, and its remote here works. Rename a TV on the TV itself: Options → Sync Across TVs.</p>
    <h2 class="dl-head">${icon('download')} Downloads</h2>
    <div id="downloads" class="dl-list">${downloadsHTML()}</div>
    <p class="sub">What TorrServer is fetching now, for every TV and browser. It drops a torrent, and what it had of it, about 30 seconds after the last player lets go.</p>`;
}

// The all-in-one install: the services this server runs, the torrent sites Prowlarr searches
// and TorrServer's cache, all set from here (their own pages can't be reached).

/** The settings an all-in-one server sets itself: its own address for each service. */
const MANAGED = new Set(['serverURL', 'torrServerURL', 'prowlarrURL', 'prowlarrAPIKey']);
const adminStatus = () => useAsync('admin:status', () => api('/api/admin/status').catch(() => ({ stack: false, services: [] })));
const ixState = { busy: new Set(), tests: new Map(), q: '' };
const fmtMs = (ms) => (ms >= 1000 ? `${(ms / 1000).toFixed(1)} s` : `${ms} ms`);

function serverSections() {
  const st = adminStatus();
  if (st.status !== 'ok' || !st.data.stack) return '';
  return servicesHTML(st.data) + indexersHTML() + torrHTML();
}

function servicesHTML(d) {
  return `<section class="block"><div class="row-head"><h2>Services</h2><button class="btn sm" data-act="adminRefresh">${icon('sync')} Check again</button></div>
    <div class="svc-list">${d.services.map((x) => `<div class="svc ${x.ok ? 'up' : 'down'}"><span class="dot"></span>
      <span class="grow"><b>${esc(x.name)}</b>${x.version ? ` <small>${esc(x.version)}</small>` : ''}
        ${x.ok ? '' : `<small class="bad">${esc(x.detail || 'Not answering')}</small>`}
        ${(x.notes || []).map((n) => `<small>${esc(n)}</small>`).join('')}</span></div>`).join('')}</div>
    <p class="sub">Run by this server, which the TVs reach them through: ${esc(d.public)}. Their own web pages are switched off; they're set up here.</p></section>`;
}

function indexersHTML() {
  const e = useAsync('admin:indexers', () => api('/api/admin/indexers'));
  return `<section class="block"><div class="row-head"><h2>Torrent sites</h2><button class="btn sm" data-act="ixAddOpen">${icon('plus')} Add a site</button></div>
    ${asyncView(e, (d) => (d.indexers.length ? `<div class="ix-list">${[...d.indexers].sort((a, b) => (b.enable - a.enable) || a.name.localeCompare(b.name)).map(ixRow).join('')}</div>`
      : '<div class="state">No sites yet: add some to find films and episodes.</div>'), 'Asking Prowlarr…')}
    <p class="sub">Every film and episode is looked for on the sites switched on. Sites behind Cloudflare go through FlareSolverr, which takes longer.</p></section>`;
}

function ixRow(x) {
  const st = x.stats;
  const busy = ixState.busy.has(x.id);
  const facts = [x.language, st?.queries ? `${st.queries} searches${st.failed ? `, ${st.failed} failed` : ''}` : '', st?.avgMs ? `${fmtMs(st.avgMs)} a search` : '']
    .filter(Boolean).map(esc).join(' · ');
  return `<div class="ix ${x.enable ? '' : 'off'}">
    <label class="switch"><input type="checkbox" data-change="ixEnable" data-id="${x.id}" ${x.enable ? 'checked' : ''} ${busy ? 'disabled' : ''}><span></span></label>
    <span class="grow"><span><b>${esc(x.name)}</b>${x.flaresolverr ? ' <span class="tag">Cloudflare</span>' : ''}${x.privacy && x.privacy !== 'public' ? ' <span class="tag">Account</span>' : ''}</span>
      ${facts ? `<small>${facts}</small>` : ''}
      ${x.enable && x.failing ? `<small class="bad">${esc(x.failing)}</small>` : ''}</span>
    ${busy ? '<span class="spinner"></span>' : `<button class="icon-btn" data-act="ixOpen" data-id="${x.id}" title="Settings">${icon('sliders')}</button>`}</div>`;
}

const ixFind = (id) => (cache.get('admin:indexers')?.data?.indexers || []).find((x) => x.id === id);

function ixFieldsHTML(fields) {
  return (fields || []).map((f) => (f.type === 'checkbox'
    ? `<label class="switch"><input type="checkbox" name="f:${esc(f.name)}" ${f.value ? 'checked' : ''}><span></span>${esc(f.label || f.name)}</label>`
    : `<label>${esc(f.label || f.name)}<input name="f:${esc(f.name)}" type="${f.secret ? 'password' : 'text'}" autocomplete="off"
        value="${f.secret ? '' : esc(f.value ?? '')}" placeholder="${f.secret && f.set ? 'Saved; type to change' : ''}"></label>`)
    + (f.help ? `<small class="sub">${esc(f.help)}</small>` : '')).join('');
}

function ixFieldValues(f, fields) {
  const out = {};
  for (const x of fields || []) {
    const el = f.elements[`f:${x.name}`];
    if (!el) continue;
    if (x.type === 'checkbox') { if (el.checked !== !!x.value) out[x.name] = el.checked; }
    else if (x.secret) { if (el.value) out[x.name] = el.value; }
    else if (el.value.trim() !== String(x.value ?? '')) out[x.name] = el.value.trim();
  }
  return out;
}

function ixTestHTML(id) {
  const t = ixState.tests.get(id);
  if (!t) return '';
  return t.running ? '<div class="note"><span class="spinner"></span> Asking the site…</div>'
    : `<div class="note ${t.ok ? 'ok' : 'bad'}">${t.ok ? 'It answered.' : esc(t.error || 'No answer.')}</div>`;
}

function openIxSheet(id) {
  const x = ixFind(id);
  if (!x) return;
  const fs = cache.get('admin:indexers')?.data?.flaresolverr;
  const el = $('#sheet');
  el.className = 'open';
  el.innerHTML = `<div class="scrim" data-act="closeSheet"></div><div class="panel">
    <div class="panel-head"><div><div class="eyebrow">Torrent site</div><div class="panel-title">${esc(x.name)}</div></div>
      <button class="icon-btn" data-act="closeSheet" aria-label="Close">${icon('x')}</button></div>
    ${x.description ? `<p class="sub">${esc(x.description)}</p>` : ''}
    <form class="editor" data-form="ixSave" data-id="${x.id}">
      ${fs ? `<label class="switch"><input type="checkbox" name="flaresolverr" ${x.flaresolverr ? 'checked' : ''}><span></span>Through FlareSolverr (for sites behind Cloudflare)</label>` : ''}
      ${ixFieldsHTML(x.fields)}
      <div class="btns"><button class="btn primary" type="submit">Save</button>
        <button class="btn" type="button" data-act="ixTest" data-id="${x.id}">Test</button>
        <button class="btn danger" type="button" data-act="ixDelete" data-id="${x.id}">Remove</button></div>
      <div id="ix-test">${ixTestHTML(x.id)}</div>
    </form></div>`;
}

function catalogHTML(e = cache.get('admin:catalog')) {
  if (!e || e.status === 'loading') return '<div class="state"><span class="spinner"></span>Loading Prowlarr\'s list…</div>';
  if (e.status === 'error') return `<div class="state error">${esc(e.error)}</div>`;
  const have = new Set((cache.get('admin:indexers')?.data?.indexers || []).map((x) => x.definitionName.toLowerCase()));
  const words = ixState.q.toLowerCase().split(/\s+/).filter(Boolean);
  const list = e.data.sites.filter((x) => !have.has(x.definitionName.toLowerCase())
    && words.every((w) => `${x.name} ${x.description || ''} ${x.language || ''}`.toLowerCase().includes(w)));
  if (!list.length) return '<div class="state">No site by that name.</div>';
  return list.slice(0, 80).map((x) => `<button class="ix-site" data-act="ixPick" data-def="${esc(x.definitionName)}">
      <span class="grow"><span><b>${esc(x.name)}</b> ${x.login ? '<span class="tag">Account</span>' : ''}</span>
        <small>${esc([x.language, x.description].filter(Boolean).join(' · '))}</small></span>${icon('plus')}</button>`).join('')
    + (list.length > 80 ? `<div class="note">${list.length - 80} more: narrow the search.</div>` : '');
}

function openCatalog() {
  if (!cache.get('admin:catalog')) {
    const e = { status: 'loading' };
    cache.set('admin:catalog', e);
    api('/api/admin/indexers/catalog').then((data) => Object.assign(e, { status: 'ok', data }))
      .catch((err) => { Object.assign(e, { status: 'error', error: err.message }); cache.delete('admin:catalog'); })
      .finally(() => { const box = $('#ix-cat'); if (box) box.innerHTML = catalogHTML(e); });
  }
  const el = $('#sheet');
  el.className = 'open';
  el.innerHTML = `<div class="scrim" data-act="closeSheet"></div><div class="panel">
    <div class="panel-head"><div><div class="eyebrow">Prowlarr</div><div class="panel-title">Add a torrent site</div></div>
      <button class="icon-btn" data-act="closeSheet" aria-label="Close">${icon('x')}</button></div>
    <div class="searchbar">${icon('search')}<input id="ix-q" placeholder="Name or language, e.g. Turkish" value="${esc(ixState.q)}" autocomplete="off"></div>
    <div id="ix-cat" class="ix-cat">${catalogHTML()}</div></div>`;
}

function openNewIxSheet(site) {
  const el = $('#sheet');
  el.className = 'open';
  el.innerHTML = `<div class="scrim" data-act="closeSheet"></div><div class="panel">
    <div class="panel-head"><div><div class="eyebrow">Add a torrent site</div><div class="panel-title">${esc(site.name)}</div></div>
      <button class="icon-btn" data-act="closeSheet" aria-label="Close">${icon('x')}</button></div>
    <p class="sub">It needs an account there. ${esc(site.description || '')}</p>
    <form class="editor" data-form="ixNew" data-def="${esc(site.definitionName)}">
      ${ixFieldsHTML(site.fields)}
      <div class="btns"><button class="btn primary" type="submit">Add</button><button class="btn" type="button" data-act="ixAddOpen">Back</button></div>
    </form></div>`;
}

async function addIndexer(site, fields) {
  actions.closeSheet();
  toast(`Adding ${site.name}… (sites behind Cloudflare take a minute)`);
  try {
    await api('/api/admin/indexers', { method: 'POST', body: { definitionName: site.definitionName, ...(fields ? { fields } : {}) } });
    toast(`${site.name} added`);
  } catch (e) { toast(`${site.name}: ${e.message}`, true); }
  cache.delete('admin:indexers');
  scheduleRender();
}

document.addEventListener('input', (ev) => {
  if (ev.target.id !== 'ix-q') return;
  ixState.q = ev.target.value;
  $('#ix-cat').innerHTML = catalogHTML();
});

const TORR_FIELDS = [
  ['CacheSize', 'Cache for each torrent (MB)', 'mb'],
  ['PreloadCache', 'Fetched before playing starts (% of the cache)', 'num'],
  ['ReaderReadAHead', 'Read ahead of the player (% of the cache)', 'num'],
  ['ConnectionsLimit', 'Peers at once for each torrent', 'num'],
  ['DownloadRateLimit', 'Download limit (KB/s, 0 for none)', 'num'],
  ['UploadRateLimit', 'Upload limit (KB/s, 0 for none)', 'num'],
  ['RemoveCacheOnDrop', 'Delete what was fetched once a torrent is dropped', 'bool'],
  ['DisableUpload', 'Don\'t share with other peers', 'bool'],
];

function torrHTML() {
  const e = useAsync('admin:torr', () => api('/api/admin/torrserver'));
  return `<section class="block"><h2>Torrent cache</h2>${asyncView(e, (d) => `<form class="editor flat" data-form="torr">
    ${TORR_FIELDS.map(([k, label, t]) => {
      const v = d.settings[k];
      if (v === undefined) return '';
      return t === 'bool' ? `<label class="switch"><input type="checkbox" name="${k}" ${v ? 'checked' : ''}><span></span>${esc(label)}</label>`
        : `<label>${esc(label)}<input name="${k}" type="number" min="0" inputmode="numeric" value="${t === 'mb' ? Math.round(v / 1048576) : v}"></label>`;
    }).join('')}
    <div class="btns"><button class="btn primary" type="submit">Save</button></div></form>`, 'Asking TorrServer…')}
    <p class="sub">What TorrServer keeps of a torrent while it plays, on this server's disk.</p></section>`;
}

const SETTINGS = [
  ['Servers', [['serverURL', 'Invidious', 'http://192.168.1.118:3000'], ['torrServerURL', 'TorrServer', '192.168.1.105:8090'], ['prowlarrURL', 'Prowlarr', '192.168.1.105:9696']]],
  ['Keys', [['prowlarrAPIKey', 'Prowlarr API key', '', true], ['tmdbAPIKey', 'TMDb API key', '', true], ['mdbListAPIKey', 'MDBList API key (Rotten Tomatoes)', '', true], ['openSubtitlesAPIKey', 'OpenSubtitles API key', '', true],
    ['openSubtitlesUsername', 'OpenSubtitles username', ''], ['openSubtitlesPassword', 'OpenSubtitles password', '', true]]],
];

function pageSettings() {
  if (isMember()) {
    const p = currentProfile();
    return `<h1>Settings</h1><section class="block"><h2>This device</h2>
      <p>Signed in as <b>${esc(p?.name || 'a family member')}</b>${me.device ? ` on ${esc(me.device)}` : ''}. The household's servers and keys are set from the owner's sign-in.</p>
      <button class="btn" data-act="signOut">Sign out</button></section>`;
  }
  const langs = get('setting', 'subtitleLanguages');
  const st = adminStatus();
  const stack = st.status === 'ok' && st.data.stack;
  const groups = SETTINGS.map(([title, fields]) => [title, fields.filter(([name]) => !(stack && MANAGED.has(name)))]).filter(([, fields]) => fields.length);
  return `<h1>Settings</h1>
    <form class="editor flat" data-form="settings">
      ${groups.map(([title, fields]) => `<h2>${title}</h2>${fields.map(([name, label, ph, secret]) => `
        <label>${label}<span class="field">${secret ? `<input type="password" name="${name}" value="${esc(setting(name))}" autocomplete="off"><button type="button" class="icon-btn" data-act="reveal" title="Show">👁</button>`
          : `<input name="${name}" value="${esc(setting(name))}" placeholder="${esc(ph)}" autocomplete="off">`}</span></label>`).join('')}`).join('')}
      <h2>Subtitles</h2>
      <label>Languages, most wanted first<input name="subtitleLanguages" value="${esc((Array.isArray(langs) ? langs : ['tr', 'en']).join(', '))}" placeholder="tr, en"></label>
      <div class="btns"><button class="btn primary" type="submit">Save</button></div>
      <p class="sub">Shared by every TV. Picture, codec and other per-TV choices are set on each TV.${stack ? ' The addresses of Invidious, TorrServer and Prowlarr are set by this server.' : ''}</p>
    </form>
    ${serverSections()}
    <section class="block"><h2>This browser</h2><button class="btn" data-act="signOut">Sign out</button></section>`;
}

function pageMore() {
  return `<div class="more">${NAV.slice(4).filter(navShown).map(([n, label, ic]) => `<a href="#/${n}">${icon(ic)}${label}</a>`).join('')}</div>`;
}

function pageLogin() {
  return `<div class="login"><form data-form="login">
    <div class="brand big"><span class="logo">${icon('play')}</span>fTube</div>
    <p>Sign in with the sync token, the one the TVs use, or paste a sign-in link from the Family page.</p>
    <input name="token" type="password" placeholder="Token or sign-in link" autocomplete="current-password" autofocus>
    <button class="btn primary" type="submit">Sign in</button>
  </form></div>`;
}

// endregion

// region Render

const PAGES = {
  home: pageHome, search: pageSearch, movies: pageMovies, movie: pageMovie, shows: pageShows, show: pageShow,
  channel: pageChannel, channels: pageChannels, history: pageHistory, family: pageFamily, tvs: pageTVs,
  settings: pageSettings, more: pageMore, saved: pageSaved,
};

let lastRoute = '';
const scrollMemo = new Map();
let navBack = false;
function render() {
  const app = $('#app');
  if (!auth.token) { app.innerHTML = pageLogin(); return; }
  if (!db.ready) {
    app.innerHTML = db.error
      ? `<div class="state full"><div><p>Couldn’t load your library.</p><button class="btn" data-act="sync">Retry sync</button></div></div>`
      : '<div class="state full"><span class="spinner"></span>Loading…</div>';
    return;
  }
  items = new Map();
  const r = route();
  const page = PAGES[r.name] || pageHome;
  const scrollY = window.scrollY;
  // A progress update from another screen shouldn't send the viewer back to
  // the first poster of every row.
  const offsets = new Map();
  if (location.hash === lastRoute) {
    for (const el of app.querySelectorAll('.row .scroller')) {
      if (el.scrollLeft) offsets.set(el.previousElementSibling.textContent, el.scrollLeft);
    }
  }
  app.innerHTML = shell(r, page(r));
  if (offsets.size) {
    for (const el of app.querySelectorAll('.row .scroller')) {
      el.scrollLeft = offsets.get(el.previousElementSibling.textContent) || 0;
    }
  }
  if (location.hash !== lastRoute) {
    // Back to a page: where it was left. A link: the top.
    scrollMemo.set(lastRoute, scrollY);
    window.scrollTo(0, navBack ? scrollMemo.get(location.hash) || 0 : 0);
    lastRoute = location.hash;
  } else window.scrollTo(0, scrollY);
  navBack = false;
  if (pendingPlay) renderSheet();
}

let renderQueued = false;
function scheduleRender() {
  if (renderQueued) return;
  renderQueued = true;
  requestAnimationFrame(() => {
    renderQueued = false;
    // Don't yank a field out from under someone typing; render once they leave it.
    const a = document.activeElement;
    if (a?.closest('.searchbar') && $('#recents')) {
      $('#recents').innerHTML = recentSearches(route().q.get('tab') || 'youtube');
    }
    if (a && /^(INPUT|TEXTAREA|SELECT)$/.test(a.tagName) && !a.closest('#sheet')) { needsRender = true; return; }
    if ($('#sheet .editor')) { needsRender = true; return; }
    render();
  });
}
let needsRender = false;
document.addEventListener('focusout', () => setTimeout(() => { if (needsRender) { needsRender = false; scheduleRender(); } }, 150));
function changed() { scheduleRender(); }

// endregion

// region Actions

const actions = {
  sync: async () => {
    if (!db.ready) return start();
    await syncNow();
    toast('Library synced');
  },
  removeRecent: (el) => editRecent(route().q.get('tab') || 'youtube', el.dataset.term, true),
  resetProgress: (el) => {
    const video = items.get(el.dataset.item).video;
    del('resume', `${currentProfile().id}/${video.id}`);
    toast('Playback position reset');
  },
  searchAgain: (el) => { cache.delete(el.dataset.key); render(); },
  play: async (el) => { const item = await withMagnet(items.get(el.dataset.item)); if (item) openPlaySheet(item); },
  trailer: (el) => {
    const id = el.dataset.video;
    if (allowTrailer(currentProfile(), id)) return watchHere({ video: { id }, trailer: true }, { start: 0 });
  },
  watch: async (el) => { const item = await withMagnet(items.get(el.dataset.item)); if (item) watchHere(item); },
  watchHere: () => {
    const item = pendingPlay?.item;
    actions.closeSheet();
    if (item) watchHere(item);
  },
  plTV: () => playerToTV(),
  plMini: () => setPlayerMode('mini'),
  plFull: () => setPlayerMode('full'),
  plToggle: () => togglePlay(),
  plSkip: (el) => { skipBy(Number(el.dataset.s)); pokeControls(); },
  plMute: () => { toggleMute(); pokeControls(); },
  plFs: () => toggleFullscreen(),
  plPip: () => togglePip(),
  plClose: () => closePlayer(),
  plLike: () => playerToggle('liked'),
  plSave: () => playerToggle('saved'),
  plFile: (el) => switchTorrentFile(Number(el.dataset.file)),
  plSubs: () => openSubPanel(),
  subClose: () => closeSubPanel(),
  subOff: () => { setSubtitle(null); renderSubPanel(); },
  subYT: (el) => { setSubtitle({ kind: 'yt', label: el.dataset.label }, 0); renderSubPanel(); },
  subRestore: () => { restoreSubtitle(); renderSubPanel(); },
  subEmb: (el) => pickEmbedded(Number(el.dataset.i)),
  plAudio: (el) => switchAudio(Number(el.dataset.i)),
  subDelay: (el) => setSubDelay(el.dataset.reset ? 0 : (pl.sub?.delay || 0) + Number(el.dataset.d)),
  subPick: (el) => pickSubtitle(el.dataset.id, el.dataset.lang, el.dataset.label),
  subLang: (el) => {
    const l = el.dataset.l;
    const cur = subLangs();
    const next = cur.includes(l) ? cur.filter((x) => x !== l) : [...cur, l];
    localStorage.setItem('ftube.subLangs', next.join(','));
    renderSubPanel();
    if (rm.view === 'tracks') renderRemotePanel(true);
  },
  send: (el) => sendToTV(el.dataset.dev),
  closeSheet: () => { pendingPlay = null; $('#sheet').innerHTML = ''; $('#sheet').className = ''; if (needsRender) { needsRender = false; render(); } },
  profile: (el) => { if (isMember()) return; localStorage.setItem('ftube.profile', el.dataset.id); acctOpen = false; render(); },
  acctMenu: () => {
    acctOpen = !acctOpen;
    const el = $('.acct');
    el?.classList.toggle('open', acctOpen);
    el?.querySelector('.acct-btn')?.setAttribute('aria-expanded', acctOpen);
  },
  browseSort: (el) => setBrowse({ sort: el.dataset.sort }),
  browseReset: () => { browse.custom = ''; setBrowse(Object.fromEntries(BROWSE_FIELDS.map((k) => [k, '']))); },
  browseMore: (el) => { browse.pages.set(el.dataset.key, (browse.pages.get(el.dataset.key) || 1) + 1); render(); },
  rmOpen: (el) => openRemote(el.dataset.dev),
  rmPick: (el) => openRemote(el.dataset.dev),
  rmClose: () => { rm.dev = null; closeRemotePanel(); renderRemote(); },
  rmToggle: (el) => remoteControl(el.dataset.dev || rm.dev, 'toggle'),
  rmSkip: (el) => remoteControl(rm.dev, 'skip', Number(el.dataset.s)),
  rmStop: () => remoteControl(rm.dev, 'stop'),
  rmMute: () => { const np = rmPlaying(); if (np) remoteControl(rm.dev, 'volume', null, { muted: !np.muted }); },
  rmHere: () => remoteWatchHere(),
  rmTracks: () => {
    rm.view = 'tracks';
    const np = tvs.list.find((x) => x.id === rm.dev)?.playing;
    const q = (np?.title || '').replace(/[()]/g, '').replace(/\s+/g, ' ').trim();
    if (rm.subs.for !== np?.title) rm.subs = { query: q, results: null, searching: false, error: '', for: np?.title };
    renderRemotePanel(true);
  },
  rmMain: () => { rm.view = 'main'; renderRemotePanel(true); },
  rmAudio: (el) => remoteTrack('audio', { track: el.dataset.id }, { audioSelected: el.dataset.id }),
  rmQuality: (el) => remoteTrack('quality', { track: el.dataset.id }, { quality: el.dataset.id }),
  rmSub: (el) => remoteTrack('subtitle', { track: el.dataset.id }, { subtitle: el.dataset.id, delay: 0 }),
  rmDelay: (el) => {
    const tr = tvs.list.find((x) => x.id === rm.dev)?.playing?.tracks;
    if (!tr) return;
    const value = el.dataset.reset ? 0 : Math.round(((tr.delay || 0) + Number(el.dataset.d)) * 10) / 10;
    remoteTrack('delay', { seconds: value }, { delay: value });
  },
  rmSubPick: (el) => remoteSubtitleFile(`os${el.dataset.id}`, { fileId: Number(el.dataset.id), language: el.dataset.lang, label: el.dataset.label },
    el.dataset.label, el.dataset.lang, 'opensubtitles'),
  rmDismiss: () => {
    const t = barTV();
    if (t) rm.dismissed = `${t.id}|${t.playing.title}`;
    renderRemote();
  },
  rmButton: () => {
    const t = barTV() || tvs.list.find((x) => x.online);
    if (t) openRemote(t.id);
    else location.hash = '#/tvs';
  },
  toggleSave: (el) => {
    const p = currentProfile(), v = items.get(el.dataset.item).video;
    const key = `${p.id}/${v.id}`;
    if (get('saved', key)) del('saved', key);
    else put('saved', key, { video: { ...v, related: undefined } });
  },
  toggleLike: (el) => {
    const p = currentProfile(), v = items.get(el.dataset.item).video;
    const key = `${p.id}/${v.id}`;
    if (get('liked', key)) del('liked', key);
    else put('liked', key, { video: { ...v, related: undefined } });
  },
  forget: (el) => {
    const p = currentProfile(), v = items.get(el.dataset.item).video;
    delMany([['history', `${p.id}/${v.id}`], ['resume', `${p.id}/${v.id}`]]);
  },
  toggleFollow: (el) => {
    const p = currentProfile(), ch = items.get(el.dataset.item).channel;
    const key = `${p.id}/${ch.id}`;
    if (get('followed', key)) del('followed', key);
    else put('followed', key, { channel: ch });
  },
  toggleApprove: (el) => {
    const ch = items.get(el.dataset.item).channel;
    if (get('approved', ch.id)) del('approved', ch.id);
    else put('approved', ch.id, { channel: ch });
  },
  unapprove: (el) => del('approved', el.dataset.id),
  toggleMovie: async (el) => {
    const id = el.dataset.id;
    if (get('movie', id)) return del('movie', id);
    const d = cache.get(`tmdb:movie:${id}`)?.data || await tmdb(`movie/${id}`);
    put('movie', id, { tmdbId: d.id, title: d.title, year: (d.release_date || '').slice(0, 4), posterPath: d.poster_path, backdropPath: d.backdrop_path, overview: d.overview, addedAt: Date.now() });
  },
  toggleShow: async (el) => {
    const id = el.dataset.id;
    if (get('show', id)) return del('show', id);
    const d = cache.get(`tmdb:tv:${id}`)?.data || await tmdb(`tv/${id}`);
    put('show', id, { tmdbId: d.id, name: d.name, year: (d.first_air_date || '').slice(0, 4), posterPath: d.poster_path, backdropPath: d.backdrop_path, overview: d.overview, addedAt: Date.now() });
  },
  toggleWatched: (el) => {
    const p = currentProfile(), key = `${p.id}/${el.dataset.key}`;
    if (get('mediaWatched', key)) del('mediaWatched', key);
    else put('mediaWatched', key, { on: true });
  },
  bonus: (el) => {
    const st = screenTime(el.dataset.id);
    // What's forgiven is subtracted from what's watched, so forgiving 15 more minutes is 15 more
    // to watch — even if they haven't used any yet (it's banked until they do).
    put('screenReset', `${el.dataset.id}/${st.day}`, { seconds: st.forgiven + 900 });
  },
  freshDay: (el) => {
    const st = screenTime(el.dataset.id);
    put('screenReset', `${el.dataset.id}/${st.day}`, { seconds: st.total });
  },
  addProfile: () => openEditor(null),
  editProfile: (el) => openEditor(profiles().find((p) => p.id === el.dataset.id)),
  deleteProfile: (el) => {
    const p = profiles().find((x) => x.id === el.dataset.id);
    if (!p || !confirm(`Delete ${p.name}? Their history, saved videos and follows are erased on every TV.`)) return;
    actions.closeSheet();
    del('profile', p.id);
    api(`/api/members?profile=${enc(p.id)}`, { method: 'DELETE' }).then(() => { cache.delete('members'); render(); }).catch(() => {});
  },
  adminRefresh: () => { for (const k of ['admin:status', 'admin:indexers', 'admin:torr']) cache.delete(k); render(); },
  ixOpen: (el) => openIxSheet(Number(el.dataset.id)),
  ixAddOpen: () => openCatalog(),
  ixPick: (el) => {
    const site = cache.get('admin:catalog')?.data?.sites.find((x) => x.definitionName === el.dataset.def);
    if (!site) return;
    if (site.login) openNewIxSheet(site);
    else addIndexer(site);
  },
  ixTest: async (el) => {
    const id = Number(el.dataset.id);
    const show = () => { const box = $('#ix-test'); if (box) box.innerHTML = ixTestHTML(id); };
    ixState.tests.set(id, { running: true });
    show();
    try {
      const r = await api(`/api/admin/indexers/${id}/test`, { method: 'POST' });
      ixState.tests.set(id, r);
    } catch (e) { ixState.tests.set(id, { ok: false, error: e.message }); }
    show();
  },
  ixDelete: async (el) => {
    const id = Number(el.dataset.id);
    const x = ixFind(id);
    if (!x || !confirm(`Remove ${x.name}? It's no longer searched.`)) return;
    actions.closeSheet();
    await api(`/api/admin/indexers/${id}`, { method: 'DELETE' });
    cache.delete('admin:indexers');
    render();
  },
  reveal: (el) => { const i = el.previousElementSibling; i.type = i.type === 'password' ? 'text' : 'password'; },
  forgetTV: async (el) => {
    await api(`/api/devices/${enc(el.dataset.dev)}`, { method: 'DELETE' }).catch((e) => toast(e.message, true));
    await loadTVs();
  },
  signOut: () => { acctOpen = false; auth.token = ''; render(); },
  inviteProfile: async (el) => {
    const p = profiles().find((x) => x.id === el.dataset.id);
    if (!p) return;
    try {
      const d = await api('/api/members/invite', { method: 'POST', body: { profile: p.id, origin: location.origin } });
      cache.delete('members');
      openSigninSheet(p, d);
    } catch (e) { toast(e.message, true); }
  },
  revokeMember: async (el) => {
    if (!confirm(`Sign out ${el.dataset.name}? It will need a new sign-in link.`)) return;
    try { await api(`/api/members/${enc(el.dataset.id)}`, { method: 'DELETE' }); } catch (e) { toast(e.message, true); }
    cache.delete('members');
    render();
  },
  copyLink: async (el) => {
    try { await navigator.clipboard.writeText(el.dataset.url); } catch {
      // Clipboard access needs HTTPS; selecting and copying works on the plain-HTTP address too.
      const i = $('#signin-link'); i.select(); document.execCommand('copy');
    }
    toast('Link copied');
  },
  shareLink: (el) => navigator.share?.({ title: 'fTube', text: `Sign in to fTube as ${el.dataset.name}`, url: el.dataset.url }).catch(() => {}),
  markSeason: (el) => {
    const p = currentProfile();
    if (!p) return;
    const on = !!el.dataset.on;
    const updates = [];
    for (const n of el.dataset.eps.split(',').filter(Boolean)) {
      const key = `${p.id}/tv:${el.dataset.show}:s${el.dataset.season}e${n}`;
      if (on !== !!get('mediaWatched', key)) updates.push(['mediaWatched', key, { on: true }]);
    }
    if (updates.length) return on ? putMany(updates) : delMany(updates);
  },
};

function openEditor(p) {
  const el = $('#sheet');
  el.className = 'open';
  el.innerHTML = `<div class="scrim" data-act="closeSheet"></div><div class="panel">${profileEditor(p)}</div>`;
}

/** A QR code from the server's modules ("0101…", size × size), with the quiet zone around it. */
function qrSVG(q) {
  const n = q.size, m = 4, dim = n + m * 2;
  let d = '';
  for (let y = 0; y < n; y++) {
    for (let x = 0; x < n; x++) if (q.modules[y * n + x] === '1') d += `M${x + m} ${y + m}h1v1h-1z`;
  }
  return `<svg class="qr" viewBox="0 0 ${dim} ${dim}" shape-rendering="crispEdges" role="img" aria-label="QR code">
    <rect width="${dim}" height="${dim}" fill="#fff"/><path d="${d}" fill="#000"/></svg>`;
}

function openSigninSheet(p, d) {
  const el = $('#sheet');
  el.className = 'open';
  const unreachable = /^(localhost|127\.|\[::1\]$)/.test(location.hostname);
  el.innerHTML = `<div class="scrim" data-act="closeSheet"></div><div class="panel signin">
    <div class="panel-head"><div><div class="eyebrow">Sign in a phone or computer</div><div class="panel-title">${avatar(p, 'xs')} ${esc(p.name)}</div></div>
      <button class="icon-btn" data-act="closeSheet" aria-label="Close">${icon('x')}</button></div>
    ${d.qr ? `<div class="qr-wrap">${qrSVG(d.qr)}</div>` : ''}
    <p>Scan it with ${esc(p.name)}'s phone camera: fTube opens signed in as ${esc(p.name)}, with nothing to type. Or send the link.</p>
    <div class="link-row"><input id="signin-link" readonly value="${esc(d.url)}">
      <button class="btn sm" data-act="copyLink" data-url="${esc(d.url)}">Copy</button>
      ${navigator.share ? `<button class="btn sm" data-act="shareLink" data-url="${esc(d.url)}" data-name="${esc(p.name)}">Share</button>` : ''}</div>
    ${unreachable ? `<p class="sub warn">This page is open at ${esc(location.host)}, which other devices can't reach. Open fTube at the server's network address and make the link there.</p>` : ''}
    <p class="sub">The link works once, within 24 hours. That device stays signed in until you sign it out here under Family. It sees only ${esc(p.name)}'s history and lists, and can't change settings or other profiles.</p>
  </div>`;
}

/** Uses a sign-in link's code: this browser becomes the member it was made for. */
async function redeemSignin(code) {
  if (auth.token && !isMember() && !confirm('This browser is signed in with the household token. Sign it in as a family member instead?')) return;
  try {
    const d = await api('/api/signin', { method: 'POST', body: { code, device: deviceLabel() }, token: '' });
    auth.token = d.token;
    localStorage.setItem('ftube.profile', d.profile);
    setMe({ role: 'member', profile: d.profile, device: deviceLabel() });
  } catch (e) { toast(e.message, true); }
}

const forms = {
  subSearch: (f) => { const q = f.subq.value.trim(); if (q) searchSubtitles(q); },
  rmSubSearch: (f) => { const q = f.subq.value.trim(); if (q) remoteSubtitleSearch(q); },
  async login(f) {
    const token = f.token.value.trim();
    const link = token.match(/signin=([A-Za-z0-9_-]+)/);
    if (link) {
      await redeemSignin(link[1]);
      render();
      return start();
    }
    try {
      await api('/api/devices', { token });
      auth.token = token;
      render();
      start();
    } catch (e) { toast(e.message, true); }
  },
  search(f) {
    const q = f.q.value.trim();
    if (!q) return;
    f.q.blur();
    editRecent(f.tab.value, q);
    location.hash = `#/search?${new URLSearchParams({ q, tab: f.tab.value })}`;
  },
  profile(f) {
    const id = f.dataset.id;
    const old = profiles().find((p) => p.id === id) || {};
    const pin = f.pin.value.trim();
    if (pin && !/^\d{4}$/.test(pin)) return toast('A PIN is four digits.', true);
    const value = {
      id, name: f.name.value.trim() || 'Profile', kind: f.kind.value,
      colorIndex: Number(new FormData(f).get('colorIndex') ?? old.colorIndex ?? 0),
      symbol: new FormData(f).get('symbol') || old.symbol || 'person.fill',
      ...(pin ? { pin } : {}),
    };
    actions.closeSheet();
    put('profile', id, value);
  },
  async ixSave(f) {
    const id = Number(f.dataset.id);
    const x = ixFind(id);
    if (!x) return;
    const body = { fields: ixFieldValues(f, x.fields) };
    if (f.flaresolverr && f.flaresolverr.checked !== x.flaresolverr) body.flaresolverr = f.flaresolverr.checked;
    if (!Object.keys(body.fields).length && body.flaresolverr === undefined) return toast('Nothing changed.');
    actions.closeSheet();
    ixState.busy.add(id);
    scheduleRender();
    try {
      await api(`/api/admin/indexers/${id}`, { method: 'PUT', body });
      toast(`${x.name} saved`);
    } catch (e) { toast(`${x.name}: ${e.message}`, true); }
    ixState.busy.delete(id);
    cache.delete('admin:indexers');
    scheduleRender();
  },
  ixNew(f) {
    const site = cache.get('admin:catalog')?.data?.sites.find((x) => x.definitionName === f.dataset.def);
    if (site) addIndexer(site, ixFieldValues(f, site.fields));
  },
  async torr(f) {
    const cur = cache.get('admin:torr')?.data?.settings || {};
    const body = {};
    for (const [k, , t] of TORR_FIELDS) {
      const el = f.elements[k];
      if (!el) continue;
      const v = t === 'bool' ? el.checked : t === 'mb' ? Math.round(Number(el.value) * 1048576) : Number(el.value);
      if (t !== 'bool' && !Number.isFinite(v)) return toast(`${k}: not a number.`, true);
      if (t === 'mb' ? Math.round(v / 1048576) !== Math.round(cur[k] / 1048576) : v !== cur[k]) body[k] = v;
    }
    if (!Object.keys(body).length) return toast('Nothing changed.');
    const res = await api('/api/admin/torrserver', { method: 'PUT', body });
    cache.set('admin:torr', { status: 'ok', data: res });
    toast('Torrent cache saved');
    scheduleRender();
  },
  settings(f) {
    const changes = [];
    for (const [, fields] of SETTINGS) {
      for (const [name] of fields) {
        if (!f[name]) continue; // set by the server itself
        const v = f[name].value.trim();
        if (v !== setting(name)) changes.push(['setting', name, v]);
      }
    }
    const langs = f.subtitleLanguages.value.split(/[,\s]+/).map((s) => s.trim().toLowerCase()).filter(Boolean);
    if (JSON.stringify(langs) !== JSON.stringify(get('setting', 'subtitleLanguages'))) changes.push(['setting', 'subtitleLanguages', langs]);
    if (!changes.length) return toast('Nothing changed.');
    putMany(changes).then((ok) => { if (ok) toast('Settings synced'); });
  },
};

const changes = {
  browse: (el) => {
    el.blur();
    if (el.name === 'years') {
      browse.custom = el.value === 'custom' ? route().name : '';
      if (browse.custom) return render();
      const [from, to] = el.value.split('-');
      return setBrowse({ from, to });
    }
    if (el.name === 'from' || el.name === 'to') {
      const y = el.value.trim();
      return setBrowse({ [el.name]: /^\d{4}$/.test(y) ? y : '' });
    }
    setBrowse({ [el.name]: el.value });
  },
  ixEnable: async (el) => {
    const id = Number(el.dataset.id);
    const x = ixFind(id);
    ixState.busy.add(id);
    scheduleRender();
    try {
      await api(`/api/admin/indexers/${id}`, { method: 'PUT', body: { enable: el.checked } });
    } catch (e) { toast(`${x?.name || 'Site'}: ${e.message}`, true); }
    ixState.busy.delete(id);
    cache.delete('admin:indexers');
    scheduleRender();
  },
  limit: (el) => put('screenLimit', el.dataset.id, { minutes: Number(el.value) }),
  kidsSearch: (el) => put('family', 'childSearchEnabled', { value: el.checked }),
};

document.addEventListener('click', (ev) => {
  if (acctOpen && !ev.target.closest('.acct')) {
    acctOpen = false;
    $('.acct')?.classList.remove('open');
  }
  const recent = ev.target.closest('[data-recent]');
  if (recent) editRecent(route().q.get('tab') || 'youtube', recent.dataset.recent);
  const el = ev.target.closest('[data-act]');
  if (!el) return;
  ev.preventDefault();
  if (el.tagName === 'BUTTON' && el.closest('#player')) el.blur();
  const fn = actions[el.dataset.act];
  if (fn) Promise.resolve(fn(el)).catch((e) => toast(e.message, true));
});
document.addEventListener('submit', (ev) => {
  const f = ev.target.closest('[data-form]');
  if (!f) return;
  ev.preventDefault();
  forms[f.dataset.form]?.(f);
});
document.addEventListener('change', (ev) => {
  const el = ev.target.closest('[data-change]');
  if (el) changes[el.dataset.change]?.(el);
});
document.addEventListener('keydown', (ev) => {
  if (ev.key !== 'Escape') return;
  if (acctOpen) { acctOpen = false; $('.acct')?.classList.remove('open'); return; }
  if (subs.open && !pendingPlay && !rm.dev) closeSubPanel();
  else if (rm.dev && !pendingPlay) actions.rmClose();
  else if ($('#sheet').className) actions.closeSheet();
  else if (pl.open && pl.mode === 'full') setPlayerMode('mini');
});
window.addEventListener('hashchange', () => { acctOpen = false; navBack = !navClick; navClick = false; render(); });
let navClick = false;
document.addEventListener('click', (ev) => { if (ev.target.closest?.('a[href^="#"]:not([data-act])')) navClick = true; }, true);

// endregion

// region Seek bar, previews and torrent progress

// One seek bar for this page's player and for a TV's remote. It shows what's played, what this
// browser has buffered, and for a torrent what the server has of the file (TorrServer's cache);
// under the pointer or finger, the time and a frame from there: YouTube's storyboards, or a
// frame the server takes from the torrent. A seeker says where its bar gets these from.

const seekers = {};
const seekDrag = { el: null, s: null, id: 0 };
let tipShown = false;

function seekHTML(name) {
  return `<div class="sk" data-seek="${name}" aria-label="Position"><div class="sk-track"><i class="sk-dl"></i><i class="sk-buf"></i><i class="sk-played"></i></div>
    <i class="sk-knob"></i><div class="sk-tip"><div class="sk-img"></div><span></span></div></div>`;
}

/** Fractions of the bar, [[from, to]…], as a gradient. */
function rangesBG(ranges, color) {
  if (!ranges?.length) return 'none';
  const st = [];
  for (const [a, b] of ranges) {
    const x = (a * 100).toFixed(2), y = (b * 100).toFixed(2);
    st.push(`transparent ${x}%`, `${color} ${x}%`, `${color} ${y}%`, `transparent ${y}%`);
  }
  return `linear-gradient(to right,${st.join(',')})`;
}

function paintSeek(name) {
  const s = seekers[name];
  const el = document.querySelector(`[data-seek="${name}"]`);
  if (!s || !el) return;
  const d = s.duration();
  el.classList.toggle('off', !(d > 0));
  const t = s.drag ?? s.position();
  el.style.setProperty('--p', d > 0 ? Math.min(1, Math.max(0, t / d)).toFixed(5) : 0);
  const dl = rangesBG(s.ranges?.(), 'rgba(90,160,255,.55)');
  if (el._dl !== dl) { el._dl = dl; el.querySelector('.sk-dl').style.backgroundImage = dl; }
  const buf = rangesBG(s.buffered?.(), 'rgba(255,255,255,.4)');
  if (el._buf !== buf) { el._buf = buf; el.querySelector('.sk-buf').style.backgroundImage = buf; }
}

function seekTime(el, x, s) {
  const r = el.getBoundingClientRect();
  return Math.min(1, Math.max(0, (x - r.left) / r.width)) * s.duration();
}

function seekTip(el, s, t, x) {
  const tip = el.querySelector('.sk-tip');
  tip.querySelector('span').textContent = clock(t);
  const box = tip.querySelector('.sk-img');
  const p = s.preview?.(t);
  if (p) showPreview(box, p);
  else { box.hidden = true; if (thumbs.want?.box === box) thumbs.want = null; }
  tip.classList.add('show');
  tipShown = true;
  const w = tip.offsetWidth, r = el.getBoundingClientRect();
  tip.style.left = `${Math.min(r.width - w / 2, Math.max(w / 2, x - r.left))}px`;
}

function hideTips() {
  if (!tipShown) return;
  tipShown = false;
  thumbs.want = null;
  document.querySelectorAll('.sk-tip.show').forEach((t) => t.classList.remove('show'));
}

document.addEventListener('pointerdown', (ev) => {
  const el = ev.target.closest?.('[data-seek]');
  if (!el || ev.button > 0) return;
  const s = seekers[el.dataset.seek];
  if (!s || !(s.duration() > 0)) return;
  ev.preventDefault();
  try { el.setPointerCapture(ev.pointerId); } catch { /* it still works without */ }
  Object.assign(seekDrag, { el, s, id: ev.pointerId });
  s.drag = seekTime(el, ev.clientX, s);
  el.classList.add('drag');
  seekTip(el, s, s.drag, ev.clientX);
  paintSeek(el.dataset.seek);
  s.dragging?.(s.drag);
});
document.addEventListener('pointermove', (ev) => {
  if (seekDrag.el && ev.pointerId === seekDrag.id) {
    const { el, s } = seekDrag;
    s.drag = seekTime(el, ev.clientX, s);
    seekTip(el, s, s.drag, ev.clientX);
    paintSeek(el.dataset.seek);
    s.dragging?.(s.drag);
    return;
  }
  if (ev.pointerType !== 'mouse') return;
  const el = ev.target.closest?.('[data-seek]');
  const s = el && seekers[el.dataset.seek];
  if (s && s.duration() > 0) seekTip(el, s, seekTime(el, ev.clientX, s), ev.clientX);
  else hideTips();
});
function endSeekDrag(ev, commit) {
  if (!seekDrag.el || ev.pointerId !== seekDrag.id) return;
  const { el, s } = seekDrag;
  const t = s.drag;
  seekDrag.el = null;
  el.classList.remove('drag');
  if (commit && t != null) s.commit(t);
  s.drag = null;
  paintSeek(el.dataset.seek);
  s.dragging?.(null);
  if (ev.pointerType !== 'mouse') hideTips();
}
document.addEventListener('pointerup', (ev) => endSeekDrag(ev, true));
document.addEventListener('pointercancel', (ev) => endSeekDrag(ev, false));

// Preview frames. A torrent's come from the server one at a time (each is a seek into the
// torrent), so only the latest one wanted is fetched next; the browser caches them.
const thumbs = { ok: new Set(), busy: '', want: null, timer: 0, dead: new Map() };
const storyboards = new Map();

function showPreview(box, p) {
  box.hidden = false;
  if (p.sprite) {
    box.classList.remove('wait');
    Object.assign(box.style, { width: `${p.w}px`, height: `${p.h}px`, backgroundImage: `url("${p.sprite}")`,
      backgroundPosition: `-${p.x}px -${p.y}px`, backgroundSize: 'auto' });
    return;
  }
  Object.assign(box.style, { width: '160px', height: '90px', backgroundPosition: 'center', backgroundSize: 'contain' });
  thumbs.want = { box, p };
  if (thumbs.ok.has(p.src)) return setThumb(box, p.src);
  box.classList.add('wait');
  clearTimeout(thumbs.timer);
  thumbs.timer = setTimeout(nextThumb, 120);
}
function setThumb(box, src) {
  box.classList.remove('wait');
  box.style.backgroundImage = `url("${src}")`;
}
function nextThumb() {
  const w = thumbs.want;
  if (!w || thumbs.busy) return;
  if (thumbs.ok.has(w.p.src)) return setThumb(w.box, w.p.src);
  const src = w.p.src;
  thumbs.busy = src;
  const done = () => {
    thumbs.busy = '';
    const now = thumbs.want;
    if (!now) return;
    if (thumbs.ok.has(now.p.src)) setThumb(now.box, now.p.src);
    else if (now.p.src !== src) nextThumb();
    else now.box.classList.remove('wait');
  };
  const im = new Image();
  im.onload = () => { thumbs.ok.add(src); done(); };
  im.onerror = () => { w.p.fail?.(); done(); };
  im.src = src;
}

/** Where a video's preview frames come from: (seconds) → a frame, or null for none. */
function previewFor(video) {
  if (!video || video.live) return null;
  const t = video.torrent;
  if (t) {
    if (!t.infoHash) return null;
    const key = `${t.infoHash.toLowerCase()}/${t.fileIndex ?? 0}`;
    // Two failures (no ffmpeg on the server, a file it can't read): no more asking.
    if ((thumbs.dead.get(key) || 0) >= 2) return null;
    return (s) => ({ src: `/api/torrent/thumb/${key}?t=${Math.floor(s / 10) * 10}`,
      fail: () => thumbs.dead.set(key, (thumbs.dead.get(key) || 0) + 1) });
  }
  if (!video.id || video.id.includes(':')) return null;
  let e = storyboards.get(video.id);
  if (!e) {
    e = { d: null };
    storyboards.set(video.id, e);
    api(`/api/watch/yt/${enc(video.id)}/storyboard`).then((d) => { e.d = d; }).catch(() => { e.d = { cues: [] }; });
  }
  const cues = e.d?.cues;
  if (!cues?.length) return null;
  return (s) => {
    let lo = 0, hi = cues.length - 1;
    while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (cues[mid].s <= s) lo = mid; else hi = mid - 1; }
    const c = cues[lo];
    return { sprite: `/api/watch/yt/${enc(video.id)}/${c.u}`, x: c.x, y: c.y, w: e.d.w, h: e.d.h };
  };
}

// What the server has of a torrent's file, for the player here and the remote: polled every
// two seconds while one of them shows it.
const fileProg = new Map();
const progressOf = (hash, index) => fileProg.get(`${String(hash).toLowerCase()}/${index ?? 0}`)?.data;

async function refreshProgress(hash, index) {
  const key = `${String(hash).toLowerCase()}/${index ?? 0}`;
  let e = fileProg.get(key);
  if (!e) fileProg.set(key, e = { at: 0, busy: false, data: null });
  if (e.busy || Date.now() - e.at < 1500) return;
  e.busy = true;
  try { e.data = await api(`/api/torrent/progress/${key}`); } catch { /* keeps the last */ }
  e.busy = false;
  e.at = Date.now();
  paintProgress();
}

const rate = (b) => `${size(b) || '0 B'}/s`;
const count = (n) => n >= 1e6 ? `${(n / 1e6).toFixed(n >= 1e7 ? 0 : 1)}M` : n >= 1e3 ? `${Math.round(n / 1e3)}k` : String(n);

/** "1.2 GB of 4.4 GB · ↓ 3.1 MB/s · 24 peers (6 seeding)" */
function torrentStats(p) {
  if (!p) return '';
  const parts = [];
  if (p.size) parts.push(p.have >= p.size ? 'All downloaded' : `${size(p.have) || '0 B'} of ${size(p.size)} downloaded`);
  if (p.speed > 0 || p.have < p.size) parts.push(`${icon('download', 'tiny')} ${rate(p.speed)}`);
  parts.push(`${p.peers} peer${p.peers === 1 ? '' : 's'}${p.seeders ? ` (${p.seeders} seeding)` : ''}`);
  return parts.map((x) => `<span class="nw">${x}</span>`).join(' · ');
}

function paintProgress() {
  if (pl.open && pl.torrent) {
    const html = torrentStats(progressOf(pl.torrent.hash, pl.torrent.index));
    document.querySelectorAll('#player .pl-stats').forEach((el) => { el.innerHTML = html; });
    paintSeek('player');
  }
  const tt = rmPlaying()?.video?.torrent;
  if (tt?.infoHash) {
    const el = $('#sheet .rm-stats');
    if (el) el.innerHTML = torrentStats(progressOf(tt.infoHash, tt.fileIndex));
    paintSeek('remote');
  }
}

setInterval(() => {
  if (document.hidden || !auth.token) return;
  if (pl.open && pl.torrent && pl.mode === 'full') refreshProgress(pl.torrent.hash, pl.torrent.index);
  const tt = !pendingPlay && rm.view === 'main' && rmPlaying()?.video?.torrent;
  if (tt?.infoHash) refreshProgress(tt.infoHash, tt.fileIndex);
  if (route().name === 'tvs' && Date.now() - dls.at > 2500) refreshDownloads();
}, 2000);

// The torrents TorrServer is working on, on the TVs page.
const dls = { list: null, error: '', busy: false, at: 0 };

async function refreshDownloads() {
  if (dls.busy) return;
  dls.busy = true;
  try {
    dls.list = (await api('/api/torrent/active')).downloads;
    dls.error = '';
  } catch (e) {
    dls.error = e.message;
  }
  dls.busy = false;
  dls.at = Date.now();
  const el = $('#downloads');
  if (el) el.innerHTML = downloadsHTML();
}

function downloadsHTML() {
  if (dls.error && !dls.list) return `<div class="state error">${esc(dls.error)}</div>`;
  if (!dls.list) return '<div class="state"><span class="spinner"></span>Asking TorrServer…</div>';
  if (!dls.list.length) return '<div class="state">Nothing is downloading.</div>';
  return dls.list.map((d) => {
    const where = tvs.list.filter((t) => t.online && t.playing?.video?.torrent?.infoHash?.toLowerCase() === d.hash.toLowerCase()).map((t) => t.name || 'TV');
    if (pl.open && pl.torrent?.hash === d.hash) where.push('here');
    const f = d.size ? Math.min(1, d.have / d.size) : 0;
    return `<div class="dl">
      <div class="dl-top"><b>${esc(cleanRelease(d.title))}</b>${where.length ? `<small class="ok">${icon('play', 'tiny')} ${esc(where.join(', '))}</small>` : ''}</div>
      <div class="dl-bar"><i style="width:${(f * 100).toFixed(1)}%"></i></div>
      <small>${size(d.have) || '0 B'} of ${size(d.size)} · ${icon('download', 'tiny')} ${rate(d.speed)} · ${icon('upload', 'tiny')} ${rate(d.upload)} · ${d.peers} peer${d.peers === 1 ? '' : 's'}${d.seeders ? ` (${d.seeders} seeding)` : ''}${d.state && !/working/i.test(d.state) ? ` · ${esc(d.state)}` : ''}</small></div>`;
  }).join('');
}

// endregion

// region TV remote

// What each TV is playing, a bar for it at the bottom of every page, and a remote: play/pause,
// skip, seek, stop, or carry on watching here; and the player's audio, subtitle and quality
// menus, as the TV reports them, with an OpenSubtitles search and adding a file as on this
// page's own player. Buttons go to the TV as `control` commands; what the TV then does comes
// back through the live TV list, so a choice made on the TV itself shows up here too.

const rm = { dev: null, dismissed: '', key: '', view: 'main', volDrag: false, volSent: 0, volLast: -1,
  subs: { query: '', results: null, searching: false, error: '', for: '' } };

const clock = (s) => {
  s = Math.max(0, Math.floor(s || 0));
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
  return h ? `${h}:${String(m).padStart(2, '0')}:${String(sec).padStart(2, '0')}` : `${m}:${String(sec).padStart(2, '0')}`;
};

/** Where the TV is now: its last report, moved along by the time since unless paused. */
function tvPosition(np) {
  if (!np) return 0;
  if (np.paused || np.buffering || np.live) return np.position;
  const p = np.position + Math.max(0, Date.now() + tvs.skew - np.at) / 1000;
  return np.duration > 0 ? Math.min(p, np.duration) : p;
}
function remoteTimes(np) {
  if (np.live) return 'Live';
  return np.duration > 0 ? `${clock(tvPosition(np))} / ${clock(np.duration)}` : clock(tvPosition(np));
}
/** A thumbnail: the TV's, or the one in this profile's history for a torrent. */
function thumbFor(np) {
  if (np.thumbnailUrl) return np.thumbnailUrl;
  const id = np.video?.id;
  return id ? (get('history', `${np.profile}/${id}`)?.video?.thumbnailUrl || '') : '';
}

const playingTVs = () => tvs.list.filter((t) => t.online && t.playing);
function barTV() {
  const list = playingTVs();
  if (!list.length) return null;
  const last = localStorage.getItem('ftube.tv');
  return list.find((t) => t.id === rm.dev) || list.find((t) => t.id === last)
    || [...list].sort((a, b) => b.playing.at - a.playing.at)[0];
}

function remoteButton() {
  const n = playingTVs().length;
  return `<button class="icon-btn top-remote ${n ? 'live' : ''}" data-act="rmButton" title="${n ? 'TV remote' : 'TVs'}" aria-label="TV remote">${icon('remote')}${n ? '<i></i>' : ''}</button>`;
}

function devicesChanged() {
  if (pendingPlay) renderSheet();
  renderRemotePanel();
  renderRemote();
  const btn = $('.top-remote');
  if (btn) btn.outerHTML = remoteButton();
  if (route().name === 'tvs') scheduleRender();
}

/** The bar: what the nearest TV is playing, over every page. Hidden while watching here. */
function renderRemote() {
  let el = $('#remote');
  if (!el) {
    el = document.createElement('div');
    el.id = 'remote';
    document.body.append(el);
  }
  const t = barTV();
  const np = t?.playing;
  const show = np && !pl.open && !rm.dev && auth.token && rm.dismissed !== `${t.id}|${np.title}`;
  if (!show) { el.className = ''; el.innerHTML = ''; el.dataset.key = ''; return; }
  const who = profiles().find((x) => x.id === np.profile);
  const key = `${t.id}|${np.title}|${np.paused}|${who?.id}|${thumbFor(np)}`;
  el.className = 'open';
  if (el.dataset.key !== key) {
    el.dataset.key = key;
    el.innerHTML = `<div class="rm-prog"><i></i></div>
      <button class="rm-open" data-act="rmOpen" data-dev="${esc(t.id)}">
        <span class="rm-thumb">${thumbFor(np) ? `<img src="${esc(thumbFor(np))}" alt="">` : icon('tv')}</span>
        <span class="rm-text"><b>${esc(np.title)}</b><small>${icon('tv', 'tiny')} ${esc(t.name || 'TV')}${who ? ` · ${esc(who.name)}` : ''}</small></span>
      </button>
      <button class="icon-btn" data-act="rmToggle" data-dev="${esc(t.id)}" title="${np.paused ? 'Play' : 'Pause'}">${icon(np.paused ? 'play' : 'pause')}</button>
      <button class="icon-btn" data-act="rmDismiss" title="Hide">${icon('x')}</button>`;
  }
  tickRemote();
}

function openRemote(dev) {
  if (dev !== rm.dev) rm.subs = { query: '', results: null, searching: false, error: '', for: '' };
  rm.dev = dev;
  rm.key = '';
  rm.view = 'main';
  pendingPlay = null;
  renderRemotePanel();
  renderRemote();
}

/** The remote itself, in the sheet. Rebuilt when what it shows changes; the clock and the
 *  seek bar move in tickRemote. */
function renderRemotePanel(force = false) {
  if (!rm.dev || pendingPlay) return;
  const el = $('#sheet');
  const t = tvs.list.find((x) => x.id === rm.dev);
  const np = t?.online ? t.playing : null;
  const others = tvs.list.filter((x) => x.online);
  const who = np && profiles().find((x) => x.id === np.profile);
  if (!np) rm.view = 'main';
  const tracksView = rm.view === 'tracks' && hasTrackChoice(np);
  const key = JSON.stringify([rm.dev, t?.online, np && [np.title, np.paused, np.live, np.duration > 0, thumbFor(np), who?.id, hasTrackChoice(np),
    np.volume != null, streamLine(np.stream), np.video?.torrent?.infoHash],
    others.map((x) => [x.id, !!x.playing]), tracksView && [np.tracks, np.video?.torrent?.infoHash]]);
  if (!force && key === rm.key && el.className) return tickRemote();
  rm.key = key;
  if (np) previewFor(np.video);
  el.className = 'open';
  if (tracksView) {
    const focused = document.activeElement?.name === 'subq';
    el.innerHTML = `<div class="scrim" data-act="rmClose"></div>${remoteTracksHTML(t, np)}`;
    if (focused) { const i = el.querySelector('[name=subq]'); i.focus(); i.setSelectionRange(i.value.length, i.value.length); }
    return;
  }
  el.innerHTML = `<div class="scrim" data-act="rmClose"></div>
    <div class="panel remote">
      <div class="panel-head"><div><div class="eyebrow">Remote</div><div class="panel-title">${icon('tv')} ${esc(t?.name || 'TV')}</div></div>
        <button class="icon-btn" data-act="rmClose" aria-label="Close">${icon('x')}</button></div>
      ${others.length > 1 ? `<div class="rm-tvs">${others.map((x) => `<button class="rm-tv ${x.id === rm.dev ? 'on' : ''}" data-act="rmPick" data-dev="${esc(x.id)}">${x.playing ? icon('play', 'tiny') : ''}${esc(x.name || 'TV')}</button>`).join('')}</div>` : ''}
      ${!t?.online ? `<div class="state">${esc(t?.name || 'That TV')} isn't listening. Open fTube on it.</div>`
      : !np ? `<div class="state">Nothing playing on ${esc(t.name || 'the TV')}. Find something and choose ${icon('cast', 'tiny')} to play it there.</div>`
      : `<div class="rm-art">${thumbFor(np) ? `<img src="${esc(thumbFor(np))}" alt="">` : np.video?.torrent?.infoHash ? '<img class="rm-frame" alt="" hidden>' : `<span class="noimg">${icon('tv')}</span>`}</div>
        <div class="rm-title">${esc(np.title)}</div>
        <div class="rm-sub">${esc(np.subtitle || '')}${who ? `${np.subtitle ? ' · ' : ''}${avatar(who, 'xs')} ${esc(who.name)}` : ''}</div>
        ${np.live ? '<div class="rm-live">LIVE</div>' : `${seekHTML('remote')}
        <div class="rm-times"><span class="rm-cur">${clock(tvPosition(np))}</span><span>${np.duration > 0 ? clock(np.duration) : ''}</span></div>`}
        ${np.video?.torrent?.infoHash ? `<div class="rm-stats">${torrentStats(progressOf(np.video.torrent.infoHash, np.video.torrent.fileIndex))}</div>` : ''}
        <div class="rm-ctl">
          <button class="icon-btn" data-act="rmSkip" data-s="-10" title="Back 10 seconds" ${np.live ? 'disabled' : ''}>${icon('back10')}</button>
          <button class="rm-pp" data-act="rmToggle" title="${np.paused ? 'Play' : 'Pause'}">${icon(np.paused ? 'play' : 'pause')}</button>
          <button class="icon-btn" data-act="rmSkip" data-s="30" title="Forward 30 seconds" ${np.live ? 'disabled' : ''}>${icon('fwd30')}</button>
        </div>
        ${np.volume != null ? `<div class="rm-vol"><button class="icon-btn" data-act="rmMute" title="Mute">${icon(volIcon(np.volume / 100, np.muted))}</button>
          <input class="rm-volr" type="range" min="0" max="100" step="1" value="${Math.round(np.muted ? 0 : np.volume)}" aria-label="TV volume"><b>${np.muted ? 'Muted' : Math.round(np.volume)}</b></div>` : ''}
        ${streamLine(np.stream) ? `<div class="rm-stream">${esc(streamLine(np.stream))}</div>` : ''}
        <div class="btns rm-btns">
          ${hasTrackChoice(np) ? `<button class="btn" data-act="rmTracks">${icon('cc')} ${np.tracks.audio?.length > 1 ? 'Audio & subtitles' : 'Subtitles'}</button>` : ''}
          ${np.video && !np.live ? `<button class="btn" data-act="rmHere">${icon('device')} Watch here</button>` : ''}
          <button class="btn" data-act="rmStop">${icon('stop')} Stop</button>
        </div>`}
    </div>`;
  tickRemote();
}

function closeRemotePanel() {
  if (pendingPlay) return;
  rm.key = '';
  $('#sheet').className = '';
  $('#sheet').innerHTML = '';
}

/** Twice a second: the bar's progress, the remote's clock, seek bar and volume, the TVs page. */
function tickRemote() {
  const bar = barTV()?.playing;
  const prog = $('#remote .rm-prog i');
  if (prog && bar) prog.style.width = bar.duration > 0 ? `${Math.min(100, (tvPosition(bar) / bar.duration) * 100)}%` : '0';
  const np = rmPlaying();
  if (np) {
    paintSeek('remote');
    // No artwork: a frame from about where the TV is, every half minute.
    const frame = $('#sheet .rm-frame');
    if (frame) {
      const src = previewFor(np.video)?.(Math.floor(tvPosition(np) / 30) * 30)?.src;
      if (src && frame.dataset.src !== src) {
        frame.dataset.src = src;
        const im = new Image();
        im.onload = () => { frame.src = src; frame.hidden = false; };
        im.src = src;
      }
    }
    const cur = $('#sheet .rm-cur');
    if (cur && seekers.remote.drag == null) cur.textContent = clock(tvPosition(np));
    const vol = $('#sheet .rm-volr');
    if (vol && np.volume != null && !rm.volDrag) {
      vol.value = Math.round(np.muted ? 0 : np.volume);
      vol.nextElementSibling.textContent = np.muted ? 'Muted' : Math.round(np.volume);
      const b = $('#sheet [data-act=rmMute]');
      const ic = volIcon(np.volume / 100, np.muted);
      if (b && b.dataset.ic !== ic) { b.dataset.ic = ic; b.innerHTML = icon(ic); }
    }
  }
  document.querySelectorAll('[data-tvpos]').forEach((x) => {
    const p = tvs.list.find((t) => t.id === x.dataset.tvpos)?.playing;
    if (p) x.textContent = remoteTimes(p);
  });
}
setInterval(() => { if (!document.hidden && playingTVs().length) tickRemote(); }, 500);

const rmPlaying = () => (rm.dev ? tvs.list.find((x) => x.id === rm.dev)?.playing : null);

seekers.remote = {
  duration: () => rmPlaying()?.duration || 0,
  position: () => tvPosition(rmPlaying()),
  commit: (t) => remoteControl(rm.dev, 'seek', Math.round(t)),
  ranges: () => { const tt = rmPlaying()?.video?.torrent; return tt?.infoHash ? progressOf(tt.infoHash, tt.fileIndex)?.ranges : null; },
  preview: (t) => previewFor(rmPlaying()?.video)?.(t) || null,
  dragging: (t) => { const c = $('#sheet .rm-cur'); if (c) c.textContent = clock(t ?? tvPosition(rmPlaying())); },
};

const volIcon = (v, muted) => (muted || v <= 0 ? 'volOff' : v < 0.5 ? 'volLow' : 'vol');

/** What the TV says it's playing: "4K · HEVC · HDR10 · 23.976 fps · E-AC-3 5.1". */
function streamLine(st) {
  if (!st) return '';
  const w = st.width || 0, h = st.height || 0;
  const res = w >= 3200 || h >= 2000 ? '4K' : w >= 1800 || h >= 1000 ? '1080p' : w >= 1200 || h >= 700 ? '720p' : h ? `${h}p` : '';
  return [res, st.codec, st.hdr, st.fps ? `${Math.round(st.fps * 1000) / 1000} fps` : '', st.audio].filter(Boolean).join(' · ');
}

// The TV's volume: sent while the slider moves (a few times a second) and where it's let go.
document.addEventListener('input', (ev) => {
  if (!ev.target.matches?.('.rm-volr')) return;
  rm.volDrag = true;
  const v = Number(ev.target.value);
  ev.target.nextElementSibling.textContent = v;
  if (Date.now() - rm.volSent > 250) sendVolume(v);
});
document.addEventListener('change', (ev) => {
  if (!ev.target.matches?.('.rm-volr')) return;
  rm.volDrag = false;
  if (Number(ev.target.value) !== rm.volLast) sendVolume(Number(ev.target.value));
});
function sendVolume(v) {
  rm.volSent = Date.now();
  rm.volLast = v;
  remoteControl(rm.dev, 'volume', null, { volume: v, muted: false });
}

/** Sends a button to the TV, and shows its effect at once; the TV's report confirms it. */
async function remoteControl(dev, action, seconds, extra = {}) {
  const t = tvs.list.find((x) => x.id === dev);
  const np = t?.playing;
  if (!t || !np) return;
  const at = Date.now() + tvs.skew;
  const pos = tvPosition(np);
  const clamp = (x) => Math.max(0, np.duration > 0 ? Math.min(x, np.duration) : x);
  if (action === 'toggle') Object.assign(np, { paused: !np.paused, position: pos, at });
  if (action === 'skip') Object.assign(np, { position: clamp(pos + seconds), at });
  if (action === 'seek') Object.assign(np, { position: clamp(seconds), at });
  if (action === 'stop') t.playing = null;
  if (action === 'volume') Object.assign(np, extra);
  devicesChanged();
  try {
    await api(`/api/devices/${enc(dev)}/control`, { method: 'POST', body: { action, ...(seconds != null ? { seconds } : {}), ...extra } });
  } catch (e) {
    toast(e.message, true);
    loadTVs();
  }
}

/** Carries on here from where the TV is, as the profile that was watching, and stops the TV. */
async function remoteWatchHere() {
  const t = tvs.list.find((x) => x.id === rm.dev);
  const np = t?.playing;
  if (!np?.video) return;
  const start = Math.floor(tvPosition(np));
  const video = np.video;
  if (!isMember() && np.profile && np.profile !== currentProfile()?.id && profiles().some((x) => x.id === np.profile)) {
    localStorage.setItem('ftube.profile', np.profile);
    render();
  }
  const tracks = np.tracks;
  rm.dev = null;
  closeRemotePanel();
  await remoteControl(t.id, 'stop');
  watchHere({ video }, { start, tracks });
}

/** Whether the TV's player has anything to choose: more than one audio track or quality,
 *  subtitles, or a subtitle search. */
function hasTrackChoice(np) {
  const tr = np?.tracks;
  return !!tr && (tr.audio?.length > 1 || tr.qualities?.length > 1 || tr.subtitles?.length > 0 || (tr.search && !!np.video?.torrent));
}

const SUB_KINDS = { file: 'in the file', youtube: 'YouTube', opensubtitles: 'OpenSubtitles', added: 'your file' };

/** The TV's menus, in the remote's sheet. */
function remoteTracksHTML(t, np) {
  const tr = np.tracks;
  const audio = tr.audio || [], list = tr.subtitles || [], qualities = tr.qualities || [];
  const cur = list.find((x) => x.id === tr.subtitle);
  const torrent = np.video?.torrent;
  const d = tr.delay || 0;
  const row = (act, on) => (x) => `<button class="sub-row ${x.id === on ? 'on' : ''}" data-act="${act}" data-id="${esc(x.id)}">${esc(x.title)}${x.small ? `<small>${esc(x.small)}</small>` : ''}</button>`;
  return `<div class="panel subs">
      <div class="panel-head"><button class="icon-btn" data-act="rmMain" aria-label="Back to the remote">${icon('back')}</button>
        <div><div class="eyebrow">${icon('tv', 'tiny')} ${esc(t.name || 'TV')} · ${audio.length > 1 ? 'Audio & subtitles' : 'Subtitles'}</div>
        <div class="panel-title">${esc(cur ? cur.title : 'Subtitles off')}</div></div>
        <button class="icon-btn" data-act="rmClose" aria-label="Close">${icon('x')}</button></div>
      ${qualities.length > 1 ? `<h3>Quality</h3><div class="sub-list">${qualities.map(row('rmQuality', tr.quality)).join('')}</div>` : ''}
      ${audio.length > 1 ? `<h3>Audio</h3><div class="sub-list">${audio.map((a) => ({ ...a, small: a.codec ? audioDetail(a) : '' })).map(row('rmAudio', tr.audioSelected)).join('')}</div>
        ${torrent ? '<p class="note">Remembered for this video, here and on the TVs.</p>' : ''}` : ''}
      <h3>Subtitles</h3>
      ${cur && tr.delayable ? `<div class="sub-timing"><span>Timing</span>
        <button class="btn sm" data-act="rmDelay" data-d="-1">−1 s</button><button class="btn sm" data-act="rmDelay" data-d="-0.1">−0.1</button>
        <b>${d === 0 ? 'in sync' : `${d > 0 ? '+' : ''}${d.toFixed(1)} s`}</b>
        <button class="btn sm" data-act="rmDelay" data-d="0.1">+0.1</button><button class="btn sm" data-act="rmDelay" data-d="1">+1 s</button>
        ${d ? '<button class="btn sm" data-act="rmDelay" data-d="0" data-reset="1">Reset</button>' : ''}</div>
        <p class="note">+ shows them later, − earlier.</p>` : ''}
      <div class="sub-list">
        <button class="sub-row ${cur ? '' : 'on'}" data-act="rmSub" data-id="off">Off</button>
        ${list.map((x) => ({ ...x, small: [x.forced ? 'forced' : '', SUB_KINDS[x.kind] || ''].filter(Boolean).join(' · ') })).map(row('rmSub', tr.subtitle)).join('')}
      </div>
      ${tr.search && torrent ? subSearchHTML(rm.subs, { form: 'rmSubSearch', pick: 'rmSubPick', chosen: tr.subtitle, torrent: true, upload: 'tv',
        uploadNote: 'Kept on the server and remembered for this video, here and on the TVs.' }) : ''}
    </div>`;
}

/** A menu choice for the TV, shown at once; `local` is how it changes the TV's report. */
async function remoteTrack(action, body, local) {
  const t = tvs.list.find((x) => x.id === rm.dev);
  if (!t?.playing?.tracks) return;
  Object.assign(t.playing.tracks, local);
  renderRemotePanel(true);
  try {
    await api(`/api/devices/${enc(t.id)}/control`, { method: 'POST', body: { action, ...body } });
  } catch (e) {
    toast(e.message, true);
    loadTVs();
  }
}

/** A subtitle file for the TV, from OpenSubtitles or added here: it's listed as chosen until the
 *  TV's report, which then lists it, comes back. */
function remoteSubtitleFile(id, body, title, language, kind) {
  const tr = tvs.list.find((x) => x.id === rm.dev)?.playing?.tracks;
  if (!tr) return;
  const list = (tr.subtitles || []).filter((x) => x.id !== id);
  remoteTrack('subtitle', body, { subtitle: id, delay: 0, subtitles: [...list, { id, title, language, kind }] });
}

function remoteSubtitleSearch(q) {
  const np = tvs.list.find((x) => x.id === rm.dev)?.playing;
  return findSubtitles(rm.subs, q, np?.video?.torrent, () => renderRemotePanel(true));
}

/** The torrent memory the TV's choices amount to, for carrying on here. */
function memoryFromTracks(tr) {
  if (!tr) return {};
  const out = {};
  const a = /^a(\d+)$/.exec(tr.audioSelected || '');
  if (a) out.audioTrack = Number(a[1]);
  const id = tr.subtitle || '';
  const sub = (tr.subtitles || []).find((x) => x.id === id);
  const lang = sub?.language ? shortLang(sub.language) : undefined;
  let m;
  if ((m = /^s(\d+)$/.exec(id))) Object.assign(out, { subtitleTrack: Number(m[1]), subtitleLanguage: lang });
  else if ((m = /^os(\d+)$/.exec(id))) Object.assign(out, { subtitleFileId: Number(m[1]), subtitleLanguage: lang });
  else if ((m = /^up([0-9a-f]+)$/.exec(id))) Object.assign(out, { subtitleUpload: m[1], subtitleLanguage: lang });
  else return out;
  if (tr.delay) out.subtitleDelay = tr.delay;
  return out;
}

// endregion

// region Watching here

// Plays in the browser: YouTube as HLS that the server builds from Invidious's streams (native
// on Apple devices, hls.js elsewhere), torrents straight from TorrServer through the server.
// Progress is written as the same history and resume records the TVs write, so a TV picks up
// where this left off, and the other way round.

const pl = { open: false, mode: 'full', video: null, hls: null, current: null, pid: null, recorded: false,
  lastSave: 0, lastTick: 0, torrent: null, pushed: false, done: false,
  // An MKV torrent file: what's in it (from the server), and which audio track plays. Such files
  // play as HLS that the server repackages; `client` keeps this tab's ffmpeg its own.
  media: null, audio: 0, gen: 0, client: Math.random().toString(36).slice(2, 10) };
const isApple = /Apple/.test(navigator.vendor || '');
const VIDEO_FILE = /\.(mkv|mp4|m4v|avi|mov|webm|ts|m2ts|wmv|mpg|mpeg)$/i;

function loadScript(src) {
  return new Promise((ok, fail) => {
    const el = document.createElement('script');
    el.src = src;
    el.onload = ok;
    el.onerror = () => fail(new Error("Couldn't load the player."));
    document.head.append(el);
  });
}

/** "Some.Movie.2024.1080p.WEB-DL.x264-GRP.mkv" → "Some Movie (2024)". */
function cleanRelease(name = '') {
  const s = name.replace(VIDEO_FILE, '').replace(/[._]+/g, ' ').replace(/\s+/g, ' ').trim();
  const ep = s.match(/^(.*?)\b(S\d{1,2}E\d{1,3})\b/i);
  if (ep && ep[1].trim()) return `${ep[1].trim()} ${ep[2].toUpperCase()}`;
  const yr = s.match(/^(.*?)[\s([]*\b((?:19|20)\d{2})\b/);
  if (yr && yr[1].trim()) return `${yr[1].trim()} (${yr[2]})`;
  return s.replace(/\b(2160p|1080p|720p|480p|WEB|WEBRip|WEB-DL|BluRay|HDTV|x264|x265|HEVC)\b.*$/i, '').trim() || name;
}

function playerShell() {
  let el = $('#player');
  if (!el) {
    el = document.createElement('div');
    el.id = 'player';
    document.body.append(el);
  }
  if (!pl.video) {
    el.innerHTML = `<div class="pl-stage"><video playsinline preload="auto"></video><div class="pl-status"></div>
        <div class="pl-ctl">
          <div class="pl-stats"></div>
          ${seekHTML('player')}
          <div class="pl-row">
            <button class="icon-btn pl-pp" data-act="plToggle" title="Play (k)">${icon('play')}</button>
            <button class="icon-btn pl-skip" data-act="plSkip" data-s="-10" title="Back 10 seconds (j)">${icon('back10')}</button>
            <button class="icon-btn pl-skip" data-act="plSkip" data-s="10" title="Forward 10 seconds (l)">${icon('fwd10')}</button>
            <span class="pl-vol"><button class="icon-btn" data-act="plMute" title="Mute (m)">${icon('vol')}</button>
              <input class="pl-volr" type="range" min="0" max="1" step="0.02" aria-label="Volume"></span>
            <span class="pl-time"></span>
            <span class="grow"></span>
            <button class="icon-btn pl-cc" data-act="plSubs" title="Subtitles (c)">${icon('cc')}</button>
            <button class="icon-btn pl-pip" data-act="plPip" title="Picture in picture">${icon('pip')}</button>
            <button class="icon-btn pl-fs" data-act="plFs" title="Full screen (f)">${icon('expand')}</button>
          </div>
        </div></div>
      <div class="pl-bar">
        <div class="pl-titles" data-act="plFull"><div class="pl-title"></div><div class="pl-sub"></div><div class="pl-stats pl-stats-bar"></div></div>
        <button class="icon-btn pl-only-mini pl-pp" data-act="plToggle" title="Play/pause">${icon('pause')}</button>
        <button class="btn sm pl-tv" data-act="plTV">${icon('cast')}<span>Play on TV</span></button>
        <button class="icon-btn pl-like pl-hide-mini" data-act="plLike" title="Like">${icon('like')}</button>
        <button class="icon-btn pl-cc pl-hide-mini" data-act="plSubs" title="Subtitles">${icon('cc')}</button>
        <button class="icon-btn pl-save pl-hide-mini" data-act="plSave" title="Save">${icon('bookmark')}</button>
        <button class="icon-btn pl-hide-mini" data-act="plMini" title="Minimise">${icon('minimize')}</button>
        <button class="icon-btn" data-act="plClose" title="Close">${icon('x')}</button>
      </div>
      <div class="pl-files"></div>`;
    pl.video = el.querySelector('video');
    const v = pl.video;
    const stage = el.querySelector('.pl-stage');
    // A click on the picture plays or pauses with a mouse; a tap shows or hides the controls,
    // and two quick taps on either side skip 10 seconds.
    let pointer = 'mouse', lastTap = { at: 0, side: 0 };
    stage.addEventListener('pointerdown', (e) => { pointer = e.pointerType; });
    stage.addEventListener('pointermove', (e) => { if (e.pointerType === 'mouse' && pl.mode === 'full') pokeControls(); });
    stage.addEventListener('click', (e) => {
      if (pl.mode === 'mini') return setPlayerMode('full');
      if (e.target.closest('.pl-ctl, .pl-status.error')) return;
      if (pointer === 'mouse') { togglePlay(); return pokeControls(); }
      const r = stage.getBoundingClientRect();
      const side = e.clientX < r.left + r.width / 3 ? -1 : e.clientX > r.right - r.width / 3 ? 1 : 0;
      const now = Date.now();
      if (side && side === lastTap.side && now - lastTap.at < 350) {
        skipBy(side * 10);
        lastTap.at = now;
        return pokeControls();
      }
      lastTap = { at: now, side };
      if (el.classList.contains('ctl')) hideControls(); else pokeControls();
    });
    stage.addEventListener('dblclick', (e) => {
      if (pl.mode === 'full' && pointer === 'mouse' && !e.target.closest('.pl-ctl')) toggleFullscreen();
    });
    const ctl = el.querySelector('.pl-ctl');
    ctl.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') pl.overCtl = true; });
    ctl.addEventListener('pointerleave', () => { pl.overCtl = false; });
    const vr = el.querySelector('.pl-volr');
    vr.addEventListener('input', () => { v.volume = Number(vr.value); v.muted = v.volume === 0; });
    vr.addEventListener('change', () => vr.blur());
    const pp = () => {
      el.querySelectorAll('.pl-pp').forEach((b) => { b.innerHTML = icon(v.paused ? 'play' : 'pause'); });
      el.classList.toggle('paused', v.paused);
      if (!v.paused) pokeControls();
    };
    v.addEventListener('play', pp);
    v.addEventListener('pause', pp);
    v.addEventListener('playing', () => { setStatus(''); recordWatch(); });
    v.addEventListener('timeupdate', onTick);
    for (const ev of ['timeupdate', 'progress', 'durationchange', 'seeking', 'loadedmetadata', 'emptied']) v.addEventListener(ev, paintPlayer);
    v.addEventListener('volumechange', () => {
      localStorage.setItem('ftube.volume', String(v.volume));
      localStorage.setItem('ftube.muted', v.muted ? '1' : '');
      paintVolume();
    });
    v.addEventListener('pause', () => saveProgress());
    v.addEventListener('ended', () => saveProgress());
    v.addEventListener('waiting', () => setBusy());
    v.addEventListener('canplay', () => setStatus(''));
    v.addEventListener('error', () => {
      if (!pl.open || !v.getAttribute('src')) return;
      setStatus(pl.torrent && !pl.hls
        ? "This browser can't play this file's format. Play it on a TV instead."
        : "Playback failed. Try again, or play it on a TV.", true);
    });
    v.addEventListener('loadedmetadata', () => {
      if (pl.current && !pl.current.lengthSeconds && isFinite(v.duration)) {
        pl.current.lengthSeconds = Math.round(v.duration);
        if (pl.recorded) recordWatch(true);
      }
    });
    const vol = Number(localStorage.getItem('ftube.volume') ?? 1);
    v.volume = isFinite(vol) ? Math.min(1, Math.max(0, vol)) : 1;
    v.muted = localStorage.getItem('ftube.muted') === '1';
    // iPhones and iPads set the volume with their buttons only; picture in picture and full
    // screen are there or not depending on the browser.
    el.querySelector('.pl-volr').hidden = isIOS;
    el.querySelector('.pl-pip').hidden = !(document.pictureInPictureEnabled || v.webkitSupportsPresentationMode?.('picture-in-picture'));
    el.querySelector('.pl-fs').hidden = !(stage.requestFullscreen || stage.webkitRequestFullscreen || v.webkitEnterFullscreen);
    paintVolume();
    pp();
    // The lock screen's and headphones' buttons.
    for (const [a, fn] of [['seekbackward', () => skipBy(-10)], ['seekforward', () => skipBy(10)], ['play', () => v.play().catch(() => {})], ['pause', () => v.pause()],
      ['seekto', (d) => { v.currentTime = d.seekTime; }]]) {
      try { navigator.mediaSession?.setActionHandler(a, fn); } catch { /* not this one */ }
    }
  }
  return el;
}

const isIOS = /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);

seekers.player = {
  duration: () => { const v = pl.video; return v && isFinite(v.duration) && v.duration > 0 ? v.duration : pl.current?.lengthSeconds || 0; },
  position: () => pl.video?.currentTime || 0,
  commit: (t) => { pl.video.currentTime = t; pokeControls(); },
  buffered: () => {
    const v = pl.video, d = seekers.player.duration();
    if (!v || !d) return null;
    const out = [];
    for (let i = 0; i < v.buffered.length; i++) out.push([v.buffered.start(i) / d, Math.min(1, v.buffered.end(i) / d)]);
    return out;
  },
  ranges: () => (pl.torrent ? progressOf(pl.torrent.hash, pl.torrent.index)?.ranges : null),
  preview: (t) => previewFor(pl.current)?.(t) || null,
  dragging: () => { paintPlayer(); pokeControls(); },
};

let paintQueued = false;
function paintPlayer() {
  if (paintQueued) return;
  paintQueued = true;
  requestAnimationFrame(() => {
    paintQueued = false;
    if (!pl.open) return;
    paintSeek('player');
    const d = seekers.player.duration();
    const t = seekers.player.drag ?? pl.video.currentTime;
    const el = $('#player .pl-time');
    if (el) el.textContent = d > 0 ? `${clock(t)} / ${clock(d)}` : t > 0 ? clock(t) : '';
  });
}

function paintVolume() {
  const v = pl.video;
  const b = $('#player [data-act=plMute]');
  if (!v || !b) return;
  b.innerHTML = icon(volIcon(v.volume, v.muted));
  const r = $('#player .pl-volr');
  r.value = v.muted ? 0 : v.volume;
  r.style.setProperty('--v', v.muted ? 0 : v.volume);
}

/** Shows the controls, and hides them again after three seconds of playing untouched. */
function pokeControls() {
  const el = $('#player');
  if (!el || !pl.open) return;
  el.classList.add('ctl');
  clearTimeout(pl.ctlTimer);
  pl.ctlTimer = setTimeout(() => {
    if (pl.video?.paused || seekDrag.el || pl.overCtl) return;
    el.classList.remove('ctl');
  }, 3000);
}
function hideControls() {
  if (pl.video?.paused) return;
  clearTimeout(pl.ctlTimer);
  $('#player')?.classList.remove('ctl');
}

function togglePlay() {
  const v = pl.video;
  if (v) v.paused ? v.play().catch(() => {}) : v.pause();
}
function skipBy(s) {
  const v = pl.video, d = seekers.player.duration();
  if (!v) return;
  v.currentTime = Math.max(0, d > 0 ? Math.min(d - 0.5, v.currentTime + s) : v.currentTime + s);
  paintPlayer();
}
function setVolume(x) {
  const v = pl.video;
  if (!v || isIOS) return;
  v.volume = Math.min(1, Math.max(0, Math.round(x * 100) / 100));
  v.muted = v.volume === 0;
}
function toggleMute() {
  const v = pl.video;
  if (!v) return;
  if (v.muted || v.volume === 0) { v.muted = false; if (v.volume === 0) v.volume = 0.5; } else v.muted = true;
}

const fsElement = () => document.fullscreenElement || document.webkitFullscreenElement;
function toggleFullscreen() {
  const stage = $('#player .pl-stage'), v = pl.video;
  if (!stage) return;
  if (fsElement()) return (document.exitFullscreen || document.webkitExitFullscreen)?.call(document);
  if (stage.requestFullscreen) {
    stage.requestFullscreen().then(() => {
      // A phone turns sideways for a landscape video.
      if (v.videoWidth > v.videoHeight) screen.orientation?.lock?.('landscape').catch(() => {});
    }).catch(() => {});
  } else if (stage.webkitRequestFullscreen) stage.webkitRequestFullscreen();
  else v.webkitEnterFullscreen?.();
}
for (const ev of ['fullscreenchange', 'webkitfullscreenchange']) {
  document.addEventListener(ev, () => {
    const b = $('#player .pl-fs');
    if (b) b.innerHTML = icon(fsElement() ? 'shrink' : 'expand');
    $('#player')?.classList.toggle('fs', !!fsElement());
  });
}

async function togglePip() {
  const v = pl.video;
  if (!v) return;
  if (document.pictureInPictureElement) return document.exitPictureInPicture();
  if (document.pictureInPictureEnabled && v.requestPictureInPicture) return v.requestPictureInPicture();
  if (v.webkitSetPresentationMode) v.webkitSetPresentationMode(v.webkitPresentationMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture');
}

// Keys, as on YouTube: space or k plays and pauses, j and l skip 10 s, the arrows 5 s and the
// volume, m mutes, f is full screen, c the subtitles, 0–9 jump to a tenth of the way.
document.addEventListener('keydown', (ev) => {
  if (!pl.open || pl.mode !== 'full' || ev.metaKey || ev.ctrlKey || ev.altKey) return;
  if (/^(INPUT|TEXTAREA|SELECT)$/.test(document.activeElement?.tagName || '') || $('#sheet').className) return;
  const k = ev.key.toLowerCase();
  const keys = {
    ' ': togglePlay, k: togglePlay, j: () => skipBy(-10), l: () => skipBy(10), arrowleft: () => skipBy(-5), arrowright: () => skipBy(5),
    arrowup: () => setVolume(pl.video.volume + 0.05), arrowdown: () => setVolume(pl.video.volume - 0.05),
    m: toggleMute, f: toggleFullscreen, c: openSubPanel,
  };
  let fn = keys[k];
  if (!fn && /^[0-9]$/.test(k)) fn = () => { const d = seekers.player.duration(); if (d) pl.video.currentTime = (d * Number(k)) / 10; };
  if (!fn) return;
  ev.preventDefault();
  fn();
  pokeControls();
});

function setStatus(html, isError = false) {
  const el = $('#player .pl-status');
  if (!el) return;
  el.innerHTML = html;
  el.className = `pl-status ${html ? 'show' : ''} ${isError ? 'error' : ''}`;
}

/** Waiting for the video. The player's controls are its own, so this is the only spinner. */
function setBusy() {
  setStatus('<span class="spinner"></span>');
}

function renderPlayerBar() {
  const v = pl.current;
  if (!v) return;
  $('#player .pl-tv').hidden = pl.trailer;
  $('#player .pl-title').textContent = v.title || '';
  $('#player .pl-sub').textContent = v.torrent ? 'Torrent' : v.author || '';
  const key = `${pl.pid}/${v.id}`;
  const likeBtn = $('#player .pl-like'), saveBtn = $('#player .pl-save');
  likeBtn.hidden = false;
  likeBtn.classList.toggle('on', !!get('liked', key));
  likeBtn.innerHTML = icon(get('liked', key) ? 'likeOn' : 'like');
  saveBtn.classList.toggle('on', !!get('saved', key));
  saveBtn.innerHTML = icon(get('saved', key) ? 'bookmarkOn' : 'bookmark');
  document.querySelectorAll('#player .pl-cc').forEach((b) => {
    b.classList.toggle('on', !!pl.sub);
    b.title = pl.media?.hls && pl.media.audio.length > 1 ? 'Audio & subtitles (c)' : 'Subtitles (c)';
  });
  const stats = pl.torrent ? torrentStats(progressOf(pl.torrent.hash, pl.torrent.index)) : '';
  document.querySelectorAll('#player .pl-stats').forEach((el) => { el.innerHTML = stats; });
  paintPlayer();
  const files = pl.torrent?.files || [];
  $('#player .pl-files').innerHTML = files.length > 1 ? `<div class="eyebrow">Files</div>${files.map((f) =>
    `<button class="file ${f.id === pl.torrent.index ? 'on' : ''}" data-act="plFile" data-file="${f.id}">${esc(f.path.split('/').pop())}<small>${size(f.length)}</small></button>`).join('')}` : '';
}

function setPlayerMode(mode) {
  const el = $('#player');
  if (!el || !pl.open) return;
  pl.mode = mode;
  el.className = `open ${mode}${pl.video.paused ? ' paused' : ''}`;
  if (mode === 'full') pokeControls();
  else if (fsElement()) (document.exitFullscreen || document.webkitExitFullscreen)?.call(document);
  document.body.classList.toggle('player-full', mode === 'full');
  // Back on a phone leaves full screen instead of leaving the page.
  if (mode === 'full' && !pl.pushed) { history.pushState({ ftubePlayer: true }, ''); pl.pushed = true; }
  if (mode !== 'full' && pl.pushed) { pl.pushed = false; history.back(); }
}
window.addEventListener('popstate', () => {
  if (!pl.pushed) return;
  pl.pushed = false;
  if (pl.open && pl.mode === 'full') setPlayerMode('mini');
});

function resumePoint(id, length) {
  const s = get('resume', `${pl.pid}/${id}`)?.seconds;
  return canContinue({ lengthSeconds: length }, s) ? s : 0;
}

function seekOnLoad(t) {
  if (t > 0) pl.video.addEventListener('loadedmetadata', () => { pl.video.currentTime = t; }, { once: true });
}

function resetMedia() {
  if (pl.hls) { pl.hls.destroy(); pl.hls = null; }
  const v = pl.video;
  if (v) {
    v.pause();
    v.querySelectorAll('track').forEach((t) => t.remove());
    v.removeAttribute('src');
    v.load();
  }
}

async function watchHere(item, { start, tracks } = {}) {
  if (!item) return;
  const p = currentProfile();
  if (!p) return toast('Add a profile first, in Family.', true);
  if (p.kind === 'CHILD' && kidTimeLeft(p.id) <= 0) return toast(`${p.name}'s screen time is used up for today.`, true);
  if (pl.open) saveProgress();
  setMediaCookie();
  playerShell();
  resetMedia();
  Object.assign(pl, { open: true, pid: p.id, trailer: !!item.trailer, recorded: false, torrent: null, lastSave: 0, lastTick: 0, done: false, sub: null, media: null, audio: 0,
    handoff: memoryFromTracks(tracks) });
  const generation = ++pl.gen;
  subs.results = null;
  subs.error = '';
  pl.current = item.release
    ? { id: '', title: cleanRelease(item.release.title), author: 'Torrent', torrent: {} }
    : { ...item.video, related: undefined };
  setPlayerMode('full');
  renderPlayerBar();
  renderRemote();
  setStatus('<span class="spinner"></span>');
  try {
    if (item.release || item.video?.torrent) await startTorrent(item, start);
    else {
      await startYouTube(start, generation);
      if (generation !== pl.gen) return;
    }
    previewFor(pl.current); // fetches YouTube's storyboard ahead of the first hover
    renderPlayerBar();
    if ('mediaSession' in navigator && window.MediaMetadata) {
      const v = pl.current;
      navigator.mediaSession.metadata = new MediaMetadata({
        title: v.title, artist: v.torrent ? '' : v.author || '',
        artwork: v.thumbnailUrl ? [{ src: v.thumbnailUrl, sizes: '480x360' }] : [],
      });
    }
    pl.video.play().catch(() => {});
  } catch (e) {
    if (item.release || item.video?.torrent || generation === pl.gen) setStatus(esc(e.message), true);
  }
}

async function startYouTube(start, generation) {
  let v = pl.current;
  if (!v.title || !v.author) {
    v = { ...(await api(`/api/youtube/video?id=${enc(v.id)}`)), ...Object.fromEntries(Object.entries(v).filter(([, x]) => x)) };
    if (generation !== pl.gen) return;
    if (pl.trailer && !allowTrailer(currentProfile(), v.id, v.authorId)) throw Error('This trailer is hidden on this profile.');
    pl.current = v;
    renderPlayerBar();
  }
  const base = `/api/watch/yt/${enc(v.id)}`;
  const info = await api(`${base}/info`);
  if (generation !== pl.gen) return;
  if (!v.lengthSeconds) v.lengthSeconds = info.lengthSeconds;
  const at = start ?? resumePoint(v.id, v.lengthSeconds);
  const video = pl.video;
  await playHLS(`${base}/master.m3u8`, at);
  if (generation !== pl.gen) return;
  setBusy();
  for (const c of info.captions || []) {
    const t = document.createElement('track');
    Object.assign(t, { kind: 'subtitles', label: c.label, srclang: c.lang, src: `${base}/${c.url}` });
    video.append(t);
  }
}

/** Plays an HLS playlist: natively on Apple devices, through hls.js elsewhere. `torrent`: the
 *  server's repackaged MKV, whose segments can take a while (a fresh ffmpeg, a thin swarm).
 *  `mse`: prefer hls.js even on Apple, which plays HEVC in these segments only that way. */
async function playHLS(url, at, { torrent = false, mse = false } = {}) {
  const video = pl.video;
  const native = video.canPlayType('application/vnd.apple.mpegurl');
  if (isApple && native && !mse) {
    video.src = url;
    seekOnLoad(at);
    return;
  }
  if (!window.Hls) await loadScript('vendor/hls.min.js');
  const Hls = window.Hls;
  if (Hls?.isSupported()) {
    const patient = { default: { maxTimeToFirstByteMs: 90000, maxLoadTimeMs: 180000,
      timeoutRetry: { maxNumRetry: 2, retryDelayMs: 0, maxRetryDelayMs: 0 },
      errorRetry: { maxNumRetry: 4, retryDelayMs: 1000, maxRetryDelayMs: 8000 } } };
    const hls = new Hls({
      startPosition: at > 0 ? at : -1,
      maxBufferLength: torrent ? 30 : 40,
      xhrSetup: (xhr) => xhr.setRequestHeader('Authorization', `Bearer ${auth.token}`),
      ...(torrent ? { fragLoadPolicy: patient } : {}),
    });
    hls.on(Hls.Events.ERROR, (_, d) => {
      if (!d.fatal) return;
      if (d.type === Hls.ErrorTypes.NETWORK_ERROR) hls.startLoad();
      else if (d.type === Hls.ErrorTypes.MEDIA_ERROR) hls.recoverMediaError();
      else setStatus('Playback failed. Try again, or play it on a TV.', true);
    });
    // Safari's ManagedMediaSource (iPhone) plays only with AirPlay switched off for the element.
    if (isApple) video.disableRemotePlayback = true;
    hls.loadSource(url);
    hls.attachMedia(video);
    pl.hls = hls;
  } else if (native) {
    video.src = url;
    seekOnLoad(at);
  } else {
    throw new Error("This browser can't play these streams.");
  }
}

async function startTorrent(item, start) {
  const magnet = item.release?.magnet || item.video.torrent.magnet;
  setStatus('<span class="spinner"></span>Finding peers… a magnet can take a minute');
  const t = await api('/api/torrent/open', { method: 'POST', body: { magnet, ...(item.episode || {}) } });
  const files = t.files.filter((f) => VIDEO_FILE.test(f.path)).sort((a, b) => b.length - a.length);
  let index = item.video?.torrent?.fileIndex;
  if (!files.some((f) => f.id === index)) index = t.primary;
  if (index == null || index < 0) throw new Error('No video file in that torrent.');
  pl.torrent = { hash: t.hash, magnet, title: item.release?.title || t.title, files, index, poster: item.poster, watch: item.media };
  await playTorrentFile(index, item.video?.torrent ? item.video : null, start);
}

/** The server's HLS of the current MKV, with the chosen audio track. */
function remuxBase() {
  const t = pl.torrent;
  return `/api/torrent/hls/${t.hash}/${t.index}/a${pl.audio}-${pl.client}`;
}

/** The file's default audio track: the first one flagged default. */
function defaultAudio(tracks) {
  const i = tracks.findIndex((t) => t.default);
  return i < 0 ? 0 : i;
}

async function playTorrentFile(index, existing, start) {
  const t = pl.torrent;
  const f = t.files.find((x) => x.id === index);
  if (!f) return;
  t.index = index;
  pl.finished = false;
  const fileName = f.path.split('/').pop();
  const id = `torrent:${t.hash}:${index}`;
  const fresh = existing && existing.id === id ? { ...existing, related: undefined } : {
    id, title: cleanRelease(t.files.length > 1 ? fileName : t.title || fileName), author: 'Torrent', authorId: '',
    lengthSeconds: 0, thumbnailUrl: t.poster || undefined,
    torrent: { magnet: t.magnet, infoHash: t.hash, fileIndex: index, fileName, fileSizeBytes: f.length },
  };
  pl.current = withMemory(fresh, pl.pid);
  // Carrying on from a TV: what it's playing wins over the library, which may not have its
  // choice yet.
  const handoff = pl.handoff;
  pl.handoff = null;
  if (handoff && Object.keys(handoff).length && existing?.id === id) {
    const torrent = { ...pl.current.torrent };
    if (Object.keys(handoff).some((f) => f !== 'audioTrack')) for (const f of SUB_FIELDS) delete torrent[f];
    pl.current = { ...pl.current, torrent: { ...torrent, ...handoff } };
  }
  pl.recorded = false;
  pl.sub = null;
  pl.media = null;
  const gen = ++pl.gen;
  resetMedia();
  renderPlayerBar();
  const at = start ?? resumePoint(id, pl.current.lengthSeconds);
  // An MKV plays through the server, which repackages it with the chosen audio track and
  // its subtitles. Anything else, or an MKV it can't do, goes to the <video> as it is.
  if (/\.mkv$/i.test(fileName)) {
    setStatus('<span class="spinner"></span>Opening the file…');
    try {
      const m = await api(`/api/torrent/media/${t.hash}/${index}`);
      if (gen !== pl.gen) return;
      pl.media = m;
      if (!pl.current.lengthSeconds && m.duration) pl.current.lengthSeconds = Math.round(m.duration);
    } catch {
      if (gen !== pl.gen) return;
    }
  }
  if (pl.media?.hls) {
    const kept = pl.current.torrent.audioTrack;
    pl.audio = kept != null && kept < pl.media.audio.length ? kept : defaultAudio(pl.media.audio);
    await playHLS(`${remuxBase()}/index.m3u8`, at, { torrent: true, mse: pl.media.video === 'hevc' });
  } else {
    pl.video.src = `/api/torrent/stream/${t.hash}/${index}`;
    seekOnLoad(at);
  }
  if (gen !== pl.gen) return;
  setBusy();
  restoreSubtitle();
  renderPlayerBar();
  renderSubPanel();
}

async function switchTorrentFile(index) {
  if (!pl.torrent || index === pl.torrent.index) return;
  saveProgress();
  setStatus('<span class="spinner"></span>');
  await playTorrentFile(index, null);
  pl.video.play().catch(() => {});
}

/** Another of the file's audio tracks: the server starts over from here with that one. */
async function switchAudio(i) {
  if (!pl.media?.hls || i === pl.audio || !pl.media.audio[i]) return;
  const v = pl.video;
  const at = v.currentTime;
  const playing = !v.paused;
  pl.audio = i;
  rememberTrack({ audioTrack: i });
  const gen = ++pl.gen;
  if (pl.hls) { pl.hls.destroy(); pl.hls = null; }
  setStatus('<span class="spinner"></span>');
  await playHLS(`${remuxBase()}/index.m3u8`, at, { torrent: true, mse: pl.media.video === 'hevc' });
  if (gen !== pl.gen) return;
  setBusy();
  if (pl.sub?.kind === 'emb') setSubtitle(pl.sub);    // its cues now come from the new ffmpeg
  if (playing) v.play().catch(() => {});
  renderSubPanel();
}

/** The history entry, written when playback actually starts — as the TVs do. */
function recordWatch(update = false) {
  if (pl.trailer) return;
  const v = pl.current;
  if (!v?.id || (pl.recorded && !update)) return;
  const key = `${pl.pid}/${v.id}`;
  const watchedAt = update ? get('history', key)?.watchedAt || now() : now();
  pl.recorded = true;
  put('history', key, { video: { ...v, related: undefined }, watchedAt });
}

function onTick() {
  const v = pl.video;
  const t = Date.now();
  if (!v.paused && pl.lastTick) countKidTime(Math.min(2, (t - pl.lastTick) / 1000));
  pl.lastTick = v.paused ? 0 : t;
  if (t - pl.lastSave > 10000) saveProgress();
  if (pl.torrent && !pl.finished) checkFinished();
}

/** 90% through a torrent's file, the server marks the film or episode watched: it knows it from
 *  the page that found the release, or works it out from the names, as it does for the TVs. */
function checkFinished() {
  const v = pl.video, t = pl.torrent;
  if (!isFinite(v.duration) || v.duration < 120 || v.currentTime < v.duration * 0.9) return;
  pl.finished = true;
  const f = t.files.find((x) => x.id === t.index);
  api('/api/watched', { method: 'POST', body: { profile: pl.pid, media: t.watch, fileName: f?.path || '', title: t.title } })
    .then((d) => { if (d.key) syncNow().then(scheduleRender).catch(() => {}); })
    .catch(() => {});
}

/** Where it was left, with the TVs' rules: not the first 20 seconds, not the last 45. */
function saveProgress() {
  if (pl.trailer) return;
  const v = pl.video, cur = pl.current;
  if (!pl.open || !cur?.id || !pl.pid || !v) return;
  pl.lastSave = Date.now();
  const length = isFinite(v.duration) && v.duration > 0 ? v.duration : cur.lengthSeconds;
  const t = v.currentTime;
  if (!length || !pl.recorded) return;
  const key = `${pl.pid}/${cur.id}`;
  const existing = get('resume', key)?.seconds;
  if (t < 20 || t > length - 45) {
    if (existing != null && t > length - 45) del('resume', key);
  } else if (existing == null || Math.abs(existing - t) >= 5) {
    put('resume', key, { seconds: Math.round(t) });
  }
}

// Kids' screen time counts here too: this browser keeps its own share of the day, like a TV.
function kidOwn(pid) { return Number(localStorage.getItem(`ftube.st.${pid}.${today()}`) || 0); }
function kidTimeLeft(pid) {
  const st = screenTime(pid);
  if (!st.limit) return Infinity;
  const mine = get('screenUsed', `${pid}/${st.day}/${deviceId}`)?.seconds || 0;
  const used = Math.max(0, st.total - mine + kidOwn(pid) - st.forgiven);
  return st.limit * 60 - used;
}
let kidPublished = 0;
function countKidTime(seconds) {
  const p = profiles().find((x) => x.id === pl.pid);
  if (!p || p.kind !== 'CHILD' || !screenTime(p.id).limit) return;
  const own = kidOwn(p.id) + seconds;
  localStorage.setItem(`ftube.st.${p.id}.${today()}`, String(own));
  const left = kidTimeLeft(p.id);
  if (Date.now() - kidPublished > 10000 || left <= 0) {
    kidPublished = Date.now();
    put('screenUsed', `${p.id}/${today()}/${deviceId}`, { seconds: Math.round(own) });
  }
  if (left <= 0) {
    pl.video.pause();
    setStatus(`That's all the screen time for today, ${esc(p.name)}.`, true);
  }
}

function playerToggle(ns) {
  const v = pl.current;
  if (!v?.id) return;
  const key = `${pl.pid}/${v.id}`;
  if (get(ns, key)) del(ns, key);
  else put(ns, key, { video: { ...v, related: undefined } });
  setTimeout(renderPlayerBar);
}

/** Hands over to a TV from where this is: YouTube says where to start; a torrent's TV picks
 *  up the resume point written just before. */
function playerToTV() {
  if (pl.trailer) return;
  const v = pl.current;
  if (!v?.id) return;
  saveProgress();
  if (subs.saveTimer && pl.sub && pl.sub.kind !== 'yt') {
    clearTimeout(subs.saveTimer);
    subs.saveTimer = 0;
    rememberTrack({ subtitleDelay: pl.sub.delay || undefined });
  }
  const payload = pl.torrent?.watch ? { media: pl.torrent.watch } : {};
  openPlaySheet({ video: v }, { payload, fromPlayer: true });
}

function closePlayer() {
  if (!pl.open) return;
  saveProgress();
  if (pl.pushed) { pl.pushed = false; history.back(); }
  pl.open = false;
  pl.trailer = false;
  clearTimeout(pl.ctlTimer);
  if (fsElement()) (document.exitFullscreen || document.webkitExitFullscreen)?.call(document);
  if (document.pictureInPictureElement) document.exitPictureInPicture().catch(() => {});
  if (subs.open) closeSubPanel();
  resetMedia();
  pl.gen++;
  pl.current = null;
  pl.torrent = null;
  pl.media = null;
  pl.sub = null;
  const el = $('#player');
  if (el) el.className = '';
  document.body.classList.remove('player-full');
  if ('mediaSession' in navigator) navigator.mediaSession.metadata = null;
  renderRemote();
}

window.addEventListener('pagehide', () => {
  saveProgress();
  // A normal fetch can be cancelled on navigation. Replay the exact pending timestamps
  // so either request can land first without a second change on the server.
  if (!auth.token || !db.pending.size) return;
  const body = JSON.stringify({ device: deviceId, since: db.cursor, changes: [...db.pending.values()] });
  if (new Blob([body]).size < 64000) {
    fetch('/v1/sync', {
      method: 'POST', keepalive: true, body,
      headers: { Authorization: `Bearer ${auth.token}`, 'Content-Type': 'application/json' },
    }).catch(() => {});
  }
});
document.addEventListener('visibilitychange', () => { if (document.hidden) saveProgress(); });

// endregion

// region Subtitles and audio tracks

// The subtitle chosen for a torrent travels with it, in the torrent part of its history entry:
// one of the file's own tracks (subtitleTrack, counting the file's subtitle tracks from 0), an
// OpenSubtitles file (subtitleFileId), or a file someone added (subtitleUpload, kept on the
// server), and its timing (subtitleDelay, seconds; positive shows them later). The audio track
// chosen goes the same way (audioTrack, counting from 0). Every TV and browser reads them back
// from there. YouTube's own captions are just picked per viewing.

const SUB_FIELDS = ['subtitleFileId', 'subtitleLanguage', 'subtitleUpload', 'subtitleTrack', 'subtitleDelay'];
const subs = { open: false, results: null, searching: false, error: '', query: '', saveTimer: 0, pollTimer: 0 };
const cueTimes = new WeakMap();

/** A torrent item with what's remembered about it (subtitle, artwork, title) filled in from this
 *  profile's library, so starting it from a search doesn't forget them. */
function withMemory(v, pid) {
  const key = `${pid}/${v.id}`;
  const stored = (get('history', key) || get('saved', key) || get('liked', key))?.video;
  if (!stored?.torrent) return v;
  const t = { ...v.torrent };
  const has = SUB_FIELDS.some((f) => stored.torrent[f] != null);
  for (const f of SUB_FIELDS) {
    if (has) { if (stored.torrent[f] != null) t[f] = stored.torrent[f]; else delete t[f]; }
  }
  if (stored.torrent.audioTrack != null) t.audioTrack = stored.torrent.audioTrack;
  return {
    ...v, title: stored.title || v.title, thumbnailUrl: v.thumbnailUrl || stored.thumbnailUrl,
    lengthSeconds: v.lengthSeconds || stored.lengthSeconds || 0, torrent: t,
  };
}

/** Writes subtitle or audio fields into the item's history, saved and liked entries. */
function rememberTrack(fields) {
  const v = pl.current;
  if (!v?.torrent || !pl.pid) return;
  const apply = (torrent) => {
    const t = { ...torrent, ...fields };
    for (const f of [...SUB_FIELDS, 'audioTrack']) if (t[f] == null || t[f] === 0 && f === 'subtitleDelay') delete t[f];
    return t;
  };
  v.torrent = apply(v.torrent);
  const key = `${pl.pid}/${v.id}`;
  const list = [];
  for (const ns of ['history', 'saved', 'liked']) {
    const rec = get(ns, key);
    if (rec?.video?.torrent) list.push([ns, key, { ...rec, video: { ...rec.video, torrent: apply(rec.video.torrent) } }]);
  }
  if (list.length) putMany(list);
}

function subSource(kind, id) { return `/api/subtitles/${kind}/${enc(id)}.vtt`; }

function restoreSubtitle() {
  const t = pl.current?.torrent;
  if (!t) return;
  const delay = t.subtitleDelay || 0;
  const own = pl.media?.hls ? pl.media.subtitles : [];
  if (t.subtitleTrack != null && own[t.subtitleTrack]?.text) setSubtitle(embeddedSub(t.subtitleTrack), delay);
  else if (t.subtitleUpload) setSubtitle({ kind: 'up', id: t.subtitleUpload, label: 'Your subtitle file', lang: t.subtitleLanguage }, delay);
  else if (t.subtitleFileId) setSubtitle({ kind: 'os', id: String(t.subtitleFileId), label: `OpenSubtitles · ${langName(t.subtitleLanguage)}`, lang: t.subtitleLanguage }, delay);
  else {
    // Nothing chosen yet: the file's own subtitles in a preferred language, as the TVs do.
    for (const lang of subLangs()) {
      const i = own.findIndex((x) => x.text && !x.forced && shortLang(x.language) === lang);
      if (i >= 0) return setSubtitle(embeddedSub(i), 0);
    }
  }
}

const langName = (code) => {
  if (!code) return 'subtitle';
  try { return new Intl.DisplayNames(['en'], { type: 'language' }).of(code) || code; } catch { return code; }
};

// Matroska tags tracks with three-letter codes ("tur"); settings and OpenSubtitles use two.
const LANG3 = { tur: 'tr', eng: 'en', ger: 'de', deu: 'de', fre: 'fr', fra: 'fr', spa: 'es', ita: 'it', rus: 'ru',
  ara: 'ar', jpn: 'ja', kor: 'ko', chi: 'zh', zho: 'zh', por: 'pt', dut: 'nl', nld: 'nl', pol: 'pl', swe: 'sv',
  nor: 'no', dan: 'da', fin: 'fi', gre: 'el', ell: 'el', heb: 'he', hun: 'hu', cze: 'cs', ces: 'cs', rum: 'ro',
  ron: 'ro', bul: 'bg', ukr: 'uk', per: 'fa', fas: 'fa', hin: 'hi', aze: 'az' };
function shortLang(code = '') {
  const c = code.toLowerCase().split('-')[0];
  return LANG3[c] || c;
}

/** A track's name for a menu: its language, and its own title where that says more. */
function trackTitle(t, i) {
  const lang = t.language && t.language !== 'und' ? langName(t.language) : '';
  if (t.name && lang && !t.name.toLowerCase().includes(lang.toLowerCase())) return `${lang} · ${t.name}`;
  return t.name || lang || `Track ${i + 1}`;
}
const CHANNELS = { 1: 'mono', 2: 'stereo', 6: '5.1', 8: '7.1' };
function audioDetail(t) {
  return [t.codec.toUpperCase(), CHANNELS[t.channels] || (t.channels ? `${t.channels} ch` : '')].filter(Boolean).join(' ');
}

/** One of the file's own subtitle tracks, which ffmpeg pulls out as the server repackages. */
function embeddedSub(i) {
  const t = pl.media.subtitles[i];
  return { kind: 'emb', id: i, label: trackTitle(t, i), lang: shortLang(t.language) };
}

function pickEmbedded(i) {
  if (!pl.media?.subtitles[i]?.text) return;
  setSubtitle(embeddedSub(i), 0);
  rememberTrack({ subtitleTrack: i, subtitleLanguage: pl.sub.lang || undefined, subtitleFileId: undefined, subtitleUpload: undefined, subtitleDelay: undefined });
  renderSubPanel();
}

/** Cues of an embedded track arrive as ffmpeg reaches them, a minute or so ahead of the player,
 *  so they're fetched every few seconds and the new ones added. */
async function pollEmbedded() {
  clearTimeout(subs.pollTimer);
  const sub = pl.sub;
  if (sub?.kind !== 'emb' || !pl.open || !sub.el) return;
  try {
    const res = await fetch(`${remuxBase()}/sub${sub.id}.vtt`, { headers: { Authorization: `Bearer ${auth.token}` } });
    const text = res.ok ? await res.text() : '';
    if (pl.sub !== sub) return;
    const seen = sub.seen || (sub.seen = new Set());
    for (const c of parseVTT(text)) {
      const key = `${c.start.toFixed(3)}|${c.text}`;
      if (seen.has(key)) continue;
      seen.add(key);
      const cue = new VTTCue(Math.max(0, c.start + sub.delay), Math.max(0, c.end + sub.delay), c.text);
      cueTimes.set(cue, [c.start, c.end]);
      sub.el.track.addCue(cue);
    }
  } catch {}
  if (pl.sub === sub) subs.pollTimer = setTimeout(pollEmbedded, 5000);
}

function parseVTT(text) {
  const out = [];
  const time = (s) => s.split(':').reduce((a, p) => a * 60 + Number(p), 0);
  for (const block of text.replace(/\r/g, '').split(/\n\n+/)) {
    const lines = block.split('\n');
    const i = lines.findIndex((l) => l.includes('-->'));
    const m = i >= 0 && lines[i].match(/^\s*([\d:.]+)\s+-->\s+([\d:.]+)/);
    const body = m && lines.slice(i + 1).join('\n').trim();
    if (body) out.push({ start: time(m[1]), end: time(m[2]), text: body });
  }
  return out;
}

/** Shows a subtitle: one of YouTube's tracks (kind 'yt', by label), one of the file's own
 *  (kind 'emb', by number), or a file from the server. */
function setSubtitle(sub, delay = pl.sub?.delay || 0) {
  const v = pl.video;
  if (!v) return;
  v.querySelectorAll('track[data-custom]').forEach((t) => t.remove());
  for (const t of v.textTracks) t.mode = 'disabled';
  clearTimeout(subs.pollTimer);
  pl.sub = sub ? { kind: sub.kind, id: sub.id, label: sub.label, lang: sub.lang, delay } : null;
  renderPlayerBar();
  if (!sub) return;
  if (sub.kind === 'emb') {
    // An empty track to add cues to; a blob is same-origin, so every browser loads it.
    const el = document.createElement('track');
    Object.assign(el, { kind: 'subtitles', label: sub.label, srclang: sub.lang || 'und',
      src: URL.createObjectURL(new Blob(['WEBVTT\n\n'], { type: 'text/vtt' })) });
    el.dataset.custom = '1';
    const cur = pl.sub;
    cur.el = el;
    el.addEventListener('load', () => { if (pl.sub === cur) pollEmbedded(); }, { once: true });
    v.append(el);
    el.track.mode = 'showing';
    return;
  }
  if (sub.kind === 'yt') {
    const el = [...v.querySelectorAll('track')].find((t) => t.label === sub.label);
    if (!el) return;
    el.track.mode = 'showing';
    shiftCues(el.track);
    el.addEventListener('load', () => shiftCues(el.track));
    return;
  }
  const el = document.createElement('track');
  Object.assign(el, { kind: 'subtitles', label: sub.label, srclang: sub.lang || 'und', src: subSource(sub.kind, sub.id) });
  el.dataset.custom = '1';
  el.addEventListener('load', () => shiftCues(el.track));
  el.addEventListener('error', () => toast("Couldn't load that subtitle. OpenSubtitles may be out of today's downloads.", true));
  v.append(el);
  el.track.mode = 'showing';
}

/** Moves every cue by the current delay, from its original time. */
function shiftCues(track) {
  const d = pl.sub?.delay || 0;
  for (const cue of track?.cues || []) {
    let o = cueTimes.get(cue);
    if (!o) { o = [cue.startTime, cue.endTime]; cueTimes.set(cue, o); }
    cue.startTime = Math.max(0, o[0] + d);
    cue.endTime = Math.max(0, o[1] + d);
  }
}

function setSubDelay(value) {
  if (!pl.sub) return;
  pl.sub.delay = Math.round(value * 10) / 10;
  for (const t of pl.video.textTracks) if (t.mode === 'showing') shiftCues(t);
  renderSubPanel();
  clearTimeout(subs.saveTimer);
  if (pl.sub.kind !== 'yt') subs.saveTimer = setTimeout(() => rememberTrack({ subtitleDelay: pl.sub?.delay || undefined }), 1200);
}

function subQuery() {
  const v = pl.current;
  if (!v) return '';
  return v.torrent ? v.title.replace(/[()]/g, '').replace(/\s+/g, ' ').trim() : v.title;
}
function subLangs() {
  const saved = localStorage.getItem('ftube.subLangs');
  if (saved) return saved.split(',').filter(Boolean);
  const l = get('setting', 'subtitleLanguages');
  return Array.isArray(l) && l.length ? l : ['tr', 'en'];
}
function allSubLangs() {
  const l = get('setting', 'subtitleLanguages');
  return [...new Set([...(Array.isArray(l) ? l : []), 'tr', 'en', ...subLangs()])];
}

function openSubPanel() {
  if (!pl.current) return;
  if (fsElement()) (document.exitFullscreen || document.webkitExitFullscreen)?.call(document);
  subs.open = true;
  if (!subs.query || subs.for !== pl.current.id) { subs.query = subQuery(); subs.results = null; subs.for = pl.current.id; }
  renderSubPanel();
}
function closeSubPanel() {
  subs.open = false;
  if (!pendingPlay && !rm.dev) { $('#sheet').className = ''; $('#sheet').innerHTML = ''; }
}

function renderSubPanel() {
  if (!subs.open || pendingPlay || rm.dev) return;
  const el = $('#sheet');
  const v = pl.current;
  const cur = pl.sub;
  const torrent = !!v?.torrent;
  const yt = [...(pl.video?.querySelectorAll('track:not([data-custom])') || [])].map((t) => t.label);
  const d = cur?.delay || 0;
  const focused = document.activeElement?.name === 'subq';
  // The file's own tracks, when the server is repackaging it (an MKV).
  const media = pl.media?.hls ? pl.media : null;
  const audioRows = media && media.audio.length > 1 ? media.audio.map((a, i) =>
    `<button class="sub-row ${i === pl.audio ? 'on' : ''}" data-act="plAudio" data-i="${i}">${esc(trackTitle(a, i))}<small>${esc(audioDetail(a))}</small></button>`).join('') : '';
  const ownRows = media ? media.subtitles.map((t, i) => t.text
    ? `<button class="sub-row ${cur?.kind === 'emb' && cur.id === i ? 'on' : ''}" data-act="subEmb" data-i="${i}">${esc(trackTitle(t, i))}<small>${t.forced ? 'forced · ' : ''}in the file</small></button>`
    : `<div class="sub-row off">${esc(trackTitle(t, i))}<small>pictures · TVs only</small></div>`).join('') : '';
  const unplayable = pl.media && !pl.media.hls && (pl.media.audio.length > 1 || pl.media.subtitles.length)
    ? `<p class="note">This file plays here as it is (${esc(pl.media.reason || 'the server can\'t repackage it')}), so its own audio and subtitle tracks aren't available. The TVs have them.</p>` : '';
  el.className = 'open';
  el.innerHTML = `<div class="scrim" data-act="subClose"></div>
    <div class="panel subs">
      <div class="panel-head"><div><div class="eyebrow">${audioRows ? 'Audio & subtitles' : 'Subtitles'}</div><div class="panel-title">${esc(cur ? cur.label : 'Subtitles off')}</div></div>
        <button class="icon-btn" data-act="subClose" aria-label="Close">${icon('x')}</button></div>
      ${audioRows ? `<h3>Audio</h3><div class="sub-list">${audioRows}</div><p class="note">Remembered for this video, on the TVs too.</p><h3>Subtitles</h3>` : ''}
      ${unplayable}
      ${cur ? `<div class="sub-timing"><span>Timing</span>
        <button class="btn sm" data-act="subDelay" data-d="-1">−1 s</button><button class="btn sm" data-act="subDelay" data-d="-0.1">−0.1</button>
        <b>${d === 0 ? 'in sync' : `${d > 0 ? '+' : ''}${d.toFixed(1)} s`}</b>
        <button class="btn sm" data-act="subDelay" data-d="0.1">+0.1</button><button class="btn sm" data-act="subDelay" data-d="1">+1 s</button>
        ${d ? '<button class="btn sm" data-act="subDelay" data-d="0" data-reset="1">Reset</button>' : ''}</div>
        <p class="note">+ shows them later, − earlier.${torrent ? ' Remembered for this video, on the TVs too.' : ''}</p>` : ''}
      <div class="sub-list">
        <button class="sub-row ${cur ? '' : 'on'}" data-act="subOff">Off</button>
        ${ownRows}
        ${yt.map((l) => `<button class="sub-row ${cur?.kind === 'yt' && cur.label === l ? 'on' : ''}" data-act="subYT" data-label="${esc(l)}">${esc(l)}<small>YouTube</small></button>`).join('')}
        ${torrent && v.torrent.subtitleUpload ? `<button class="sub-row ${cur?.kind === 'up' ? 'on' : ''}" data-act="subRestore">Your subtitle file<small>remembered</small></button>`
        : torrent && v.torrent.subtitleFileId ? `<button class="sub-row ${cur?.kind === 'os' && cur.id === String(v.torrent.subtitleFileId) ? 'on' : ''}" data-act="subRestore">OpenSubtitles · ${esc(langName(v.torrent.subtitleLanguage))}<small>remembered</small></button>` : ''}
      </div>
      ${subSearchHTML(subs, { form: 'subSearch', pick: 'subPick', chosen: cur?.kind === 'os' ? `os${cur.id}` : '', torrent, upload: 'here',
        uploadNote: torrent ? 'Kept on the server and remembered for this video, so the TVs use it too.' : 'Used while you watch this here.' })}
    </div>`;
  if (focused) { const i = el.querySelector('[name=subq]'); i.focus(); i.setSelectionRange(i.value.length, i.value.length); }
}

/** The OpenSubtitles search and adding a file, for this page's player or a TV's. `s` is the
 *  search's state, `pick` the action a result runs, `chosen` the id of the subtitle showing
 *  ("os<file id>"), and `upload` which player an added file goes to. */
function subSearchHTML(s, { form, pick, chosen, torrent, upload, uploadNote }) {
  const langs = subLangs();
  return `<h3>Search OpenSubtitles</h3>
      <form class="sub-search" data-form="${form}">
        <input name="subq" value="${esc(s.query)}" placeholder="Title, or title and year" autocomplete="off">
        <button class="btn primary" type="submit">${icon('search')}</button>
      </form>
      <div class="sub-langs">${allSubLangs().map((l) => `<button class="rm-tv ${langs.includes(l) ? 'on' : ''}" data-act="subLang" data-l="${esc(l)}">${esc(langName(l))}</button>`).join('')}</div>
      ${s.searching ? `<div class="state"><span class="spinner"></span>Searching${torrent ? ' (matching this exact file too)' : ''}…</div>`
      : s.error ? `<div class="state error">${esc(s.error)}</div>`
      : s.results ? (s.results.length ? `<div class="sub-list results">${s.results.map((r) => `
          <button class="sub-row ${chosen === `os${r.id}` ? 'on' : ''}" data-act="${pick}" data-id="${r.id}" data-lang="${esc(r.language)}" data-label="${esc(r.release)}">
            <span class="grow">${esc(r.release)}</span>
            <small>${r.hashMatch ? '<span class="match">exact match</span> ' : ''}${esc(langName(r.language))} · ${r.downloads} ⬇${r.hearingImpaired ? ' · SDH' : ''}</small></button>`).join('')}</div>`
        : '<div class="state">Nothing found. Try the title alone, or another language.</div>') : ''}
      <h3>Add your own</h3>
      <label class="btn sub-upload">${icon('upload')} Choose an .srt or .vtt file<input type="file" accept=".srt,.vtt,.txt,text/plain" data-sub-upload="${upload}" hidden></label>
      <p class="note">${uploadNote}</p>`;
}

async function findSubtitles(s, q, torrent, render) {
  s.query = q;
  s.searching = true;
  s.error = '';
  render();
  const params = new URLSearchParams({ q, lang: subLangs().join(',') });
  if (torrent) { params.set('hash', torrent.infoHash); params.set('index', torrent.fileIndex); }
  try {
    s.results = (await api(`/api/subtitles/search?${params}`)).results;
  } catch (e) {
    s.error = e.message;
    s.results = null;
  }
  s.searching = false;
  render();
}

function searchSubtitles(q) {
  return findSubtitles(subs, q, pl.current?.torrent, renderSubPanel);
}

function pickSubtitle(id, lang, label) {
  setSubtitle({ kind: 'os', id: String(id), label, lang }, 0);
  rememberTrack({ subtitleFileId: Number(id), subtitleLanguage: lang, subtitleUpload: undefined, subtitleTrack: undefined, subtitleDelay: undefined });
  renderSubPanel();
}

/** Puts a subtitle file on the server: {id, label, lang}, or nothing if it didn't go. */
async function sendSubtitleFile(file) {
  if (!file) return null;
  if (file.size > 4 << 20) { toast('That file is too big for a subtitle.', true); return null; }
  const buf = await file.arrayBuffer();
  let text;
  try { text = new TextDecoder('utf-8', { fatal: true }).decode(buf); } catch { text = new TextDecoder('windows-1254').decode(buf); }
  const res = await fetch(`/api/subtitles?name=${enc(file.name)}`, {
    method: 'POST', headers: { Authorization: `Bearer ${auth.token}`, 'Content-Type': 'text/plain; charset=utf-8' }, body: text,
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) { toast(data.error || `Upload failed (HTTP ${res.status})`, true); return null; }
  const m = file.name.toLowerCase().match(/[._ -](tr|tur|turkish|en|eng|english)[._ -]/);
  const lang = m ? (m[1].startsWith('t') ? 'tr' : 'en') : '';
  return { id: data.id, label: file.name.replace(/\.(srt|vtt|txt)$/i, ''), lang };
}

async function uploadSubtitleFile(file) {
  const up = await sendSubtitleFile(file);
  if (!up) return;
  setSubtitle({ kind: 'up', id: up.id, label: up.label, lang: up.lang }, 0);
  rememberTrack({ subtitleUpload: up.id, subtitleLanguage: up.lang || undefined, subtitleFileId: undefined, subtitleTrack: undefined, subtitleDelay: undefined });
  toast('Subtitle added');
  renderSubPanel();
}

/** A file added for the TV: it fetches it from the server, shows it and remembers it. */
async function uploadSubtitleForTV(file) {
  const up = await sendSubtitleFile(file);
  if (!up) return;
  remoteSubtitleFile(`up${up.id}`, { upload: up.id, language: up.lang || undefined, label: up.label }, up.label, up.lang, 'added');
  toast('Subtitle sent to the TV');
}

document.addEventListener('change', (ev) => {
  const el = ev.target;
  if (!el.matches?.('[data-sub-upload]')) return;
  const send = el.dataset.subUpload === 'tv' ? uploadSubtitleForTV : uploadSubtitleFile;
  send(el.files[0]).catch((e) => toast(e.message, true));
});

// endregion

// region Start

// A sign-in link (".../#token=…", e.g. from a TV's Sync page) signs this browser in. The part
// after # never reaches the server's logs.
{
  const m = location.hash.match(/[#&?]token=([^&]+)/);
  if (m) {
    auth.token = decodeURIComponent(m[1]);
    history.replaceState(null, '', `${location.pathname}${location.hash.replace(/[&?]?token=[^&]+/, '').replace(/^#$/, '') || '#/home'}`);
  }
}

// A family member's sign-in link (".../#signin=…", the Family page's QR code).
let signinCode = null;
{
  const m = location.hash.match(/[#&?]signin=([^&]+)/);
  if (m) {
    signinCode = decodeURIComponent(m[1]);
    history.replaceState(null, '', `${location.pathname}#/home`);
  }
}

let poller;
async function start() {
  if (signinCode) {
    const code = signinCode;
    signinCode = null;
    await redeemSignin(code);
  }
  setMediaCookie();
  if (!auth.token) return render();
  db.error = '';
  render();
  clearInterval(poller);
  const session = db.session;
  try {
    const account = await api('/api/me');
    if (db.session !== session) return;
    setMe(account);
    await syncNow();
  } catch (e) {
    if (db.session !== session) return;
    db.error = e.message;
  }
  if (db.session !== session) return;
  render();
  if (db.ready) watchTVs();
  poller = setInterval(refreshLibrary, 15000);
}

function refreshLibrary() {
  if (document.hidden || !auth.token) return;
  if (!db.ready) return start();
  syncNow().catch(() => {});
  watchTVs();
}
document.addEventListener('visibilitychange', refreshLibrary);
window.addEventListener('online', refreshLibrary);
window.addEventListener('storage', (e) => {
  if (e.key === 'ftube.token') { resetSync(); location.reload(); }
});
start();

// endregion
