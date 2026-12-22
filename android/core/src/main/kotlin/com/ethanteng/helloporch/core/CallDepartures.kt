package com.ethanteng.helloporch.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Whether a call goes on when someone leaves its room, as iOS's call screen decides it. When this device's connection
 * drops, LiveKit may rejoin the room, and then reports everyone as leaving though nobody did.
 * Whoever really hung up meanwhile is never reported, so the room is looked at again once it's back ([afterRejoin]).
 */
data class CallDepartures(
    /** Everyone else in the room now, without the call translator, who isn't someone to stay on the call with. */
    val people: List<Person>,
    /** The bedside on a Porch call. It's never left on with only a phone a family caregiver added, such as a bank. The
     * caregiver stays on with it when the bedside leaves. */
    val bedside: Boolean,
    /** The bedside calling someone's regular phone, which is [phoneIdentity] in the room. */
    val onPhone: Boolean,
    val phoneIdentity: String,
    /** Leaving the Porch room for one with their phone, which isn't the call ending. */
    val switchingToPhone: Boolean,
    /** Someone has been on the call. */
    val connected: Boolean,
) {
    /** `phone`: a regular phone, not Porch. */
    data class Person(val identity: String?, val phone: Boolean)

    enum class Outcome { IGNORED, GOES_ON, ENDED, PHONE_ENDED }

    /** LiveKit says `identity` left. A queued departure can arrive after that identity is back in the room. */
    fun left(identity: String?, rejoining: Boolean): Outcome = when {
        rejoining || (identity != null && people.any { it.identity == identity }) -> Outcome.IGNORED
        onPhone && identity == phoneIdentity -> Outcome.PHONE_ENDED
        onPhone || switchingToPhone -> Outcome.IGNORED
        else -> porchCall()
    }

    /** This device has been back in the room for a while. */
    fun afterRejoin(): Outcome = when {
        switchingToPhone -> Outcome.IGNORED
        onPhone -> if (people.any { it.identity == phoneIdentity }) Outcome.GOES_ON else Outcome.PHONE_ENDED
        else -> porchCall()
    }

    private fun porchCall() = if (connected && people.none { !bedside || !it.phone }) Outcome.ENDED else Outcome.GOES_ON
}

/** LiveKit replaces its participant map as the room changes, and restores it before marking a rejoin connected.
 * A read crossing either transition is unknown, even if the room is connected by the end of the read. */
fun <K, V> connectedRoomSnapshot(connected: () -> Boolean, participants: () -> Map<K, V>): Map<K, V>? {
    if (!connected()) return null
    val snapshot = participants()
    if (!connected() || snapshot !== participants()) return null
    return snapshot
}

/** Gives the others a little while to come back once this device has rejoined a call, as their connection may have
 * dropped too, then calls [check]. */
class RejoinWait(private val scope: CoroutineScope, private val check: () -> Unit) {
    private var job: Job? = null
    val waiting get() = job != null

    fun start() {
        cancel()
        job = scope.launch {
            delay(MILLISECONDS)
            job = null
            check()
        }
    }

    /** The call ended, or the connection dropped again. */
    fun cancel() {
        job?.cancel()
        job = null
    }

    companion object {
        const val MILLISECONDS = 10_000L
    }
}
