import assert from 'node:assert/strict';
import { test } from 'node:test';
import { currentSession, signIn } from '../lib/admin/auth.ts';
import { detailLimits, listLimits, liveKitMonth, monthKey, participantKind, sessionTotals, settleSeconds } from '../lib/admin/livekit.ts';
import { hashPassword } from '../lib/admin/password.ts';

// Fake storage and a fake LiveKit Cloud API: nothing here reaches LiveKit or Redis.
class MemoryStore {
  values = new Map();
  async get(key) { return this.values.get(key) ?? null; }
  async create(key, value) { if (this.values.has(key)) return false; this.values.set(key, value); return true; }
  async compareAndSet(key, before, after) { if (this.values.get(key) !== before) return false; this.values.set(key, after); return true; }
}
const now = Date.parse('2026-11-30T06:00:00Z') / 1000;
async function admin(store) {
  const settings = { passwordHash: await hashPassword('correct horse battery staple', { N: 1024, r: 8, p: 1 }) };
  const { token } = await signIn(store, settings, { password: 'correct horse battery staple', address: '203.0.113.5' }, now);
  return currentSession(store, settings, token, now);
}
const settings = { token: 'session-token', subdomain: 'helloporch-3hke25cy' };
const at = (iso, seconds) => ({ joinedAt: iso, durationSeconds: String(seconds) });
// Shaped like LiveKit's own: a translated app call, the bedside calling a phone, and a call to the Porch number.
const details = {
  RM_paired: { connectionSeconds: '4113', bandwidthOut: '832729175', participants: [
    { participantIdentity: 'agent-AJ_1', participantName: '', sessions: [at('2026-11-20T10:00:00Z', 600)] },
    { participantIdentity: '0d7d2c1e-0000-4000-8000-000000000001', participantName: 'Mom', sessions: [at('2026-11-20T09:50:00Z', 2050)] },
    { participantIdentity: '0d7d2c1e-0000-4000-8000-000000000002', participantName: 'Ethan', sessions: [at('2026-11-20T09:50:05Z', 600), at('2026-11-20T10:05:00Z', 1700)] },
  ] },
  RM_phone: { connectionSeconds: '168', bandwidthOut: '932994', participants: [
    { participantIdentity: 'phone', participantName: 'Bank', sessions: [at('2026-11-21T08:00:00Z', 166)] },
    { participantIdentity: 'bedside-identity-of-42-characters-xxxxxxxx', participantName: 'Mom', sessions: [at('2026-11-21T08:00:00Z', 167)] },
  ] },
  RM_inbound: { connectionSeconds: '48', bandwidthOut: '340645', participants: [
    { participantIdentity: 'sip_+14155550100', participantName: 'Caller', sessions: [at('2026-11-22T08:00:00Z', 61)] },
    { participantIdentity: '0d7d2c1e-0000-4000-8000-000000000001', participantName: 'Mom', sessions: [at('2026-11-22T08:00:05Z', 47)] },
  ] },
};

test('participants are told apart by the identities Porch and LiveKit give them', () => {
  assert.equal(participantKind('agent-AJ_x'), 'agent');
  for (const sip of ['phone', 'phone-guest-1', 'sip_+14155550100']) assert.equal(participantKind(sip), 'sip');
  for (const person of ['0d7d2c1e-0000-4000-8000-000000000001', 'phoney', 'agent']) assert.equal(participantKind(person), 'person');
});

test("a session's totals: LiveKit's app time, the translator, phone lines, and what the translator heard", () => {
  // The translator was in for 10 minutes. Mom was there all of it; Ethan left at 10:00:05 and came back at 10:05.
  assert.deepEqual(sessionTotals(details.RM_paired), { webrtc: 4113, agent: 600, sip: 0, listened: 600 + 5 + 300, bytesOut: 832729175 });
  assert.deepEqual(sessionTotals(details.RM_phone), { webrtc: 168, agent: 0, sip: 166, listened: 0, bytesOut: 932994 });
  assert.deepEqual(sessionTotals(details.RM_inbound), { webrtc: 48, agent: 0, sip: 61, listened: 0, bytesOut: 340645 });
  assert.deepEqual(sessionTotals({}), { webrtc: 0, agent: 0, sip: 0, listened: 0, bytesOut: 0 });
});

function fakeLiveKit(sessions, { pageSize = 2, status = {} } = {}) {
  const asked = [];
  const fetcher = async (url, init) => {
    assert.equal(init.headers.Authorization, 'Bearer session-token');
    const u = new URL(url);
    asked.push(u.pathname + (u.searchParams.get('page.cursor') ? `#${u.searchParams.get('page.cursor')}` : ''));
    for (const [prefix, code] of Object.entries(status)) if (u.pathname.startsWith(prefix)) return new Response('{}', { status: typeof code === 'function' ? code() : code });
    if (u.pathname === '/v0/projects') return Response.json({ items: [{ id: 'p_other', subdomain: 'someone-else' }, { id: 'p_porch', subdomain: 'helloporch-3hke25cy' }], pageInfo: { hasMore: false } });
    if (u.pathname === '/v0/projects/p_porch/sessions') {
      const since = Date.parse(u.searchParams.get('filter.range.startTime'));
      assert.ok(since >= Date.parse('2026-11-01T00:00:00Z'));
      assert.equal(u.searchParams.get('sortOrder'), 'SORT_ORDER_ASC');
      const size = Number(u.searchParams.get('page.pageSize')) || pageSize;
      const inRange = sessions.filter(x => Date.parse(x.startedAt) >= since).sort((a, b) => Date.parse(a.startedAt) - Date.parse(b.startedAt));
      const start = Number(u.searchParams.get('page.cursor') || 0), page = inRange.slice(start, start + size);
      const more = start + size < inRange.length;
      return Response.json({ items: page, pageInfo: { hasMore: more, nextCursor: more ? String(start + size) : '' } });
    }
    const id = u.pathname.split('/').pop();
    return Response.json({ session: {}, ...(details[id] ? { detail: details[id] } : {}) });
  };
  return { fetcher, asked };
}
// Sessions days before `now`, a minute apart, so they're all past the two hours a month waits to settle.
const closed = (id, i = 0) => ({ sessionId: id, roomName: 'x', status: 'SESSION_STATUS_CLOSED', hasDetailData: true, startedAt: new Date((now - 5 * 86400 + i * 60) * 1000).toISOString() });

test("this month's use adds up every session, and finished ones are read once", async () => {
  const store = new MemoryStore(), session = await admin(store);
  const live = { sessionId: 'RM_live', roomName: 'x', status: 'SESSION_STATUS_ACTIVE', hasDetailData: false, startedAt: new Date((now - 600) * 1000).toISOString() };
  details.RM_live = { connectionSeconds: '30', bandwidthOut: '1000', participants: [] };
  const lk = fakeLiveKit([closed('RM_paired', 0), closed('RM_phone', 1), closed('RM_inbound', 2), live]);
  const month = await liveKitMonth(session, store, now, settings, lk.fetcher);
  assert.deepEqual(month, { from: Date.parse('2026-11-01T00:00:00Z') / 1000, resetsAt: Date.parse('2026-12-01T00:00:00Z') / 1000, sessions: 4, pending: 1,
    totals: { webrtc: 4113 + 168 + 48 + 30, agent: 600, sip: 166 + 61, listened: 905, bytesOut: 832729175 + 932994 + 340645 + 1000 } });
  // Totals only: no one's name or identity is kept.
  // Totals only: no one's name or identity is kept, and the session still going isn't counted yet.
  const kept = JSON.parse(await store.get(monthKey(month.from)));
  assert.ok(!JSON.stringify(kept).includes('Mom') && !JSON.stringify(kept).includes('0d7d2c1e'));
  assert.equal(kept.sessions, 3);
  assert.ok(!('RM_live' in kept.counted));
  // Counted through the session still going, the first one that isn't, but never closer to now than it takes to settle.
  assert.equal(kept.through, now - settleSeconds);
  // The next load reads only the list and the session still going.
  lk.asked.length = 0;
  assert.deepEqual((await liveKitMonth(session, store, now, settings, lk.fetcher)).totals, month.totals);
  assert.deepEqual(lk.asked.filter(p => p.includes('/sessions/')), ['/v0/projects/p_porch/sessions/RM_live']);
});

test("a load reads a share of the details, and stops when LiveKit says it's busy", async () => {
  const store = new MemoryStore(), session = await admin(store);
  const many = Array.from({ length: detailLimits.perLoad + 5 }, (_, i) => closed(`RM_s${i}`, i));
  for (const s of many) details[s.sessionId] = { connectionSeconds: '60', bandwidthOut: '0', participants: [] };
  const lk = fakeLiveKit(many, { pageSize: 100 });
  const first = await liveKitMonth(session, store, now, settings, lk.fetcher);
  assert.equal(first.pending, 5);
  assert.equal(first.totals.webrtc, 60 * detailLimits.perLoad);
  const second = await liveKitMonth(session, store, now, settings, lk.fetcher);
  assert.deepEqual([second.pending, second.totals.webrtc], [0, 60 * many.length]);
  // Too many requests this minute: what was read counts, the rest waits.
  const fresh = new MemoryStore();
  let served = 0;
  const busy = fakeLiveKit(many, { pageSize: 100, status: { '/v0/projects/p_porch/sessions/': () => (++served > 3 ? 429 : 200) } });
  const limited = await liveKitMonth(await admin(fresh), fresh, now, settings, async (url, init) => {
    const response = await busy.fetcher(url, init);
    if (response.status === 200 && new URL(url).pathname.includes('/sessions/')) return Response.json({ session: {}, detail: details.RM_s0 });
    return response;
  });
  assert.equal(limited.sessions, 3);
  assert.equal(limited.totals.webrtc, 60 * 3);
  assert.equal(limited.pending, many.length - 3);
});

test('a load stops reading details after its few seconds, so the page never waits long', async () => {
  const store = new MemoryStore(), session = await admin(store);
  const many = Array.from({ length: 12 }, (_, i) => closed(`RM_t${i}`, i));
  for (const s of many) details[s.sessionId] = { connectionSeconds: '60', bandwidthOut: '0', participants: [] };
  const lk = fakeLiveKit(many, { pageSize: 100 });
  const slow = async (url, init) => { if (new URL(url).pathname.includes('/sessions/')) await new Promise(r => setTimeout(r, 40)); return lk.fetcher(url, init); };
  const seconds = detailLimits.seconds;
  detailLimits.seconds = 0.06;
  try {
    const month = await liveKitMonth(session, store, now, settings, slow);
    // Each worker starts one or two reads before the time is up; the rest are left for later.
    assert.ok(month.pending > 0 && month.pending < many.length, `pending ${month.pending}`);
    assert.equal(month.totals.webrtc, 60 * (many.length - month.pending));
  } finally { detailLimits.seconds = seconds; }
});

test('a month longer than a load lists is counted in the end, and two loads at once count each session once', async () => {
  const store = new MemoryStore(), session = await admin(store);
  const many = Array.from({ length: 8 }, (_, i) => closed(`RM_m${i}`, i));
  for (const s of many) details[s.sessionId] = { connectionSeconds: '60', bandwidthOut: '0', participants: [] };
  const lk = fakeLiveKit(many);
  const limits = { ...listLimits };
  Object.assign(listLimits, { pages: 1, pageSize: 3 });
  try {
    const loads = [];
    for (let i = 0; i < 5; i++) loads.push(await liveKitMonth(session, store, now, settings, lk.fetcher));
    // After the first, a page starts with the session the month is counted through, so it brings two new ones.
    assert.deepEqual(loads.map(m => [m.sessions, m.pending]), [[3, 1], [5, 1], [7, 1], [8, 0], [8, 0]]);
    assert.equal(loads[4].totals.webrtc, 60 * 8);
    // A load lists one page, from where the month is counted through, never from the start again.
    assert.equal(lk.asked.filter(p => p.endsWith('/sessions')).length, 5);
    const fresh = new MemoryStore(), at = await admin(fresh);
    const both = await Promise.all([liveKitMonth(at, fresh, now, settings, lk.fetcher), liveKitMonth(at, fresh, now, settings, lk.fetcher)]);
    assert.ok(both.every(m => m.sessions <= 3));
    for (let i = 0; i < 5; i++) await liveKitMonth(at, fresh, now, settings, lk.fetcher);
    assert.equal(JSON.parse(await fresh.get(monthKey(both[0].from))).sessions, 8);
  } finally { Object.assign(listLimits, limits); }
});

test("one session LiveKit can't find doesn't hide the rest of the month", async () => {
  const store = new MemoryStore(), session = await admin(store);
  const many = [closed('RM_kept', 0), closed('RM_missing', 1), closed('RM_later', 2)];
  details.RM_kept = { connectionSeconds: '60', bandwidthOut: '0', participants: [] };
  details.RM_later = { connectionSeconds: '60', bandwidthOut: '0', participants: [] };
  const lk = fakeLiveKit(many, { pageSize: 100, status: { '/v0/projects/p_porch/sessions/RM_missing': 404 } });
  const month = await liveKitMonth(session, store, now, settings, lk.fetcher);
  assert.equal(month.error, undefined);
  assert.equal(month.totals.webrtc, 120);
  assert.equal(month.pending, 1);
  // The miss stays unread, so the month is still a minimum, and the two that were read aren't read again.
  const again = await liveKitMonth(session, store, now, settings, lk.fetcher);
  assert.equal(again.totals.webrtc, 120);
  assert.equal(JSON.parse(await store.get(monthKey(month.from))).sessions, 2);
  // A dead sign-in on one session still stops the load.
  const fresh = new MemoryStore();
  const expired = await liveKitMonth(await admin(fresh), fresh, now, settings, fakeLiveKit([closed('RM_kept', 0)], { status: { '/v0/projects/p_porch/sessions/RM_kept': 401 } }).fetcher);
  assert.deepEqual(expired, { error: 'The LiveKit sign-in has expired.', signIn: true });
});

test('a sign-in that has expired, or can’t read the project, says so; none set up reads nothing', async () => {
  const store = new MemoryStore(), session = await admin(store);
  const expired = await liveKitMonth(session, store, now, settings, fakeLiveKit([], { status: { '/v0/projects': 401 } }).fetcher);
  assert.deepEqual(expired, { error: 'The LiveKit sign-in has expired.', signIn: true });
  const forbidden = await liveKitMonth(session, store, now, settings, fakeLiveKit([], { status: { '/v0/projects/p_porch': 403 } }).fetcher);
  assert.match(forbidden.error, /can’t read/);
  const elsewhere = await liveKitMonth(session, store, now, { ...settings, subdomain: 'not-ours' }, fakeLiveKit([]).fetcher);
  assert.match(elsewhere.error, /isn’t a member/);
  const busy = await liveKitMonth(session, store, now, settings, fakeLiveKit([], { status: { '/v0/projects/p_porch/sessions': 429 } }).fetcher);
  assert.match(busy.error, /busy/);
  assert.equal(await liveKitMonth(session, store, now, undefined, () => assert.fail('no request without a sign-in')), undefined);
  await assert.rejects(liveKitMonth({}, store, now, settings, fakeLiveKit([]).fetcher));
});
