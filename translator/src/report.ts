import type { Translate } from "./interpreter.ts";

// What a stretch of translation used, for the admin Costs page: how long the translator was in the call, how many
// sentences it asked Claude to translate, and how many characters it asked ElevenLabs to say. It sends these to the
// calling server when it leaves (lib/family/usage-ledger.ts). Never the words.

/** Where to send the counts, and what proves they're for this stretch. Older servers don't send it. */
export type Report = { url: string; householdID: string; callID: string; stretch: string; token: string };
export type Usage = { seconds: number; sentences: number; characters: number };

export function parseReport(value: unknown): Report | undefined {
  if (!value || typeof value !== "object" || Array.isArray(value)) return undefined;
  const v = value as Record<string, unknown>;
  const text = (x: unknown): x is string => typeof x === "string" && x.length > 0 && x.length <= 200;
  if (!text(v.url) || !text(v.householdID) || !text(v.callID) || !text(v.stretch) || !text(v.token)) return undefined;
  try { if (new URL(v.url).protocol !== "https:") return undefined; } catch { return undefined; }
  return { url: v.url, householdID: v.householdID, callID: v.callID, stretch: v.stretch, token: v.token };
}

/** Counts each sentence sent to be translated. */
export function counting(translate: Translate, usage: Usage): Translate {
  return (...args) => { usage.sentences++; return translate(...args); };
}

/** Sends the counts once, giving up after a few seconds: the translator is shutting down. */
export async function sendReport(report: Report, usage: Usage, fetcher: typeof fetch = fetch) {
  const { url, ...proof } = report;
  const response = await fetcher(url, { method: "POST", headers: { "Content-Type": "application/json" }, redirect: "error",
    body: JSON.stringify({ ...proof, seconds: Math.round(usage.seconds), sentences: usage.sentences, characters: usage.characters }),
    signal: AbortSignal.timeout(5_000) });
  if (!response.ok) throw new Error(`The calling server didn't take the report (${response.status}).`);
}
