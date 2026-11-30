import assert from 'node:assert/strict';
import { test, beforeEach, afterEach } from 'node:test';
import { currentSession, signIn } from '../lib/admin/auth.ts';
import { elevenLabsPlan, porchCosts, twilioCosts } from '../lib/admin/costs.ts';
import { hashPassword } from '../lib/admin/password.ts';
import { householdsKey } from '../lib/family/activations.ts';
import { recordCall } from '../lib/family/call-log.ts';
import { speechClip } from '../lib/family/speech.ts';
import { countVoice, handleTranslationReport, ledgerKey, readLedger, recordTranslation, translationReport } from '../lib/family/usage-ledger.ts';

// Fake storage and fake Twilio and ElevenLabs: nothing here reaches Redis or a paid service.
class MemoryStore {
  values = new Map();
  async get(key) { return this.values.get(key) ?? null; }
  async create(key, value) { if (this.values.has(key)) return false; this.values.set(key, value); return true; }
  async compareAndSet(key, before, after) { if (this.values.get(key) !== before) return false; this.values.set(key, after); return true; }
}
const env = { LIVEKIT_API_SECRET: 'test-secret-not-real', PORCH_SERVER_ORIGIN: 'https://porch.example' };
let previous;
beforeEach(() => { previous = Object.fromEntries(Object.keys(env).map(k => [k, process.env[k]])); Object.assign(process.env, env); });
afterEach(() => { for (const [k, v] of Object.entries(previous)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; } });

const day = 86400, now = 1_800_000_000;
const house = (id, number) => ({ id, name: id, dropInEnabled: false, invites: [], members: [{ id: `${id}-bedside`, role: 'bedside', name: 'Mom', seenAt: now }],
  ...(number ? { porchNumber: { number, assignedAt: 0 } } : {}) });
async function admin(store) {
  const settings = { passwordHash: await hashPassword('correct horse battery staple', { N: 1024, r: 8, p: 1 }) };
  const { token } = await signIn(store, settings, { password: 'correct horse battery staple', address: '203.0.113.5' }, now);
  return currentSession(store, settings, token, now);
}
async function households(store, ...houses) {
  for (const h of houses) await store.create(`house:${h.id}`, JSON.stringify(h));
  await store.create(householdsKey, JSON.stringify(houses.map(h => h.id)));
}
const report = (store, body) => handleTranslationReport(new Request('https://porch.example/api/calls/translation/report', { method: 'POST', body: JSON.stringify(body) }),
  { store, now: () => now });

test('natural voice is counted by day and use, and old days drop off', async () => {
  const store = new MemoryStore();
  await countVoice(store, 'h', 'announcements', 40, now - 200 * day);
  await countVoice(store, 'h', 'announcements', 30, now);
  await countVoice(store, 'h', 'announcements', 12, now + 60);
  await countVoice(store, 'h', 'voicemail', 50, now);
  await countVoice(store, 'h', 'texts', 0, now);
  assert.deepEqual((await readLedger(store, 'h')).voice, [{ day: Math.floor(now / day), announcements: 42, voicemail: 50 }]);
});

test("the server's clips are counted when ElevenLabs makes them, not when they're reused", async () => {
  const store = new MemoryStore(), h = house('h');
  await store.create('house:h', JSON.stringify(h));
  const files = new Set();
  const media = () => ({ stat: async path => files.has(path), put: async path => { files.add(path); }, downloadURL: async path => `https://media.example/${path}` });
  const synthesize = async () => new Uint8Array(10);
  const context = { store, media, now, house: h, synthesize };
  await speechClip(context, 'UgBBYS2sOqTuMpoF3BR0', 'en', 'Ethan is calling.');
  await speechClip(context, 'UgBBYS2sOqTuMpoF3BR0', 'en', 'Ethan is calling.');
  await speechClip(context, 'UgBBYS2sOqTuMpoF3BR0', 'en', 'Leave a message.', 'phone');
  await speechClip(context, 'UgBBYS2sOqTuMpoF3BR0', 'en', 'See you at noon', 'bedside', 'texts/t1');
  const [today] = (await readLedger(store, 'h')).voice;
  assert.deepEqual(today, { day: Math.floor(now / day), announcements: 17, voicemail: 16, texts: 15 });
  assert.ok(!(await store.get(ledgerKey('h'))).includes('calling'));
});

test('the translator reports a stretch with its own token, once', async () => {
  const store = new MemoryStore();
  const r = translationReport('house-1', 'call-1');
  assert.equal(r.url, 'https://porch.example/api/calls/translation/report');
  const { url, ...proof } = r;
  assert.equal((await report(store, { ...proof, seconds: 600, sentences: 80, characters: 4200 })).status, 204);
  assert.equal((await report(store, { ...proof, seconds: 600, sentences: 80, characters: 4200 })).status, 204);
  assert.deepEqual((await readLedger(store, 'house-1')).translation, [{ id: proof.stretch, callID: 'call-1', at: now - 600, seconds: 600, sentences: 80, characters: 4200 }]);
  // Another household's, call's or stretch's token, or none, is refused; so are counts out of range.
  for (const forged of [{ householdID: 'house-2' }, { callID: 'call-2' }, { stretch: 'other' }, { token: 'x' }]) assert.equal((await report(store, { ...proof, ...forged, seconds: 1, sentences: 0, characters: 0 })).status, 403);
  for (const bad of [{ seconds: -1 }, { seconds: 1.5 }, { sentences: '3' }, { characters: 10_000_000 }]) assert.equal((await report(store, { ...proof, seconds: 1, sentences: 0, characters: 0, ...bad })).status, 400);
  assert.equal((await report(store, { ...proof, householdID: '../x', seconds: 1, sentences: 0, characters: 0 })).status, 400);
  assert.equal((await handleTranslationReport(new Request('https://porch.example/r', { method: 'POST', body: 'nope' }), { store })).status, 400);
  delete process.env.LIVEKIT_API_SECRET;
  assert.equal((await report(store, { ...proof, seconds: 1, sentences: 0, characters: 0 })).status, 503);
});

test('the translator is given no report without a public https address', () => {
  for (const origin of [undefined, 'http://porch.example', 'https://porch.example/api', 'not a url']) {
    if (origin === undefined) delete process.env.PORCH_SERVER_ORIGIN; else process.env.PORCH_SERVER_ORIGIN = origin;
    assert.equal(translationReport('h', 'c'), undefined);
  }
  process.env.PORCH_SERVER_ORIGIN = 'https://porch.example/';
  assert.equal(translationReport('h', 'c').url, 'https://porch.example/api/calls/translation/report');
});

test("Twilio's usage, calls and texts are read across pages and parsed", async () => {
  const asked = [];
  const pages = {
    '/Usage/Records.json': { usage_records: [['totalprice', '12.50'], ['phonenumbers', '2.30'], ['calls', '3.00'], ['calls-inbound', '2.00'], ['calls-sip', '1.10'],
      ['trunking-termination', '4.00'], ['sms', '0.10'], ['recordings', '0.40']].map(([category, price]) => ({ category, price, price_unit: 'usd' })), next_page_uri: null },
    '/Calls.json': { calls: [{ sid: 'CA1', from: '+14155550100', to: '+15105550123', start_time: 'Tue, 12 Jan 2027 08:00:00 +0000', duration: '600', price: '-0.0850' }],
      next_page_uri: '/2010-04-01/Accounts/AC00000000000000000000000000000000/Calls.json?Page=1' },
    '/Calls.json?Page=1': { calls: [{ sid: 'CA2', parent_call_sid: 'CA1', from: '+14155550100', to: 'sip:x@livekit', start_time: 'Tue, 12 Jan 2027 08:00:01 +0000', duration: '599', price: null }], next_page_uri: null },
    '/Messages.json': { messages: [{ from: '+14155550100', to: '+15105550123', date_sent: 'Tue, 12 Jan 2027 09:00:00 +0000', price: '-0.0083' }], next_page_uri: null },
  };
  const fetcher = async (url, init) => {
    assert.equal(init.redirect, 'error');
    const path = new URL(url).pathname.replace('/2010-04-01/Accounts/AC00000000000000000000000000000000', '') + (url.includes('Page=1') ? '?Page=1' : '');
    asked.push(decodeURIComponent(url));
    return Response.json(pages[path]);
  };
  const twilio = twilioCosts('AC00000000000000000000000000000000', 'token', fetcher);
  const range = { from: Date.parse('2027-01-01T00:00:00Z') / 1000, to: Date.parse('2027-02-01T00:00:00Z') / 1000 };
  // `calls` leaves out SIP and trunking, so they're added; `calls-inbound` is already in `calls`. Other is the rest of the total.
  const usage = await twilio.usage(range), cents = n => Math.round(n * 100);
  assert.deepEqual(Object.fromEntries(Object.entries(usage).map(([k, v]) => [k, cents(v)])), { total: 1250, numbers: 230, calls: 810, texts: 10, voicemail: 40, other: 160 });
  assert.ok(asked[0].includes('StartDate=2027-01-01') && asked[0].includes('EndDate=2027-01-31'));
  const { calls, complete } = await twilio.calls(range);
  assert.equal(complete, true);
  assert.deepEqual(calls, [{ sid: 'CA1', from: '+14155550100', to: '+15105550123', at: Date.parse('2027-01-12T08:00:00Z') / 1000, seconds: 600, price: 0.085 },
    { sid: 'CA2', parent: 'CA1', from: '+14155550100', to: 'sip:x@livekit', at: Date.parse('2027-01-12T08:00:01Z') / 1000, seconds: 599, price: 0 }]);
  // A day either side of the range, as Twilio's dates are UTC days.
  assert.ok(asked[1].includes('StartTime>=2026-12-31') && asked[1].includes('StartTime<=2027-02-02'), asked[1]);
  assert.deepEqual((await twilio.texts(range)).texts, [{ from: '+14155550100', to: '+15105550123', at: Date.parse('2027-01-12T09:00:00Z') / 1000, price: 0.0083 }]);
  await assert.rejects(twilioCosts('AC00000000000000000000000000000000', 'token', async () => new Response('', { status: 401 })).usage(range));
});

test('the ElevenLabs plan is read, and a key that can’t read it fails', async () => {
  const plan = elevenLabsPlan('key', async (_url, init) => { assert.equal(init.headers['xi-api-key'], 'key'); assert.equal(init.redirect, 'error'); return Response.json({ tier: 'starter', character_count: 18420, character_limit: 30000, next_character_count_reset_unix: 1_800_100_000 }); });
  assert.deepEqual(await plan.plan(), { used: 18420, limit: 30000, resetsAt: 1_800_100_000 });
  await assert.rejects(elevenLabsPlan('key', async () => Response.json({ detail: 'missing_permissions' }, { status: 401 })).plan());
});

test("each Porch's costs: app minutes, Twilio by its number, translation and voices", async () => {
  const store = new MemoryStore();
  await households(store, house('rose', '+15105550123'), house('ann'));
  const session = await admin(store);
  const entry = (id, extra) => ({ id, direction: 'incoming', via: 'porch', name: 'x', mode: 'voice', startedAt: now - day, answeredAt: now - day + 10, endedAt: now - day + 610, outcome: 'answered', ...extra });
  await recordCall(store, 'rose', entry('c1'), now);
  await recordCall(store, 'rose', entry('c2', { mode: 'video', endedAt: now - day + 70 }), now);
  await recordCall(store, 'rose', entry('c3', { via: 'phone', endedAt: now - day + 3610 }), now);
  await recordCall(store, 'rose', entry('c4', { startedAt: now - 40 * day, answeredAt: now - 40 * day, endedAt: now - 40 * day + 60 }), now);
  await recordCall(store, 'rose', entry('c5', { outcome: 'missed', answeredAt: undefined, endedAt: undefined }), now);
  await recordTranslation(store, 'rose', { id: 's1', callID: 'c1', at: now - day + 20, seconds: 300, sentences: 40, characters: 2000 }, now);
  await recordTranslation(store, 'rose', { id: 's2', callID: 'old', at: now - 40 * day, seconds: 60, sentences: 5, characters: 100 }, now);
  await countVoice(store, 'rose', 'announcements', 120, now - day);
  await countVoice(store, 'rose', 'texts', 30, now - 40 * day);
  const range = { from: now - 30 * day, to: now };
  const twilio = {
    usage: async () => ({ total: 9, numbers: 1.15, calls: 7, texts: 0.1, voicemail: 0.5, other: 0.25 }),
    calls: async () => ({ complete: true, calls: [
      // A call to Rose's number, and the leg that carried it on to LiveKit.
      { sid: 'CA1', from: '+14155550100', to: '+15105550123', at: now - day, seconds: 3600, price: 0.03 },
      { sid: 'CA2', parent: 'CA1', from: '+14155550100', to: 'sip:x@livekit', at: now - day, seconds: 3599, price: 0.24 },
      // The bedside calling out from it.
      { sid: 'CA3', from: '+15105550123', to: '+442071234567', at: now - 2 * day, seconds: 120, price: 0.5 },
      // On no Porch's number, and before the range.
      { sid: 'CA4', from: '+14155550100', to: '+16505550000', at: now - 3 * day, seconds: 60, price: 0.02 },
      { sid: 'CA5', from: '+14155550100', to: '+15105550123', at: now - 40 * day, seconds: 60, price: 9 },
      { sid: 'CA6', parent: 'CA5', from: '+14155550100', to: 'sip:x@livekit', at: now - 40 * day, seconds: 60, price: 9 },
    ] }),
    texts: async () => ({ complete: true, texts: [{ from: '+14155550100', to: '+15105550123', at: now - day, price: 0.0083 }] }),
  };
  const result = await porchCosts(session, store, range, now, { twilio, voices: { plan: async () => ({ used: 100, limit: 1000 }) } });
  assert.deepEqual(result.twilio, { total: 9, numbers: 1.15, calls: 7, texts: 0.1, voicemail: 0.5, other: 0.25 });
  assert.deepEqual(result.plan, { used: 100, limit: 1000 });
  const rose = result.porches.find(p => p.id === 'rose'), ann = result.porches.find(p => p.id === 'ann');
  assert.deepEqual(rose.app, { voice: 600, video: 60 });
  assert.equal(rose.phone.seconds, 3720);
  assert.ok(Math.abs(rose.phone.price - 0.77) < 1e-9);
  assert.deepEqual(rose.texts, { count: 1, price: 0.0083 });
  assert.deepEqual(rose.translation, { seconds: 300, sentences: 40, characters: 2000, calls: 1 });
  assert.deepEqual(rose.voices, { announcements: 120, texts: 0, voicemail: 0 });
  assert.deepEqual(rose.longest.map(c => [c.kind, c.seconds, c.translated]), [['phone', 3600, false], ['voice', 600, true], ['video', 60, false]]);
  // No number: no Twilio costs of its own.
  assert.equal(ann.phone, undefined);
  assert.equal(ann.texts, undefined);
  assert.deepEqual(result.twilioByPorch, { unmatched: { seconds: 60, price: 0.02 }, partial: false });
});

test("a Porch set up by hand gets its Twilio costs through its number's route", async () => {
  const store = new MemoryStore();
  await households(store, house('mom'), house('ann'));
  await store.create('phone-number:+19785550100', JSON.stringify({ householdID: 'mom', bedsideID: 'mom-bedside', trunkID: 'ST_x' }));
  // A route to a household that's gone is no one's.
  await store.create('phone-number:+19785550111', JSON.stringify({ householdID: 'gone', bedsideID: 'x', trunkID: 'ST_y' }));
  const session = await admin(store);
  const twilio = {
    usage: async () => ({ total: 0, numbers: 0, calls: 0, texts: 0, voicemail: 0, other: 0 }),
    numbers: async () => ['+19785550100', '+19785550111'],
    calls: async () => ({ complete: true, calls: [{ sid: 'CA1', from: '+19785550100', to: '+16505550000', at: now - day, seconds: 300, price: 0.07 },
      { sid: 'CA2', from: '+19785550111', to: '+16505550000', at: now - day, seconds: 60, price: 0.01 }] }),
    texts: async () => ({ complete: true, texts: [] }),
  };
  const result = await porchCosts(session, store, { from: now - 30 * day, to: now }, now, { twilio });
  assert.deepEqual(result.porches.find(p => p.id === 'mom').phone, { seconds: 300, price: 0.07 });
  assert.equal(result.porches.find(p => p.id === 'ann').phone, undefined);
  assert.deepEqual(result.twilioByPorch.unmatched, { seconds: 60, price: 0.01 });
  // Without the list of numbers, the rest still works.
  const without = await porchCosts(session, store, { from: now - 30 * day, to: now }, now, { twilio: { ...twilio, numbers: async () => { throw new Error('down'); } } });
  assert.equal(without.porches.find(p => p.id === 'mom').phone, undefined);
  // …and the page is told why Mom's calls aren't hers.
  assert.equal(without.twilioByPorch.numbersUnlisted, true);
  assert.equal(result.twilioByPorch.numbersUnlisted, undefined);
});

test("a number route that isn't JSON leaves that number unmatched", async () => {
  const store = new MemoryStore();
  await households(store, house('mom'));
  await store.create('phone-number:+19785550100', 'not-json');
  const session = await admin(store);
  const twilio = {
    usage: async () => ({ total: 0, numbers: 0, calls: 0, texts: 0, voicemail: 0, other: 0 }),
    numbers: async () => ['+19785550100'],
    calls: async () => ({ complete: true, calls: [{ sid: 'CA1', from: '+19785550100', to: '+16505550000', at: now - day, seconds: 30, price: 0.02 }] }),
    texts: async () => ({ complete: true, texts: [] }),
  };
  const result = await porchCosts(session, store, { from: now - 30 * day, to: now }, now, { twilio });
  assert.equal(result.porches.find(p => p.id === 'mom').phone, undefined);
  assert.deepEqual(result.twilioByPorch.unmatched, { seconds: 30, price: 0.02 });
});

test('a service that fails shows as unavailable, and one not set up is left out', async () => {
  const store = new MemoryStore();
  await households(store, house('rose', '+15105550123'));
  const session = await admin(store);
  const range = { from: now - 30 * day, to: now };
  const down = async () => { throw new Error('down'); };
  const result = await porchCosts(session, store, range, now, { twilio: { usage: down, calls: down, texts: down }, voices: { plan: down } });
  assert.ok(result.twilio.error && result.plan.error && result.twilioByPorch.error);
  assert.equal(result.porches[0].phone, undefined);
  const none = await porchCosts(session, store, range, now, {});
  assert.deepEqual([none.twilio, none.plan, none.twilioByPorch], [undefined, undefined, undefined]);
  await assert.rejects(porchCosts({}, store, range, now, {}));
});
