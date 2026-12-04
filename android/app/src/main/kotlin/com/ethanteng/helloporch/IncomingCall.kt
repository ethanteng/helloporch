package com.ethanteng.helloporch

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.os.PowerManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.core.content.getSystemService
import com.ethanteng.helloporch.core.CallContact
import com.ethanteng.helloporch.core.CallSlots
import com.ethanteng.helloporch.core.CallTone
import com.ethanteng.helloporch.core.CallTrigger
import com.ethanteng.helloporch.core.FamilyCallRecord
import com.ethanteng.helloporch.core.FamilyCallSession
import com.ethanteng.helloporch.core.FamilyCredential
import com.ethanteng.helloporch.core.FamilyLinks
import com.ethanteng.helloporch.core.FamilyResponse
import com.ethanteng.helloporch.core.FamilyServiceException
import com.ethanteng.helloporch.core.IncomingCallKey
import com.ethanteng.helloporch.core.KeypadAction
import com.ethanteng.helloporch.core.NativeCall
import com.ethanteng.helloporch.core.PorchExperience
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonPrimitive

/**
 * A call ringing on this device while Porch is open, with Answer and Decline: the Android counterpart of iOS's
 * IncomingFamilyCallViewController. While Porch is closed, a family phone rings through a notification instead
 * ([SystemCalls]), which hands the call to this screen once Porch is on screen, and takes it back if Porch leaves.
 *
 * A drop-in, which only the bedside takes, says who is dropping in and connects after counting down from 5, unless
 * someone taps Don't connect or presses the call-control key. One whose announcement can't play waits for Answer
 * instead, as on iOS. [IncomingCallScreen] shows it. Main thread only.
 */
class IncomingCall(
    private val app: PorchApplication,
    val call: FamilyCallRecord,
    private val credential: FamilyCredential,
    val name: String,
    val photo: ByteArray?,
    private val contact: CallContact?,
    private val onAnswered: (FamilyCallSession) -> Unit,
    private val onClosed: (IncomingCall) -> Unit,
) {
    val video = call.mode == NativeCall.Mode.VIDEO
    val dropIn = call.kind == "dropIn"
    /** A family phone, which goes on ringing through a notification if Porch leaves the screen. */
    val familyPhone = credential.role == PorchExperience.FAMILY
    /** A call to the bedside that rings this phone while it's away: "For Mom", under the caller. */
    val note: String? = call.forwarded?.note
    /** The caller as a notification names them: "Ethan for Mom" for a forwarded call, as its push already does. */
    val ringName: String = call.forwarded?.callerName(name) ?: name
    var answering by mutableStateOf(false); private set
    var status by mutableStateOf(text(when {
        dropIn -> if (video) "Announcing video drop-in…" else "Announcing audio drop-in…"
        else -> if (video) "Incoming video call" else "Incoming audio call"
    })); private set
    /** A drop-in whose announcement couldn't play, which waits for Answer like a call. */
    private var manualAnswer by mutableStateOf(false)
    /** Calls show Answer. A drop-in connects by itself, so it shows only Don't connect unless its announcement failed. */
    val showsAnswer: Boolean get() = !dropIn || manualAnswer
    val answerTitle = text(if (video) "Answer video call" else "Answer audio call")
    val declineTitle = text(if (dropIn) "Don't connect" else "Decline")
    /** On the bedside, how the call-control key answers, declines, or stops a drop-in. */
    val keypadHint: String? get() {
        if (credential.role != PorchExperience.BEDSIDE) return null
        val key = slots().digit(KeypadAction.CALL_CONTROL)?.let { CallSlots.symbol(it) } ?: return null
        return if (dropIn && !manualAnswer) text("Press %@ to stop this drop-in.", key) else text("Tap %@ to answer. Hold %@ to decline.", key, key)
    }

    private val ring = TonePlayer(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
    private val scope = MainScope()
    private val trigger = CallTrigger()
    private val key = IncomingCallKey()
    private var holdJob: Job? = null
    private var closed = false
    private val announcer = if (dropIn) Announcer(app) else null
    private var countdown: Job? = null
    /** The call as the latest snapshot has it, for a drop-in's announcement time. */
    private var latest = call
    /** The server's clock minus this device's, in seconds, from the latest snapshot. */
    private var skew = 0L

    fun start() {
        scope.launch { app.coordinator.links.collect(::check) }
        // Someone calling the Porch number, forwarded here while the bedside is away, is turned away once the ring runs
        // out, as the bedside does, so they reach voicemail without waiting on the server's own check.
        if (familyPhone && call.source == "phone") scope.launch {
            while (nowSeconds() + skew < latest.expiresAt) delay(1_000)
            ranOut()
        }
        if (announcer == null) {
            if (!ring.play(CallTone.INCOMING)) status = text("The sound couldn't play. Tap Answer to connect.")
            return
        }
        // The chime, who is dropping in, then 5 seconds to stop it. The server waits for that too: it accepts a drop-in
        // only 5 seconds after the bedside saw it.
        announcer.announceDropIn(name, video) { said ->
            if (answering || closed || !app.onScreen) return@announceDropIn
            if (said) countDown()
            else {
                manualAnswer = true
                status = text("The sound couldn't play. Tap Answer to connect.")
            }
        }
    }

    private fun countDown() {
        countdown = scope.launch {
            for (remaining in 5 downTo 1) {
                status = text(if (video) "Video drop-in\nConnecting in %d…" else "Audio drop-in\nConnecting in %d…", remaining)
                delay(1_000)
            }
            answer()
        }
    }

    fun answer() {
        if (answering || closed) return
        // A drop-in connects only with the microphone and, for video, the camera already allowed. It never stops to ask.
        if (dropIn && (!granted(Manifest.permission.RECORD_AUDIO) || (video && !granted(Manifest.permission.CAMERA)))) { decline(); return }
        answering = true
        // Still in front. A lock during accept must find the microphone already named on the call's service.
        if (familyPhone) app.calls.noteAnswering()
        ring.stop()
        announcer?.stop()
        countdown?.cancel()
        holdJob?.cancel()
        status = text("Connecting…")
        val session = session()
        scope.launch {
            try {
                val result = accept(session)
                // Porch left the screen while this was being answered. A family phone's call goes on with the phone locked.
                if (!app.onScreen && !familyPhone) { app.scope.launch { session.end() }; close(); return@launch }
                app.coordinator.update(result)
                close()
                onAnswered(session.copy(call = result.state?.call ?: call))
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                app.scope.launch { session.end() }
                close()
            }
        }
    }

    /**
     * Accepts the call. The server takes a drop-in only 5 seconds after it was announced, which iOS's countdown always
     * waits out. Answer tapped sooner waits for the rest, and a refusal for that reason is tried again shortly, such as
     * when this device's clock is behind the server's.
     */
    private suspend fun accept(session: FamilyCallSession): FamilyResponse {
        var attempts = 0
        while (true) {
            if (dropIn) latest.announcedAt?.let { announced ->
                val wait = announced + 5 - (nowSeconds() + skew)
                if (wait > 0) delay(wait * 1_000 + 250)
            }
            try {
                return session.service.send("acceptCall", mapOf("callID" to JsonPrimitive(call.id), "available" to JsonPrimitive(true)))
            } catch (e: FamilyServiceException) {
                if (!dropIn || e.status != 409 || !e.message.contains("announcement") || ++attempts > 5) throw e
                delay(1_000)
            }
        }
    }

    fun decline() {
        if (closed) return
        answering = true
        val session = session()
        app.scope.launch {
            // Someone calling the Porch number keeps ringing until the server hears. A call already gone counts as ended.
            if (call.source != "phone") { session.end(); return@launch }
            repeat(2) {
                try { session.endConfirmed(); return@launch } catch (e: CancellationException) { throw e } catch (_: Exception) {}
            }
        }
        close()
    }

    /** A phone call that rang here until it ran out: unanswered, so the caller is offered voicemail. Tried twice, as the
     * caller keeps ringing until the server hears; a call already gone counts as ended. */
    private fun ranOut() {
        if (answering || closed) return
        answering = true
        val service = app.service(credential)
        app.scope.launch {
            repeat(2) {
                try {
                    service.send("endCall", mapOf("callID" to JsonPrimitive(call.id), "unanswered" to JsonPrimitive(true)))
                    return@launch
                } catch (e: CancellationException) {
                    throw e
                } catch (e: FamilyServiceException) {
                    if (e.status == 404) return@launch
                } catch (_: Exception) {}
            }
        }
        close()
    }

    /**
     * Porch left the screen while this rang. A family phone goes on ringing through a notification, which can still be
     * answered: quietly if the screen went off, as a phone's power button silences a call. Anywhere else, a call Porch
     * isn't showing can't be answered, so it's declined.
     */
    fun leftScreen() {
        if (answering) return
        if (familyPhone && app.push.canRing()) {
            val quiet = app.getSystemService<PowerManager>()?.isInteractive == false
            // The notification first, so Porch's call service goes straight from this screen's call to it.
            app.systemCalls.ring(call.id, credential, ringName, video, latest.expiresAt, quiet)
            answering = true
            close()
            return
        }
        decline()
    }

    /** A keypad key, pressed: the call-control key answers when it's let go, and declines when it's held a second. */
    fun keyDown(digit: Int, keyCode: Int): Boolean {
        if (slots().action(digit) != KeypadAction.CALL_CONTROL) return false
        if (!trigger.keyDown(keyCode) || answering) return true
        // During a drop-in's announcement and countdown, the key stops it at once.
        decide(key.begin(keyCode, dropIn = dropIn && !manualAnswer))
        if (!answering) {
            holdJob?.cancel()
            holdJob = scope.launch { delay(1_000); decide(key.held(keyCode)) }
        }
        return true
    }

    fun keyUp(digit: Int, keyCode: Int): Boolean {
        if (slots().action(digit) != KeypadAction.CALL_CONTROL) return false
        trigger.keyUp(keyCode)
        key.release(keyCode)?.let { holdJob?.cancel(); decide(it) }
        return true
    }

    /** A key on the Cell2Jack phone. A serial report is a tap, never a long press, so the call-control key answers. */
    fun cell2jackDigit(digit: Int): String {
        if (answering || slots().action(digit) != KeypadAction.CALL_CONTROL) return "incoming key ignored"
        if (dropIn && !manualAnswer) { decline(); return "drop-in cancelled" }
        answer()
        return "answer requested"
    }

    private fun decide(decision: IncomingCallKey.Decision?) {
        if (answering) return
        when (decision) {
            IncomingCallKey.Decision.ANSWER -> answer()
            IncomingCallKey.Decision.DECLINE -> decline()
            null -> {}
        }
    }

    /** The call ended or went away, such as when the caller hung up. */
    private fun check(links: FamilyLinks) {
        val state = links.state(credential)
        state?.let { skew = it.serverTime - nowSeconds() }
        val current = state?.call?.takeIf { it.id == call.id }
        current?.let { latest = it }
        // Once answering, acceptCall says whether the call is still there.
        if (answering) return
        if (current != null && current.state != "ended") return
        close()
    }

    private fun close() {
        if (closed) return
        closed = true
        ring.stop()
        announcer?.stop()
        countdown?.cancel()
        holdJob?.cancel()
        trigger.resetKeys()
        key.cancel()
        onClosed(this)
        scope.cancel()
    }

    private fun nowSeconds() = System.currentTimeMillis() / 1_000
    private fun granted(permission: String) = ContextCompat.checkSelfPermission(app, permission) == PackageManager.PERMISSION_GRANTED

    private fun session() = FamilyCallSession(credential, call, name, app.service(credential), peerContact = contact)
    private fun slots(): CallSlots = try { CallSlots.load(app.settings, app.photos) } catch (_: Exception) { CallSlots() }
    private fun text(english: String, vararg arguments: Any?) = BedsideText.string(app, english, *arguments)
}
