import { savedCalls } from "../family/call-log.ts";
import type { Household } from "../family/household.ts";
import type { FamilyStore } from "../family/store.ts";
import { readLedger, voiceUses, type VoiceUse } from "../family/usage-ledger.ts";
import { readHouseholds } from "./porches.ts";
import { assertAdmin, type AdminSession } from "./session.ts";
import type { UsageRange } from "./usage.ts";

// What Porch's paid services cost, for the admin Costs page. Dollars are Twilio's own. Natural voices are ElevenLabs
// characters, against the plan. Minutes come from call history, Twilio's call records and the translator's reports.
// LiveKit and Anthropic bill separately, and aren't read. Counts and money only: never names, numbers, or who called whom.

/** Twilio's charges in the range, in dollars. `other`: what the total has that the rest don't. */
export type TwilioTotals = { total: number; numbers: number; calls: number; texts: number; voicemail: number; other: number };
/** The ElevenLabs plan's characters this billing month, and when they start again. */
export type VoicePlan = { used: number; limit: number; resetsAt?: number };
export type Unavailable = { error: string };
/** One of a Porch's longest calls in the range: when it started, how long it was answered, and how. */
export type LongCall = { at: number; seconds: number; kind: "voice" | "video" | "phone"; translated: boolean };
/** A Porch's use in the range. `app`: answered seconds of calls between Porch apps, by kind. `phone` and `texts`: from
 * Twilio, for a Porch with its own number, while Twilio can be read. `translation`: as the translator reported it.
 * `voices`: natural voice characters made by the server; translation's are in `translation.characters`. */
export type PorchCost = { id: string; app: { voice: number; video: number }; phone?: { seconds: number; price: number }; texts?: { count: number; price: number };
  translation: { seconds: number; sentences: number; characters: number; calls: number }; voices: Record<VoiceUse, number>; longest: LongCall[] };
/** `byPorch`: Twilio's calls and texts were read, so Porches with a number have theirs. `unmatched`: those on no Porch's
 * number, such as calls before a number was recorded. `partial`: Twilio had more than Porch reads at once.
 * `numbersUnlisted`: Twilio's list of numbers couldn't be read, so a Porch set up by hand may be in `unmatched`. */
export type CostsReport = { twilio?: TwilioTotals | Unavailable; plan?: VoicePlan | Unavailable; porches: PorchCost[];
  twilioByPorch?: { unmatched: { seconds: number; price: number }; partial: boolean; numbersUnlisted?: true } | Unavailable };

/** A Twilio call leg. `parent`: the leg that made this one, such as the call to LiveKit for a call to a Porch number. */
export type TwilioCall = { sid: string; parent?: string; from: string; to: string; at: number; seconds: number; price: number };
export type TwilioText = { from: string; to: string; at: number; price: number };
export type CostServices = {
  twilio?: { usage(range: UsageRange): Promise<TwilioTotals>; calls(range: UsageRange): Promise<{ calls: TwilioCall[]; complete: boolean }>;
    texts(range: UsageRange): Promise<{ texts: TwilioText[]; complete: boolean }>;
    /** The account's own phone numbers. */
    numbers?(): Promise<string[]> };
  voices?: { plan(): Promise<VoicePlan> };
};

const utcDay = (seconds: number) => new Date(seconds * 1000).toISOString().slice(0, 10);
const time = (value: unknown) => typeof value === "string" && value ? Math.floor(Date.parse(value) / 1000) : NaN;
// Twilio writes prices as strings, a charge negative.
const price = (value: unknown) => { const n = Math.abs(Number(value)); return value !== null && value !== "" && Number.isFinite(n) ? n : 0; };

/** Reads Twilio's usage records and call and message logs (https://www.twilio.com/docs/usage/api/usage-record). */
export function twilioCosts(accountSID: string, authToken: string, fetcher: typeof fetch = fetch): NonNullable<CostServices["twilio"]> {
  const authorization = `Basic ${Buffer.from(`${accountSID}:${authToken}`).toString("base64")}`;
  async function list(path: string, key: string, most: number) {
    const items: Record<string, unknown>[] = [];
    let next: string | undefined = `/2010-04-01/Accounts/${accountSID}${path}`;
    for (let page = 0; next && page < most; page++) {
      const response = await fetcher(`https://api.twilio.com${next}`, { headers: { authorization }, redirect: "error", signal: AbortSignal.timeout(8_000), cache: "no-store" });
      if (!response.ok) throw new Error(`Twilio answered ${response.status}.`);
      const body = await response.json() as Record<string, unknown>;
      if (Array.isArray(body[key])) items.push(...body[key] as Record<string, unknown>[]);
      next = typeof body.next_page_uri === "string" && body.next_page_uri.startsWith("/2010-04-01/") ? body.next_page_uri : undefined;
    }
    return { items, complete: !next };
  }
  // A day either side, since Twilio's dates are UTC days; each item is then kept only when it falls in the range.
  const around = ({ from, to }: UsageRange) => [utcDay(from - 86400), utcDay(to + 86400)];
  return {
    async usage({ from, to }) {
      const query = new URLSearchParams({ StartDate: utcDay(from), EndDate: utcDay(to - 1), PageSize: "1000" });
      const { items } = await list(`/Usage/Records.json?${query}`, "usage_records", 3);
      const of = (...categories: string[]) => items.filter(r => categories.includes(String(r.category))).reduce((n, r) => n + price(r.price), 0);
      // `calls` leaves out SIP, which carries calls to Porch numbers on to LiveKit; trunking carries the bedside's calls out.
      const totals = { total: of("totalprice"), numbers: of("phonenumbers"), calls: of("calls", "calls-sip", "trunking-origination", "trunking-termination"),
        texts: of("sms", "mms"), voicemail: of("recordings") };
      return { ...totals, other: Math.max(0, totals.total - totals.numbers - totals.calls - totals.texts - totals.voicemail) };
    },
    async calls(range) {
      const [after, before] = around(range);
      const { items, complete } = await list(`/Calls.json?${new URLSearchParams({ "StartTime>": after, "StartTime<": before, PageSize: "1000" })}`, "calls", 10);
      const calls = items.flatMap(c => {
        const at = time(c.start_time) || time(c.date_created);
        if (typeof c.sid !== "string" || !Number.isFinite(at)) return [];
        return [{ sid: c.sid, ...(typeof c.parent_call_sid === "string" && c.parent_call_sid ? { parent: c.parent_call_sid } : {}),
          from: String(c.from ?? ""), to: String(c.to ?? ""), at, seconds: Number(c.duration) || 0, price: price(c.price) }];
      });
      return { calls, complete };
    },
    async texts(range) {
      const [after, before] = around(range);
      const { items, complete } = await list(`/Messages.json?${new URLSearchParams({ "DateSent>": after, "DateSent<": before, PageSize: "1000" })}`, "messages", 5);
      const texts = items.flatMap(m => {
        const at = time(m.date_sent) || time(m.date_created);
        return Number.isFinite(at) ? [{ from: String(m.from ?? ""), to: String(m.to ?? ""), at, price: price(m.price) }] : [];
      }).filter(t => t.at >= range.from && t.at < range.to);
      return { texts, complete };
    },
    async numbers() {
      const { items } = await list("/IncomingPhoneNumbers.json?PageSize=1000", "incoming_phone_numbers", 2);
      return items.flatMap(n => typeof n.phone_number === "string" ? [n.phone_number] : []);
    },
  };
}

/** Reads the ElevenLabs plan (https://elevenlabs.io/docs/api-reference/user/subscription/get). */
export function elevenLabsPlan(key: string, fetcher: typeof fetch = fetch): NonNullable<CostServices["voices"]> {
  return {
    async plan() {
      const response = await fetcher("https://api.elevenlabs.io/v1/user/subscription", { headers: { "xi-api-key": key }, redirect: "error", signal: AbortSignal.timeout(8_000), cache: "no-store" });
      if (!response.ok) throw new Error(`ElevenLabs answered ${response.status}.`);
      const body = await response.json() as Record<string, unknown>;
      const used = Number(body.character_count), limit = Number(body.character_limit), resetsAt = Number(body.next_character_count_reset_unix);
      if (!Number.isFinite(used) || !Number.isFinite(limit)) throw new Error("ElevenLabs didn't say how much is used.");
      return { used, limit, ...(Number.isFinite(resetsAt) && resetsAt > 0 ? { resetsAt } : {}) };
    },
  };
}

/** The services the server has keys for. */
export function costServices(): CostServices {
  const { TWILIO_ACCOUNT_SID: sid, TWILIO_AUTH_TOKEN: token, ELEVENLABS_API_KEY: key } = process.env;
  return { ...(sid && /^AC[0-9a-f]{32}$/.test(sid) && token ? { twilio: twilioCosts(sid, token) } : {}), ...(key ? { voices: elevenLabsPlan(key) } : {}) };
}

const settle = <T>(promise: Promise<T> | undefined, error: string): Promise<T | Unavailable | undefined> =>
  promise ? promise.catch(() => ({ error })) : Promise.resolve(undefined);
export const isUnavailable = (value: unknown): value is Unavailable => !!value && typeof value === "object" && "error" in value;

export async function porchCosts(session: AdminSession, store: FamilyStore, range: UsageRange, now: number, services: CostServices = costServices()): Promise<CostsReport> {
  assertAdmin(session);
  const houses = await readHouseholds(store);
  const twilio = services.twilio;
  const [totals, plan, calls, texts, numbers, porches] = await Promise.all([
    settle(twilio?.usage(range), "Couldn’t reach Twilio."), settle(services.voices?.plan(), "Couldn’t read the ElevenLabs plan."),
    settle(twilio?.calls(range), "Couldn’t read Twilio’s calls."), settle(twilio?.texts(range), "Couldn’t read Twilio’s texts."),
    settle(twilio?.numbers?.(), "Couldn’t list Twilio’s numbers."), Promise.all(houses.map(house => porchCost(store, house, range, now)))]);

  let twilioByPorch: CostsReport["twilioByPorch"];
  if (isUnavailable(calls) || isUnavailable(texts)) twilioByPorch = { error: "Couldn’t read Twilio’s calls and texts, so Porches show no Twilio costs." };
  else if (calls && texts) {
    const owner = new Map(houses.flatMap(h => h.porchNumber ? [[h.porchNumber.number, h.id] as const] : []));
    // A household set up by hand has its number only in the route that rings it (numbers.ts, inbound.ts).
    if (Array.isArray(numbers)) await Promise.all(numbers.filter(n => !owner.has(n)).map(async number => {
      const raw = await store.get(`phone-number:${number}`).catch(() => null);
      // A route that isn't the JSON Porch writes is no one's. One bad value must not blank the page.
      let householdID: unknown;
      try { householdID = raw ? (JSON.parse(raw) as { householdID?: unknown }).householdID : undefined; } catch { return; }
      if (typeof householdID === "string" && houses.some(h => h.id === householdID)) owner.set(number, householdID);
    }));
    const byPorch = new Map(porches.map(p => [p.id, p]));
    const numbered = new Set(owner.values());
    for (const p of porches) if (numbered.has(p.id)) { p.phone = { seconds: 0, price: 0 }; p.texts = { count: 0, price: 0 }; }
    const unmatched = { seconds: 0, price: 0 };
    // Each leg belongs to the call it started from: a call to a Porch number, or one the bedside placed from it.
    const bySID = new Map(calls.calls.map(c => [c.sid, c]));
    const first = (call: TwilioCall) => {
      let leg: TwilioCall | undefined = call;
      for (let i = 0; leg?.parent && i < 5; i++) leg = bySID.get(leg.parent);
      return leg?.parent ? undefined : leg;
    };
    for (const call of calls.calls) {
      const start = first(call);
      if (!start || start.at < range.from || start.at >= range.to) { if (!start && call.at >= range.from && call.at < range.to) unmatched.price += call.price; continue; }
      const phone = byPorch.get(owner.get(start.to) ?? owner.get(start.from) ?? "")?.phone ?? unmatched;
      phone.price += call.price;
      if (!call.parent) phone.seconds += call.seconds;
    }
    for (const text of texts.texts) {
      const mine = byPorch.get(owner.get(text.to) ?? owner.get(text.from) ?? "")?.texts;
      if (mine) { mine.count++; mine.price += text.price; } else unmatched.price += text.price;
    }
    twilioByPorch = { unmatched, partial: !calls.complete || !texts.complete, ...(isUnavailable(numbers) ? { numbersUnlisted: true as const } : {}) };
  }
  return { ...(totals ? { twilio: totals } : {}), ...(plan ? { plan } : {}), porches, ...(twilioByPorch ? { twilioByPorch } : {}) };
}

async function porchCost(store: FamilyStore, house: Household, { from, to }: UsageRange, now: number): Promise<PorchCost> {
  const within = (at: number) => at >= from && at < to;
  const [{ entries }, ledger] = await Promise.all([savedCalls(store, house, now), readLedger(store, house.id)]);
  const stretches = ledger.translation.filter(s => within(s.at));
  const translated = new Set(stretches.map(s => s.callID));
  const app = { voice: 0, video: 0 };
  const answered = entries.flatMap(e => e.answeredAt !== undefined && e.endedAt !== undefined && within(e.startedAt)
    ? [{ at: e.startedAt, seconds: Math.max(0, e.endedAt - e.answeredAt), kind: e.via === "phone" ? "phone" as const : e.mode, translated: translated.has(e.id) }] : []);
  for (const call of answered) if (call.kind !== "phone") app[call.kind] += call.seconds;
  // Voice is counted by the day, so a day the range starts or ends in counts whole.
  const days = ledger.voice.filter(d => (d.day + 1) * 86400 > from && d.day * 86400 < to);
  const voices = Object.fromEntries(voiceUses.map(use => [use, days.reduce((n, d) => n + (d[use] ?? 0), 0)])) as Record<VoiceUse, number>;
  const add = (pick: (s: (typeof stretches)[number]) => number) => stretches.reduce((n, s) => n + pick(s), 0);
  return { id: house.id, app, voices, longest: answered.sort((a, b) => b.seconds - a.seconds).slice(0, 4),
    translation: { seconds: add(s => s.seconds), sentences: add(s => s.sentences), characters: add(s => s.characters), calls: translated.size } };
}
