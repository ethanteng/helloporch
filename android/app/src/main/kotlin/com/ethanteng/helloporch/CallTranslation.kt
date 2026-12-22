package com.ethanteng.helloporch

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ethanteng.helloporch.core.BedsideLanguage
import com.ethanteng.helloporch.core.CallGuestRules
import com.ethanteng.helloporch.core.CallTranslationLine
import com.ethanteng.helloporch.core.CallTranslationMessage
import com.ethanteng.helloporch.core.FamilyCallRecord
import com.ethanteng.helloporch.core.FamilyCallSession
import com.ethanteng.helloporch.core.PorchExperience
import io.livekit.android.events.RoomEvent
import io.livekit.android.room.Room
import io.livekit.android.room.participant.Participant
import io.livekit.android.room.track.RemoteAudioTrack
import io.livekit.android.room.track.RemoteTrackPublication
import io.livekit.android.room.track.Track
import io.livekit.android.room.track.TrackPublication
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive

/**
 * Live translation on a Porch call with the bedside, as iOS's CallTranslation does (`lib/family/translation.ts`, and the
 * translator in `translator/`). The family member on the call taps Translate, among the call's buttons, when they can't
 * get something across: it starts at once, in the bedside's language. Another tap on the button, now Translating, stops
 * it; every call starts with it off. While it's on, a card above the buttons says which language the bedside hears and
 * shows the latest exchange. Tapping the card opens a sheet to change the language for this call, read back the
 * conversation (so they can tell when something was misheard) or stop. The bedside shows "Translation on" and, large,
 * what the translator says to it. Other voices are lowered while it's on (see [voiceLevel]).
 *
 * [PorchCall] owns it and forwards its room's data, subscriptions and people. Main thread only.
 */
class CallTranslation(private val app: PorchApplication, private val session: FamilyCallSession, private val scope: CoroutineScope,
    private val room: () -> Room,
    /** What the family calls the bedside's person, such as "Mom". */
    val peerName: String) {
    val bedside = session.credential.role == PorchExperience.BEDSIDE
    private val myID = session.credential.deviceID
    private val callID = session.call.id

    private var translatorHere by mutableStateOf(false)
    /** The translator is in the call, as it last said or as the room shows. It starts listening as soon as it joins. */
    var translatorOn: Boolean
        get() = translatorHere
        private set(value) { if (value != translatorHere) { translatorHere = value; setVoiceLevels() } }
    /** The translator is saying something to this side. */
    private var translatorSpeaking = false
        set(value) { if (value != field) { field = value; setVoiceLevels() } }
    /** Family: the bedside's identity on the call, the call's other end. */
    private val bedsideID = if (bedside) null else CallGuestRules.bedsideID(session.call, myID)
    /** Bedside: what the translator just said to it, for a while. */
    var caption by mutableStateOf<String?>(null); private set
    /** Family: the last few things said, newest last. */
    var lines by mutableStateOf<List<CallTranslationLine>>(emptyList()); private set
    /** A change is being asked for. */
    var sending by mutableStateOf(false); private set
    /** Why the last change didn't go through, for a few seconds. */
    var problem by mutableStateOf<String?>(null); private set
    /** The sheet the card opens: the language, the conversation and Stop translating. */
    var sheetOpen by mutableStateOf(false); private set
    private var problemJob: Job? = null
    /** The language chosen on this phone for this call, before the server confirms it. */
    var chosen by mutableStateOf<BedsideLanguage?>(null); private set
    /** On or off as last asked, until the call record catches up. */
    private var requested by mutableStateOf<Boolean?>(null)
    private var record by mutableStateOf<FamilyCallRecord?>(null)
    private var captionJob: Job? = null
    /** The translator said it stopped. A speaker event must not bring the banner back while it is still leaving. */
    private var turnedOff = false

    val isOn get() = requested ?: record?.translation?.on ?: translatorOn
    /** Family: Translate shows once the bedside's app can show translation, or while it's on. */
    val offered get() = !bedside && (record?.translationAvailable == true || isOn)
    /** The language the bedside hears: chosen here, or confirmed by the server. Null until then: the bedside's own. */
    val language get() = chosen ?: record?.translation?.language?.let(BedsideLanguage::fromCode)
    val showsCaption get() = bedside && translatorOn
    /** On, but the translator isn't in the call yet: the card says so instead of a language. It can take a while to
     * start, and it doesn't hear anything said before it's there. LiveKit Cloud can take 10 to 20 seconds to start it
     * after a quiet spell. */
    val starting get() = isOn && !translatorOn
    /** A language change is a message to the translator, so it waits until the translator is in the call. One sent
     * earlier is kept by the server and shown here, and the translator never hears it. */
    val canChangeLanguage get() = translatorOn && !sending
    /** Whether a line was said by this phone's person, for the transcript's "You". */
    fun isMine(line: CallTranslationLine) = line.speaker == myID

    /** Whenever the household's call or the room's people change. */
    fun refresh() {
        record = app.coordinator.state(session.credential)?.call?.takeIf { it.id == callID }
        if (requested != null && record?.translation?.on == requested) requested = null
        // The screen can open after the translator joined, such as a call answered from the lock screen. Its first
        // message isn't sent again, so the room says it's here. An explicit stop stands until that agent has left,
        // or the next one subscribes: otherwise the next speaker event paints "Translation on" again.
        when (translatorPresent()) {
            null -> {}
            false -> {
                if (translatorOn || turnedOff) ended()
                translatorOn = false
                turnedOff = false
            }
            true -> if (!turnedOff) translatorOn = true
        }
    }

    /** Data on the call. Only the translator's messages are used, so no one on the call can put words on the bedside. */
    fun received(event: RoomEvent.DataReceived) {
        if (event.topic != CallTranslationMessage.topic || event.participant?.kind != Participant.Kind.AGENT) return
        when (val message = CallTranslationMessage.decode(event.data) ?: return) {
            is CallTranslationMessage.State -> {
                translatorOn = message.on
                turnedOff = !message.on
                if (!message.on) ended()
            }
            is CallTranslationMessage.Line ->
                if (bedside) message.line.said?.let(::showCaption) else lines = (lines + message.line).takeLast(20)
            is CallTranslationMessage.Speaking -> translatorSpeaking = message.on
        }
    }

    /** The translator's voice arriving means it's on. Someone else's voice arriving while it's on is lowered too. */
    fun subscribed(participant: Participant, publication: TrackPublication) {
        if (publication.kind != Track.Kind.AUDIO) return
        if (participant.kind == Participant.Kind.AGENT) {
            turnedOff = false
            translatorOn = true
        } else if (translatorOn) (publication.track as? RemoteAudioTrack)?.setVolume(voiceLevel(participant))
    }

    /** Someone left. When it's the translator, captions go and voices return to normal. */
    fun peopleChanged() {
        if (translatorPresent() == false && (translatorOn || turnedOff)) {
            translatorOn = false
            turnedOff = false
            ended()
        }
    }

    /** This device is back in the room after its connection dropped. The translator may have finished speaking, or left,
     * meanwhile, and neither is said again. */
    fun rejoined() {
        translatorSpeaking = false
        peopleChanged()
    }

    /** Translate starts translating in the language last chosen on this call, or the bedside's own; Translating stops it. */
    fun tapped() = send(!isOn, chosen)

    fun stop() = send(false, chosen)

    fun openSheet() { if (isOn) sheetOpen = true }
    fun closeSheet() { sheetOpen = false }

    fun choose(option: BedsideLanguage) {
        // Translation is already on, but the translator isn't in the call yet: the server would remember this language
        // and the dispatch already under way would keep the old one.
        if (isOn && !canChangeLanguage) return
        val previous = chosen
        chosen = option
        // A change the server didn't take leaves the language as it was.
        if (isOn) send(true, option) { chosen = previous }
    }

    private fun send(on: Boolean, language: BedsideLanguage?, onFailure: () -> Unit = {}) {
        if (sending) return
        requested = on; sending = true
        show(problem = null)
        if (!on) sheetOpen = false
        scope.launch {
            try {
                val values = mutableMapOf<String, JsonElement>("callID" to JsonPrimitive(callID), "on" to JsonPrimitive(on))
                language?.let { values["language"] = JsonPrimitive(it.code) }
                app.coordinator.update(session.service.send("setCallTranslation", values))
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                requested = null
                onFailure()
                show(problem = error.message ?: "Translation couldn't change. Try again.")
            }
            sending = false
            refresh()
        }
    }

    private fun show(problem: String?) {
        this.problem = problem
        problemJob?.cancel()
        if (problem != null) problemJob = scope.launch { delay(10_000); this@CallTranslation.problem = null }
    }

    private fun showCaption(text: String) {
        caption = text
        captionJob?.cancel()
        // It stays a while after the translator stops adding to it.
        captionJob = scope.launch { delay(30_000); caption = null }
    }

    private fun ended() {
        sheetOpen = false
        translatorSpeaking = false
        setVoiceLevels()
        captionJob?.cancel(); caption = null
    }

    /** Null while this device rejoins the room, which looks empty until it's back. The state is read second, as in
     * [PorchCall]. */
    private fun translatorPresent(): Boolean? {
        val present = room().remoteParticipants.values.any { it.kind == Participant.Kind.AGENT }
        return present.takeIf { room().state != Room.State.RECONNECTING }
    }

    /** How loud someone on the call plays while translation is on, so the translation stands out, as on iOS: under the
     * translator's voice, everyone. On family phones, the bedside's own voice stays lower in between too, since its
     * words come again in the translator's. On the bedside, family voices are at full volume in between: a sentence
     * already in the bedside's language isn't said again, so their own voice is all it hears. */
    private fun voiceLevel(participant: Participant): Double = when {
        !translatorOn -> 1.0
        translatorSpeaking -> UNDER_TRANSLATOR
        bedsideID != null && participant.identity?.value == bedsideID -> BESIDE_TRANSLATION
        else -> 1.0
    }

    private fun setVoiceLevels() {
        for (participant in room().remoteParticipants.values) {
            if (participant.kind == Participant.Kind.AGENT) continue
            val level = voiceLevel(participant)
            for ((_, track) in participant.audioTrackPublications) (track as? RemoteAudioTrack)?.setVolume(level)
        }
    }

    companion object {
        const val UNDER_TRANSLATOR = 0.15
        const val BESIDE_TRANSLATION = 0.5

        /** Each side hears only the translation meant for it. LiveKit's server can't unsubscribe someone who joined with
         * auto-subscribe, so the call drops the other side's track itself, whether or not this class exists for it (a
         * family member rung into a call has no translation controls). */
        fun keepOwn(participant: Participant, publication: TrackPublication, bedside: Boolean) {
            val name = publication.name
            if (participant.kind == Participant.Kind.AGENT && name.startsWith("porch-translation") && name != CallTranslationMessage.trackName(bedside)) {
                (publication as? RemoteTrackPublication)?.setSubscribed(false)
            }
        }
    }
}
