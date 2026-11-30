import { AgentDispatchClient, DataPacket_Kind, RoomServiceClient } from "livekit-server-sdk";
import { bedsideLanguage, callIDFor, callRoom, FamilyError, isBedsideLanguage, mutate, presentMembers, requireValue, type BedsideLanguage, type Call,
  type Household, type Member } from "./household.ts";
import { speechCatalog, speechVoice } from "./speech.ts";
import type { FamilyStore } from "./store.ts";
import { translationReport } from "./usage-ledger.ts";
import { familyVoices } from "./voices.ts";

// Live translation on a Porch call with the bedside. The family member on the call turns it on when they can't get
// something across, and off again; every call starts with it off. Turning it on dispatches the translator
// (translator/ in this repository, a LiveKit agent) into the call's room. It says what each side says in the other
// side's language, unless it's already in it, and the bedside shows the words it says.
export const translationActions = new Set(["setCallTranslation"]);
/** Bedside apps that can show captions and keep the translator out of the call's people say so when they check in. */
export const translationFeature = "translation";
/** The family side hears English for now. The bedside's side follows its language, or the language chosen on the call. */
export const familyLanguage: BedsideLanguage = "en";
export const translatorTopics = { control: "porch-translation-control" } as const;

/** What the call's two ends see: whether translation is on, into which language, and who last changed it. */
export type CallTranslation = { on: boolean; language: BedsideLanguage; by: string; at: number };
export type TranslationServices = {
  /** Brings the translator into the room with what it needs to know (translator/src/agent.ts, `JobConfig`). */
  start: (room: string, metadata: string) => Promise<void>;
  /** Tells a translator already in the room about a new language. */
  configure: (room: string, message: { type: "language"; language: BedsideLanguage; voice: string }) => Promise<void>;
  /** Takes the translator out of the room. */
  stop: (room: string) => Promise<void>;
  /** Wakes the translator ahead of a call that may want it, without bringing it into the call (`shouldWakeTranslator`). */
  wake: (callID: string) => Promise<void>;
};
export type TranslationContext = { store: FamilyStore; now: number; house: Household; me: Member; input: Record<string, unknown>; services: TranslationServices };

/** The translator's LiveKit agent name. Translation is offered only once it's set, so the server can ship first. */
export function translatorName() { return process.env.LIVEKIT_TRANSLATOR_AGENT || undefined; }

export function translationServices(config: { apiKey: string; apiSecret: string; serverUrl: string }): TranslationServices {
  const host = config.serverUrl.replace(/^wss:/, "https:").replace(/^ws:/, "http:");
  const rooms = new RoomServiceClient(host, config.apiKey, config.apiSecret, { requestTimeout: 8 });
  const dispatch = new AgentDispatchClient(host, config.apiKey, config.apiSecret);
  const name = () => translatorName() ?? "porch-translator";
  return {
    start: async (room, metadata) => { await dispatch.createDispatch(room, name(), { metadata }); },
    configure: async (room, message) => {
      // The translator acts only on messages from the server, which carry no sender.
      await rooms.sendData(room, new TextEncoder().encode(JSON.stringify(message)), DataPacket_Kind.RELIABLE, { topic: translatorTopics.control });
    },
    stop: async room => {
      for (const d of await dispatch.listDispatch(room)) if (d.agentName === name()) await dispatch.deleteDispatch(d.id, room);
      for (const p of await rooms.listParticipants(room)) if (p.attributes?.["porch.translator"] === "1") await rooms.removeParticipant(room, p.identity);
    },
    // A room of its own, never the call's: the translator doesn't join it, and stop() never sees it.
    wake: async callID => { await dispatch.createDispatch(`porch-translator-wake-${callID}`, name(), { metadata: translatorWakeUp }); },
  };
}

function bedsideOf(house: Household, call: Call) {
  return house.members.find(m => m.role === "bedside" && !m.revoked && [call.from, call.to].includes(m.id));
}
/** A listed voice for a language: the one chosen for announcements, or the language's default when that choice is the
 * tablet's built-in voice or a caregiver's own. The translator speaks everyone in it who has no voice of their own. */
function voiceFor(house: Household, language: BedsideLanguage) {
  return speechVoice(house, language, false) ?? speechCatalog[language].voices[0].id;
}
/** Caregivers' own voices, by whose they are. The translator says a family member's words to the bedside in their own
 * voice when they recorded one, and never anyone else's words in it: not the bedside's, a phone guest's, or another
 * family member's. */
function ownVoices(house: Household): Record<string, string> {
  return Object.fromEntries(familyVoices(house).map(v => [v.memberID, v.id]));
}

/** Whether `me` could turn translation on for this call once it's answered: one of its two ends, with the bedside on
 * an app that supports it. */
function translatable(house: Household, call: Call, me: Member) {
  const bedside = bedsideOf(house, call);
  return !!translatorName() && !call.phone && me.role === "family" && [call.from, call.to].includes(me.id) &&
    call.left?.[me.id] === undefined && call.left?.[bedside?.id ?? ""] === undefined &&
    !!bedside?.features?.includes(translationFeature);
}

/** Whether `me` can turn translation on for this call: one of its two ends, with the bedside on an app that supports it. */
export function translationOffered(house: Household, call: Call, me: Member) {
  return call.state === "accepted" && translatable(house, call, me);
}

/** The job that only wakes the translator (translator/src/agent.ts, `isWakeUp`). */
export const translatorWakeUp = JSON.stringify({ wake: true });
/** LiveKit Cloud shuts the translator down when it's been idle, and starting it again took 10 to 20 seconds, which is
 * longer than people wait before talking. So it's woken when someone who could turn translation on joins the call's
 * room, ringing or answered, and is ready by the time they do. */
export function shouldWakeTranslator(house: Household, call: Call, me: Member) {
  return (call.state === "pending" || call.state === "accepted") && !call.translation?.on && translatable(house, call, me);
}

export async function handleTranslationAction(_action: string, { store, now, house, me, input, services }: TranslationContext) {
  const call = house.call;
  requireValue(call && callIDFor(call, me.id) === input.callID && call.state === "accepted", "Translation works only while the call is on.", 409);
  requireValue(typeof input.on === "boolean", "Say whether translation should be on.");
  requireValue(me.role === "family" && [call.from, call.to].includes(me.id) && presentMembers(call).includes(me.id),
    "Only the person on this call with the bedside can turn translation on or off.", 403);
  requireValue(translationOffered(house, call, me), "Translation isn't available on this call. Update Porch on the bedside first.", 409);
  const bedside = bedsideOf(house, call)!;
  const current = call.translation;
  const language = input.language === undefined ? (current?.language ?? bedsideLanguage(house)) : input.language;
  requireValue(isBedsideLanguage(language), "Choose one of the bedside's languages.");
  const room = callRoom(call);
  try {
    if (input.on && !current?.on) {
      // `by`: the translator leaves when they do, since no one else on the call can turn it off.
      const own = ownVoices(house), report = translationReport(house.id, call.id);
      await services.start(room, JSON.stringify({ bedside: bedside.id, bedsideLanguage: language, bedsideVoice: voiceFor(house, language),
        familyLanguage, familyVoice: voiceFor(house, familyLanguage), by: me.id, ...(Object.keys(own).length ? { ownVoices: own } : {}),
        ...(report ? { report } : {}) }));
    } else if (input.on && current?.language !== language) {
      await services.configure(room, { type: "language", language, voice: voiceFor(house, language) });
    } else if (!input.on && current?.on) {
      await services.stop(room);
    }
  } catch {
    throw new FamilyError(input.on ? "Translation couldn't start. Try again in a moment." : "Translation couldn't be turned off. Try again in a moment.", 502);
  }
  const translation: CallTranslation = { on: input.on, language, by: me.id, at: now };
  await mutate(store, house.id, latest => {
    if (latest.call?.id === call.id && latest.call.state === "accepted") latest.call.translation = translation;
  });
  return { translation };
}
