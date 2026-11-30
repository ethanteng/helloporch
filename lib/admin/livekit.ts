import type { FamilyStore } from "../family/store.ts";
import { assertAdmin, type AdminSession } from "./session.ts";

// LiveKit Cloud's use this calendar month, for the admin Costs page, against the free Build plan's allowances. They are
// hard caps: past one, LiveKit refuses new requests until the 1st of the next month (docs.livekit.io/deploy/admin/
// quotas-and-limits). LiveKit has no billing API. Its session API (docs.livekit.io/reference/api/projects/sessions) signs
// in as a person, with the session token `lk cloud auth --user-auth` saves, which lasts about 30 days and can't renew
// itself: LIVEKIT_SESSION_TOKEN. Totals only: never who was in a room.

/** The Build plan's monthly allowances (`lk docs pricing-info`, 2026-11-30). */
export const buildPlan = { webrtcMinutes: 5000, agentMinutes: 1000, sipMinutes: 1000, inferenceDollars: 2.5, downstreamGB: 50 };
/** Gemini 3.5 Transcribe Live, the translator's speech recognition, on LiveKit Inference: dollars a minute of audio heard. */
export const listeningDollarsPerMinute = 0.0095;

/** A room session's metered use, in seconds, and bytes sent to participants. `webrtc`: people on Porch apps, as LiveKit
 * meters it (`connectionSeconds` leaves out cloud agents and phone lines). `agent`: the translator in the room. `sip`:
 * phone lines. `listened`: the translator's time with each person, which its speech recognition is billed by. */
export type SessionTotals = { webrtc: number; agent: number; sip: number; listened: number; bytesOut: number };
/** `pending`: sessions whose totals LiveKit hasn't finished, or that weren't read this time, so the totals are a minimum. */
export type LiveKitMonth = { from: number; resetsAt: number; sessions: number; totals: SessionTotals; pending: number };
export type LiveKitUnavailable = { error: string; signIn?: true };

const api = "https://beta-api.livekit.cloud/v0";
const zero = (): SessionTotals => ({ webrtc: 0, agent: 0, sip: 0, listened: 0, bytesOut: 0 });
const time = (value: unknown) => typeof value === "string" && value ? Date.parse(value) / 1000 : NaN;
const count = (value: unknown) => { const n = Number(value); return Number.isFinite(n) && n > 0 ? n : 0; };
/** Each finished session's totals are kept, so a page load reads only the sessions it hasn't seen. */
export const sessionKey = (sessionID: string) => `livekit-session:${sessionID}`;
const keepSeconds = 62 * 86400;
/** At most this many sessions' details are read in one page load, a few at a time and for a few seconds; the rest are
 * read on later loads. The Build plan allows a project 60 API requests a minute, shared with every CLI command
 * (docs.livekit.io/reference/api), and each detail took about 1.8 s on 2026-11-30. */
export const detailLimits = { perLoad: 40, atOnce: 4, seconds: 8 };

type Participant = { participantIdentity?: unknown; sessions?: { joinedAt?: unknown; durationSeconds?: unknown }[] };
/** Porch names these participants itself (lib/calls/phone.ts, household.ts `phoneGuestIdentity`); LiveKit names a phone
 * caller `sip_…` and a cloud agent `agent-…`. */
export function participantKind(identity: string): "agent" | "sip" | "person" {
  if (identity.startsWith("agent-")) return "agent";
  return identity === "phone" || identity.startsWith("phone-guest-") || identity.startsWith("sip_") ? "sip" : "person";
}

/** A session's totals, from LiveKit's detail of it. */
export function sessionTotals(detail: Record<string, unknown>): SessionTotals {
  const totals = { ...zero(), webrtc: count(detail.connectionSeconds), bytesOut: count(detail.bandwidthOut) };
  const spans = (p: Participant) => (p.sessions ?? []).flatMap(s => {
    const from = time(s.joinedAt), seconds = count(s.durationSeconds);
    return Number.isFinite(from) ? [{ from, to: from + seconds, seconds }] : [];
  });
  const participants = (Array.isArray(detail.participants) ? detail.participants : []) as Participant[];
  const agents: { from: number; to: number }[] = [], heard: { from: number; to: number }[] = [];
  for (const p of participants) {
    const kind = participantKind(String(p.participantIdentity ?? "")), own = spans(p);
    const seconds = own.reduce((n, s) => n + s.seconds, 0);
    if (kind === "agent") { totals.agent += seconds; agents.push(...own); }
    else { if (kind === "sip") totals.sip += seconds; heard.push(...own); }
  }
  for (const a of agents) for (const h of heard) totals.listened += Math.max(0, Math.min(a.to, h.to) - Math.max(a.from, h.from));
  return totals;
}

class LiveKitError extends Error {
  status: number;
  constructor(status: number) { super(`LiveKit answered ${status}.`); this.status = status; }
}

/** This calendar month's use, or why it can't be read. Nothing without a sign-in token. */
export async function liveKitMonth(session: AdminSession, store: FamilyStore, now: number, settings = liveKitSettings(), fetcher: typeof fetch = fetch): Promise<LiveKitMonth | LiveKitUnavailable | undefined> {
  assertAdmin(session);
  if (!settings) return undefined;
  const date = new Date(now * 1000);
  const from = Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), 1) / 1000, resetsAt = Date.UTC(date.getUTCFullYear(), date.getUTCMonth() + 1, 1) / 1000;
  const get = async (path: string) => {
    const response = await fetcher(`${api}${path}`, { headers: { Authorization: `Bearer ${settings.token}` }, redirect: "error", signal: AbortSignal.timeout(8_000), cache: "no-store" });
    if (!response.ok) throw new LiveKitError(response.status);
    return await response.json() as Record<string, unknown>;
  };
  try {
    // The project whose address the calling server uses, among those the signed-in person belongs to.
    const projects = await get("/projects?page.pageSize=100");
    const project = (Array.isArray(projects.items) ? projects.items : []).find(p => (p as { subdomain?: unknown }).subdomain === settings.subdomain) as { id?: unknown } | undefined;
    if (typeof project?.id !== "string") return { error: "This LiveKit sign-in isn’t a member of the calling server’s project." };
    const sessions: { sessionId: string; final: boolean }[] = [];
    let cursor = "";
    for (let page = 0; page < 20; page++) {
      const query = new URLSearchParams({ "filter.range.startTime": new Date(from * 1000).toISOString(), "page.pageSize": "100", ...(cursor ? { "page.cursor": cursor } : {}) });
      const body = await get(`/projects/${project.id}/sessions?${query}`);
      for (const s of Array.isArray(body.items) ? body.items as Record<string, unknown>[] : []) {
        if (typeof s.sessionId === "string") sessions.push({ sessionId: s.sessionId, final: s.hasDetailData === true && s.status === "SESSION_STATUS_CLOSED" });
      }
      const info = body.pageInfo as { nextCursor?: unknown; hasMore?: unknown } | undefined;
      cursor = info?.hasMore === true && typeof info.nextCursor === "string" ? info.nextCursor : "";
      if (!cursor) break;
    }
    const totals = zero();
    let pending = cursor ? 1 : 0, read = 0, busy = false;
    const until = Date.now() + detailLimits.seconds * 1000;
    const add = (t: SessionTotals) => { for (const k of Object.keys(totals) as (keyof SessionTotals)[]) totals[k] += t[k]; };
    const queue = [...sessions];
    await Promise.all(Array.from({ length: detailLimits.atOnce }, async () => {
      for (let s = queue.shift(); s; s = queue.shift()) {
        const kept = s.final ? await store.get(sessionKey(s.sessionId)).catch(() => null) : null;
        if (kept) { add(JSON.parse(kept) as SessionTotals); continue; }
        // Past this load's share or time, or once LiveKit says it's had enough this minute, the rest wait for a later load.
        if (busy || read >= detailLimits.perLoad || Date.now() >= until) { pending++; continue; }
        read++;
        let body: Record<string, unknown>;
        try { body = await get(`/projects/${project.id}/sessions/${encodeURIComponent(s.sessionId)}`); }
        catch (error) { if (error instanceof LiveKitError && error.status === 429) { busy = true; pending++; continue; } throw error; }
        const detail = body.detail as Record<string, unknown> | undefined;
        if (!detail) { pending++; continue; }
        const t = sessionTotals(detail);
        add(t);
        if (s.final) await store.create(sessionKey(s.sessionId), JSON.stringify(t), keepSeconds).catch(() => false);
        else pending++;
      }
    }));
    return { from, resetsAt, sessions: sessions.length, totals, pending };
  } catch (error) {
    if (error instanceof LiveKitError && error.status === 401) return { error: "The LiveKit sign-in has expired.", signIn: true };
    if (error instanceof LiveKitError && (error.status === 403 || error.status === 404)) return { error: "This LiveKit sign-in can’t read the calling server’s project." };
    if (error instanceof LiveKitError && error.status === 429) return { error: "LiveKit is busy. Try again in a minute." };
    return { error: "Couldn’t reach LiveKit." };
  }
}

/** The sign-in, and the subdomain of the LiveKit address the calling server uses, such as `helloporch-3hke25cy`. */
export function liveKitSettings(): { token: string; subdomain: string } | undefined {
  const { LIVEKIT_SESSION_TOKEN: token, LIVEKIT_URL: url } = process.env;
  try { return token?.trim() && url ? { token: token.trim(), subdomain: new URL(url).hostname.split(".")[0] } : undefined; } catch { return undefined; }
}
