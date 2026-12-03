package com.ethanteng.helloporch.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject

/** The call screen's line once a call is connected, and how long it has been on, as on iOS. */
class ConnectedCallTest {
    @Test fun theLineCountsOnceTheAnswerTimeIsKnown() {
        assertEquals("Video call connected", ConnectedCall.VIDEO.status(null, BedsideLanguage.ENGLISH))
        assertEquals("Video call · 4:12", ConnectedCall.VIDEO.status(252, BedsideLanguage.ENGLISH))
        assertEquals("Voice call · 0:07", ConnectedCall.VOICE.status(7, BedsideLanguage.ENGLISH))
        assertEquals("Phone call · 1:02:03", ConnectedCall.PHONE.status(3723, BedsideLanguage.ENGLISH))
        assertEquals("Phone call · 0:00", ConnectedCall.PHONE.status(-4, BedsideLanguage.ENGLISH), "a clock a little behind never counts backwards")
    }

    @Test fun everyLanguageSaysTheLineWithTheTimeLeftToRight() {
        for (language in BedsideLanguage.entries.filter { it != BedsideLanguage.ENGLISH }) {
            for (kind in ConnectedCall.entries) {
                val english = kind.status(null, BedsideLanguage.ENGLISH)
                assertNotEquals(english, kind.status(null, language), "$language")
                val line = kind.status(252, language)
                assertTrue("4:12" in line, "$language: $line")
                assertFalse(english.removeSuffix(" connected") in line, "$language: $line")
            }
        }
        assertEquals("Videollamada · 4:12", ConnectedCall.VIDEO.status(252, BedsideLanguage.SPANISH))
        // Hebrew isolates the time, so 4:12 keeps its own direction in a right-to-left line.
        assertEquals("שיחת וידאו · ⁨4:12⁩", ConnectedCall.VIDEO.status(252, BedsideLanguage.HEBREW))
    }

    @Test fun someoneRungInCountsFromWhenTheCallWasAnswered() {
        val state = PorchJson.parseToJsonElement(File(System.getProperty("porch.fixtures"), "family-answered-call.json").readText())
            .jsonObject.getValue("state").jsonObject
        val call = state.getValue("call").jsonObject
        val answered = PorchJson.decodeFromJsonElement(FamilyCallRecord.serializer(), call)
        assertEquals(1_800_000_600, answered.answeredAt)
        assertNull(answered.callAcceptedAt, "only someone rung in gets it")
        val rungIn = PorchJson.decodeFromJsonElement(FamilyCallRecord.serializer(),
            JsonObject(call + mapOf("acceptedAt" to JsonPrimitive(1_800_000_900), "callAcceptedAt" to JsonPrimitive(1_800_000_600))))
        assertEquals(1_800_000_600, rungIn.answeredAt)
    }
}
