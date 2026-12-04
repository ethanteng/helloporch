import { deliveryUnavailable, displayName, FamilyError, phoneDropIn, type Call, type Household } from "./household.ts";
import type { FamilyStore } from "./store.ts";

/** One call to or from the bedside, as caregivers see it in Call history. The name and number are kept as Porch
 * showed them at the time, so a removed family member's calls still read the same.
 * `direction` is the bedside's: `incoming` rang the bedside, `outgoing` was placed from it.
 * `via`: the Porch app, or a regular phone — someone calling the household's Porch number, or the bedside calling a
 * phone, including phone fallback. The bedside's calls to a phone are saved as `dialed`, because the server doesn't
 * see them answered. Reading the history asks the phone company how each went once it's over (`settlePhoneCalls`).
 * `endedAt`: when the bedside's part of the call ended, which is earlier than the call itself when it went on without
 * it. Calls from before this was recorded have none. For a call to a phone, it's when that phone's line ended.
 * `reached`, on the bedside's unanswered Porch calls: whether the family phone showed the call. Its app reports that
 * once iOS has put the call on screen, so false means it never got there, not that it rang unheard. On a call to a
 * phone, false means the phone company couldn't put it through.
 * `callerID`, on the bedside's calls to a phone: the household's Porch number it went out from. It tells the phone
 * company's record of the call from another household's call to the same phone at the same time.
 * `unrecorded`, on a call to a phone still `dialed`: the phone company had no record of it, so Porch stopped asking.
 * `forwardedTo`: a call to the bedside that rang this family member instead while it was away (away.ts). */
export type CallLogEntry = { id: string; direction: "incoming" | "outgoing"; via: "porch" | "phone"; name: string; memberID?: string; number?: string;
  mode: "voice" | "video"; dropIn?: boolean; startedAt: number; answeredAt?: number; endedAt?: number;
  outcome: "answered" | "missed" | "declined" | "unavailable" | "dialed" | "ringing" | "ongoing"; reached?: boolean; callerID?: string; unrecorded?: true;
  forwardedTo?: string };

/** The phone company's record of one call Porch placed to a phone, as Twilio keeps it: when it was dialed (`createdAt`),
 * how it went (`status`), and when the line started and ended. For a `completed` call, it started when the phone
 * answered; an unanswered one starts as it's dialed. */
export type PhoneCallRecord = { createdAt: number; status: string; startedAt?: number; endedAt?: number };
/** The records of Porch's calls from the caller ID `from` to `to`, dialed between `start` and `end` (seconds), and maybe
 * others around then. `complete`: these are all of them, so a call that isn't among them has no record. */
export type PhoneCallRecords = (from: string, to: string, start: number, end: number) => Promise<{ records: PhoneCallRecord[]; complete: boolean }>;

// https://www.twilio.com/docs/voice/api/call-resource#read-multiple-call-resources
export function twilioPhoneCalls(accountSID: string, authToken: string, fetcher: typeof fetch = fetch): PhoneCallRecords {
  const authorization = `Basic ${Buffer.from(`${accountSID}:${authToken}`).toString("base64")}`;
  const day = (at: number) => new Date(at * 1000).toISOString().slice(0, 10);
  const time = (value: unknown) => typeof value === "string" && value ? Math.floor(Date.parse(value) / 1000) : NaN;
  const list = `/2010-04-01/Accounts/${accountSID}/Calls.json`;
  return async (from, to, start, end) => {
    // Twilio filters by the UTC day a call started, so a day either side takes in every call in the range.
    let page: string | undefined = `${list}?${new URLSearchParams({ From: from, To: to, "StartTime>": day(start - 86400), "StartTime<": day(end + 86400), PageSize: "1000" })}`;
    const records: PhoneCallRecord[] = [];
    let more = false;
    // Newest first, a page at a time. A few pages is far more calls to one phone than a bedside makes in that time.
    for (let pages = 0; page !== undefined && pages < phoneCallPages; pages++) {
      const response = await fetcher(`https://api.twilio.com${page}`, { headers: { authorization }, redirect: "error", signal: AbortSignal.timeout(4_000) });
      // Twilio's error text can include the number, so only the status is kept.
      if (!response.ok) throw new Error(`Twilio call lookup failed (${response.status}).`);
      const { calls, next_page_uri: next } = await response.json() as { calls?: unknown; next_page_uri?: unknown };
      for (const call of Array.isArray(calls) ? calls as Record<string, unknown>[] : []) {
        const createdAt = time(call.date_created), startedAt = time(call.start_time), endedAt = time(call.end_time);
        // Only Porch's own calls out through its SIP trunk; the number ringing another household's Porch isn't one.
        if (call.direction !== "trunking-terminating" || typeof call.status !== "string" || !Number.isFinite(createdAt)) continue;
        records.push({ createdAt, status: call.status, ...(Number.isFinite(startedAt) ? { startedAt } : {}), ...(Number.isFinite(endedAt) ? { endedAt } : {}) });
      }
      // Only ever the same list's next page.
      const nextPage = typeof next === "string" && next !== "" ? next : undefined;
      more = nextPage !== undefined;
      page = nextPage?.startsWith(`${list}?`) ? nextPage : undefined;
    }
    return { records, complete: !more };
  };
}

const phoneCallPages = 4;

/** Twilio's records of Porch's calls to phones, or nothing without its credentials. */
export function phoneCallRecords(): PhoneCallRecords | undefined {
  const { TWILIO_ACCOUNT_SID: accountSID, TWILIO_AUTH_TOKEN: authToken } = process.env;
  return accountSID && /^AC[0-9a-f]{32}$/.test(accountSID) && authToken ? twilioPhoneCalls(accountSID, authToken) : undefined;
}

// Twilio notes a call within a few seconds of Porch dialing it. A call it still has no record of ten minutes on never
// reached it, so Porch stops asking about that one.
const dialWindow = { before: 10, after: 60 }, recordedWithin = 600;
// Lookups in one read, one for each caller ID and number, newest calls first, so a long backlog never holds up the list for long.
const lookupsPerRead = 6;

/** How the bedside's calls to a phone in `entries` went, by ID, for those the phone company has settled since they were
 * saved: answered, with when the phone picked up and hung up, or not. Calls still going on aren't in it. A failed
 * lookup leaves its calls as they were, to try again next time; history never fails over it.
 * Only records from the call's caller ID count, so another household's call to the same phone is never taken for it.
 * Calls saved before caller IDs were kept go by the household's Porch number now, `porchNumber`; one that went out
 * from another number then finds no record. Without either, it went out with the trunk's own caller ID, which other
 * households' calls share, so it's left as it is. */
async function settlePhoneCalls(entries: CallLogEntry[], records: PhoneCallRecords, now: number, porchNumber?: string): Promise<Map<string, CallLogEntry>> {
  const from = (e: CallLogEntry) => e.callerID ?? porchNumber, route = (e: CallLogEntry) => `${from(e)} ${e.number}`;
  const phoneCalls = entries.filter(e => e.direction === "outgoing" && e.via === "phone" && e.number !== undefined && from(e) !== undefined);
  const open = phoneCalls.filter(e => e.outcome === "dialed" && !e.unrecorded);
  const routes = [...new Set([...open].sort((a, b) => b.startedAt - a.startedAt).map(route))].slice(0, lookupsPerRead);
  const settled = new Map<string, CallLogEntry>();
  await Promise.all(routes.map(async key => {
    const calls = phoneCalls.filter(e => route(e) === key), waiting = open.filter(e => route(e) === key), times = waiting.map(e => e.startedAt);
    let found: PhoneCallRecord[], complete: boolean;
    try { ({ records: found, complete } = await records(from(waiting[0])!, waiting[0].number!, Math.min(...times), Math.max(...times))); }
    catch { return; }
    const near = (record: PhoneCallRecord, entry: CallLogEntry) => Math.abs(record.createdAt - entry.startedAt);
    // One record belongs to one call: the one it was dialed closest to. An equal gap goes to the earlier call, which
    // still owns it after that call is settled, so a later read can't save the same record on the next call too.
    const owns = (record: PhoneCallRecord, entry: CallLogEntry) => calls.every(other => {
      if (other.id === entry.id) return true;
      const mine = near(record, entry), theirs = near(record, other);
      if (mine !== theirs) return mine < theirs;
      if (entry.startedAt !== other.startedAt) return entry.startedAt < other.startedAt;
      return entry.id < other.id;
    });
    for (const entry of waiting) {
      const record = found.filter(r => r.createdAt >= entry.startedAt - dialWindow.before && r.createdAt <= entry.startedAt + dialWindow.after && owns(r, entry))
        .sort((a, b) => near(a, entry) - near(b, entry) || a.createdAt - b.createdAt)[0];
      // Without every record in the range, one missing from it may only be on a page not read.
      const result = record ? settledCall(entry, record) : complete && entry.startedAt + recordedWithin < now ? { ...entry, unrecorded: true as const } : undefined;
      if (result) settled.set(entry.id, result);
    }
  }));
  return settled;
}

function settledCall(entry: CallLogEntry, { status, startedAt, endedAt }: PhoneCallRecord): CallLogEntry | undefined {
  const ended = endedAt !== undefined ? { endedAt } : {};
  if (status === "completed" && startedAt !== undefined) return { ...entry, outcome: "answered", answeredAt: startedAt, ...ended };
  // Mom hanging up before they answer cancels it, as Twilio puts it.
  if (status === "no-answer" || status === "busy" || status === "canceled") return { ...entry, outcome: "missed", ...ended };
  if (status === "failed") return { ...entry, outcome: "missed", reached: false, ...ended };
  // Still dialing, ringing or going on.
  return undefined;
}

/** The household's newest calls, for 90 days. */
export const callLogLimits = { entries: 100, keepSeconds: 90 * 86400 };
const logKey = (householdID: string) => `call-log:${householdID}`;
type CallLog = { entries: CallLogEntry[] };

/** How `call` reads in Call history, or nothing for a call the bedside wasn't on. A call to the bedside that rang a family
 * member instead while it was away reads as the bedside's, forwarded to them. */
export function callLogEntry(house: Household, call: Call): CallLogEntry | undefined {
  const bedside = call.forwarded !== undefined ? house.members.find(m => m.role === "bedside" && !m.revoked) ?? house.members.find(m => m.role === "bedside")
    : house.members.find(m => m.role === "bedside" && [call.from, call.to].includes(m.id));
  if (!bedside) return undefined;
  const outgoing = call.forwarded === undefined && call.from === bedside.id;
  const member = call.phone ? undefined : house.members.find(m => m.id === (outgoing ? call.to : call.from));
  const number = call.phone?.callerNumber;
  // The name the call started with. Calls from before it was kept are named as Porch names them now.
  const name = call.peerName ?? (member ? displayName(member) : phoneDropIn(house, number)?.name ?? number ?? (call.phone ? "Unknown caller" : "Family"));
  // The bedside's part of a call that went on without it, such as Ethan and David talking after Mom hung up.
  const left = call.left?.[bedside.id];
  const endedAt = left !== undefined && (call.endedAt === undefined || left < call.endedAt) ? left : call.endedAt;
  const outcome: CallLogEntry["outcome"] = call.acceptedAt !== undefined ? (call.state === "ended" || left !== undefined ? "answered" : "ongoing")
    : call.state !== "ended" ? "ringing"
    : call.reason === deliveryUnavailable ? "unavailable"
    : call.endedBy === call.to ? "declined" : "missed";
  return { id: call.id, direction: outgoing ? "outgoing" : "incoming", via: call.phone ? "phone" : "porch", name,
    ...(member ? { memberID: member.id } : {}), ...(number ? { number } : {}), mode: call.mode, ...(call.kind === "dropIn" ? { dropIn: true } : {}),
    startedAt: call.createdAt, ...(call.acceptedAt !== undefined ? { answeredAt: call.acceptedAt } : {}),
    ...(endedAt !== undefined && outcome !== "ringing" && outcome !== "ongoing" ? { endedAt } : {}), outcome,
    ...(outgoing && outcome === "missed" ? { reached: call.receivedAt !== undefined } : {}),
    ...(call.forwarded !== undefined ? { forwardedTo: call.forwarded } : {}) };
}

/** Adds a finished call to the household's history. Each call is recorded once; the oldest drop off. The whole
 * history expires 90 days after the newest call is added, so a household that stops calling keeps nothing longer. */
export async function recordCall(store: FamilyStore, householdID: string, entry: CallLogEntry, now: number) {
  const key = logKey(householdID);
  for (let attempt = 0; attempt < 12; attempt++) {
    const raw = await store.get(key);
    const log: CallLog = raw ? JSON.parse(raw) : { entries: [] };
    if (log.entries.some(e => e.id === entry.id)) return;
    const entries = [...log.entries.filter(e => e.startedAt + callLogLimits.keepSeconds > now), entry].slice(-callLogLimits.entries);
    const next = JSON.stringify({ entries });
    if (raw === null ? await store.create(key, next, callLogLimits.keepSeconds) : await store.compareAndSet(key, raw, next, callLogLimits.keepSeconds)) return;
  }
  throw new FamilyError("Porch is busy. Please try again.", 409);
}
/** Saves `entry` without holding up the call it rides on: once the device has its answer when `afterResponse`
 * (Next's `after`) is given, otherwise right away. A failed save is dropped; history never fails a call. */
export async function recordCallAfter(store: FamilyStore, householdID: string, entry: CallLogEntry, now: number,
  afterResponse?: (task: () => Promise<unknown>) => void) {
  const save = () => recordCall(store, householdID, entry, now).catch(() => undefined);
  if (afterResponse) afterResponse(save); else await save();
}

/** The household's calls within the last 90 days, without changing anything: the saved ones oldest first, then the current
 * or most recent call if it isn't saved yet. `full`: the history holds as many calls as it keeps, so older ones may have
 * dropped off. */
export async function savedCalls(store: FamilyStore, house: Household, now: number): Promise<{ entries: CallLogEntry[]; full: boolean }> {
  const raw = await store.get(logKey(house.id));
  const saved: CallLogEntry[] = raw ? (JSON.parse(raw) as CallLog).entries : [];
  const current = house.call ? callLogEntry(house, house.call) : undefined;
  const entries = [...saved.filter(e => e.id !== current?.id), ...(current ? [current] : [])].filter(e => e.startedAt + callLogLimits.keepSeconds > now);
  return { entries, full: saved.length >= callLogLimits.entries };
}

/** The household's calls, newest first. The current or most recent call is still in the household itself, and is
 * recorded once the next call replaces it. Reading deletes calls past 90 days rather than only hiding them, and the
 * rest is kept only until its newest call is 90 days old. With `records`, it also saves how the bedside's calls to a
 * phone went, as the phone company has them. */
export async function callHistory(store: FamilyStore, house: Household, now: number, records?: PhoneCallRecords): Promise<CallLogEntry[]> {
  const key = logKey(house.id), raw = await store.get(key);
  const saved: CallLogEntry[] = raw ? (JSON.parse(raw) as CallLog).entries : [];
  const kept = saved.filter(e => e.startedAt + callLogLimits.keepSeconds > now);
  const settled = records ? await settlePhoneCalls(kept, records, now, house.porchNumber?.number) : new Map<string, CallLogEntry>();
  const entries = kept.map(e => settled.get(e.id) ?? e);
  if (raw !== null && (kept.length < saved.length || settled.size > 0)) {
    const newest = Math.max(now - callLogLimits.keepSeconds, ...entries.map(e => e.startedAt));
    // A save that loses to a call being recorded is fine: recording prunes too, and the next read settles the calls
    // again. Neither fails the read.
    await store.compareAndSet(key, raw, JSON.stringify({ entries }), Math.max(1, newest + callLogLimits.keepSeconds - now)).catch(() => false);
  }
  const current = house.call ? callLogEntry(house, house.call) : undefined;
  // Newest first, so calls that started in the same second keep the order they were made in.
  return [...(current ? [current] : []), ...entries.filter(e => e.id !== current?.id).reverse()]
    .filter(e => e.startedAt + callLogLimits.keepSeconds > now)
    .sort((a, b) => b.startedAt - a.startedAt).slice(0, callLogLimits.entries);
}
