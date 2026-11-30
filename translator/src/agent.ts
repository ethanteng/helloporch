import { fileURLToPath } from "node:url";
import { AutoSubscribe, cli, defineAgent, inference, ServerOptions, stt, type JobContext } from "@livekit/agents";
import { AudioFrame, AudioSource, AudioStream, LocalAudioTrack, ParticipantKind, RoomEvent, TrackKind, TrackPublishOptions, TrackSource,
  type RemoteParticipant, type RemoteTrack, type Room } from "@livekit/rtc-node";
import { Interpreter, type Message, type Side } from "./interpreter.ts";
import { isLanguage, languages, type Language } from "./languages.ts";
import { readAhead } from "./read-ahead.ts";
import { counting, parseReport, sendReport, type Report, type Usage } from "./report.ts";
import { claudeTranslator } from "./translate.ts";
import { elevenLabsVoice, firstVoiceThatSpeaks, VoiceDidNotStart, voiceSampleRate } from "./voice.ts";

// Porch's call translator. The calling server dispatches it into a family call's room when someone turns
// translation on (lib/family/translation.ts) and removes it when they turn it off. It listens to everyone, says
// what one side said in the other side's language on that side's own track, and sends the words to the apps on the
// `porch-translation` topic. Each app unsubscribes from the other side's track itself: LiveKit's server-side
// unsubscribe doesn't stop a participant that joined with auto-subscribe (tried in scripts/call-test.ts). A phone
// guest hears both tracks.
export const agentName = "porch-translator";
export const topics = { lines: "porch-translation", control: "porch-translation-control" } as const;
export const trackNames: Record<Side, string> = { bedside: "porch-translation-bedside", family: "porch-translation-family" };

/** The dispatch's metadata: who the bedside is, its language and voice, the family's, and who turned translation on
 * (`by`; older servers don't send it). `ownVoices`: caregivers' own recorded voices, by their identity on the call, which
 * say their own words to the bedside (older servers and households without one don't send it). `report`: where to send
 * what this stretch used when the translator leaves (src/report.ts; older servers don't send it). */
export type JobConfig = { bedside: string; bedsideLanguage: Language; bedsideVoice: string; familyLanguage: Language; familyVoice: string; by?: string;
  ownVoices?: Record<string, string>; report?: Report };

export function parseJobConfig(metadata: string): JobConfig {
  const value: unknown = JSON.parse(metadata);
  if (!value || typeof value !== "object") throw new Error("The translator needs its call's details.");
  const v = value as Record<string, unknown>;
  if (typeof v.bedside !== "string" || !v.bedside || !isLanguage(v.bedsideLanguage) || !isLanguage(v.familyLanguage) ||
      typeof v.bedsideVoice !== "string" || typeof v.familyVoice !== "string") throw new Error("The translator's call details are incomplete.");
  // A malformed entry is left out: that person is heard in the listed voice.
  const ownVoices = v.ownVoices && typeof v.ownVoices === "object" && !Array.isArray(v.ownVoices)
    ? Object.fromEntries(Object.entries(v.ownVoices).filter(([who, voice]) => who && who !== v.bedside && typeof voice === "string" && voice)) : {};
  // A report it can't use is left out: the translation works the same, uncounted.
  const report = parseReport(v.report);
  return { bedside: v.bedside, bedsideLanguage: v.bedsideLanguage, bedsideVoice: v.bedsideVoice, familyLanguage: v.familyLanguage, familyVoice: v.familyVoice,
    ...(typeof v.by === "string" && v.by ? { by: v.by } : {}), ...(Object.keys(ownVoices).length ? { ownVoices } : {}), ...(report ? { report } : {}) };
}

/** A job that only wakes the translator up: the calling server sends one when a call that may want translation
 * starts (lib/family/translation.ts, `translatorWakeUp`), because LiveKit Cloud shuts down an idle agent and starting
 * it again took 10 to 20 seconds. Its room is never the call's, and the translator doesn't join it. */
export function isWakeUp(metadata: string) {
  try { return (JSON.parse(metadata) as { wake?: unknown } | null)?.wake === true; } catch { return false; }
}

/** Google's live transcription handled mixed English and Mandarin best (scripts/stt-bench.ts); AssemblyAI is the fallback. */
function recognizer(languagesHeard: Language[]) {
  return new inference.STT({
    model: "google/gemini-3.5-transcribe-live",
    modelOptions: { language_codes: [...new Set(languagesHeard.map(l => languages[l].recognize))] },
    fallback: ["assemblyai/universal-3-6-pro"],
  });
}

const isPerson = (p: RemoteParticipant) => p.kind !== ParticipantKind.AGENT;

export default defineAgent({
  entry: async (ctx: JobContext) => {
    // The job only stays open until it's shut down, connected or not.
    if (isWakeUp(ctx.job.metadata)) { log("awake for a call"); ctx.shutdown("woken up"); return; }
    const config = parseJobConfig(ctx.job.metadata);
    const anthropicConfigured = !!process.env.ANTHROPIC_API_KEY;
    const elevenLabsKey = process.env.ELEVENLABS_API_KEY;
    if (!anthropicConfigured || !elevenLabsKey) throw new Error("The translator needs ANTHROPIC_API_KEY and ELEVENLABS_API_KEY.");
    const room = ctx.room;
    const voices: Record<Side, string> = { bedside: config.bedsideVoice, family: config.familyVoice };
    const ownVoices = new Map(Object.entries(config.ownVoices ?? {}));
    // What this stretch used, counted from when it's in the call, and sent to the calling server when it leaves.
    const usage: Usage = { seconds: 0, sentences: 0, characters: 0 };
    let joinedAt: number | undefined;

    // One track per side, so each side hears only the translation meant for it. They're published once listening has
    // begun (below), and the voice waits for them.
    const sources = {} as Record<Side, AudioSource>;
    for (const side of ["bedside", "family"] as const) sources[side] = new AudioSource(voiceSampleRate, 1);
    let published: Promise<unknown> = Promise.resolve();

    const send = (message: Message, to: Side | "everyone") => {
      const people = [...room.remoteParticipants.values()].filter(isPerson).map(p => p.identity);
      const destination = to === "everyone" ? undefined : people.filter(id => (id === config.bedside) === (to === "bedside"));
      if (destination && !destination.length) return;
      room.localParticipant!.publishData(new TextEncoder().encode(JSON.stringify(message)),
        { reliable: true, topic: topics.lines, destination_identities: destination }).catch(error => log("couldn't send", error));
    };
    // Each piece's voice is asked for as soon as the piece is written and the one before has arrived, so a side has
    // one voice request at a time, and plays as it streams in. A family member's words reach the bedside in their own
    // voice when they recorded one; everyone else's, and the bedside's words to family, in the listed voice.
    const speak = async (to: Side, pieces: AsyncIterable<string>, language: Language, speaker: string) => {
      await published;
      const source = sources[to];
      const frame = voiceSampleRate / 100; // 10 ms
      let pending = new Int16Array(0);
      const asked = Date.now();
      let first = true;
      const voiced = readAhead((async function* () {
        let arrived = Promise.resolve();
        for await (const piece of pieces) {
          await arrived;
          const own = to === "bedside" ? ownVoices.get(speaker) : undefined;
          // Once a piece, even when a caregiver's own voice gives way to the listed one.
          usage.characters += piece.trim().length;
          const voice = readAhead(firstVoiceThatSpeaks(own ? [own, voices[to]] : [voices[to]],
            (voiceID, signal) => elevenLabsVoice(piece.trim(), voiceID, language, elevenLabsKey, signal),
            // A voice that failed, as one removed during the call does, isn't tried again on this call; a slow one is.
            (_voiceID, error) => {
              if (!(error instanceof VoiceDidNotStart)) ownVoices.delete(speaker);
              log("a caregiver's own voice couldn't speak, so the listed voice did", error);
            }));
          arrived = voice.finished;
          yield voice;
        }
      })());
      for await (const voice of voiced) for await (const chunk of voice) {
        if (first) { log(`voice started in ${Date.now() - asked} ms`); first = false; }
        const samples = new Int16Array(pending.length + chunk.length);
        samples.set(pending); samples.set(chunk, pending.length);
        let i = 0;
        for (; i + frame <= samples.length; i += frame) await source.captureFrame(new AudioFrame(samples.slice(i, i + frame), voiceSampleRate, 1, frame));
        pending = samples.slice(i);
      }
      if (pending.length) await source.captureFrame(new AudioFrame(pending, voiceSampleRate, 1, pending.length));
      await source.waitForPlayout();
    };
    const interpreter = new Interpreter(config, { translate: counting(claudeTranslator(), usage), speak, send, now: Date.now, log });

    // Speech recognition for each person on the call, restarted when the bedside's language changes. Audio that
    // arrives while recognition is still connecting is kept and sent once it has.
    const listeners = new Map<string, { track: string | undefined; stop: () => void }>();
    const listen = (participant: RemoteParticipant, track: RemoteTrack, again = false) => {
      // The track's subscription and the look round the room just after connecting can both find the same track.
      // Hearing it once keeps to one recognition connection a person: the LiveKit project allows five at a time.
      if (!again && track.sid && listeners.get(participant.identity)?.track === track.sid) return;
      listeners.get(participant.identity)?.stop();
      const recognition = recognizer([interpreter.familyLanguage, interpreter.bedsideLanguage]).stream();
      const audio = new AudioStream(track, 16_000, 1).getReader();
      let stopped = false;
      (async () => {
        while (!stopped) {
          const { value, done } = await audio.read();
          if (done) break;
          recognition.pushFrame(value);
        }
      })().catch(error => log("audio stopped", error));
      (async () => {
        for await (const event of recognition) {
          const text = event.type === stt.SpeechEventType.FINAL_TRANSCRIPT ? event.alternatives?.[0]?.text : undefined;
          if (!text?.trim()) continue;
          if (event.speechEndTime) log(`recognized ${Date.now() - event.speechEndTime} ms after speech ended`);
          void interpreter.heard(participant.identity, participant.name || participant.identity, text);
        }
      })().catch(error => log("recognition stopped", error));
      const listener = { track: track.sid, stop: () => {
        stopped = true;
        audio.cancel().catch(() => {});
        try { recognition.close(); } catch { /* already closed */ }
        if (listeners.get(participant.identity) === listener) listeners.delete(participant.identity);
      } };
      listeners.set(participant.identity, listener);
    };
    /** Everyone whose voice has arrived. `again`: start over, as for a new language. */
    const listenToEveryone = (again = false) => {
      for (const p of room.remoteParticipants.values()) {
        const track = [...p.trackPublications.values()].find(t => t.kind === TrackKind.KIND_AUDIO && t.track)?.track;
        if (isPerson(p) && track) listen(p, track as RemoteTrack, again);
      }
    };

    room.on(RoomEvent.TrackSubscribed, (track, _publication, participant) => {
      if (track.kind === TrackKind.KIND_AUDIO && isPerson(participant)) listen(participant, track);
    });
    room.on(RoomEvent.TrackUnsubscribed, (_track, _publication, participant) => listeners.get(participant.identity)?.stop());
    const leave = (reason: string) => { log(`leaving: ${reason}`); ctx.shutdown(reason); };
    room.on(RoomEvent.ParticipantDisconnected, participant => {
      listeners.get(participant.identity)?.stop();
      // Only the person who turned translation on can turn it off, so it goes when they do, such as Ethan hanging up
      // while Mom and the brother he rang in keep talking.
      if (participant.identity === config.by) leave("the person who turned it on left");
      else if (!stillNeeded(room, config.bedside)) leave("the call no longer has both sides");
    });
    // Only the calling server changes the language; data from people on the call carries no sender-less packets.
    room.on(RoomEvent.DataReceived, (payload, participant, _kind, topic) => {
      if (participant || topic !== topics.control) return;
      try {
        const message = JSON.parse(new TextDecoder().decode(payload));
        if (message?.type === "language" && isLanguage(message.language) && typeof message.voice === "string") {
          voices.bedside = message.voice;
          interpreter.setLanguage(message.language);
          listenToEveryone(true);
        }
      } catch (error) { log("ignored a control message", error); }
    });
    ctx.addShutdownCallback(async () => {
      send({ type: "state", on: false, language: interpreter.bedsideLanguage }, "everyone");
      for (const listener of [...listeners.values()]) listener.stop();
      if (config.report && joinedAt !== undefined) {
        usage.seconds = (Date.now() - joinedAt) / 1000;
        try { await sendReport(config.report, usage); log(`reported ${Math.round(usage.seconds)} s, ${usage.sentences} sentences, ${usage.characters} characters`); }
        catch (error) { log("couldn't report what translation used", error); }
      }
    });

    // Listening comes first: the apps show translation as ready once the translator is in the call, and people start
    // talking then. Everything above is in place before connecting, so no one's voice arrives before it's heard.
    await ctx.connect(undefined, AutoSubscribe.AUDIO_ONLY);
    joinedAt = Date.now();
    listenToEveryone();
    published = Promise.all((["bedside", "family"] as const).map(side => room.localParticipant!.publishTrack(
      LocalAudioTrack.createAudioTrack(trackNames[side], sources[side]), new TrackPublishOptions({ source: TrackSource.SOURCE_MICROPHONE }))));
    await published;
    await room.localParticipant!.setAttributes({ "porch.translator": "1" });

    // Right after connecting, the room's people may not have arrived yet (on LiveKit Cloud they hadn't).
    const bedsideHere = await Promise.race([ctx.waitForParticipant(config.bedside).then(() => true), new Promise<false>(r => setTimeout(() => r(false), 20_000))]);
    if (!bedsideHere) { leave("the bedside isn't on the call"); return; }
    send({ type: "state", on: true, language: interpreter.bedsideLanguage }, "everyone");
  },
});

/** Translation needs the bedside and at least one person on the other side. */
function stillNeeded(room: Room, bedside: string) {
  const people = [...room.remoteParticipants.values()].filter(isPerson);
  return people.some(p => p.identity === bedside) && people.some(p => p.identity !== bedside);
}

function log(message: string, detail?: unknown) {
  // Never the words: only what went wrong.
  console.log(`[translator] ${message}${detail instanceof Error ? `: ${detail.message}` : ""}`);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  cli.runApp(new ServerOptions({ agent: fileURLToPath(import.meta.url), agentName }));
}
