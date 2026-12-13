import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { test, beforeEach, afterEach } from 'node:test';
import { AccessToken, ParticipantInfo } from 'livekit-server-sdk';
import { handleFamily } from '../lib/family/service.ts';
import { handleInboundWebhook, inboundRoomPrefix } from '../lib/family/inbound.ts';

// Away: a caregiver sends calls to the bedside to a family member until a time they choose. Phone calls to the Porch
// number and Porch calls from the family ring that person instead, as ordinary calls; drop-ins are off.
const env = { LIVEKIT_URL: 'wss://test.livekit.cloud', LIVEKIT_API_KEY: 'test-key', LIVEKIT_API_SECRET: 'test-secret-not-real', PORCH_CONTACT_SETUP_CODE: 'private-test-caregiver-secret' };
const legacy = env.PORCH_CONTACT_SETUP_CODE;
let previous;
beforeEach(() => { previous = Object.fromEntries(Object.keys(env).map(k => [k, process.env[k]])); Object.assign(process.env, env); });
afterEach(() => { for (const [k, v] of Object.entries(previous)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; } });
class MemoryStore {
  values = new Map();
  async get(key) { return this.values.get(key) ?? null; }
  async create(key, value) { if (this.values.has(key)) return false; this.values.set(key, value); return true; }
  async compareAndSet(key, before, after) { if (this.values.get(key) !== before) return false; this.values.set(key, after); return true; }
}
const device = () => ({ deviceID: randomUUID(), deviceSecret: randomBytes(32).toString('hex') });
function fixture() {
  const store = new MemoryStore(), notices = [], pushes = [], ended = [], participants = new Map();
  let now = 1_800_000_000;
  const dependencies = { store, now: () => now, endRoom: async room => { ended.push(room); },
    sendPush: async (registration, call) => { pushes.push({ token: registration.token, ...call }); return { delivered: true }; },
    sendNotice: async (registration, notice) => { notices.push({ token: registration.token, ...notice }); return { delivered: true }; },
    getPhoneParticipant: async (room, identity) => {
      const p = participants.get(room);
      if (!p || p.identity !== identity) throw Object.assign(Error('gone'), { code: 'not_found' });
      return p;
    } };
  const send = (action, values = {}, credential, pin) => handleFamily(new Request('https://porch.example/api/family', { method: 'POST',
    headers: { ...(credential ? { Authorization: `Bearer ${credential}` } : {}), ...(pin ? { 'X-Porch-Setup-Code': pin } : {}) },
    body: JSON.stringify({ action, ...values }) }), dependencies);
  const json = async (...args) => { const r = await send(...args); assert.equal(r.status, 200, await r.clone().text()); return r.json(); };
  const join = async (bedside, name, { permissions = { audio: false, video: false }, caregiver = false } = {}) => {
    const invite = await json('createInvite', { name, permissions, caregiver }, bedside.credential, legacy);
    const member = await json('claimInvite', { code: invite.code, ...device() });
    await json('poll', { available: true }, member.credential);
    return member;
  };
  const setup = async () => {
    const bedside = await json('createHousehold', { name: 'Mom', ...device() }, undefined, legacy);
    await json('initializeCaregiverPIN', { pin: '123456' }, bedside.credential);
    await json('poll', { available: true }, bedside.credential);
    await store.create('phone-number:+14155550100', JSON.stringify({ householdID: bedside.state.householdID, bedsideID: bedside.state.me.id, trunkID: 'ST_inbound' }));
    return bedside;
  };
  const alerts = (member, n) => json('registerAlerts', { token: String(n).repeat(64), environment: 'sandbox' }, member.credential);
  const voip = (member, n) => json('registerVoIP', { token: String(n).repeat(64), environment: 'sandbox' }, member.credential);
  const phoneCall = (caller = '+14155550200', attributes = {}) => {
    const room = { sid: `RM_${randomUUID()}`, name: `${inboundRoomPrefix}${randomUUID()}` };
    const participant = new ParticipantInfo({ sid: `PA_${randomUUID()}`, identity: `sip_${randomUUID()}`, kind: 3,
      attributes: { 'sip.callID': `SCL_${randomUUID()}`, 'sip.trunkID': 'ST_inbound', 'sip.trunkPhoneNumber': '+14155550100', 'sip.phoneNumber': caller, 'sip.callStatus': 'ringing', ...attributes } });
    participants.set(room.name, participant);
    return { id: randomUUID(), createdAt: now, event: 'participant_joined', room, participant: participant.toJson() };
  };
  const webhook = async event => {
    const body = JSON.stringify(event);
    const token = new AccessToken(env.LIVEKIT_API_KEY, env.LIVEKIT_API_SECRET, { ttl: '1m' });
    token.sha256 = createHash('sha256').update(body).digest('base64');
    return handleInboundWebhook(new Request('https://porch.example/api/calls/inbound/webhook', { method: 'POST', headers: { Authorization: await token.toJwt() }, body }), dependencies);
  };
  const house = bedside => JSON.parse(store.values.get(`house:${bedside.state.householdID}`));
  return { store, notices, pushes, ended, send, json, join, setup, alerts, voip, phoneCall, webhook, house, advance: s => now += s, now: () => now };
}
const verified = { 'porch.callerVerification': 'TN-Validation-Passed-A' };
const id = member => member.state.me.id;

test('only a caregiver with the PIN sets Away, to someone in the family, until a time to come', async () => {
  const f = fixture(), bedside = await f.setup();
  const tom = await f.join(bedside, 'Tom', { caregiver: true }), linda = await f.join(bedside, 'Linda');
  const until = f.now() + 86400;
  assert.equal((await f.send('setAway', { memberID: id(linda), until }, tom.credential)).status, 403);
  assert.equal((await f.send('setAway', { memberID: id(linda), until }, linda.credential, '123456')).status, 403);
  assert.equal((await f.send('setAway', { memberID: id(bedside), until }, tom.credential, '123456')).status, 400);
  assert.equal((await f.send('setAway', { memberID: id(linda), until: f.now() }, tom.credential, '123456')).status, 400);
  assert.equal((await f.send('setAway', { memberID: id(linda), until: f.now() + 91 * 86400 }, tom.credential, '123456')).status, 400);
  assert.equal((await f.send('setAway', { memberID: id(linda), until: 'tomorrow' }, tom.credential, '123456')).status, 400);
  assert.equal(f.house(bedside).away, undefined);
  const set = await f.json('setAway', { memberID: id(linda), until }, tom.credential, '123456');
  const away = { toID: id(linda), to: 'Linda', until, by: 'Tom', at: f.now() };
  assert.deepEqual(set.admin.away, away);
  // Everyone sees it: the family on Mom's card, the bedside on its clock.
  assert.deepEqual((await f.json('poll', { available: true }, linda.credential)).state.away, away);
  assert.deepEqual((await f.json('poll', { available: true }, bedside.credential)).state.away, away);
  // Until someone ends it, and from the bedside.
  const open = await f.json('setAway', { memberID: id(tom), until: null }, bedside.credential, '123456');
  assert.deepEqual(open.state.away, { toID: id(tom), to: 'Tom', by: 'Mom', at: f.now(), atBedside: true });
});

test('changing only when it ends keeps who set it', async () => {
  const f = fixture(), bedside = await f.setup();
  const tom = await f.join(bedside, 'Tom', { caregiver: true }), linda = await f.join(bedside, 'Linda');
  await f.json('setAway', { memberID: id(linda), until: null }, tom.credential, '123456');
  const at = f.now();
  f.advance(600);
  const changed = await f.json('setAway', { memberID: id(linda), until: f.now() + 3600 }, bedside.credential, '123456');
  assert.deepEqual(changed.admin.away, { toID: id(linda), to: 'Linda', until: f.now() + 3600, by: 'Tom', at });
});

test('drop-ins are off while away, and every call with them', async () => {
  const f = fixture(), bedside = await f.setup();
  const tom = await f.join(bedside, 'Tom', { caregiver: true, permissions: { audio: true, video: true } }), linda = await f.join(bedside, 'Linda');
  await f.json('setDropInMode', { mode: 'everyCall' }, bedside.credential, '123456');
  // A drop-in going on when Away starts ends.
  const dropIn = (await f.json('startCall', { targetID: id(bedside), mode: 'video', kind: 'dropIn' }, tom.credential)).state.call;
  assert.equal(dropIn.kind, 'dropIn');
  const set = await f.json('setAway', { memberID: id(linda), until: null }, bedside.credential, '123456');
  assert.equal(f.house(bedside).call.state, 'ended');
  // Caregiver screens keep the setting, which comes back when Away ends; apps don't offer drop-ins meanwhile.
  assert.equal(set.admin.dropInEnabled, true); assert.equal(set.admin.everyCall.by, 'Mom');
  const state = (await f.json('poll', { available: true }, tom.credential)).state;
  assert.equal(state.dropInEnabled, false); assert.equal(state.everyCall, undefined);
  // The bedside's caregiver mode is built from its own snapshot, so it keeps them too.
  const atBedside = (await f.json('poll', { available: true }, bedside.credential)).state;
  assert.equal(atBedside.dropInEnabled, true); assert.equal(atBedside.everyCall.by, 'Mom');
  const refused = await f.send('startCall', { targetID: id(bedside), mode: 'video', kind: 'dropIn' }, tom.credential);
  assert.equal(refused.status, 409);
  assert.deepEqual(await refused.json(), { error: 'Mom is away. Drop-ins are off. Calls go to Linda.', errorCode: 'away' });
});

test('a family call to the bedside rings the person taking its calls, named for the bedside', async () => {
  const f = fixture(), bedside = await f.setup();
  const tom = await f.join(bedside, 'Tom', { permissions: { audio: true, video: true } }), linda = await f.join(bedside, 'Linda', { caregiver: true });
  await f.json('setAway', { memberID: id(linda), until: null }, bedside.credential, '123456');
  await f.voip(linda, 'a');
  // An ordinary call, never a drop-in, though Tom is approved to drop in.
  const call = (await f.json('startCall', { targetID: id(bedside), mode: 'video', kind: 'call' }, tom.credential)).state.call;
  assert.equal(call.to, id(linda)); assert.equal(call.kind, 'call');
  assert.deepEqual(call.forwarded, { for: 'Mom', to: 'Linda' });
  assert.deepEqual(f.pushes.map(p => [p.recipientID, p.callerName, p.mode]), [[id(linda), 'Tom for Mom', 'video']]);
  // Linda's phone has an ordinary incoming call from Tom, for Mom. The bedside doesn't ring, but the household is busy.
  const ringing = (await f.json('poll', { available: true }, linda.credential)).state.call;
  assert.equal(ringing.state, 'pending'); assert.equal(ringing.callerName, 'Tom'); assert.equal(ringing.source, 'porch');
  assert.deepEqual(ringing.forwarded, { for: 'Mom', to: 'Linda' });
  const atBedside = (await f.json('poll', { available: true }, bedside.credential)).state;
  assert.equal(atBedside.call, null); assert.equal(atBedside.busy, true);
  await f.json('acceptCall', { callID: call.id, available: true }, linda.credential);
  const joined = await f.json('joinCall', { callID: call.id }, linda.credential);
  assert.equal(joined.room, `porch-paired-${call.id}`);
  // Nobody can be rung or dialed in: the call has no bedside to keep them company.
  assert.equal((await f.send('addPorchGuest', { callID: call.id, memberID: id(bedside) }, tom.credential)).status, 404);
  await f.json('endCall', { callID: call.id }, tom.credential);
  // Call history keeps it as the bedside's call, forwarded.
  const history = (await f.json('callHistory', {}, bedside.credential, legacy)).calls;
  assert.deepEqual(history.map(c => [c.direction, c.via, c.name, c.outcome, c.forwardedTo]), [['incoming', 'porch', 'Tom', 'answered', 'Linda']]);
});

test("a forwarded call keeps the household busy, but family cards don't say the bedside is on it, before or after Away ends", async () => {
  const f = fixture(), bedside = await f.setup();
  const tom = await f.join(bedside, 'Tom', { permissions: { audio: true, video: true } }), linda = await f.join(bedside, 'Linda');
  await f.json('setAway', { memberID: id(linda), until: null }, bedside.credential, '123456');
  await f.voip(linda, 'a');
  const call = (await f.json('startCall', { targetID: id(bedside), mode: 'voice', kind: 'call' }, tom.credential)).state.call;
  await f.json('acceptCall', { callID: call.id, available: true }, linda.credential);
  const during = (await f.json('poll', { available: true }, tom.credential)).state;
  assert.equal(during.busy, true); assert.equal(during.bedsideOnCall, false);
  await f.json('endAway', {}, linda.credential);
  const after = (await f.json('poll', { available: true }, tom.credential)).state;
  assert.equal(after.away, undefined); assert.equal(after.busy, true); assert.equal(after.bedsideOnCall, false);
  // A call the bedside places is one it's on, from the moment it rings.
  await f.json('endCall', { callID: call.id }, tom.credential);
  await f.json('poll', { available: true }, bedside.credential);
  await f.json('startCall', { targetID: id(linda), mode: 'voice', kind: 'call' }, bedside.credential);
  assert.equal((await f.json('poll', { available: true }, tom.credential)).state.bedsideOnCall, true);
  assert.equal((await f.json('poll', { available: true }, bedside.credential)).state.bedsideOnCall, undefined, 'only family cards need it');
});

test('the person taking the calls still rings the bedside themselves, but never drops in', async () => {
  const f = fixture(), bedside = await f.setup(), linda = await f.join(bedside, 'Linda', { permissions: { audio: true, video: true } });
  await f.json('setAway', { memberID: id(linda), until: null }, bedside.credential, '123456');
  await f.json('poll', { available: true }, bedside.credential);
  assert.equal((await f.send('startCall', { targetID: id(bedside), mode: 'voice', kind: 'dropIn' }, linda.credential)).status, 409);
  // Approved to drop in, and the bedside is open, yet it rings for an answer.
  const call = (await f.json('startCall', { targetID: id(bedside), mode: 'voice', kind: 'call' }, linda.credential)).state.call;
  assert.equal(call.to, id(bedside)); assert.equal(call.forwarded, undefined); assert.equal(call.kind, 'call');
});

test('a call to someone on Do Not Disturb or out of reach is turned down, as for any call that can’t ring', async () => {
  const f = fixture(), bedside = await f.setup(), tom = await f.join(bedside, 'Tom'), linda = await f.join(bedside, 'Linda');
  await f.json('setAway', { memberID: id(linda), until: null }, bedside.credential, '123456');
  await f.json('poll', { available: false }, linda.credential);
  const offline = await f.send('startCall', { targetID: id(bedside), mode: 'voice', kind: 'call' }, tom.credential);
  assert.equal(offline.status, 409); assert.equal((await offline.json()).errorCode, 'offline');
  await f.json('poll', { available: true, doNotDisturb: { on: true } }, linda.credential);
  const quiet = await f.send('startCall', { targetID: id(bedside), mode: 'voice', kind: 'call' }, tom.credential);
  assert.equal(quiet.status, 409);
});

test('a phone call to the Porch number rings the person taking the calls, never dropping in', async () => {
  const f = fixture(), bedside = await f.setup(), tom = await f.join(bedside, 'Tom', { caregiver: true }), linda = await f.join(bedside, 'Linda');
  await f.alerts(tom, 'b');
  // Approved to drop in by phone, and every call drops in too: neither applies while away.
  await f.json('setPhoneDropIn', { number: '+14155550200', name: 'Carmen', enabled: true }, bedside.credential, legacy);
  await f.json('setDropInMode', { mode: 'everyCall' }, bedside.credential, '123456');
  await f.json('setAway', { memberID: id(linda), until: null }, bedside.credential, '123456');
  await f.voip(linda, 'a');
  f.notices.length = 0;
  assert.equal((await f.webhook(f.phoneCall('+14155550200', verified))).status, 200);
  const call = f.house(bedside).call;
  assert.equal(call.to, id(linda)); assert.equal(call.kind, 'call'); assert.equal(call.forwarded, 'Linda'); assert.equal(call.everyCall, undefined);
  assert.deepEqual(f.pushes.map(p => [p.recipientID, p.callerName, p.mode]), [[id(linda), '(415) 555-0200 for Mom', 'voice']]);
  // No every-call notice: nothing drops in.
  assert.deepEqual(f.notices, []);
  const ringing = (await f.json('poll', { available: true }, linda.credential)).state.call;
  assert.equal(ringing.source, 'phone'); assert.equal(ringing.callerNumber, '+14155550200');
  assert.deepEqual(ringing.forwarded, { for: 'Mom', to: 'Linda' });
  await f.json('acceptCall', { callID: call.id, available: true }, linda.credential);
  const joined = await f.json('joinCall', { callID: call.id }, linda.credential);
  assert.ok(joined.room.startsWith(inboundRoomPrefix));
  const history = (await f.json('callHistory', {}, bedside.credential, legacy)).calls;
  assert.deepEqual(history.map(c => [c.via, c.number, c.outcome, c.forwardedTo]), [['phone', '+14155550200', 'ongoing', 'Linda']]);
});

test('a phone call while the person taking the calls is on Do Not Disturb goes to voicemail', async () => {
  const f = fixture(), bedside = await f.setup(), linda = await f.join(bedside, 'Linda');
  await f.json('setAway', { memberID: id(linda), until: null }, bedside.credential, '123456');
  await f.json('poll', { available: true, doNotDisturb: { on: true } }, linda.credential);
  const event = f.phoneCall();
  assert.equal((await f.webhook(event)).status, 200);
  assert.equal(f.house(bedside).call, undefined);
  assert.deepEqual(f.ended, [event.room.name]);
});

test('caregivers and the person taking the calls hear when Away starts, changes hands and ends', async () => {
  const f = fixture(), bedside = await f.setup();
  const tom = await f.join(bedside, 'Tom', { caregiver: true }), sue = await f.join(bedside, 'Sue', { caregiver: true });
  const linda = await f.join(bedside, 'Linda'), lee = await f.join(bedside, 'Lee');
  for (const [m, n] of [[tom, 'b'], [sue, 'c'], [linda, 'd'], [lee, 'e']]) await f.alerts(m, n);
  const told = () => f.notices.splice(0).map(n => [n.recipientID, n.type, n.title, n.body]).sort();
  await f.json('setAway', { memberID: id(linda), until: f.now() + 3600 }, tom.credential, '123456');
  assert.deepEqual(told(), [[id(linda), 'away', 'Mom’s calls ring you', 'Tom set Mom away.'], [id(sue), 'away', 'Mom’s calls go to Linda', 'Tom set Mom away.']].sort());
  // Only a change of who takes the calls is news.
  await f.json('setAway', { memberID: id(linda), until: f.now() + 7200 }, sue.credential, '123456');
  assert.deepEqual(told(), []);
  await f.json('setAway', { memberID: id(lee), until: f.now() + 7200 }, bedside.credential, '123456');
  assert.deepEqual(told(), [[id(lee), 'away', 'Mom’s calls ring you', 'Set at Mom’s iPad.'], [id(linda), 'away', 'Mom’s calls go to Lee', 'Set at Mom’s iPad.'],
    [id(sue), 'away', 'Mom’s calls go to Lee', 'Set at Mom’s iPad.'], [id(tom), 'away', 'Mom’s calls go to Lee', 'Set at Mom’s iPad.']].sort());
  // The person taking the calls can end it, without the PIN; someone else in the family can't.
  assert.equal((await f.send('endAway', {}, linda.credential)).status, 403);
  await f.json('endAway', {}, lee.credential);
  assert.equal(f.house(bedside).away, undefined);
  assert.deepEqual(told(), [[id(sue), 'away', 'Calls ring Mom’s Porch again', 'Lee ended Away.'], [id(tom), 'away', 'Calls ring Mom’s Porch again', 'Lee ended Away.']].sort());
});

test('Away ends by itself on time: calls ring the bedside again, and people are told once someone checks in', async () => {
  const f = fixture(), bedside = await f.setup(), tom = await f.join(bedside, 'Tom', { caregiver: true }), linda = await f.join(bedside, 'Linda');
  await f.alerts(tom, 'b'); await f.alerts(linda, 'd');
  // The bedside can be rung by push, so no check-in of its own notices Away is over first.
  await f.voip(bedside, 'f');
  await f.json('setAway', { memberID: id(linda), until: f.now() + 3600 }, bedside.credential, '123456');
  f.notices.length = 0;
  f.advance(3600);
  // Calls ring the bedside from the moment it ends, whether or not anyone has noticed yet.
  assert.equal((await f.webhook(f.phoneCall())).status, 200);
  assert.equal(f.house(bedside).call.to, id(bedside));
  assert.equal(f.house(bedside).away.to, id(linda));
  const state = (await f.json('poll', { available: true }, tom.credential)).state;
  assert.equal(state.away, undefined);
  assert.equal(f.house(bedside).away, undefined);
  assert.deepEqual(f.notices.map(n => [n.recipientID, n.title, n.body]).sort(),
    [[id(linda), 'Calls ring Mom’s Porch again', 'Away is over.'], [id(tom), 'Calls ring Mom’s Porch again', 'Away is over.']].sort());
});

test('ending Away after its time still tells people, and setting it again tells whoever had the calls', async () => {
  const f = fixture(), bedside = await f.setup();
  const tom = await f.join(bedside, 'Tom', { caregiver: true }), linda = await f.join(bedside, 'Linda'), lee = await f.join(bedside, 'Lee');
  for (const [m, n] of [[tom, 'b'], [linda, 'd'], [lee, 'e']]) await f.alerts(m, n);
  await f.json('setAway', { memberID: id(linda), until: f.now() + 60 }, tom.credential, '123456');
  f.notices.length = 0;
  f.advance(60);
  // The banner can still offer End until the next check-in. Someone else in the family can't clear it.
  assert.equal((await f.send('endAway', {}, lee.credential)).status, 403);
  assert.equal(f.house(bedside).away.to, id(linda));
  assert.deepEqual(f.notices, []);
  await f.json('endAway', {}, linda.credential);
  assert.equal(f.house(bedside).away, undefined);
  assert.deepEqual(f.notices.splice(0).map(n => [n.recipientID, n.title, n.body]).sort(),
    [[id(linda), 'Calls ring Mom’s Porch again', 'Away is over.'], [id(tom), 'Calls ring Mom’s Porch again', 'Away is over.']].sort());
  await f.json('setAway', { memberID: id(linda), until: f.now() + 60 }, tom.credential, '123456');
  f.notices.length = 0;
  f.advance(60);
  await f.json('setAway', { memberID: id(lee), until: null }, tom.credential, '123456');
  assert.deepEqual(f.notices.splice(0).map(n => [n.recipientID, n.title]).sort(),
    [[id(lee), 'Mom’s calls ring you'], [id(linda), 'Mom’s calls go to Lee']].sort());
});

test('Away ends when the person taking the calls leaves the family', async () => {
  const f = fixture(), bedside = await f.setup(), tom = await f.join(bedside, 'Tom'), linda = await f.join(bedside, 'Linda');
  await f.json('setAway', { memberID: id(linda), until: null }, bedside.credential, '123456');
  await f.json('revoke', { memberID: id(linda) }, bedside.credential, legacy);
  assert.equal((await f.json('poll', { available: true }, tom.credential)).state.away, undefined);
  const call = (await f.json('startCall', { targetID: id(bedside), mode: 'voice', kind: 'call' }, tom.credential)).state.call;
  assert.equal(call.to, id(bedside));
});
