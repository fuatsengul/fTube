// Run with node --test web_sync_test.mjs. Load the real module in isolated browser
// contexts with a minimal DOM, so each test gets its own storage and sync queue.
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import assert from 'node:assert/strict';

const source = readFileSync(new URL('./web/app.js', import.meta.url), 'utf8');

function client() {
  const storage = new Map();
  const app = { querySelectorAll: () => [] };
  const ctx = {
    localStorage: {
      getItem: (k) => storage.get(k),
      setItem: (k, v) => storage.set(k, v),
      removeItem: (k) => storage.delete(k),
    },
    document: {
      addEventListener() {},
      querySelector: (sel) => sel === '#app' ? app : sel === '#toast' ? {} : null,
    },
    navigator: {}, window: { addEventListener() {}, scrollTo() {} }, location: { hash: '#/home' },
    requestAnimationFrame() {}, setInterval() {}, setTimeout() {}, clearTimeout() {}, URLSearchParams,
  };
  const c = runInNewContext(source + `
    ;({ auth, db, syncNow, put, del, get, ingest, editRecent, recentSearches, canContinue,
      render, payloadFor, pageHistory, actions, watchTVs, deviceId, cache, heroHead, movieTrailer, ageRating, trailerSearch, pl, recordWatch, saveProgress })`, ctx);
  c.auth.token = 'test';
  c.db.ready = true;
  c.ingest({ ns: 'profile', key: 'p', value: { id: 'p', name: 'Viewer', kind: 'ADULT' } });
  return { ...c, app, ctx };
}

const response = (changes, seq, extra = {}) => ({
  ok: true, text: async () => JSON.stringify({ changes, seq, now: Date.now(), ...extra }),
});

test('recent searches sync separately and use the TV refinement and removal rules', async () => {
  const c = client();
  let seq = 0;
  c.ctx.fetch = async (_, req) => response(JSON.parse(req.body).changes, ++seq);
  await c.editRecent('youtube', ' Train ');
  await c.editRecent('youtube', 'trains & ferries');
  await c.editRecent('torrents', 'Film');
  await c.editRecent('media', 'Unrelated');
  assert.equal(seq, 3);
  assert.equal(c.get('searches', 'p').terms.length, 1);
  assert.match(c.recentSearches('youtube'), /trains &amp; ferries/);
  assert.doesNotMatch(c.recentSearches('youtube'), /Film/);
  await c.editRecent('youtube', 'trains & ferries', true);
  assert.equal(c.recentSearches('youtube'), '');
  assert.match(c.recentSearches('torrents'), /Film/);
  for (let i = 0; i < 21; i++) await c.editRecent('youtube', String(100 + i));
  assert.equal(c.get('searches', 'p').terms.length, 20);
});

test('in-flight confirmation never overwrites a newer click, even when offline', async () => {
  const c = client();
  let confirm;
  c.ctx.fetch = (_, req) => new Promise((resolve) => {
    confirm = () => resolve(response(JSON.parse(req.body).changes, 1));
  });
  const first = c.put('saved', 'p/v', { video: { id: 'v' } });
  const second = c.del('saved', 'p/v');
  c.ctx.fetch = async () => { throw Error('offline'); };
  confirm();
  await Promise.all([first, second]);
  assert.equal(c.get('saved', 'p/v'), undefined);
  assert.equal(c.db.pending.size, 1);
  assert.equal(c.db.error, 'offline');
  c.ctx.fetch = async (_, req) => {
    const { changes, since } = JSON.parse(req.body);
    assert.equal(since, 1);
    assert.equal(changes[0].deleted, true);
    return response(changes, 2);
  };
  await c.syncNow();
  assert.equal(c.db.pending.size, 0);
  assert.equal(c.db.error, '');
});

test('a later session cannot inherit queued edits or an old response', async () => {
  const c = client();
  let finish;
  c.ctx.fetch = (_, req) => new Promise((resolve) => {
    finish = () => resolve(response(JSON.parse(req.body).changes, 45));
  });
  const pending = c.put('searches', 'p', { terms: ['private'] });
  c.auth.token = 'replacement';
  finish();
  await pending;
  assert.equal(c.db.cursor, 0);
  assert.equal(c.db.records.size + c.db.pending.size, 0);
});

test('resume cards and the in-progress filter agree, including unknown durations', async () => {
  const c = client();
  const video = { id: 'v', title: 'Title', lengthSeconds: 600 };
  assert.equal(c.canContinue(video, 19), false);
  assert.equal(c.canContinue(video, 20), true);
  assert.equal(c.canContinue(video, 555), true);
  assert.equal(c.canContinue(video, 556), false);
  assert.equal(c.canContinue({ isLive: true }, 240), false);
  assert.equal(c.canContinue({ lengthSeconds: 0 }, 240), true);
  c.ingest({ ns: 'history', key: 'p/v', value: { video, watchedAt: Date.now() } });
  c.ingest({ ns: 'resume', key: 'p/v', value: { seconds: 240 } });
  c.render();
  assert.match(c.app.innerHTML, /Continue watching/);
  assert.match(c.app.innerHTML, /width:40.0%/);
  const history = () => c.pageHistory({ q: new URLSearchParams('f=continue') });
  assert.match(history(), /resetProgress/);
  c.ctx.fetch = async () => response([], 5, { conflicts: [{ ns: 'resume', key: 'p/v', deleted: true }] });
  await c.put('resume', 'p/v', { seconds: 250 });
  assert.doesNotMatch(history(), /resetProgress/);
  assert.equal(c.get('history', 'p/v').video.id, 'v');
  assert.equal(c.payloadFor({ video: { torrent: { magnet: 'magnet:', fileIndex: 0 } } }).fileIndex, 0);
});

test('one season action makes one request and skips existing marks', async () => {
  const c = client();
  const batches = [];
  c.ctx.fetch = async (_, req) => {
    const { changes } = JSON.parse(req.body);
    batches.push(changes);
    return response(changes, batches.length);
  };
  c.ingest({ ns: 'mediaWatched', key: 'p/tv:8:s2e2', value: { on: true } });
  const dataset = { show: '8', season: '2', eps: '1,2,3', on: '1' };
  await c.actions.markSeason({ dataset });
  assert.equal(batches.length, 1);
  assert.deepEqual(batches[0].map((r) => r.key), ['p/tv:8:s2e1', 'p/tv:8:s2e3']);
  await c.actions.markSeason({ dataset: { ...dataset, on: '' } });
  assert.equal(batches.length, 2);
  assert.equal(batches[1].length, 3);
  assert.ok(batches[1].every((r) => r.deleted));
});

test('movie and series details distinguish IMDb, critics and local classification', () => {
  const c = client();
  c.cache.set('imdb:tt1234567', { data: { tt1234567: { rating: 8.3, votes: 555 } } });
  c.cache.set('ratings:movie:42', { data: { critics: 0, imdb: 8.1 } });
  c.cache.set('ratings:show:42', { data: { critics: 94 } });
  const movie = { id: 42, title: 'Film', imdb_id: 'tt1234567', release_dates: { results: [
    { iso_3166_1: 'US', release_dates: [{ type: 3, certification: 'PG' }] },
    { iso_3166_1: 'SE', release_dates: [{ type: 5, certification: '15' }, { type: 3, certification: '11' }] },
  ] } };
  const page = c.heroHead(movie, 'movie');
  assert.match(page, /IMDb <b>8.3\/10/);
  assert.match(page, /Rotten Tomatoes <b>0%/);
  assert.match(page, /Age <b>SE 11/);
  assert.match(page, /Find trailers/);
  const show = c.heroHead({ id: 42, name: 'Series', number_of_seasons: 1, seasons: [],
    external_ids: { imdb_id: 'tt1234567' }, content_ratings: { results: [
      { iso_3166_1: 'SE', rating: 'NR' }, { iso_3166_1: 'US', rating: 'TV-PG' },
    ] } }, 'tv');
  assert.match(show, /US TV-PG/);
  assert.match(show, /Rotten Tomatoes <b>94%/);
  assert.match(show, /IMDb <b>8.3/);
  assert.doesNotMatch(show, /trailers/);
  c.ingest({ ns: 'setting', key: 'mdbListAPIKey', value: 'sample' });
  assert.equal(c.cache.has('ratings:show:42'), false);
});

test('trailer controls prefer official YouTube clips and respect profile restrictions', () => {
  const c = client(), p = { kind: 'ADULT', id: 'p' };
  const clip = { type: 'Trailer', site: 'YouTube', key: 'testFilm001' };
  const d = { videos: { results: [clip, { ...clip, key: 'oops', official: true },
    { ...clip, site: 'Vimeo', official: true }, { ...clip, key: 'testFilm002', official: true }] } };
  assert.equal(c.movieTrailer(d, p).key, 'testFilm002');
  assert.equal(c.movieTrailer(d, { kind: 'CHILD', id: 'kid' }), undefined);
  c.ingest({ ns: 'blockedVideo', key: 'p/testFilm002', value: true });
  assert.equal(c.movieTrailer(d, p).key, 'testFilm001');
  c.cache.set('yt:Film official trailer', { status: 'ok', data: { videos: [
    { id: 'testFilm001', title: 'Trailer', lengthSeconds: 115 },
    { id: 'testFilm002', title: 'Blocked trailer', lengthSeconds: 125 },
    { id: 'testFilm003', title: 'Live trailer', lengthSeconds: 125, isLive: true },
  ] } });
  const results = c.trailerSearch('Film', p);
  assert.match(results, /data-video="testFilm001"/);
  assert.doesNotMatch(results, /Blocked|Live/);
});

test('watching a trailer never changes viewing history or existing progress', () => {
  const c = client();
  c.ingest({ ns: 'resume', key: 'p/testFilm001', value: { seconds: 45 } });
  Object.assign(c.pl, { open: true, trailer: true, pid: 'p', current: { id: 'testFilm001' },
    video: { duration: 120, currentTime: 119 } });
  c.recordWatch();
  c.saveProgress();
  assert.equal(c.pl.recorded, false);
  assert.equal(c.db.pending.size, 0);
  assert.equal(c.get('resume', 'p/testFilm001').seconds, 45);
});
