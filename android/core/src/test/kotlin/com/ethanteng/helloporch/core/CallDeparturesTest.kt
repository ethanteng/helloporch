package com.ethanteng.helloporch.core

import com.ethanteng.helloporch.core.CallDepartures.Outcome
import com.ethanteng.helloporch.core.CallDepartures.Person
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest

/** Which departures end a call: a real hangup does, and LiveKit rejoining after a dropped connection doesn't. */
class CallDeparturesTest {
    private val mom = Person("mom", phone = false)
    private val david = Person("david", phone = false)
    private val bank = Person("bank", phone = true)
    private val phone = Person("phone", phone = true)

    private fun call(vararg people: Person, bedside: Boolean = false, onPhone: Boolean = false, switching: Boolean = false, connected: Boolean = true) =
        CallDepartures(people.toList(), bedside, onPhone, "phone", switching, connected)

    @Test fun aDroppedConnectionReportsEveryoneLeavingAndTheCallGoesOn() {
        assertEquals(Outcome.IGNORED, call().left("mom", rejoining = true))
        assertEquals(Outcome.IGNORED, call(bedside = true).left("david", rejoining = true))
        assertEquals(Outcome.IGNORED, call(onPhone = true).left("phone", rejoining = true))
        // One of several: nobody is said to have left the call.
        assertEquals(Outcome.IGNORED, call(david).left("mom", rejoining = true))
    }

    @Test fun aQueuedDepartureDoesNotEndACallWithTheSamePersonBack() {
        assertEquals(Outcome.IGNORED, call(phone, onPhone = true).left("phone", rejoining = false))
        assertEquals(Outcome.IGNORED, call(mom).left("mom", rejoining = false))
        assertEquals(Outcome.IGNORED, call(david, bedside = true).left("david", rejoining = false))
        assertEquals(Outcome.PHONE_ENDED, call(onPhone = true).left("phone", rejoining = false))
    }

    @Test fun aSnapshotTakenWhileRejoiningIsUnknownEvenIfTheRoomIsBackNow() {
        var connected = false
        val snapshot = connectedRoomSnapshot({ connected }) {
            connected = true
            emptyMap<String, Person>()
        }
        assertNull(snapshot)
    }

    @Test fun aSnapshotCrossingAFullRejoinCannotReportAnEmptyRoom() {
        val restored = mapOf("phone" to phone)
        var reads = 0
        // The room is connected both before and after, but the participant map was replaced during the read.
        val snapshot = connectedRoomSnapshot({ true }) {
            if (reads++ == 0) emptyMap() else restored
        }
        assertNull(snapshot)
        assertEquals(restored, connectedRoomSnapshot({ true }) { restored })
    }

    @Test fun aSnapshotCrossingTheStartOfAReconnectIsUnknown() {
        var connected = true
        val snapshot = connectedRoomSnapshot({ connected }) {
            connected = false
            emptyMap<String, Person>()
        }
        assertNull(snapshot)
        // A genuinely empty room in a stable connection still supports a real hangup.
        assertEquals(emptyMap(), connectedRoomSnapshot({ true }) { emptyMap<String, Person>() })
    }

    @Test fun aRealHangupEndsTheCall() {
        assertEquals(Outcome.ENDED, call().left("mom", rejoining = false))
        assertEquals(Outcome.ENDED, call(bedside = true).left("david", rejoining = false))
        assertEquals(Outcome.PHONE_ENDED, call(onPhone = true).left("phone", rejoining = false))
        assertEquals(Outcome.PHONE_ENDED, call(onPhone = true, connected = false).left("phone", rejoining = false), "it can hang up unanswered")
    }

    @Test fun theCallGoesOnWhileSomeoneIsStillOnIt() {
        assertEquals(Outcome.GOES_ON, call(david).left("mom", rejoining = false))
        assertEquals(Outcome.GOES_ON, call(david).afterRejoin())
        // The caregiver stays on with the bank once Mom leaves. Mom is never left alone with it.
        assertEquals(Outcome.GOES_ON, call(bank).left("mom", rejoining = false))
        assertEquals(Outcome.GOES_ON, call(bank).afterRejoin())
        assertEquals(Outcome.ENDED, call(bank, bedside = true).left("david", rejoining = false))
        assertEquals(Outcome.ENDED, call(bank, bedside = true).afterRejoin())
    }

    @Test fun whoeverHungUpDuringTheDropEndsTheCallOnceItIsBack() {
        assertEquals(Outcome.GOES_ON, call(mom).afterRejoin())
        assertEquals(Outcome.ENDED, call().afterRejoin())
        assertEquals(Outcome.GOES_ON, call(phone, onPhone = true).afterRejoin())
        assertEquals(Outcome.PHONE_ENDED, call(onPhone = true).afterRejoin())
    }

    @Test fun aCallStillRingingOrMovingToTheirPhoneIsLeftAlone() {
        assertEquals(Outcome.GOES_ON, call(connected = false).afterRejoin(), "nobody has answered yet")
        assertEquals(Outcome.GOES_ON, call(connected = false).left("translator", rejoining = false))
        for (onPhone in listOf(false, true)) {
            assertEquals(Outcome.IGNORED, call(onPhone = onPhone, switching = true).afterRejoin())
            assertEquals(Outcome.IGNORED, call(onPhone = onPhone, switching = true).left("mom", rejoining = false))
        }
    }

    /** Counts how often the wait ran out. */
    private class Waited(scope: TestScope) {
        var times = 0
        val wait = RejoinWait(scope) { times++ }
    }

    @Test fun theOthersGetTenSecondsToComeBack() = runTest {
        val waited = Waited(this)
        waited.wait.start()
        advanceTimeBy(RejoinWait.MILLISECONDS)
        assertTrue(waited.wait.waiting)
        assertEquals(0, waited.times)
        runCurrent()
        assertFalse(waited.wait.waiting)
        assertEquals(1, waited.times)
    }

    @Test fun aCallThatEndsStopsTheWait() = runTest {
        val waited = Waited(this)
        waited.wait.start()
        advanceTimeBy(5_000)
        waited.wait.cancel()
        assertFalse(waited.wait.waiting)
        advanceTimeBy(60_000)
        assertEquals(0, waited.times)
    }

    @Test fun droppingAgainStartsTheWaitOver() = runTest {
        val waited = Waited(this)
        waited.wait.start()
        advanceTimeBy(8_000)
        waited.wait.start()
        advanceTimeBy(8_000)
        assertEquals(0, waited.times)
        advanceTimeBy(2_001)
        assertEquals(1, waited.times)
    }
}
