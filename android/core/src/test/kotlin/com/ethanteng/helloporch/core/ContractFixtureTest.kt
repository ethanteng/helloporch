package com.ethanteng.helloporch.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** The server's own responses, saved by tests/contract-fixtures.test.mjs. PorchCore's tests decode the same files, so a
 * server change that breaks either app fails CI. */
class ContractFixtureTest {
    private fun fixture(name: String): JsonObject =
        PorchJson.parseToJsonElement(File(System.getProperty("porch.fixtures"), "$name.json").readText()).jsonObject
    private fun snapshot(name: String) = PorchJson.decodeFromJsonElement(FamilySnapshot.serializer(), fixture(name).getValue("state"))

    @Test fun everySavedSnapshotDecodes() {
        val bedside = snapshot("bedside-poll")
        assertEquals(PorchExperience.BEDSIDE, bedside.me.role)
        assertEquals(listOf("Ethan" to "ios", "Lee" to "android"), bedside.people.map { it.name to it.platform })
        assertEquals(listOf("Sam"), bedside.invitations?.map { it.name })
        // Keys follow invitations accepted in the last day, so the bedside learns when each person joined.
        assertEquals(listOf(bedside.serverTime, bedside.serverTime), bedside.people.map { it.joinedAt })
        assertNull(bedside.bedsidePhone, "only caregivers hear the phone is out")
        val family = snapshot("family-poll")
        assertEquals(true, family.me.caregiver); assertNull(family.call)
        assertEquals(0, family.waitingMessages); assertNull(family.messagePlayedAt)
        // Out for 10 minutes, through the phone adapter.
        assertEquals(BedsidePhone(since = 1800000000, kind = "adapter"), family.bedsidePhone)
        val ringing = snapshot("family-incoming-call")
        assertEquals("pending", ringing.call?.state); assertEquals("Mom", ringing.call?.callerName)
        // An answered call has no time limit: Number.MAX_SAFE_INTEGER, more than 32 bits.
        val answered = snapshot("family-answered-call")
        assertEquals("accepted", answered.call?.state); assertEquals(9007199254740991L, answered.call?.expiresAt)
        // Mom is on these calls from the moment hers rings, and on none before.
        assertFalse(family.bedsideIsOnCall); assertTrue(ringing.bedsideIsOnCall); assertTrue(answered.bedsideIsOnCall)
        assertEquals(false, family.bedsideOnCall, "sent when it's false, so it isn't taken for an older server")
        assertTrue(family.copy(busy = true, bedsideOnCall = null).bedsideIsOnCall, "an older server only says the household is busy")
    }

    /** Mom is away with her calls going to Lee until a day later, and Lee's Android phone rings with Ethan's video call
     * for her: an ordinary call, with no drop-ins meanwhile. */
    @Test fun aForwardedCallDecodes() {
        val ringing = snapshot("family-forwarded-call")
        assertEquals(BedsideAway(toID = ringing.me.id, to = "Lee", until = 1800087000, by = "Ethan", at = 1800000600), ringing.away)
        assertEquals("Calls ring you", ringing.away?.status(ringing.me.id))
        val call = ringing.call
        assertEquals(ForwardedCall("Mom", "Lee"), call?.forwarded)
        assertEquals("For Mom", call?.forwarded?.note)
        assertEquals(ringing.me.id, call?.to); assertEquals("call", call?.kind); assertEquals("porch", call?.source)
        assertEquals("Ethan", call?.callerName); assertEquals(NativeCall.Mode.VIDEO, call?.mode)
        assertFalse(ringing.dropInEnabled)
        assertEquals(emptyList(), ringing.dropInModes, "Drop in is off while away")
        assertNull(CallGuestRules.bedsideID(call!!, ringing.me.id), "no bedside to add people or translate for")
        assertFalse(CallGuestRules.withBedside(call))
        // The household is busy, but not with Mom.
        assertTrue(ringing.busy); assertFalse(ringing.bedsideIsOnCall)
    }

    @Test fun caregiverStateAndErrorsDecode() {
        val response = fixture("caregiver-admin")
        val state = PorchJson.decodeFromJsonElement(FamilySnapshot.serializer(), response.getValue("state"))
        assertEquals(BedsidePhone(since = 1800000000, kind = "adapter"), state.bedsidePhone)
        val admin = PorchJson.decodeFromJsonElement(FamilyAdminState.serializer(), response.getValue("admin"))
        assertEquals(listOf("Ethan", "Lee"), admin.people.map { it.name })
        assertEquals("Another call is already in progress.", fixture("error-busy").getValue("error").jsonPrimitive.content)
    }
}
