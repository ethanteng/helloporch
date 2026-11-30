import { createHash, createHmac, randomUUID, timingSafeEqual } from "node:crypto";
import { familyStore, updateJSON, type FamilyStore } from "./store.ts";

// What a household used of the paid services Porch itself asks for, for the admin Costs page: natural voice
// characters, by what they were for, and live translation, as the translator reports it when it leaves a call.
// Counts only: never what was said, or to whom.

export type VoiceUse = "announcements" | "texts" | "voicemail";
export const voiceUses: VoiceUse[] = ["announcements", "texts", "voicemail"];
/** One day's natural voice characters, by use. `day`: whole days since 1970 in UTC, as `speechUsage` counts them. */
export type VoiceDay = { day: number } & Partial<Record<VoiceUse, number>>;
/** One stretch of translation on a call, from when the translator joined (`at`) for `seconds`. `sentences`: how many it
 * asked Claude to translate; `characters`: how many it asked ElevenLabs to say. `id` names the stretch, so a report
 * sent twice counts once. */
export type TranslationStretch = { id: string; callID: string; at: number; seconds: number; sentences: number; characters: number };
export type UsageLedger = { voice: VoiceDay[]; translation: TranslationStretch[] };

/** Kept a little past the admin page's longest range, then the key expires once nothing new is counted. */
export const ledgerLimits = { keepSeconds: 100 * 86400, stretches: 500 };
export const ledgerKey = (householdID: string) => `usage-ledger:${householdID}`;
const empty = (): UsageLedger => ({ voice: [], translation: [] });

export async function readLedger(store: FamilyStore, householdID: string): Promise<UsageLedger> {
  const raw = await store.get(ledgerKey(householdID));
  return raw ? { ...empty(), ...JSON.parse(raw) as Partial<UsageLedger> } : empty();
}

/** Counts `characters` of natural voice made for the household today. */
export async function countVoice(store: FamilyStore, householdID: string, use: VoiceUse, characters: number, now: number) {
  if (!(characters > 0)) return;
  const today = Math.floor(now / 86400), oldest = Math.floor((now - ledgerLimits.keepSeconds) / 86400);
  await updateJSON(store, ledgerKey(householdID), empty(), ledger => {
    const voice = (ledger.voice ?? []).filter(d => d.day >= oldest);
    let entry = voice.find(d => d.day === today);
    if (!entry) voice.push(entry = { day: today });
    entry[use] = (entry[use] ?? 0) + characters;
    return { ...ledger, voice };
  }, ledgerLimits.keepSeconds);
}

/** Saves a stretch of translation, once. */
export async function recordTranslation(store: FamilyStore, householdID: string, stretch: TranslationStretch, now: number) {
  await updateJSON(store, ledgerKey(householdID), empty(), ledger => {
    const kept = (ledger.translation ?? []).filter(s => s.at + ledgerLimits.keepSeconds > now);
    if (kept.some(s => s.id === stretch.id)) return undefined;
    return { ...ledger, translation: [...kept, stretch].slice(-ledgerLimits.stretches) };
  }, ledgerLimits.keepSeconds);
}

// The translator reports a stretch to the calling server when it leaves the call. The server gives it, in the
// dispatch's metadata, where to send it and a token for that stretch alone, signed with the server's LiveKit secret.
const tokenFor = (secret: string, householdID: string, callID: string, stretch: string) =>
  createHmac("sha256", secret).update(`porch-translation-report.${householdID}.${callID}.${stretch}`).digest("base64url");
/** What the translator sends back, with its counts: translator/src/agent.ts, `JobConfig.report`. */
export type TranslationReport = { url: string; householdID: string; callID: string; stretch: string; token: string };

/** Where and how the translator reports this stretch, or nothing when the server's public address isn't set. */
export function translationReport(householdID: string, callID: string): TranslationReport | undefined {
  const { PORCH_SERVER_ORIGIN: origin, LIVEKIT_API_SECRET: secret } = process.env;
  if (!secret || !origin) return undefined;
  try {
    const url = new URL(origin);
    if (url.protocol !== "https:" || url.origin !== origin.replace(/\/$/, "")) return undefined;
    const stretch = randomUUID();
    return { url: `${url.origin}/api/calls/translation/report`, householdID, callID, stretch, token: tokenFor(secret, householdID, callID, stretch) };
  } catch { return undefined; }
}

const json = (body: object, status: number) => Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
const id = (value: unknown): value is string => typeof value === "string" && /^[\w-]{1,100}$/.test(value);
const whole = (value: unknown, most: number): value is number => Number.isSafeInteger(value) && (value as number) >= 0 && (value as number) <= most;
/** Longer than a call can last, and more than a day of talk could need. */
const reportLimits = { seconds: 2 * 86400, sentences: 100_000, characters: 5_000_000 };

/** POST /api/calls/translation/report: the translator's counts for one stretch of translation. */
export async function handleTranslationReport(request: Request, dependencies: { store?: FamilyStore; now?: () => number } = {}) {
  const secret = process.env.LIVEKIT_API_SECRET;
  if (!secret) return json({ error: "Not configured." }, 503);
  let input: Record<string, unknown>;
  try {
    const text = await request.text();
    if (text.length > 1024) return json({ error: "Too long." }, 413);
    const value: unknown = JSON.parse(text);
    if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error();
    input = value as Record<string, unknown>;
  } catch { return json({ error: "Send the report as JSON." }, 400); }
  const { householdID, callID, stretch, token, seconds, sentences, characters } = input;
  if (!id(householdID) || !id(callID) || !id(stretch) || typeof token !== "string" || token.length > 100) return json({ error: "Not a report." }, 400);
  const digest = (value: string) => createHash("sha256").update(value).digest();
  if (!timingSafeEqual(digest(token), digest(tokenFor(secret, householdID, callID, stretch)))) return json({ error: "Not a report." }, 403);
  if (!whole(seconds, reportLimits.seconds) || !whole(sentences, reportLimits.sentences) || !whole(characters, reportLimits.characters)) return json({ error: "Counts are out of range." }, 400);
  const now = (dependencies.now ?? (() => Math.floor(Date.now() / 1000)))();
  await recordTranslation(dependencies.store ?? familyStore(), householdID, { id: stretch, callID, at: now - seconds, seconds, sentences, characters }, now);
  return new Response(null, { status: 204, headers: { "Cache-Control": "no-store" } });
}
