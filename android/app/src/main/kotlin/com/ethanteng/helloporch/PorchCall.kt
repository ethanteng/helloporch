package com.ethanteng.helloporch

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.os.SystemClock
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import com.ethanteng.helloporch.core.BedsideLanguage
import com.ethanteng.helloporch.core.CallContact
import com.ethanteng.helloporch.core.CallDepartures
import com.ethanteng.helloporch.core.CallGuestRules
import com.ethanteng.helloporch.core.CallInactivityTimer
import com.ethanteng.helloporch.core.CallPreferences
import com.ethanteng.helloporch.core.CallSlots
import com.ethanteng.helloporch.core.CallTone
import com.ethanteng.helloporch.core.ConnectedCall
import com.ethanteng.helloporch.core.FamilyCallRecord
import com.ethanteng.helloporch.core.FamilyCallSession
import com.ethanteng.helloporch.core.FamilyLinks
import com.ethanteng.helloporch.core.FamilyPerson
import com.ethanteng.helloporch.core.FamilyServiceException
import com.ethanteng.helloporch.core.FamilySnapshot
import com.ethanteng.helloporch.core.KeypadAction
import com.ethanteng.helloporch.core.LiveKitAddress
import com.ethanteng.helloporch.core.NativeCall
import com.ethanteng.helloporch.core.PorchExperience
import com.ethanteng.helloporch.core.RejoinWait
import com.ethanteng.helloporch.core.connectedRoomSnapshot
import io.livekit.android.LiveKit
import io.livekit.android.events.RoomEvent
import io.livekit.android.room.Room
import io.livekit.android.room.participant.Participant
import io.livekit.android.room.track.CameraPosition
import io.livekit.android.room.track.LocalVideoTrack
import io.livekit.android.room.track.VideoTrack
import io.livekit.android.util.flow
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonPrimitive
import kotlin.math.abs

/**
 * A call, with LiveKit's media: the Android counterpart of iOS's NativeCallViewController. The bedside and family phones
 * both use it, calling out or answering. The bedside also uses it for phone calls: when someone on its keypad doesn't
 * answer Porch, it calls their regular phone instead (phone fallback), and it answers calls to the household's Porch
 * number from regular phones.
 *
 * It lives in [CallCenter], not in the screen, so turning the device keeps the call. [CallScreen] shows it. Main thread
 * only.
 */
class PorchCall(
    private val app: PorchApplication,
    /** The Porch call, or null for a bedside calling a phone straight away. */
    session: FamilyCallSession?,
    /** Who's on the other end, as this device shows them. */
    val name: String,
    val photo: ByteArray?,
    /** Who the bedside is calling, which may still be being said as the call opens. Its ringing and audio wait for it. */
    private val announcement: OutgoingAnnouncement? = null,
    /** The keypad contact the bedside is calling. If it has a phone number, Porch calls that when Porch isn't answered. */
    private val contact: CallContact? = null,
    /** Their phone straight away: their Porch app couldn't ring. */
    private val phoneOnly: Boolean = false,
    /** Called once the call has ended and its screen should close. */
    private val onClosed: (PorchCall) -> Unit,
    /** The bedside's Porch call that no one answered, after its screen closes: Porch records a message for them. */
    private val onUnanswered: (() -> Unit)? = null,
) {
    data class Tile(val identity: String, val name: String, val track: VideoTrack?)

    private var session: FamilyCallSession? = session
    private val callID = session?.call?.id

    /** Whether this is that Porch call. A call straight to a phone has no Porch call id. */
    fun owns(id: String) = callID?.equals(id, ignoreCase = true) == true
    /** A video call. A call that moves to someone's phone becomes a voice call. */
    var video by mutableStateOf(session?.call?.mode == NativeCall.Mode.VIDEO && !phoneOnly); private set
    val role = session?.credential?.role ?: PorchExperience.BEDSIDE
    private val peerID = session?.peerID
    /** Someone calling the household's Porch number from a regular phone, which the bedside answered, or which a family
     * phone answered while the bedside is away. */
    private val inboundPhone = session?.call?.source == "phone"
    /** A call to the bedside that rang a family member instead while it was away. Neither end has the bedside on it. */
    private val forwarded = session?.call?.forwarded
    /** On the phone that took a forwarded call, who it's for, under the caller: "For Mom". */
    val note: String? = forwarded?.takeIf { session?.call?.to == session?.credential?.deviceID }?.note
    /** Who's on the other end: on the phone that placed a forwarded call, whoever it rang instead; otherwise `name`. */
    private val peerName = forwarded?.takeIf { note == null }?.to ?: name
    /** The number the bedside tries when Porch isn't answered. */
    private val phoneNumber = contact?.phoneNumber?.takeIf { role == PorchExperience.BEDSIDE && !inboundPhone }
    private val scope = MainScope()
    /** Family on a Porch call with the bedside can ring in another family member. Someone rung in can't add anyone. */
    val guests: CallGuests? = session?.takeIf { it.credential.role == PorchExperience.FAMILY && CallGuestRules.withBedside(it.call) }
        ?.let { CallGuests(app, it, scope, { rejoin.waiting }) { room } }
    /** Live translation on a Porch call between family and the bedside: the family member on the call turns it on
     * when they need it, and the bedside shows what the translator says to it. */
    val translation: CallTranslation? = session?.takeIf { CallGuestRules.withBedside(it.call) }
        ?.let { CallTranslation(app, it, scope, { room }, name) }
    /** On the bedside, someone who left a call that goes on, for a few seconds. */
    private var leftNotice: String? = null
    /** Each person's name while they're in the room, by identity: LiveKit has cleared it by the time they've left. */
    private val peerNames = mutableMapOf<String, String>()
    private var leftJob: Job? = null
    /** Ends the call if nobody is back a little while after this device rejoined it. */
    private val rejoin = RejoinWait(scope, ::endIfNobodyCameBack)
    /** Participant instances seen since the room rejoined. A departure of one of these can be acted on immediately. */
    private val rejoinedPeers = mutableListOf<Participant>()
    /** Replaced by a room of its own when the call moves to their phone, so a late Porch answer can't join it. */
    var room: Room by mutableStateOf(LiveKit.create(app)); private set
    private var roomJobs: List<Job> = emptyList()

    var status by mutableStateOf(text("Connecting…")); private set
    var placeholder by mutableStateOf(text(if (video) "Waiting for video" else "Voice call\nCamera is off")); private set
    /** Whether the person's photo and [placeholder] show, in place of their video. */
    var showingPlaceholder by mutableStateOf(true); private set
    var microphoneOn by mutableStateOf(false); private set
    var cameraOn by mutableStateOf(false); private set
    /** Mute and camera, one change at a time. */
    var controlsEnabled by mutableStateOf(false); private set
    var endEnabled by mutableStateOf(true); private set
    var endTitle by mutableStateOf(text("End call")); private set
    /** The other people with their video: the person this call is with first. */
    var tiles by mutableStateOf<List<Tile>>(emptyList()); private set
    /** This device's camera, for the self view. */
    var localTrack by mutableStateOf<VideoTrack?>(null); private set
    /** A family phone's video call can turn the camera around, to show Mom the room or what's in front of them, on a
     * phone with a camera on each side. The bedside has no switch: its camera faces the person in bed. */
    val canSwitchCamera = role == PorchExperience.FAMILY && video && hasFrontAndBackCameras(app)
    /** The camera faces the person holding the phone. Their self view is mirrored only then, as on iOS. */
    var frontCamera by mutableStateOf(true); private set
    var keypadHint by mutableStateOf<String?>(null); private set
    /** How long the call has been on, such as "4:12", for the floating window. Null until Porch knows. */
    var elapsed by mutableStateOf<String?>(null); private set
    /** When the call was answered, by this device's clock in milliseconds, which the ongoing call notification counts from. */
    var answeredAtMillis: Long? = null; private set
    /** Once the call is connected, the status's first line counts how long ago it was answered: "Video call · 4:12". */
    private var connectedCall: ConnectedCall? = null
    /** That line as last shown. The count moves it on only while nothing else, such as Reconnecting…, has taken its place. */
    private var connectedLine: String? = null
    /** When a Porch call was answered, in server time, so every screen on it shows the same time. */
    private var answeredAt: Long? = null
    /** The server's clock less this device's, in seconds, from the latest check-in. */
    private var serverSkew: Long? = null
    /** The check-in [serverSkew] was read from. Another family's check-in publishes this one again unchanged, and its
     * server time is only as fresh as when it arrived, so only a new one moves the clock. */
    private var skewSnapshot: FamilySnapshot? = null
    /** When this device saw a call connect that no server answered, a phone Porch dialed, by `currentTimeMillis`. */
    private var connectedHere: Long? = null
    private var clockJob: Job? = null
    /** Permissions the call needs and doesn't have yet. The screen asks for them and answers [permissionsAnswered]. */
    var permissionRequest by mutableStateOf<List<String>?>(null); private set

    private var accepted = session?.call?.state == "accepted"
    private var hasConnectedPeer = false
    /** End call, the call-control key or the receiver: whoever called hung up, so there's no message to leave. */
    private var endedByCaller = false
    /** Ending as unanswered: a message is to be recorded once the screen closes, unless the receiver goes back first. */
    private var offeringMessage = false
    private var skipMessage = false
    /** On the call to their phone, from fallback or straight away. */
    private var onPhone = phoneOnly
    private var switchingToPhone = false
    /** Hangs their phone up. Kept until the server confirms it has. */
    private var phoneControlToken: String? = null
    /** Porch turned the camera off when it left the screen, and turns it back on when it's back. */
    private var cameraWhenBack = false
    /** Turns the camera off and on as Porch leaves and comes back, in order, so a quick round trip can't publish it
     * while Porch is away or leave it off once Porch is back. */
    private var foregroundCamera: Job? = null
    private var fallbackJob: Job? = null
    private var mediaReady = false
    private var ending = false
    /** The call couldn't start, or a hang-up couldn't be confirmed. The screen stays up with why, until Close.
     * Picture-in-picture must not keep showing that as a live call. */
    var failed by mutableStateOf(false)
        private set
    private val ringback = Ringback()
    private val cue = TonePlayer()
    private var cuePlayed = false
    private var connectionJob: Job? = null
    private var waitJob: Job? = null
    private var controlJob: Job? = null
    private var permissionAnswer: CompletableDeferred<Boolean>? = null
    /** The approval to ring this person's phone, read as the call opens. The caregiver PIN and saved approvals are
     * readable only while the tablet is unlocked, and the call can switch to their phone after it locks. */
    private var phoneApproval: Deferred<String?>? = null
    /** Hanging up after a stretch of silence, on the bedside unless a caregiver turned it off (on by default; 15 seconds
     * to 30 minutes). A family phone leaves it to the bedside. */
    private val inactivity = CallInactivityTimer(CallPreferences.silenceTimeout(role, app.settings), clock = SystemClock::elapsedRealtime)

    fun start() {
        watch(room)
        // A family phone in several families follows the one this call is in.
        scope.launch { app.coordinator.links.collect(::familyChanged) }
        updateKeypadHint()
        if (inactivity.timeout != null) scope.launch {
            while (!ending && !failed) { delay(1_000); checkInactivity() }
        }
        announcement?.let(ringback::hold)
        if (!accepted) ringback.start()
        phoneNumber?.takeIf { app.caregiverPIN.isNotEmpty() }?.let { number ->
            phoneApproval = scope.async { try { PhoneApprovals.authorize(app, number) } catch (e: CancellationException) { throw e } catch (_: Exception) { null } }
        }
        connectionJob = scope.launch { if (phoneOnly) switchToPhone() else connect() }
    }

    /** Follows a room's events, and its microphone and camera, which LiveKit updates a moment after each change, so the
     * buttons follow them rather than reading them once. */
    private fun watch(room: Room) {
        roomJobs.forEach { it.cancel() }
        rejoin.cancel()
        rejoinedPeers.clear()
        roomJobs = listOf(
            // LiveKit publishes events asynchronously, so decisions about departures use the current room snapshot.
            scope.launch { room.events.events.collect(::handle) },
            scope.launch { room.localParticipant::isMicrophoneEnabled.flow.collect { microphoneOn = it } },
            scope.launch { room.localParticipant::isCameraEnabled.flow.collect { cameraOn = it } },
        )
    }

    /** Porch left the screen and the call goes on: the camera turns off until it's back, as on iOS. A bedside call that
     * already failed closes, as iOS does, instead of keeping the ongoing-call notification. */
    fun leftForeground() {
        if (failed && role == PorchExperience.BEDSIDE) {
            endCall()
            return
        }
        // LiveKit's own state: [cameraOn] follows it a moment later, so a camera turned on just now still counts.
        if (!video || !room.localParticipant.isCameraEnabled || ending) return
        cameraWhenBack = true
        changeCameraForForeground(false)
    }

    /** Porch is back on screen: the camera it turned off comes back on. One turned off during the call stays off.
     * A call that failed, or moved to a phone while Porch was away, stays off, as on iOS. */
    fun returnedToForeground() {
        if (!cameraWhenBack || ending) return
        cameraWhenBack = false
        if (failed || !mediaReady || !video || onPhone) return
        changeCameraForForeground(true)
    }

    /** [on] is applied after any camera change already in flight, including a switch from front to back. A switch
     * restarts the camera, so turning it off in the middle would let that restart publish it again while Porch is
     * away. A turn-on that finishes after Porch has left is undone, and remembered. */
    private fun changeCameraForForeground(on: Boolean): Job {
        val previous = foregroundCamera
        val switching = controlJob
        val target = room
        val job = scope.launch {
            previous?.join()
            switching?.join()
            if (ending || target !== room) return@launch
            // Porch left again before the camera came back: it comes back next time instead.
            if (on && !app.onScreen) {
                cameraWhenBack = true
                return@launch
            }
            runCatching { target.localParticipant.setCameraEnabled(on) }
            // Opening the camera takes a moment. Porch can leave in that moment, after the check above, and
            // [leftForeground] then sees the camera still off and does not ask again.
            if (on && !ending && target === room && !app.onScreen) {
                cameraWhenBack = true
                runCatching { target.localParticipant.setCameraEnabled(false) }
            }
        }
        foregroundCamera = job
        return job
    }

    fun toggleMicrophone() = changeMedia(camera = false)
    fun toggleCamera() = changeMedia(camera = true)

    /** Turns this phone's camera around, front to back or back to front, one change at a time with Mute and the camera:
     * a camera turned off while it's turning around could otherwise start again unseen. Leaving Porch is that too. A
     * switch waits for a leave already under way, and a leave waits for a switch already under way. A switch that
     * finishes after Porch has left turns the camera back off. It turns the camera the call already sends, so the side
     * it faces stays through Camera off and on, and through leaving Porch. */
    fun switchCamera() {
        val track = localTrack as? LocalVideoTrack
        if (!canSwitchCamera || track == null || controlJob != null || !mediaReady || ending || switchingToPhone || !video) return
        val foreground = foregroundCamera
        controlsEnabled = false
        controlJob = scope.launch {
            var switched = false
            try {
                foreground?.join()
                // Porch left, or the camera was turned off, before this switch began.
                if (ending || !app.onScreen || cameraWhenBack || !room.localParticipant.isCameraEnabled) return@launch
                val target = if (track.options.position == CameraPosition.BACK) CameraPosition.FRONT else CameraPosition.BACK
                track.switchCamera(position = target)
                // LiveKit turns the camera on the camera's own thread, and updates the track's options once it has.
                withTimeoutOrNull(3_000) { while (track.options.position != target) delay(50) }
                    ?: throw IllegalStateException("not switched")
                switched = true
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                if (!ending) status = "Couldn't switch camera. Try again."
            } finally {
                // The switch restarts the camera. Porch leaving in that moment has to win, or the picture comes back
                // while the phone is away and nobody is watching the self view.
                val stoppedForBackground = !ending && !app.onScreen && room.localParticipant.isCameraEnabled
                if (stoppedForBackground) {
                    cameraWhenBack = true
                    runCatching { room.localParticipant.setCameraEnabled(false) }
                }
                if (!ending && (switched || stoppedForBackground)) refresh()
                controlJob = null
                if (!ending) controlsEnabled = true
            }
        }
    }

    /** The End call button, Back, the call-control key, or the receiver put back. While an unanswered call is already
     * ending, this is that hang-up again: the message is skipped, as putting the receiver back does. */
    fun endCall() {
        if (role == PorchExperience.BEDSIDE) app.cell2jack.record("callEndRequested")
        // [finish] has already decided to offer a message. Setting [endedByCaller] now does not change that, so cancel
        // it the same way the receiver does. Back stays enabled after End call is disabled.
        if (ending) {
            cancelMessage()
            return
        }
        endedByCaller = true
        finish(null)
    }

    /** The receiver put back. While the call is already ending as unanswered, it means no message: the picture phone's
     * keys work only with the receiver up, so this hang-up won't arrive again on the message screen about to open. */
    fun hangUp(): String {
        if (ending) return if (cancelMessage()) "unanswered message cancelled" else "call ending"
        endCall()
        return "call end requested"
    }

    /** Whether a message was about to be recorded for an unanswered call that's ending, which now it won't be. */
    private fun cancelMessage(): Boolean {
        if (!offeringMessage) return false
        skipMessage = true
        offeringMessage = false
        return true
    }

    /** A keypad key while the call is showing: the call-control key hangs up, and the video key turns the camera off
     * or on. Other keys do nothing during a call. */
    fun keypadDigit(digit: Int) {
        when (slots().action(digit)) {
            // While an unanswered call is ending, it means no message, as putting the receiver back does (endCall).
            KeypadAction.CALL_CONTROL -> endCall()
            KeypadAction.TOGGLE_VIDEO -> if (video && controlsEnabled) toggleCamera()
            else -> {}
        }
    }

    fun permissionsAnswered(granted: Boolean) {
        permissionRequest = null
        permissionAnswer?.complete(granted)
        permissionAnswer = null
    }

    private suspend fun connect() {
        val session = session ?: return
        try {
            val join = session.service.send("joinCall", mapOf("callID" to JsonPrimitive(session.call.id)))
            val token = join.token
            val url = join.serverUrl
            if (token == null || url == null) throw CallException("The call invitation is no longer valid.")
            if (!LiveKitAddress.isAllowed(url)) throw CallException("The calling server returned an invalid LiveKit address.")
            if (!granted(Manifest.permission.RECORD_AUDIO) && !ask(listOf(Manifest.permission.RECORD_AUDIO)))
                throw CallException("Allow Porch to use the microphone in Settings → Apps → Porch → Permissions to make calls.")
            if (video && !granted(Manifest.permission.CAMERA) && !ask(listOf(Manifest.permission.CAMERA))) throw CallException(
                "Allow Porch to use the camera in Settings → Apps → Porch → Permissions, or choose Voice in this person's setup.")
            // Joining switches the audio to a call, which cut the bedside's sentence off on iOS. Android keeps the order.
            announcement?.finished()
            room.connect(url, token)
            enableMicrophone()
            // Allowed just now, on a first call: the call's service needs the microphone named to keep recording locked.
            app.calls.updateService()
            // The camera works only while Porch is in front. A call answered just as the phone locked starts it on return.
            if (video && CallPreferences.startVideoWithCamera(role, app.settings)) {
                // LiveKit opens the camera itself, through Camera2, so the bedside's presence camera lets go of it first.
                app.releaseCamera()
                if (app.onScreen) changeCameraForForeground(true).join() else cameraWhenBack = true
            }
            mediaReady = true
            controlsEnabled = true
            refresh()
            waitJob?.cancel()
            waitJob = scope.launch {
                // Someone with a phone number gets the fallback wait, then a call to their phone.
                val seconds = when {
                    accepted -> 30
                    phoneNumber == null -> session.waitSeconds
                    else -> CallPreferences.fallbackSeconds(app.settings)
                }
                delay(seconds * 1_000L)
                if (hasConnectedPeer) return@launch
                if (phoneNumber != null && !accepted) fallbackJob = scope.launch { switchToPhone() }
                else finish(returning("No one joined."))
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            // WebRTC reports a microphone that won't record with an AssertionError, not an exception.
            if (ending) return
            // Porch couldn't ring them here, so their phone can.
            if (phoneNumber != null && !hasConnectedPeer && !accepted) {
                fallbackJob = scope.launch { switchToPhone() }
                return
            }
            failed = true
            ringback.stop()
            announcement?.stop()
            room.disconnect()
            // The other end stops ringing now, while the explanation stays on this screen.
            this.session?.let { app.scope.launch { it.end() } }
            this.session = null
            tiles = emptyList()
            localTrack = null
            status = text("Couldn't start the call.")
            placeholder = BedsideText.error(app, e.message ?: "Couldn't start the call.")
            showingPlaceholder = true
            controlsEnabled = false
            endTitle = text(if (role == PorchExperience.BEDSIDE) "Back to clock" else "Close")
        }
    }

    /**
     * Turns the microphone on, trying once more after a moment if it won't record. Some tablets' audio service restarts
     * as a call's sound starts and stops (the MUISOO KB10's crashes, in android/PLAN.md), and recording fails until it's
     * back, which WebRTC reports with an AssertionError.
     */
    private suspend fun enableMicrophone() {
        try {
            if (room.localParticipant.setMicrophoneEnabled(true)) return
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            Log.w("Porch", "The microphone didn't start; trying again", e)
        }
        delay(1_500)
        if (!room.localParticipant.setMicrophoneEnabled(true)) throw CallException("Couldn't turn the microphone on. Please try again.")
    }

    /** Everyone else on the call. The call translator (translator/ in the repository) isn't one of them. */
    private val people get() = room.remoteParticipants.values.filter { it.kind != Participant.Kind.AGENT }

    private fun refresh() {
        if (ending || failed) return
        val peers = room.connectedParticipants()?.filter { it.kind != Participant.Kind.AGENT } ?: return
        if (rejoin.waiting) {
            for (peer in peers) if (rejoinedPeers.none { it === peer }) rejoinedPeers += peer
        }
        updateKeypadHint()
        translation?.refresh()
        for (peer in peers) {
            val identity = peer.identity?.value ?: continue
            peer.name?.takeIf { it.isNotEmpty() }?.let { peerNames[identity] = it }
        }
        // A regular phone's leg says how its call is going: connected once it's "active" (or "automation", such as a
        // menu that answers), and gone at "hangup".
        if (inboundPhone || onPhone) {
            val leg = if (inboundPhone) peers.firstOrNull() else peers.firstOrNull { it.identity?.value == PHONE_IDENTITY }
            val sip = leg?.attributes?.get("sip.callStatus")
            when {
                sip == "hangup" -> { finishPhoneCall(); return }
                sip == "active" || (onPhone && sip == "automation") -> {
                    hasConnectedPeer = true
                    waitJob?.cancel()
                    ringback.stop()
                    playConnectionCue()
                    status = connectedStatus(ConnectedCall.PHONE)
                }
                leg == null && hasConnectedPeer && rejoin.waiting -> status = text("Reconnecting…")
                inboundPhone -> status = text("Connecting audio…")
                else -> {
                    if (mediaReady && !hasConnectedPeer) ringback.start()
                    status = if (hasConnectedPeer) text("Reconnecting phone call…") else text("Calling %@'s phone…", name)
                }
            }
            checkInactivity()
            return
        }
        if (peers.isNotEmpty()) {
            hasConnectedPeer = true
            waitJob?.cancel()
            ringback.stop()
        } else if (mediaReady && !hasConnectedPeer && !accepted && !switchingToPhone) ringback.start()
        status = when {
            peers.isNotEmpty() -> if (!mediaReady) text("Connecting audio…") else connectedStatus(if (video) ConnectedCall.VIDEO else ConnectedCall.VOICE)
            hasConnectedPeer && rejoin.waiting -> text("Reconnecting…")
            accepted -> text("Connecting with %@…", peerName)
            phoneNumber != null -> text("Calling %@ on Porch…", name)
            // Ringing whoever takes the bedside's calls while it's away: "Calling Lee for Mom…".
            forwarded != null -> forwarded.calling
            else -> text("Calling %@ on Porch…", name)
        }
        if (video) {
            // An added phone has no video, so it gets no tile. Family see Mom first; the bedside sees whoever the call is with,
            // and so does either end of a call forwarded while the bedside is away, which it isn't on.
            val first = if (role == PorchExperience.BEDSIDE || forwarded != null) peerID else bedsidePerson()?.id ?: peerID
            tiles = peers.filter { it.kind != Participant.Kind.SIP }
                .sortedBy { if (it.identity?.value == first) 0 else 1 }
                .map { peer -> Tile(peer.identity?.value.orEmpty(), peer.name.orEmpty(), videoOf(peer)) }
            localTrack = videoOf(room.localParticipant)
            frontCamera = (localTrack as? LocalVideoTrack)?.options?.position != CameraPosition.BACK
            showingPlaceholder = !(tiles.size > 1 || tiles.firstOrNull()?.track != null)
        }
        addedPeople(peers)
        if (hasConnectedPeer && mediaReady) playConnectionCue()
        checkInactivity()
    }

    /** The connected line, with how long ago the call was answered once Porch knows. The first one starts the count. */
    private fun connectedStatus(kind: ConnectedCall): String {
        if (connectedHere == null) connectedHere = System.currentTimeMillis()
        connectedCall = kind
        val line = kind.status(elapsedSeconds(), BedsideText.language(app))
        connectedLine = line
        // A few times a second, so the count turns over close to each real second.
        if (clockJob == null) clockJob = scope.launch { while (!ending && !failed) { delay(250); tickClock() } }
        return line
    }

    /** How long ago the call was answered: by the server's clock for a Porch call, including one from a phone, so the
     * bedside, family phones and caregivers' cards agree, and reopening Porch doesn't start it over. A phone Porch
     * dialed counts from when this device saw it connect. */
    private fun elapsedSeconds(): Long? {
        val session = session
        if (session == null || onPhone) return connectedHere?.let { (System.currentTimeMillis() - it) / 1000 }
        app.coordinator.state(session.credential)?.call?.takeIf { it.id == callID }?.answeredAt?.let { answeredAt = it }
        val at = answeredAt ?: session.call.answeredAt ?: return null
        val skew = serverSkew ?: return null
        return System.currentTimeMillis() / 1000 + skew - at
    }

    /** Moves the count on, in the floating window and the notification too. The status line keeps whatever else has
     * taken its place. */
    private fun tickClock() {
        val seconds = elapsedSeconds()
        elapsed = seconds?.let(ConnectedCall::duration)
        val since = seconds?.let { System.currentTimeMillis() - it * 1_000 }
        // The notification counts by itself; it only needs telling again if the answer time moved.
        if (since != null && answeredAtMillis.let { it == null || abs(it - since) > 2_000 }) {
            answeredAtMillis = since
            app.calls.updateService()
        }
        val kind = connectedCall ?: return
        val shown = connectedLine ?: return
        val lines = status.split("\n")
        if (lines.first() != shown) return
        val line = kind.status(seconds, BedsideText.language(app))
        if (line == shown) return
        connectedLine = line
        status = (listOf(line) + lines.drop(1)).joinToString("\n")
    }

    /**
     * People added to a call with the bedside, as iOS's call screens show them: family rung in, or a phone a caregiver
     * added, such as a bank. The bedside says who they are, in its language. A family phone's own controls show how
     * adding someone goes, so its status changes only once the bedside has left.
     */
    private fun addedPeople(peers: List<Participant>) {
        guests?.refresh()
        val session = session ?: return
        // A forwarded call never had the bedside on it, so it can't have left.
        if (!hasConnectedPeer || inboundPhone || forwarded != null) return
        if (role == PorchExperience.BEDSIDE) {
            val call = app.coordinator.state(session.credential)?.call?.takeIf { it.id == callID }
            val lines = bedsideLines(peers, call) + listOfNotNull(leftNotice)
            if (lines.isNotEmpty()) status = (listOf(status) + lines).joinToString("\n")
            return
        }
        val bedside = bedsidePerson() ?: return
        if (peers.isNotEmpty() && peers.none { it.identity?.value == bedside.id }) {
            status = "${bedside.name} left the call."
            if (peers.none { it.kind != Participant.Kind.SIP }) placeholder = "Phone call"
        }
    }

    /** What the bedside says about people added to its call: "Calling David…", "David joined the call". */
    private fun bedsideLines(peers: List<Participant>, call: FamilyCallRecord?): List<String> {
        val lines = mutableListOf<String>()
        call?.porchGuest?.let { guest ->
            if (guest.state == "ringing") lines += text("Calling %@…", guest.name)
            else if (guest.state == "joined" && peers.any { it.identity?.value == guest.memberID }) lines += text("%@ joined the call", guest.name)
        }
        peers.firstOrNull { it.kind == Participant.Kind.SIP }?.let { phone ->
            val name = phone.name.orEmpty()
            lines += text(if (phone.attributes["sip.callStatus"] == "active") "%@ joined the call" else "Calling %@…", name)
        }
        return lines
    }

    /** The bedside in this call's household, which family see first. */
    private fun bedsidePerson(): FamilyPerson? {
        val state = session?.let { app.coordinator.state(it.credential) } ?: return null
        return if (state.me.role == PorchExperience.BEDSIDE) state.me else state.people.firstOrNull { it.role == PorchExperience.BEDSIDE }
    }

    private fun noteLeft(name: String) {
        leftNotice = text("%@ left the call", name)
        leftJob?.cancel()
        leftJob = scope.launch {
            delay(6_000)
            leftNotice = null
            refresh()
        }
    }

    /** Ends the call after the chosen stretch with no one speaking. Silence counts only while connected with someone,
     * and a phone on the call, such as a bank on hold, counts as speaking, as on iOS. */
    private fun checkInactivity(speaking: Boolean = false) {
        if (inactivity.timeout == null || ending || failed) return
        val peers = people
        val leg = if (inboundPhone) peers.firstOrNull() else peers.firstOrNull { it.identity?.value == PHONE_IDENTITY }
        val sip = leg?.attributes?.get("sip.callStatus")
        // A call with a regular phone counts as connected once that phone has answered.
        val connected = mediaReady && !switchingToPhone && room.state == Room.State.CONNECTED && peers.isNotEmpty() &&
            (!(onPhone || inboundPhone) || sip == "active" || sip == "automation")
        // A phone a family caregiver added to a Porch call, such as a bank's hold music, keeps it from ending as quiet.
        val phoneGuest = !onPhone && !inboundPhone && peers.any { it.kind == Participant.Kind.SIP }
        val speech = speaking || phoneGuest || room.localParticipant.isSpeaking || peers.any { it.isSpeaking }
        if (inactivity.update(connected, speech)) finish(returning("Call ended."))
    }

    private fun videoOf(participant: Participant): VideoTrack? =
        participant.videoTrackPublications.firstOrNull { (publication, track) -> !publication.muted && track is VideoTrack }?.second as? VideoTrack

    private fun playConnectionCue() {
        if (cuePlayed) return
        cuePlayed = true
        announcement?.stop()
        cue.play(CallTone.CONNECTED)
    }

    private fun handle(event: RoomEvent) {
        // A replaced room's late events don't belong to this call.
        if (event.room !== room) return
        when (event) {
            is RoomEvent.ParticipantDisconnected -> participantLeft(event.participant)
            // These events can arrive out of order too. Only apply a transition if it matches the current room state.
            is RoomEvent.Reconnecting -> if (!ending && !failed && room.state == Room.State.RECONNECTING) {
                rejoin.cancel()
                rejoinedPeers.clear()
                inactivity.reset()
                status = text("Reconnecting…")
            }
            is RoomEvent.Reconnected -> if (!ending && !failed && room.state == Room.State.CONNECTED) {
                rejoinedPeers.clear()
                rejoin.start()
                translation?.rejoined()
                refresh()
            }
            is RoomEvent.Disconnected -> if (!ending && !switchingToPhone && mediaReady) finish(returning("The call disconnected."))
            // Even a word between the timer's ticks starts the silence over.
            is RoomEvent.ActiveSpeakersChanged -> checkInactivity(speaking = event.speakers.isNotEmpty())
            // The call translator speaks to each side on its own track (translator/ in the repository). This call owns
            // the room, so it picks which one this side hears, translation controls or not.
            is RoomEvent.TrackSubscribed -> {
                CallTranslation.keepOwn(event.participant, event.publication, bedside = role == PorchExperience.BEDSIDE)
                translation?.subscribed(event.participant, event.publication)
                refresh()
            }
            is RoomEvent.DataReceived -> translation?.received(event)
            else -> refresh()
        }
    }

    private fun departures(peers: List<Participant>) = CallDepartures(
        peers.filter { it.kind != Participant.Kind.AGENT }.map { CallDepartures.Person(it.identity?.value, phone = it.kind == Participant.Kind.SIP) },
        bedside = role == PorchExperience.BEDSIDE && !inboundPhone,
        onPhone = onPhone, phoneIdentity = PHONE_IDENTITY, switchingToPhone = switchingToPhone, connected = hasConnectedPeer,
    )

    private fun participantLeft(participant: Participant) {
        if (ending || failed) return
        val peers = room.connectedParticipants()
        if (peers == null) {
            // A snapshot changed while it was being read. Recheck after rejoining, or start a wait if already back.
            if (room.state == Room.State.CONNECTED && !rejoin.waiting) rejoin.start()
            return
        }
        val departures = departures(peers)
        val rejoining = rejoin.waiting && rejoinedPeers.none { it === participant }
        val outcome = departures.left(participant.identity?.value, rejoining)
        // Even when a delayed departure is ignored, the current room may need refreshing.
        if (!rejoining) translation?.peopleChanged()
        when (outcome) {
            CallDepartures.Outcome.IGNORED -> refresh()
            CallDepartures.Outcome.PHONE_ENDED -> finishPhoneCall()
            CallDepartures.Outcome.ENDED -> finish(returning("Call ended."))
            CallDepartures.Outcome.GOES_ON -> {
                // The call goes on without them, such as whoever rang in David hanging up.
                val name = participant.name?.takeIf { it.isNotEmpty() } ?: participant.identity?.value?.let { peerNames[it] }
                if (departures.bedside && hasConnectedPeer && participant.kind != Participant.Kind.SIP && participant.kind != Participant.Kind.AGENT) name?.let(::noteLeft)
                refresh()
            }
        }
    }

    /** Whoever hung up while this device was rejoining the call is never reported as leaving. */
    private fun endIfNobodyCameBack() {
        if (ending || failed) return
        rejoinedPeers.clear()
        val peers = room.connectedParticipants()
        // The connection dropped again, or the snapshot changed: give the room time to settle before deciding.
        if (peers == null) {
            if (room.state == Room.State.CONNECTED) rejoin.start()
            return
        }
        when (departures(peers).afterRejoin()) {
            CallDepartures.Outcome.IGNORED -> {}
            CallDepartures.Outcome.PHONE_ENDED -> finishPhoneCall()
            CallDepartures.Outcome.ENDED -> finish(returning("Call ended."))
            CallDepartures.Outcome.GOES_ON -> refresh()
        }
    }

    /** A family phone answers a phone call only while the bedside is away, and goes back to Porch, not the clock. */
    private fun finishPhoneCall() =
        finish(if (hasConnectedPeer) returning("Call ended.") else text("The phone call ended before it was answered."))

    /**
     * Porch wasn't answered, so the bedside calls their phone, in iOS's order (`switchToPhone`): the Porch call ends as
     * moved to their phone, unless they answered it just now; the Porch room is left for a room of the phone's own, so a
     * late Porch answer can't join; then the phone is dialed once Porch is in that room.
     */
    private suspend fun switchToPhone() {
        val number = phoneNumber ?: return
        if (ending || failed || hasConnectedPeer || accepted) return
        if (!granted(Manifest.permission.RECORD_AUDIO) && !ask(listOf(Manifest.permission.RECORD_AUDIO))) {
            fail(text("Microphone access is required."), text("Allow Porch's microphone in Settings to make a phone call."))
            return
        }
        controlJob?.join()
        if (ending || hasConnectedPeer) return
        // Prefer a Porch answer that arrived just as the wait ran out.
        if (people.isNotEmpty()) { refresh(); return }
        session?.let { porch ->
            switchingToPhone = true
            try {
                val response = porch.service.send("fallback", mapOf("callID" to JsonPrimitive(porch.call.id)))
                session = null
                app.coordinator.update(response)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                switchingToPhone = false
                if ((e as? FamilyServiceException)?.code == "answered") {
                    accepted = true
                    waitJob?.cancel()
                    ringback.stop()
                    if (!mediaReady) finish(text("They answered Porch, but this device couldn't connect. Please try again."))
                    else waitJob = scope.launch {
                        delay(30_000)
                        if (!hasConnectedPeer) finish(text("Couldn't finish connecting the Porch call."))
                    }
                } else fail(text("Couldn't switch to their phone."), BedsideText.error(app, e.message ?: "Couldn't switch to their phone."))
                return
            }
        }
        if (ending) return
        val microphone = !mediaReady || microphoneOn
        switchingToPhone = true
        ringback.stop()
        mediaReady = false
        controlsEnabled = false
        video = false
        status = text("Porch wasn't answered. Trying %@'s phone…", name)
        // Leaving releases the camera and microphone before joining the phone's room.
        val porchRoom = room
        room = LiveKit.create(app)
        watch(room)
        porchRoom.disconnect()
        scope.launch { delay(500); porchRoom.release() }
        if (!ending) ringback.start()
        tiles = emptyList()
        localTrack = null
        showingPlaceholder = true
        placeholder = text("Phone call\nCamera is off")
        onPhone = true
        // Their phone's call is a new one, counted from when it picks up.
        connectedHere = null; connectedCall = null; elapsed = null; answeredAtMillis = null
        updateKeypadHint()
        try {
            // A caregiver approved this number when they saved it. Without a PIN, the server's own list decides. The
            // approval read as the call opened, or, if that failed, a new one, which says why it can't.
            val approval = phoneApproval?.await() ?: if (app.caregiverPIN.isNotEmpty()) PhoneApprovals.authorize(app, number) else null
            val prepared = PhoneCalling.prepare(app, number, name, approval)
            phoneControlToken = prepared.controlToken
            announcement?.finished()
            room.connect(prepared.serverUrl, prepared.token)
            if (microphone) enableMicrophone() else room.localParticipant.setMicrophoneEnabled(false)
            app.calls.updateService()
            ringback.start()
            PhoneCalling.start(app, prepared.controlToken)
            switchingToPhone = false
            mediaReady = true
            controlsEnabled = true
            refresh()
            waitJob?.cancel()
            waitJob = scope.launch {
                delay(60_000)
                if (!hasConnectedPeer) finish(text("Their phone didn't answer. Returning to the clock…"))
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            if (ending) return
            switchingToPhone = false
            // Back to clock also hangs up a phone leg made before this failed.
            fail(text("Couldn't connect their phone."), BedsideText.error(app, e.message ?: "Couldn't connect their phone."))
            room.disconnect()
        }
    }

    /** Stops on an explanation, which stays until Back to clock. */
    private fun fail(title: String, detail: String) {
        failed = true
        ringback.stop()
        announcement?.stop()
        status = title
        placeholder = detail
        showingPlaceholder = true
        tiles = emptyList()
        localTrack = null
        controlsEnabled = false
        endTitle = text("Back to clock")
    }

    private fun familyChanged(links: FamilyLinks) {
        val session = session ?: return
        // The server's clock, for how long the call has been on, from this family's newest check-in.
        links.state(session.credential)?.takeIf { it !== skewSnapshot }?.let {
            skewSnapshot = it
            serverSkew = it.serverTime - System.currentTimeMillis() / 1000
        }
        // Moving to their phone ends the Porch call, which isn't this call ending.
        if (ending || switchingToPhone) return
        val state = links.state(session.credential) ?: return
        val call = state.call
        if (call == null || call.id != callID || call.state == "ended") {
            val english = BedsideText.language(app) == BedsideLanguage.ENGLISH
            finish(if (english) call?.reason ?: text("Call ended. Returning to Porch…") else text("Call ended. Returning to Porch…"))
            return
        }
        if (role == PorchExperience.BEDSIDE) refresh() else guests?.refresh()
        translation?.refresh()
        if (call.state == "accepted" && !accepted) {
            accepted = true
            waitJob?.cancel()
            ringback.stop()
            refresh()
            waitJob = scope.launch {
                delay(30_000)
                if (!hasConnectedPeer) finish(text("Couldn't connect the call. Please try again."))
            }
        }
    }

    private fun changeMedia(camera: Boolean) {
        // Mute and camera apply to the current room. While the call is moving to a phone, that room is about to be
        // replaced, so a tap here would change the room being left and could report a failure over the phone call.
        if (controlJob != null || !mediaReady || ending || switchingToPhone || (camera && !video)) return
        controlsEnabled = false
        controlJob = scope.launch {
            try {
                val local = room.localParticipant
                val on = !(if (camera) cameraOn else microphoneOn)
                val changed = if (camera) local.setCameraEnabled(on) else local.setMicrophoneEnabled(on)
                if (ending) return@launch
                if (!changed) throw IllegalStateException("not changed")
                // A chime plays when the camera turns on, as on iOS.
                if (camera && on) cue.play(CallTone.CONNECTED)
                refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                if (!ending) status = text(if (camera) "Couldn't change camera. Try again." else "Couldn't change microphone. Try again.")
            } finally {
                controlJob = null
                if (!ending) controlsEnabled = true
            }
        }
    }

    /**
     * Ends the call: the media first, then the call on the server, then the screen, after `message` shows a moment. A
     * regular phone stays connected until the server confirms it's hung up, so that's tried twice, and then offered as
     * Retry ending phone call.
     */
    fun finish(message: String?) {
        if (ending) return
        ending = true
        clockJob?.cancel()
        rejoin.cancel()
        // As iOS decides it: a Porch call that ended without anyone joining, that the caller didn't hang up, and that
        // didn't go on to their phone.
        val unanswered = onUnanswered.takeIf { !endedByCaller && !hasConnectedPeer && !accepted && !onPhone && !switchingToPhone }
        offeringMessage = unanswered != null
        ringback.stop()
        announcement?.stop()
        cue.stop()
        connectionJob?.cancel()
        fallbackJob?.cancel()
        waitJob?.cancel()
        controlJob?.cancel()
        permissionsAnswered(false)
        controlsEnabled = false
        endEnabled = false
        // The message screen comes next, so it doesn't say the call is returning to the clock.
        status = if (unanswered != null) text("%@ didn't answer.", name) else message ?: text("Ending call…")
        scope.launch {
            connectionJob?.join()
            fallbackJob?.join()
            controlJob?.join()
            room.disconnect()
            val porch = session
            if (porch != null && inboundPhone) {
                if (!twice { porch.endConfirmed() }) { couldNotHangUp(); return@launch }
            } else porch?.end()
            session = null
            tiles = emptyList()
            localTrack = null
            phoneControlToken?.let { ticket ->
                // Its own request, which the call ending doesn't cancel.
                if (!twice { PhoneCalling.end(app, ticket) }) { couldNotHangUp(); return@launch }
                phoneControlToken = null
            }
            if (message != null) delay(1_500)
            onClosed(this@PorchCall)
            if (offeringMessage && !skipMessage) unanswered?.invoke()
            offeringMessage = false
            // The screen lets go of its video first.
            delay(500)
            room.release()
            scope.cancel()
        }
    }

    /** Whether `action` went through, trying once more if it didn't. */
    private suspend fun twice(action: suspend () -> Unit): Boolean {
        repeat(2) {
            try { action(); return true } catch (e: CancellationException) { throw e } catch (_: Exception) {}
        }
        return false
    }

    private fun couldNotHangUp() {
        failed = true
        ending = false
        endEnabled = true
        endTitle = text("Retry ending phone call")
        status = text("Porch disconnected. Couldn't confirm the phone call ended. Check the internet connection and try again.")
    }

    private suspend fun ask(permissions: List<String>): Boolean {
        val answer = CompletableDeferred<Boolean>()
        permissionAnswer = answer
        permissionRequest = permissions
        return answer.await()
    }

    private fun granted(permission: String) = ContextCompat.checkSelfPermission(app, permission) == PackageManager.PERMISSION_GRANTED

    private fun updateKeypadHint() {
        if (role != PorchExperience.BEDSIDE) return
        val slots = slots()
        keypadHint = listOfNotNull(
            slots.digit(KeypadAction.CALL_CONTROL)?.let { text("Key %@: hang up", CallSlots.symbol(it)) },
            if (video) slots.digit(KeypadAction.TOGGLE_VIDEO)?.let { text("Key %@: video off / on", CallSlots.symbol(it)) } else null,
        ).joinToString(" · ").ifEmpty { null }
    }

    private fun slots(): CallSlots = try { CallSlots.load(app.settings, app.photos) } catch (_: Exception) { CallSlots() }

    /** "Call ended. Returning to the clock…" on the bedside, and "…to Porch" on a family phone. */
    private fun returning(sentence: String) =
        text(if (role == PorchExperience.BEDSIDE) "$sentence Returning to the clock…" else "$sentence Returning to Porch…")

    private fun text(english: String, vararg arguments: Any?) = BedsideText.string(app, english, *arguments)

    private class CallException(message: String) : Exception(message)

    private companion object {
        /** The regular phone in a bedside's call to it (lib/calls/phone.ts). */
        const val PHONE_IDENTITY = "phone"
    }
}

/** A stable view of the connected room, including its translator. Null while membership is uncertain. */
internal fun Room.connectedParticipants(): List<Participant>? =
    connectedRoomSnapshot({ state == Room.State.CONNECTED }, { remoteParticipants })?.values?.toList()

/** Whether this device has a camera on each side, so a call can turn from one to the other. */
private fun hasFrontAndBackCameras(context: Context): Boolean = runCatching {
    val cameras = context.getSystemService(CameraManager::class.java)
    val facing = cameras.cameraIdList.mapNotNull { cameras.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) }
    CameraCharacteristics.LENS_FACING_FRONT in facing && CameraCharacteristics.LENS_FACING_BACK in facing
}.getOrDefault(false)
