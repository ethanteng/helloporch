import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { test, beforeEach, afterEach } from 'node:test';
import { AccessToken, ParticipantInfo } from 'livekit-server-sdk';
import { handleFamily } from '../lib/family/service.ts';
import { handleInboundWebhook, inboundRoomPrefix } from '../lib/family/inbound.ts';
import { handlePhoneCall } from '../lib/calls/phone.ts';
import { callLogLimits, twilioPhoneCalls } from '../lib/family/call-log.ts';

class MemoryStore {
  values = new Map(); lifetimes = new Map();
  async get(key) { return this.values.get(key) ?? null; }
  async create(key, value, seconds) { if (this.values.has(key)) return false; this.values.set(key, value); this.lifetimes.set(key, seconds); return true; }
  async compareAndSet(key, before, after, seconds) { if (this.values.get(key) !== before) return false; this.values.set(key, after); this.lifetimes.set(key, seconds); return true; }
}
const env = { LIVEKIT_URL: 'wss://test.livekit.cloud', LIVEKIT_API_KEY: 'test-key', LIVEKIT_API_SECRET: 'test-secret-not-real', PORCH_CONTACT_SETUP_CODE: 'private-test-caregiver-secret',
  LIVEKIT_SIP_OUTBOUND_TRUNK_ID: 'ST_test', PORCH_PHONE_NUMBERS: '+14155550123' };
const pin = env.PORCH_CONTACT_SETUP_CODE;
let previous;
beforeEach(() => { previous = Object.fromEntries(Object.keys(env).map(k => [k, process.env[k]])); Object.assign(process.env, env); });
afterEach(() => { for (const [k, v] of Object.entries(previous)) { if (v === undefined) delete process.env[k]; else process.env[k] = v; } });

function fixture(overrides = {}) {
  const store = new MemoryStore(), participants = new Map();
  let now = 1_800_000_000;
  const dependencies = { store, now: () => now, endRoom: async room => { participants.delete(room); },
    getPhoneParticipant: async (room, identity) => {
      const p = participants.get(room);
      if (!p || p.identity !== identity) throw Object.assign(Error('gone'), { code: 'not_found' });
      return p;
    }, ...overrides };
  const send = (action, values = {}, credential, code) => handleFamily(new Request('https://porch.example/api/family', {
    method: 'POST', headers: { ...(credential ? { Authorization: `Bearer ${credential}` } : {}), ...(code ? { 'X-Porch-Setup-Code': code } : {}) },
    body: JSON.stringify({ action, ...(['claimInvite', 'createHousehold'].includes(action) ? { deviceID: randomUUID(), deviceSecret: randomBytes(32).toString('hex') } : {}), ...values }),
  }), dependencies);
  const json = async (...args) => { const r = await send(...args); assert.equal(r.status, 200, await r.clone().text()); return r.json(); };
  const setup = async () => {
    const bedside = await json('createHousehold', { name: 'Mom' }, undefined, pin);
    const invitation = await json('createInvite', { name: 'Ethan', permissions: { audio: true, video: true } }, bedside.credential, pin);
    const family = await json('claimInvite', { code: invitation.code });
    await json('poll', { available: true }, bedside.credential); await json('poll', { available: true }, family.credential);
    return { bedside, family };
  };
  const history = async (credential, code = pin) => (await json('callHistory', {}, credential, code)).calls;
  // Both devices keep checking in, as they do on a call.
  const talk = async (seconds, ...devices) => {
    let left = seconds;
    do {
      const step = Math.min(10, left); now += step; left -= step;
      for (const device of devices) await json('poll', { available: true }, device.credential);
    } while (left > 0);
  };
  return { store, participants, dependencies, send, json, setup, history, talk, advance: seconds => now += seconds, now: () => now };
}

test('caregivers see who called whom and how it went, newest first', async () => {
  const f = fixture(), { bedside, family } = await f.setup();
  const mom = bedside.state.me.id, ethan = family.state.me.id;
  // Mom calls Ethan, who declines.
  const declined = (await f.json('startCall', { targetID: ethan, mode: 'voice', kind: 'call' }, bedside.credential)).state.call;
  f.advance(3); await f.json('endCall', { callID: declined.id }, family.credential);
  // Mom calls again with video and nobody answers, so the bedside gives up.
  f.advance(60); await f.talk(0, bedside, family);
  const missed = (await f.json('startCall', { targetID: ethan, mode: 'video', kind: 'call' }, bedside.credential)).state.call;
  f.advance(20); await f.json('endCall', { callID: missed.id }, bedside.credential);
  // Ethan calls Mom, and they talk for two minutes.
  f.advance(60); await f.talk(0, bedside, family);
  const answered = (await f.json('startCall', { targetID: mom, mode: 'video', kind: 'call' }, family.credential)).state.call;
  f.advance(4); await f.json('acceptCall', { callID: answered.id, available: true }, bedside.credential);
  await f.talk(120, bedside, family);
  await f.json('endCall', { callID: answered.id }, family.credential);
  // Mom is calling Ethan right now.
  f.advance(30); await f.talk(0, bedside, family);
  const ringing = (await f.json('startCall', { targetID: ethan, mode: 'voice', kind: 'call' }, bedside.credential)).state.call;

  const calls = await f.history(bedside.credential);
  assert.deepEqual(calls.map(c => [c.id, c.direction, c.outcome, c.mode]), [
    [ringing.id, 'outgoing', 'ringing', 'voice'],
    [answered.id, 'incoming', 'answered', 'video'],
    [missed.id, 'outgoing', 'missed', 'video'],
    [declined.id, 'outgoing', 'declined', 'voice'],
  ]);
  for (const call of calls) { assert.equal(call.name, 'Ethan'); assert.equal(call.memberID, ethan); assert.equal(call.via, 'porch'); }
  const talked = calls[1];
  assert.equal(talked.answeredAt - talked.startedAt, 4); assert.equal(talked.endedAt - talked.answeredAt, 120);
  assert.equal(calls[0].endedAt, undefined, 'a ringing call has no end yet');
  assert.equal(calls[2].reached, false, "Ethan's phone never reported showing the call");
  assert.equal(calls[1].reached, undefined); assert.equal(calls[3].reached, undefined);
  assert.ok(!JSON.stringify(calls).includes(family.credential.split('.')[1]));
});

test('a ring that runs out on the bedside is missed, and tapping decline is not', async () => {
  const f = fixture(), { bedside, family } = await f.setup();
  const declined = (await f.json('startCall', { targetID: bedside.state.me.id, mode: 'voice', kind: 'call' }, family.credential)).state.call;
  f.advance(3);
  await f.json('endCall', { callID: declined.id }, bedside.credential);
  f.advance(5); await f.talk(0, bedside, family);
  const rungOut = (await f.json('startCall', { targetID: bedside.state.me.id, mode: 'voice', kind: 'call' }, family.credential)).state.call;
  // The bedside sends the same endCall when ringing runs out, or iOS stops it, and says so.
  f.advance(10);
  await f.json('endCall', { callID: rungOut.id, unanswered: true }, bedside.credential);
  assert.deepEqual((await f.history(bedside.credential)).map(c => [c.id, c.outcome]), [[rungOut.id, 'missed'], [declined.id, 'declined']]);
});

test("a missed call from the bedside says whether it reached the family phone", async () => {
  const f = fixture(), { bedside, family } = await f.setup();
  const call = (await f.json('startCall', { targetID: family.state.me.id, mode: 'voice', kind: 'call' }, bedside.credential)).state.call;
  // The phone's app reports the call once iOS shows it, then nobody answers.
  await f.json('poll', { available: false, receivedCallID: call.id }, family.credential);
  f.advance(45); await f.json('endCall', { callID: call.id }, bedside.credential);
  const [entry] = await f.history(bedside.credential);
  assert.equal(entry.outcome, 'missed'); assert.equal(entry.reached, true);
});

test('a call whose devices both vanished ends when they were last heard from, not when someone looks', async () => {
  const f = fixture(), { bedside, family } = await f.setup();
  const call = (await f.json('startCall', { targetID: bedside.state.me.id, mode: 'video', kind: 'call' }, family.credential)).state.call;
  await f.json('acceptCall', { callID: call.id, available: true }, bedside.credential);
  await f.talk(60, bedside, family);
  f.advance(86400);
  const [entry] = await f.history(bedside.credential);
  assert.equal(entry.outcome, 'answered'); assert.equal(entry.endedAt - entry.answeredAt, 60);
});

test("saving history waits until the call's request is answered", async () => {
  const later = [], f = fixture({ afterResponse: task => later.push(task) }), { bedside, family } = await f.setup();
  const first = (await f.json('startCall', { targetID: family.state.me.id, mode: 'voice', kind: 'call' }, bedside.credential)).state.call;
  await f.json('endCall', { callID: first.id }, bedside.credential);
  const second = (await f.json('startCall', { targetID: family.state.me.id, mode: 'voice', kind: 'call' }, bedside.credential)).state.call;
  assert.deepEqual((await f.history(bedside.credential)).map(c => c.id), [second.id]);
  await Promise.all(later.map(task => task()));
  assert.deepEqual((await f.history(bedside.credential)).map(c => c.id), [second.id, first.id]);
});

test('call history needs caregiver access and the PIN', async () => {
  const f = fixture(), { bedside, family } = await f.setup();
  const call = (await f.json('startCall', { targetID: family.state.me.id, mode: 'voice', kind: 'call' }, bedside.credential)).state.call;
  assert.equal((await f.send('callHistory', {}, bedside.credential)).status, 403, 'the bedside needs its PIN');
  assert.equal((await f.send('callHistory', {}, family.credential, pin)).status, 403, 'family devices need caregiver approval');
  await f.json('setCaregiver', { memberID: family.state.me.id, enabled: true }, bedside.credential, pin);
  assert.equal((await f.send('callHistory', {}, family.credential)).status, 403, 'a caregiver phone needs the PIN');
  assert.deepEqual((await f.history(family.credential)).map(c => c.id), [call.id]);
});

test('a call that has run out reads as missed before anyone checks in', async () => {
  const f = fixture(), { bedside, family } = await f.setup();
  const first = (await f.json('startCall', { targetID: family.state.me.id, mode: 'voice', kind: 'call', waitSeconds: 20 }, bedside.credential)).state.call;
  f.advance(51);
  assert.deepEqual((await f.history(bedside.credential)).map(c => [c.id, c.outcome]), [[first.id, 'missed']]);
});

test('calls keep the name they started with, though the person is renamed or removed before the next call', async () => {
  const f = fixture(), { bedside, family } = await f.setup();
  const ethan = family.state.me.id;
  const david = await f.json('claimInvite', { code: (await f.json('createInvite', { name: 'David', permissions: { audio: true, video: true } }, bedside.credential, pin)).code });
  await f.json('setMemberOverride', { memberID: ethan, name: 'Son' }, bedside.credential, pin);
  // Mom calls Ethan, and the caregiver renames him while it rings.
  const first = (await f.json('startCall', { targetID: ethan, mode: 'voice', kind: 'call' }, bedside.credential)).state.call;
  assert.equal(first.peerName, undefined, 'devices are sent names their own way');
  await f.json('setMemberOverride', { memberID: ethan, name: 'Ethan T' }, bedside.credential, pin);
  assert.deepEqual((await f.history(bedside.credential)).map(c => c.name), ['Son']);
  await f.json('endCall', { callID: first.id }, bedside.credential);
  // Removing Ethan clears the names he went by. Mom's next call is what saves his to history.
  await f.json('revoke', { memberID: ethan }, bedside.credential, pin);
  f.advance(5); await f.talk(0, bedside, david);
  const second = (await f.json('startCall', { targetID: david.state.me.id, mode: 'voice', kind: 'call' }, bedside.credential)).state.call;
  assert.deepEqual((await f.history(bedside.credential)).map(c => [c.id, c.name]), [[second.id, 'David'], [first.id, 'Son']]);
});

test('a Porch call that could not reach the family phone shows as unavailable', async () => {
  const f = fixture({ sendPush: async () => ({ delivered: false }) }), { bedside, family } = await f.setup();
  await f.json('registerVoIP', { token: 'ab'.repeat(32), environment: 'production' }, family.credential);
  await f.json('poll', { available: false }, family.credential);
  assert.equal((await f.send('startCall', { targetID: family.state.me.id, mode: 'voice', kind: 'call' }, bedside.credential)).status, 409);
  const calls = await f.history(bedside.credential), [call] = calls;
  assert.equal(call.outcome, 'unavailable'); assert.equal(call.direction, 'outgoing');
  assert.ok(!JSON.stringify(calls).includes('abababab'), 'push tokens never reach history');
});

test('phone calls in, and the bedside dialing a phone, are in the history', async () => {
  const f = fixture(), { bedside } = await f.setup();
  const householdID = bedside.state.householdID;
  await f.store.create('phone-number:+14155550100', JSON.stringify({ householdID, bedsideID: bedside.state.me.id, trunkID: 'ST_inbound' }));
  await f.json('setPhoneDropIn', { number: '+14155550200', name: 'Aunt May', enabled: true }, bedside.credential, pin);
  const webhook = async event => {
    const body = JSON.stringify(event), token = new AccessToken(env.LIVEKIT_API_KEY, env.LIVEKIT_API_SECRET, { ttl: '1m' });
    token.sha256 = createHash('sha256').update(body).digest('base64');
    const response = await handleInboundWebhook(new Request('https://porch.example/api/calls/inbound/webhook', { method: 'POST', headers: { Authorization: await token.toJwt() }, body }), f.dependencies);
    assert.equal(response.status, 200);
  };
  const ring = async caller => {
    const room = { sid: `RM_${randomUUID()}`, name: `${inboundRoomPrefix}${randomUUID()}` };
    const participant = new ParticipantInfo({ sid: `PA_${randomUUID()}`, identity: `sip_${randomUUID()}`, kind: 3,
      attributes: { 'sip.trunkID': 'ST_inbound', 'sip.trunkPhoneNumber': '+14155550100', 'sip.phoneNumber': caller, 'sip.callStatus': 'ringing' } });
    f.participants.set(room.name, participant);
    await webhook({ id: randomUUID(), createdAt: f.now(), event: 'participant_joined', room, participant: participant.toJson() });
    return room;
  };
  // Aunt May calls and hangs up before Mom answers; then an unknown number calls.
  const first = await ring('+14155550200');
  f.participants.delete(first.name); f.advance(10);
  await f.json('poll', { available: true }, bedside.credential);
  // Renaming her approved number afterwards doesn't rename her call.
  await f.json('setPhoneDropIn', { number: '+14155550200', name: 'May Lee', enabled: true }, bedside.credential, pin);
  await ring('+14155550999');

  // Mom's Porch calls a contact's regular phone.
  const phone = { joined: true, attributes: {} };
  const services = () => ({
    rooms: { async getParticipant() { if (!phone.joined) throw Object.assign(Error('gone'), { code: 'not_found' }); return { attributes: phone.attributes }; },
      async updateParticipant(_room, _identity, options) { Object.assign(phone.attributes, options.attributes); }, async deleteRoom() { phone.joined = false; } },
    sip: { async createSipParticipant() { return {}; } },
  });
  const phoneDependencies = { now: f.now, store: f.store, services,
    authorize: async () => ({ apiKey: env.LIVEKIT_API_KEY, apiSecret: env.LIVEKIT_API_SECRET, serverUrl: env.LIVEKIT_URL, householdID }) };
  const phoneRequest = body => new Request('https://porch.example/api/calls/phone', { method: 'POST', body: JSON.stringify(body) });
  f.advance(30);
  const prepared = await (await handlePhoneCall(phoneRequest({ phoneNumber: '+14155550123', name: 'David' }), 'prepare', phoneDependencies)).json();
  assert.equal((await handlePhoneCall(phoneRequest({ controlToken: prepared.controlToken }), 'start', phoneDependencies)).status, 200);

  const calls = await f.history(bedside.credential);
  assert.deepEqual(calls.map(c => [c.direction, c.via, c.name, c.number, c.outcome]), [
    ['outgoing', 'phone', 'David', '+14155550123', 'dialed'],
    ['incoming', 'phone', '+14155550999', '+14155550999', 'ringing'],
    ['incoming', 'phone', 'Aunt May', '+14155550200', 'missed'],
  ]);
  // Without a household, such as a legacy shared-code iPad, nothing is recorded and the call still starts.
  const legacy = { ...phoneDependencies, authorize: async () => ({ apiKey: env.LIVEKIT_API_KEY, apiSecret: env.LIVEKIT_API_SECRET, serverUrl: env.LIVEKIT_URL }) };
  phone.joined = true; phone.attributes = {};
  const again = await (await handlePhoneCall(phoneRequest({ phoneNumber: '+14155550123', name: 'David' }), 'prepare', legacy)).json();
  assert.equal((await handlePhoneCall(phoneRequest({ controlToken: again.controlToken }), 'start', legacy)).status, 200);
  assert.equal((await f.history(bedside.credential)).length, 3);
});

// The bedside dialing regular phones through handlePhoneCall, as its app does.
function phoneDialer(f, householdID, fromNumber = '+14155550100') {
  const rooms = new Map();
  const services = () => ({
    rooms: { async getParticipant(room) { const p = rooms.get(room); if (!p) throw Object.assign(Error('gone'), { code: 'not_found' }); return p; },
      async updateParticipant(room, _identity, options) { Object.assign(rooms.get(room).attributes, options.attributes); }, async deleteRoom(room) { rooms.delete(room); } },
    sip: { async createSipParticipant() { return {}; } },
  });
  const dependencies = { now: f.now, store: f.store, services,
    authorize: async () => ({ apiKey: env.LIVEKIT_API_KEY, apiSecret: env.LIVEKIT_API_SECRET, serverUrl: env.LIVEKIT_URL, householdID, ...(fromNumber ? { fromNumber } : {}) }) };
  const request = body => new Request('https://porch.example/api/calls/phone', { method: 'POST', body: JSON.stringify(body) });
  return async (phoneNumber, name) => {
    const prepared = await (await handlePhoneCall(request({ phoneNumber, name }), 'prepare', dependencies)).json();
    rooms.set(prepared.room, { attributes: {} });
    assert.equal((await handlePhoneCall(request({ controlToken: prepared.controlToken }), 'start', dependencies)).status, 200);
    return f.now();
  };
}

test("the bedside's calls to a phone say how they went once the phone company has them", async () => {
  process.env.PORCH_PHONE_NUMBERS = '+14155550123,+14155550200,+14155550300,+14155550400';
  // Twilio's records of calls from Mom's Porch number, as the lookup gives them: when each was dialed, and how it went.
  const records = new Map(), lookups = [];
  let failing = false;
  const lookup = async (from, to, start, end) => {
    assert.equal(from, '+14155550100');
    lookups.push(to);
    if (failing) throw Error('Twilio is down');
    return { records: (records.get(to) ?? []).filter(r => r.createdAt >= start - 86400 && r.createdAt <= end + 86400), complete: true };
  };
  const f = fixture({ phoneCallRecords: () => lookup }), { bedside } = await f.setup();
  const dial = phoneDialer(f, bedside.state.householdID);
  const record = (number, entry) => records.set(number, [...(records.get(number) ?? []), entry]);

  // Mom calls David and they talk for 2 min 15 s after 30 s of ringing; Twilio notes the call a second after Porch dials.
  const talked = await dial('+14155550123', 'David');
  record('+14155550123', { createdAt: talked + 1, status: 'completed', startedAt: talked + 31, endedAt: talked + 166 });
  // She calls again later and nobody answers.
  f.advance(600); const unanswered = await dial('+14155550123', 'David');
  record('+14155550123', { createdAt: unanswered + 1, status: 'no-answer', startedAt: unanswered + 1, endedAt: unanswered + 46 });
  // Aunt May's number doesn't go through.
  f.advance(120); const failed = await dial('+14155550200', 'Aunt May');
  record('+14155550200', { createdAt: failed, status: 'failed', startedAt: failed, endedAt: failed + 1 });
  // Twilio never hears of one call to Bob, and Mom is on the phone with Sue right now.
  f.advance(60); await dial('+14155550300', 'Bob');
  f.advance(60); const now = await dial('+14155550400', 'Sue');
  record('+14155550400', { createdAt: now + 2, status: 'in-progress', startedAt: now + 20 });
  f.advance(30);

  const outcomes = calls => calls.map(c => [c.name, c.outcome, c.answeredAt, c.endedAt, c.reached]);
  assert.deepEqual(outcomes(await f.history(bedside.credential)), [
    ['Sue', 'dialed', undefined, undefined, undefined],
    ['Bob', 'dialed', undefined, undefined, undefined],
    ['Aunt May', 'missed', undefined, failed + 1, false],
    ['David', 'missed', undefined, unanswered + 46, undefined],
    ['David', 'answered', talked + 31, talked + 166, undefined],
  ]);
  assert.deepEqual(lookups.toSorted(), ['+14155550123', '+14155550200', '+14155550300', '+14155550400'], 'one lookup for each number');

  // Settled calls are saved, so only the ones still open are asked about again.
  lookups.length = 0;
  records.set('+14155550400', [{ createdAt: now + 2, status: 'completed', startedAt: now + 20, endedAt: now + 80 }]);
  const later = await f.history(bedside.credential);
  assert.deepEqual(lookups.toSorted(), ['+14155550300', '+14155550400']);
  assert.deepEqual(outcomes(later).slice(0, 2), [['Sue', 'answered', now + 20, now + 80, undefined], ['Bob', 'dialed', undefined, undefined, undefined]]);

  // Ten minutes on, Twilio still has no record of Bob's call, so Porch stops asking about it.
  f.advance(600); lookups.length = 0;
  assert.equal((await f.history(bedside.credential))[1].unrecorded, true);
  assert.deepEqual(lookups, ['+14155550300']);
  lookups.length = 0; await f.history(bedside.credential);
  assert.deepEqual(lookups, [], 'nothing left to ask about');

  // A lookup that fails leaves the call as it was, and the history still loads.
  f.advance(60); const offline = await dial('+14155550123', 'David');
  record('+14155550123', { createdAt: offline + 1, status: 'completed', startedAt: offline + 10, endedAt: offline + 70 });
  failing = true;
  assert.equal((await f.history(bedside.credential))[0].outcome, 'dialed');
  failing = false;
  assert.deepEqual(outcomes(await f.history(bedside.credential)).slice(0, 1), [['David', 'answered', offline + 10, offline + 70, undefined]]);
});

test("a call to a phone is matched with its own household's record dialed closest to it", async () => {
  process.env.PORCH_PHONE_NUMBERS = '+14155550123';
  // Twilio's records by caller ID: Mom's Porch number, and another household's.
  const records = { '+14155550100': [], '+14155550900': [] };
  const f = fixture({ phoneCallRecords: () => async from => ({ records: records[from] ?? [], complete: true }) }), { bedside } = await f.setup();
  const dial = phoneDialer(f, bedside.state.householdID);
  // Mom calls David twice in a row, and Twilio has no record of the first. Another household called him a minute
  // before, and again at the very moment Mom called the second time.
  const first = await dial('+14155550123', 'David');
  f.advance(15); const second = await dial('+14155550123', 'David');
  records['+14155550100'].push({ createdAt: second + 1, status: 'completed', startedAt: second + 5, endedAt: second + 65 });
  records['+14155550900'].push({ createdAt: first - 60, status: 'completed', startedAt: first - 50, endedAt: first - 10 },
    { createdAt: second, status: 'no-answer', startedAt: second, endedAt: second + 45 });
  f.advance(30);
  const [latest, earlier] = await f.history(bedside.credential);
  assert.deepEqual([latest.outcome, latest.callerID, latest.answeredAt, latest.endedAt], ['answered', '+14155550100', second + 5, second + 65]);
  assert.equal(earlier.outcome, 'dialed', "neither the second call's record nor the other household's is the first one's");
});

test("a record exactly between two calls is saved on only the earlier one", async () => {
  process.env.PORCH_PHONE_NUMBERS = '+14155550123';
  const records = [];
  const f = fixture({ phoneCallRecords: () => async () => ({ records, complete: true }) }), { bedside } = await f.setup();
  const dial = phoneDialer(f, bedside.state.householdID);
  // Twilio notes a call a second after Porch dials it. Two seconds apart, that first record is just as close to the next call.
  const first = await dial('+14155550123', 'David');
  f.advance(2); const second = await dial('+14155550123', 'David');
  records.push({ createdAt: first + 1, status: 'completed', startedAt: first + 8, endedAt: first + 68 });
  f.advance(30);
  let [latest, earlier] = await f.history(bedside.credential);
  assert.deepEqual([earlier.outcome, earlier.answeredAt, earlier.endedAt], ['answered', first + 8, first + 68]);
  assert.equal(latest.outcome, 'dialed', 'the later call does not take a record that is just as close to the earlier one');
  // The saved call still owns that record, so the next read doesn't give it to the call that is still open.
  [latest, earlier] = await f.history(bedside.credential);
  assert.equal(latest.outcome, 'dialed');
  assert.equal(earlier.outcome, 'answered');
  records.push({ createdAt: second + 1, status: 'no-answer', startedAt: second + 1, endedAt: second + 40 });
  [latest, earlier] = await f.history(bedside.credential);
  assert.deepEqual([latest.outcome, latest.endedAt, latest.answeredAt], ['missed', second + 40, undefined]);
  assert.deepEqual([earlier.outcome, earlier.answeredAt], ['answered', first + 8]);
});

test('a call to a phone saved without its caller ID goes by the Porch number the household has', async () => {
  process.env.PORCH_PHONE_NUMBERS = '+14155550123';
  const asked = [];
  const f = fixture({ phoneCallRecords: () => async (from, to) => { asked.push(from); return { records: [{ createdAt: dialed + 1, status: 'completed', startedAt: dialed + 9, endedAt: dialed + 99 }], complete: true }; } });
  const { bedside } = await f.setup();
  // Dialed with the trunk's own caller ID, as before calls kept theirs or a household had its own number.
  const dialed = await phoneDialer(f, bedside.state.householdID, null)('+14155550123', 'David');
  f.advance(30);
  assert.equal((await f.history(bedside.credential))[0].outcome, 'dialed', "the trunk's caller ID isn't the household's own");
  assert.deepEqual(asked, []);
  const key = `house:${bedside.state.householdID}`;
  await f.store.compareAndSet(key, await f.store.get(key), JSON.stringify({ ...JSON.parse(await f.store.get(key)), porchNumber: { number: '+14155550100', assignedAt: dialed - 60 } }), 0);
  const [call] = await f.history(bedside.credential);
  assert.deepEqual([call.outcome, call.answeredAt, call.endedAt, asked], ['answered', dialed + 9, dialed + 99, ['+14155550100']]);
});

test("Twilio's records of Porch's calls to a phone", async () => {
  const requests = [];
  const fetcher = async (url, options) => {
    requests.push({ url: new URL(url), options });
    return Response.json({ calls: [
      { direction: 'trunking-terminating', status: 'completed', date_created: 'Sun, 29 Nov 2026 23:50:27 +0000', start_time: 'Sun, 29 Nov 2026 23:50:59 +0000', end_time: 'Sun, 29 Nov 2026 23:53:13 +0000' },
      { direction: 'trunking-terminating', status: 'ringing', date_created: 'Sun, 29 Nov 2026 23:55:00 +0000', start_time: null, end_time: null },
      // The same number calling a Porch number isn't one of Porch's calls out.
      { direction: 'inbound', status: 'completed', date_created: 'Sun, 29 Nov 2026 23:40:00 +0000', start_time: 'Sun, 29 Nov 2026 23:40:00 +0000', end_time: 'Sun, 29 Nov 2026 23:41:00 +0000' },
    ] });
  };
  const sid = `AC${'0'.repeat(32)}`, at = Date.parse('2026-11-29T23:50:26Z') / 1000;
  const found = await twilioPhoneCalls(sid, 'token-not-real', fetcher)('+14155550100', '+14155550123', at, at + 600);
  assert.deepEqual(found, { records: [
    { createdAt: at + 1, status: 'completed', startedAt: at + 33, endedAt: at + 167 },
    { createdAt: Date.parse('2026-11-29T23:55:00Z') / 1000, status: 'ringing' },
  ], complete: true });
  const [{ url, options }] = requests;
  assert.equal(url.origin + url.pathname, `https://api.twilio.com/2010-04-01/Accounts/${sid}/Calls.json`);
  assert.deepEqual(Object.fromEntries(url.searchParams), { From: '+14155550100', To: '+14155550123', 'StartTime>': '2026-11-28', 'StartTime<': '2026-12-01', PageSize: '1000' });
  assert.equal(options.headers.authorization, `Basic ${Buffer.from(`${sid}:token-not-real`).toString('base64')}`);
  await assert.rejects(twilioPhoneCalls(sid, 'token-not-real', async () => new Response('{"message":"+14155550123 not found"}', { status: 404 }))('+14155550100', '+14155550123', at, at),
    error => error.message === 'Twilio call lookup failed (404).');
});

test("Twilio's records come a page at a time, and a call not on the pages read isn't taken as unrecorded", async () => {
  const sid = `AC${'0'.repeat(32)}`, list = `/2010-04-01/Accounts/${sid}/Calls.json`, at = Date.parse('2026-11-29T23:50:26Z') / 1000;
  const call = n => ({ direction: 'trunking-terminating', status: 'completed', date_created: new Date((at + n) * 1000).toUTCString(),
    start_time: new Date((at + n + 5) * 1000).toUTCString(), end_time: new Date((at + n + 65) * 1000).toUTCString() });
  const read = async next => {
    const fetched = [];
    const found = await twilioPhoneCalls(sid, 'token-not-real', async url => {
      fetched.push(new URL(url).searchParams.get('Page') ?? '0');
      const page = Number(new URL(url).searchParams.get('Page') ?? 0);
      return Response.json({ calls: [call(page)], next_page_uri: next(page) });
    })('+14155550100', '+14155550123', at, at);
    return { fetched, created: found.records.map(r => r.createdAt - at), complete: found.complete };
  };
  assert.deepEqual(await read(page => page < 1 ? `${list}?Page=${page + 1}&PageToken=PA${page}` : null), { fetched: ['0', '1'], created: [0, 1], complete: true });
  assert.deepEqual(await read(page => `${list}?Page=${page + 1}&PageToken=PA${page}`), { fetched: ['0', '1', '2', '3'], created: [0, 1, 2, 3], complete: false }, 'a few pages at most');
  assert.deepEqual(await read(() => '/2010-04-01/Accounts/ACother/Calls.json?Page=1'), { fetched: ['0'], created: [0], complete: false }, "never another list's page");

  // With only some of the records, an old call missing from them stays open rather than unrecorded.
  process.env.PORCH_PHONE_NUMBERS = '+14155550123';
  let complete = false;
  const f = fixture({ phoneCallRecords: () => async () => ({ records: [], complete }) }), { bedside } = await f.setup();
  await phoneDialer(f, bedside.state.householdID)('+14155550123', 'David');
  f.advance(3600);
  assert.equal((await f.history(bedside.credential))[0].unrecorded, undefined);
  complete = true;
  assert.equal((await f.history(bedside.credential))[0].unrecorded, true);
});

test('history keeps the newest calls for 90 days', async () => {
  const f = fixture(), { bedside, family } = await f.setup();
  const ids = [];
  for (let n = 0; n < callLogLimits.entries + 5; n++) {
    f.advance(60); await f.talk(0, bedside, family);
    const call = (await f.json('startCall', { targetID: family.state.me.id, mode: 'voice', kind: 'call' }, bedside.credential)).state.call;
    await f.json('endCall', { callID: call.id }, bedside.credential);
    ids.push(call.id);
  }
  assert.equal(f.store.lifetimes.get(`call-log:${bedside.state.householdID}`), callLogLimits.keepSeconds, 'storage deletes it 90 days after the newest call');
  const calls = await f.history(bedside.credential);
  assert.equal(calls.length, callLogLimits.entries);
  assert.deepEqual(calls.map(c => c.id), ids.slice(-callLogLimits.entries).reverse());
  f.advance(callLogLimits.keepSeconds);
  assert.deepEqual(await f.history(bedside.credential), []);
});

test('reading history deletes calls past 90 days instead of only hiding them', async () => {
  const f = fixture(), { bedside, family } = await f.setup();
  const key = `call-log:${bedside.state.householdID}`;
  const call = async () => {
    await f.talk(0, bedside, family);
    const started = (await f.json('startCall', { targetID: family.state.me.id, mode: 'voice', kind: 'call' }, bedside.credential)).state.call;
    await f.json('endCall', { callID: started.id }, bedside.credential);
    return started;
  };
  const old = await call();
  f.advance(10 * 86400); const recent = await call();
  f.advance(60); const latest = await call();
  assert.deepEqual(JSON.parse(f.store.values.get(key)).entries.map(e => e.id), [old.id, recent.id]);
  // The old call passes 90 days with no call since to prune it.
  f.advance(callLogLimits.keepSeconds - 10 * 86400);
  assert.deepEqual((await f.history(bedside.credential)).map(c => c.id), [latest.id, recent.id]);
  assert.deepEqual(JSON.parse(f.store.values.get(key)).entries.map(e => e.id), [recent.id]);
  assert.equal(f.store.lifetimes.get(key), recent.createdAt + callLogLimits.keepSeconds - f.now(), 'kept only until the newest saved call is 90 days old');
  f.advance(10 * 86400);
  assert.deepEqual((await f.history(bedside.credential)).map(c => c.id), []);
  assert.deepEqual(JSON.parse(f.store.values.get(key)).entries, []);
  assert.equal(f.store.lifetimes.get(key), 1, 'an emptied history is deleted at once');
});
