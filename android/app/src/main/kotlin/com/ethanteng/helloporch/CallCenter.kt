package com.ethanteng.helloporch

import android.Manifest
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.ethanteng.helloporch.core.CallContact
import com.ethanteng.helloporch.core.CallGroup
import com.ethanteng.helloporch.core.CallPreferences
import com.ethanteng.helloporch.core.CallSlots
import com.ethanteng.helloporch.core.CallTrigger
import com.ethanteng.helloporch.core.FamilyCallRecord
import com.ethanteng.helloporch.core.FamilyCallSession
import com.ethanteng.helloporch.core.FamilyCredential
import com.ethanteng.helloporch.core.FamilyLinks
import com.ethanteng.helloporch.core.FamilyPerson
import com.ethanteng.helloporch.core.FamilyServiceException
import com.ethanteng.helloporch.core.KeypadAction
import com.ethanteng.helloporch.core.NativeCall
import com.ethanteng.helloporch.core.PorchExperience
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * The call this device is ringing for or on, and calls it starts: what iOS's PorchContainerViewController and clock
 * screen do for calls. [PorchRoot] shows [incoming] or [active] over everything else. Main thread only.
 */
class CallCenter(private val app: PorchApplication) {
    var incoming by mutableStateOf<IncomingCall?>(null); private set
    var active by mutableStateOf<PorchCall?>(null); private set
    /** The bedside is starting a call: the key was pressed and the server hasn't answered yet. */
    var opening by mutableStateOf(false); private set
    /** Why a call couldn't start, for the screen that started it. */
    var error by mutableStateOf<String?>(null)
    /** Porch was opened for a call, from its notification, and shows over the lock screen until that call is up. */
    var openedForCall by mutableStateOf(false); private set
    private var openedGeneration = 0
    /** A short note on the bedside's clock, such as "No one is assigned to 3", for 5 seconds. */
    var notice by mutableStateOf<String?>(null)
    /** The message the bedside is recording for someone who didn't answer, while its screen shows. An incoming call
     * still rings, and closes it (PorchRoot). */
    var voicemail by mutableStateOf<BedsideVoicemail?>(null); private set
    /** A family phone's call that didn't go through, offering to leave a message instead, until it's answered. */
    var messageOffer by mutableStateOf<MessageOffer?>(null)

    /** Who a message would be for, in which family, and why it's offered, such as "Mom didn't answer". `at` is when, in
     * elapsed milliseconds: a call that ended while Porch wasn't in front offers it when Porch is back, but not long after. */
    class MessageOffer(val family: FamilyCredential, val name: String, val title: String, val at: Long = SystemClock.elapsedRealtime()) {
        val recent: Boolean get() = SystemClock.elapsedRealtime() - at < 10 * 60_000L
    }

    /** The bedside's ringing call, so a later snapshot of the same call doesn't ring again. */
    private var incomingID: String? = null
    /** Calls a family phone already rang for, newest last. */
    private val rang = ArrayDeque<String>()
    private val trigger = CallTrigger()
    private var cancelOpening = false
    /** Who the bedside is calling, said while that call starts. */
    private var announcement: OutgoingAnnouncement? = null
    private var noticeGeneration = 0

    /** Whether a call screen is showing, so nothing else may ring or open. */
    val busy: Boolean get() = incoming != null || active != null || opening

    /** Already ringing for this call, or on it. A push for it must not be ended as a missed call. */
    fun owns(callID: String) = incoming?.call?.id?.equals(callID, ignoreCase = true) == true || active?.owns(callID) == true

    /** A call in progress, on a family phone or the bedside, which goes on while Porch isn't in front (decision 8 in
     * android/PLAN.md). */
    val continuing: Boolean get() = active != null

    /** Porch opened from a call's notification. It shows over the lock screen until the call rings here or is up, or
     * for 10 seconds if it ended meanwhile. */
    fun openForCall() {
        openedForCall = true
        val generation = ++openedGeneration
        app.scope.launch {
            delay(10_000)
            if (openedGeneration == generation) openedForCall = false
        }
    }

    /**
     * What Porch's call service shows, which keeps Porch running for a call while it isn't in front: a call in
     * progress, a call ringing through a notification, or Porch's own incoming screen on a family phone, quietly, so it
     * can go on ringing through a notification without the service starting from the background. A call's service
     * starts while Porch is in front, as it opens, since Android won't start one that records from the background.
     */
    fun updateService() {
        val call = active
        val ringing = incoming
        val system = app.systemCalls.notification
        when {
            call != null -> {
                NotificationManagerCompat.from(app).cancel(CallNotifications.INCOMING)
                // Android 11 and later need the microphone named for it to keep recording with the phone locked.
                CallService.show(app, CallNotifications.ONGOING, CallNotifications.ongoing(app, call.name, call.answeredAtMillis), serviceTypes(withMicrophone = true))
            }
            system != null -> {
                // The service may already be showing the in-progress notification. A new foreground id leaves the old one.
                NotificationManagerCompat.from(app).cancel(CallNotifications.ONGOING)
                CallService.show(app, CallNotifications.INCOMING, system, ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL)
            }
            ringing != null && ringing.familyPhone -> {
                NotificationManagerCompat.from(app).cancel(CallNotifications.ONGOING)
                CallService.show(app, CallNotifications.INCOMING,
                    CallNotifications.incoming(app, ringing.call.id, ringing.ringName, ringing.video, ringing.call.expiresAt, quiet = true),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL)
            }
            else -> CallService.stop(app)
        }
    }

    /** Answer was tapped on a family phone. Accept can still be in flight when the screen locks, and Android 14 will not
     * add the microphone to a call's service from the background, so name it now while Porch is in front. */
    fun noteAnswering() {
        val ringing = incoming?.takeIf { it.familyPhone } ?: return
        NotificationManagerCompat.from(app).cancel(CallNotifications.ONGOING)
        CallService.show(app, CallNotifications.INCOMING,
            CallNotifications.incoming(app, ringing.call.id, ringing.ringName, ringing.video, ringing.call.expiresAt, quiet = true),
            serviceTypes(withMicrophone = true))
    }

    /** Android 11 and later keep the microphone only while the call's service names it. */
    private fun serviceTypes(withMicrophone: Boolean): Int {
        val microphone = withMicrophone && Build.VERSION.SDK_INT >= 30 &&
            ContextCompat.checkSelfPermission(app, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        return if (microphone) ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            else ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL
    }

    /** Each snapshot, from the coordinator: rings for a call to this device, as iOS's familyChanged does. */
    fun noteLinks(links: FamilyLinks) {
        if (app.device.experience == PorchExperience.FAMILY) {
            for (link in links.links) {
                val state = link.state ?: continue
                val call = state.call ?: continue
                if (call.state != "pending" || call.to != state.me.id || call.kind != "call") continue
                // A call ringing through a notification while Porch was closed shows here once Porch is on screen.
                if (call.id in rang && !app.systemCalls.isRinging(call.id)) continue
                if (busy || !app.onScreen || !app.screenReady) continue
                rang.addLast(call.id)
                while (rang.size > 32) rang.removeFirst()
                // A phone caller, forwarded here while the bedside is away, shows their number as people write it.
                ring(call, link.credential, name = call.callerTitle(::displayNumber), photo = null, contact = null)
            }
            return
        }
        val credential = links.credential ?: return
        val state = links.state ?: return
        val call = state.call
        if (call == null || call.state != "pending" || call.to != state.me.id) {
            if (call == null || call.state == "ended") incomingID = null
            return
        }
        if (incomingID == call.id || busy || !app.onScreen || !app.screenReady) return
        incomingID = call.id
        val slots = slots()
        val contact = slots.incomingContact(call, state)
        // Someone without a keypad number still shows the photo Porch has for them.
        val photo = contact?.photoData ?: if (call.source != "phone") state.people.firstOrNull { it.id == call.from }?.photoID?.let { app.photos.familyMembers.data(it) } else null
        ring(call, credential, name = contact?.name ?: call.callerName, photo = photo, contact = contact)
    }

    private fun ring(call: FamilyCallRecord, credential: FamilyCredential, name: String, photo: ByteArray?, contact: CallContact?) {
        val ringing = IncomingCall(app, call, credential, name, photo, contact,
            onAnswered = { session -> show(session, name, photo) },
            onClosed = { if (incoming === it) { incoming = null; updateService() } })
        incoming = ringing
        openedForCall = false
        // Porch's own screen takes over from the notification, which rang while Porch was closed.
        app.systemCalls.handOver(call.id)
        updateService()
        ringing.start()
        if (app.systemCalls.takeAnswer(call.id)) ringing.answer()
    }

    /** A family phone calls the bedside person, or drops in when that's approved for it. */
    fun call(person: FamilyPerson, mode: NativeCall.Mode, family: FamilyCredential, dropIn: Boolean = false) {
        // A call ringing through a notification is not [busy] until its screen is up. Starting this one would take that
        // call's service, and a failed start would leave its in-progress notification behind.
        if (busy || app.systemCalls.notification != null) return
        opening = true
        error = null
        // Still in front: the call's service names the microphone now, as for Answer (noteAnswering). The call then goes
        // on if the phone locks before the server answers, since Android won't add it from the background (decision 8).
        CallService.show(app, CallNotifications.ONGOING, CallNotifications.ongoing(app, person.name), serviceTypes(withMicrophone = true))
        app.scope.launch {
            try {
                val session = app.coordinator.startCall(person, mode, dropIn = dropIn, family = family)
                // While the bedside is away, the call rang the person taking its calls: they're who didn't answer.
                val rang = session.call.forwarded?.to ?: person.name
                show(session, person.name, person.photoID?.let { app.photos.familyMembers.data(it) },
                    onUnanswered = { offerMessage(family, person.name, "$rang didn't answer") })
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // Their Porch app can't ring, so a message can wait there instead, as iOS offers. While the bedside is
                // away, so can it when the person taking its calls is on Do Not Disturb, and the server says why.
                val code = (e as? FamilyServiceException)?.code
                val away = app.coordinator.links.value.state(family)?.away != null
                if (code == "offline" || (away && code == "doNotDisturb"))
                    offerMessage(family, person.name, if (away) e.message ?: "${person.name}'s Porch isn't available" else "${person.name}'s Porch isn't available")
                else error = e.message ?: "Couldn't start the call."
            } finally {
                opening = false
                // It didn't start: nothing is left for the service to show.
                if (active == null) updateService()
            }
        }
    }

    /** The bedside presses a key, or taps a person: calls whoever is on that key, as iOS's call(slot:) does. */
    fun bedsideKey(digit: Int) {
        // Any key answers the messages notice, as on iOS: the messages and call keys mean Not now; a person's key calls
        // them instead.
        if (app.messages.notice != null) {
            val action = slots().action(digit)
            app.messages.declineNotice()
            if (action == KeypadAction.MESSAGES || action == KeypadAction.CALL_CONTROL) return
        }
        // While a call is still starting, the clock stays up but is no longer ready for a new one. The call-control
        // key cancels it, as the Cell2Jack does on iOS; the receiver does too, through [cancelPendingCall].
        if (opening) {
            if (slots().action(digit) == KeypadAction.CALL_CONTROL) cancelPendingCall()
            return
        }
        if (busy || !app.screenReady) return
        val slots = slots()
        val action = slots.action(digit)
        if (action == KeypadAction.MESSAGES) {
            if (!app.messages.play()) note(text("No new messages."))
            return
        }
        if (action == KeypadAction.CALL_CONTROL || action == KeypadAction.TOGGLE_VIDEO) {
            note(text(if (action == KeypadAction.CALL_CONTROL) "Use this key to answer or end a call."
                else "Use this key to turn your camera off or on during a video call."))
            return
        }
        slots.group(digit)?.let { call(it); return }
        val contact = slots.contact(digit) ?: run {
            note(text("No one is assigned to %@.\nPlease choose another number.", CallSlots.symbol(digit)))
            return
        }
        call(contact)
    }

    private fun call(contact: CallContact) =
        startBedsideCall(contact.familyMemberID, contact.name, contact.nativeCall.mode, contact.photoData, contact)

    /** A group key rings its people still on Porch at once, in the key's order, as iOS's does. Until the first check-in,
     * the server decides who that is. It has no phone to fall back to, so with none of them left it needs a caregiver. */
    private fun call(group: CallGroup) {
        val people = app.coordinator.links.value.state?.people
        val members = group.memberIDs.filter { id -> people == null || people.any { it.id == id } }
        if (members.isEmpty()) {
            error = text("Finish Porch setup") + "\n\n" + BedsideText.error(app, "Open caregiver mode and choose people on Porch for this key.")
            return
        }
        val contact = GroupAppearance.contact(app, group, people)
        startBedsideCall(null, contact.name, group.mode, contact.photoData, contact, group = members)
    }

    /** `group`: the people a group key rings at once, in its order, in place of `memberID`. */
    private fun startBedsideCall(memberID: String?, name: String, mode: NativeCall.Mode, photo: ByteArray?, contact: CallContact?,
        group: List<String>? = null) {
        if (app.device.credential(PorchExperience.BEDSIDE) == null || opening) {
            error = text("Check People and Drop-in in caregiver mode, then try again.")
            return
        }
        if (!trigger.allowLaunch(SystemClock.elapsedRealtime() / 1_000.0)) return
        cancelOpening = false
        app.cell2jack.record("callStartRequested", "digitSource" to "shared touch/keyboard/USB handler")
        opening = true
        // Said while the call is set up, so whoever pressed the key hears straight away who they're calling.
        val announcement = OutgoingAnnouncement(app, name)
        this.announcement = announcement
        // Who a message is for when no one answers: the person on the key, or everyone a group key rang.
        val recipients = group ?: listOfNotNull(memberID)
        app.scope.launch {
            try {
                // Someone with a phone number rings on Porch for the fallback wait, then on their phone (PorchCall).
                val wait = if (contact?.phoneNumber == null) 45 else CallPreferences.fallbackSeconds(app.settings)
                val session = if (group != null) app.coordinator.startGroupCall(group, name, mode, waitSeconds = wait)
                    else app.coordinator.startCall(memberID, name, mode, dropIn = false, waitSeconds = wait)
                if (cancelOpening || !app.onScreen) {
                    announcement.stop()
                    session.end()
                    app.cell2jack.record("pendingCallCancelled")
                    return@launch
                }
                app.cell2jack.record("callSessionCreated")
                val unanswered = recipients.takeIf { it.isNotEmpty() }?.let { ids -> { leaveMessage(ids, name, photo, mode, BedsideVoicemail.Reason.UNANSWERED) } }
                show(session.copy(peerContact = contact), name, photo, announcement, contact, unanswered)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (cancelOpening) { announcement.stop(); return@launch }
                app.cell2jack.record("callStartFailed", "error" to e.message)
                // They're on Do Not Disturb on their phone: never their regular phone either. A message, as when their
                // Porch can't ring, or else just that they aren't available. As on iOS.
                if ((e as? FamilyServiceException)?.code == "doNotDisturb") {
                    // A group key's message goes to both, and "didn't answer" reads right for two people.
                    if (recipients.isNotEmpty() && CallPreferences.leaveMessageWhenUnanswered(app.settings)) {
                        announcement.finished()
                        if (!cancelOpening) leaveMessage(recipients, name, photo, mode,
                            if (group == null) BedsideVoicemail.Reason.UNAVAILABLE else BedsideVoicemail.Reason.UNANSWERED)
                    } else { announcement.stop(); note(text("%@ isn't available right now.", name)) }
                    return@launch
                }
                // Their Porch app can't ring, or they have no Porch app, so their phone can. Only a confirmed "offline":
                // a lost answer may still have started a Porch call.
                if (contact?.phoneNumber != null && (e as? FamilyServiceException)?.code == "offline" && app.onScreen && active == null) {
                    val call = PorchCall(app, null, name, photo, announcement, contact, phoneOnly = true, onClosed = ::closed)
                    active = call
                    // Still in front: the call's service starts now, so the call goes on if the bedside leaves Porch.
                    updateService()
                    call.start()
                    return@launch
                }
                if (recipients.isNotEmpty() && (e as? FamilyServiceException)?.code == "offline" && CallPreferences.leaveMessageWhenUnanswered(app.settings)) {
                    // Their Porch app can't ring and there's no phone to try: leave a message, as for a missed call. The
                    // message screen says they aren't available, so it waits for who was called to be said. A group's
                    // "didn't answer" reads right for two people.
                    announcement.finished()
                    if (!cancelOpening) leaveMessage(recipients, name, photo, mode,
                        if (group == null) BedsideVoicemail.Reason.UNAVAILABLE else BedsideVoicemail.Reason.UNANSWERED)
                    return@launch
                }
                announcement.stop()
                error = text("Couldn't call %@", name) + "\n\n" + BedsideText.error(app, e.message ?: "Couldn't start the call.")
            } finally {
                opening = false
                this@CallCenter.announcement = null
            }
        }
    }

    /** The call-control key or the receiver while a bedside call is still starting: it doesn't open. As on iOS, the
     * bedside stays opening until that request is answered and the call ended, so no new call can start meanwhile and
     * pick the cancelled one back up. */
    fun cancelPendingCall(): String {
        if (!opening) return "no call"
        cancelOpening = true
        announcement?.stop()
        note(text("Ending call…"))
        return "cancel pending call requested"
    }

    /**
     * Porch left the screen. A family phone's ringing goes on through a notification, and a call in progress goes on
     * with the camera off, on a family phone or the bedside, as on iOS (decision 8 in android/PLAN.md).
     */
    fun leftScreen() {
        incoming?.leftScreen()
        active?.leftForeground()
        // A family call still being placed goes on with the phone locked, as one already up does: its service started
        // when it was placed. The bedside's call service starts once the call opens (show), so one still starting ends.
        if (!opening || app.device.experience != PorchExperience.FAMILY) cancelPendingCall()
        // A push announced a call Porch's screen hadn't shown yet.
        app.systemCalls.leftScreen()
    }

    /** Porch is back on screen: a call in progress turns its camera back on if Porch turned it off, and a call whose
     * notification's Answer opened Porch, already showing here, is answered. */
    fun cameOnScreen() {
        active?.returnedToForeground()
        incoming?.let { if (app.systemCalls.takeAnswer(it.call.id)) it.answer() }
    }

    private fun show(session: FamilyCallSession, name: String, photo: ByteArray?, announcement: OutgoingAnnouncement? = null,
        contact: CallContact? = null, onUnanswered: (() -> Unit)? = null) {
        val call = PorchCall(app, session, name, photo, announcement, contact, onClosed = ::closed, onUnanswered = onUnanswered)
        active = call
        openedForCall = false
        updateService()
        // Answered or placed just as Porch left the screen, which stopped its check-ins: a family phone's call needs them.
        if (!app.onScreen && continuing) app.coordinator.start()
        call.start()
    }

    /** As iOS's `offerVoicemail`: a message for someone a family phone couldn't reach, unless their family turned
     * messages off, when it only says why. A family call goes on while Porch isn't in front, so one that ends there
     * offers it once Porch is back. */
    private fun offerMessage(family: FamilyCredential, name: String, title: String) {
        if (app.coordinator.links.value.state(family)?.messagesEnabled == false) {
            // This family can't take one. Drop an offer still held for them, so it doesn't show under the explanation.
            if (messageOffer?.family?.deviceID == family.deviceID) messageOffer = null
            error = if (title.endsWith("isn't available")) "$name isn't available on Porch right now." else "$title."
            return
        }
        messageOffer = MessageOffer(family, name, title)
    }

    /**
     * A Porch call that wasn't answered, and didn't ring through to a regular phone, records a message for that family
     * member, as iOS's `leaveMessage` does: only with Leave a message if no one answers on, and with Porch in front. A
     * group key's message goes to each of its people.
     */
    private fun leaveMessage(memberIDs: List<String>, name: String, photo: ByteArray?, mode: NativeCall.Mode, reason: BedsideVoicemail.Reason) {
        if (!CallPreferences.leaveMessageWhenUnanswered(app.settings) || !app.onScreen || active != null || incoming != null || voicemail != null) return
        voicemail = BedsideVoicemail(app, memberIDs, name, photo, video = mode == NativeCall.Mode.VIDEO, reason,
            onClosed = { if (voicemail === it) voicemail = null })
    }

    private fun closed(call: PorchCall) {
        if (active !== call) return
        active = null
        updateService()
        // It went on while Porch wasn't in front. Now Porch stops checking in, as it does when it closes.
        if (!app.onScreen) app.coordinator.pause()
    }

    private fun note(text: String) {
        notice = text
        val generation = ++noticeGeneration
        app.scope.launch {
            delay(5_000)
            if (noticeGeneration == generation) notice = null
        }
    }

    private fun slots(): CallSlots = try { CallSlots.load(app.settings, app.photos) } catch (_: Exception) { CallSlots() }
    private fun text(english: String, vararg arguments: Any?) = BedsideText.string(app, english, *arguments)
}
