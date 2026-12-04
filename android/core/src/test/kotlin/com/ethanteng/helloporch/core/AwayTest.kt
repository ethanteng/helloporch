package com.ethanteng.helloporch.core

import com.ethanteng.helloporch.core.ModelFixtures.parsed
import com.ethanteng.helloporch.core.ModelFixtures.snapshot
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class AwayTest {
    private val zone = ZoneId.of("America/Los_Angeles")
    /** Friday, December 4, 2026, 10 AM in California. */
    private val now = ZonedDateTime.of(2026, 12, 4, 10, 0, 0, 0, zone).toInstant()
    private fun at(day: Int, hour: Int, minute: Int = 0, month: Int = 12) = ZonedDateTime.of(2026, month, day, hour, minute, 0, 0, zone).toEpochSecond()
    private fun away(until: Long? = null, toID: String = "lee") = BedsideAway(toID, "Lee", until, "Ethan", 1800000600)

    /** Every snapshot and caregiver state carries it only while it's on; older servers never do. */
    @Test fun snapshotsAndCaregiverStateCarryAwayOnlyWhileItsOn() {
        val on = snapshot(extra = mapOf("away" to mapOf("toID" to "lee", "to" to "Lee", "until" to 1800087000, "by" to "Ethan", "at" to 1800000600)))
        assertEquals(BedsideAway("lee", "Lee", 1800087000, "Ethan", 1800000600), on.away)
        assertNull(snapshot().away)
        val atBedside = parsed<FamilyAdminState>("""{"householdName":"Mom","dropInEnabled":true,"people":[],"away":{"toID":"tom","to":"Tom","by":"Mom","at":1800000600,"atBedside":true}}""")
        assertEquals(BedsideAway("tom", "Tom", null, "Mom", 1800000600, atBedside = true), atBedside.away)
        assertNull(parsed<FamilyAdminState>("""{"householdName":"Mom","dropInEnabled":true,"people":[]}""").away)
    }

    @Test fun theCardSaysWhereCallsGo() {
        assertEquals("Calls go to Lee", away().status("ethan"))
        assertEquals("Calls go to Lee", away().status(null))
        assertEquals("Calls ring you", away().status("lee"))
        assertTrue(away().ringsMe("lee")); assertFalse(away().ringsMe("ethan"))
    }

    @Test fun untilReadsByHowFarOffItIs() {
        assertEquals("Until today, 5 PM", away(at(4, 17)).untilText(now, zone))
        assertEquals("Until tomorrow, 9 AM", away(at(5, 9)).untilText(now, zone))
        assertEquals("Until Tue, 9 AM", away(at(8, 9)).untilText(now, zone))
        assertEquals("Until Thu, 9 AM", away(at(10, 9)).untilText(now, zone), "six days off is still this week")
        assertEquals("Until Dec 11, 9 AM", away(at(11, 9)).untilText(now, zone), "a week off reads as the date")
        assertEquals("Until Jan 20, 9:30 PM", away(ZonedDateTime.of(2027, 1, 20, 21, 30, 0, 0, zone).toEpochSecond()).untilText(now, zone))
        assertNull(away().untilText(now, zone), "until someone ends it")
        // Late in the evening, tomorrow is still tomorrow, by the phone's own clock.
        assertEquals("Until tomorrow, 9 AM", away(at(5, 9)).untilText(ZonedDateTime.of(2026, 12, 4, 23, 50, 0, 0, zone).toInstant(), zone))
    }

    @Test fun theRowAndTheBannerSayHowLongOrJustThatItsOn() {
        assertEquals("Until Tue, 9 AM", away(at(8, 9)).summary(now, zone))
        assertEquals("On", away().summary(now, zone))
        assertEquals("Away until Tue, 9 AM", away(at(8, 9)).title(now, zone))
        assertEquals("Away", away().title(now, zone))
        // The phone's own way of writing the time, such as 24 hours.
        assertEquals("Away until Tue, 09:00", away(at(8, 9)).title(now, zone) { "%02d:%02d".format(it.hour, it.minute) })
    }

    @Test fun timesAreWrittenAsPeopleSayThem() {
        assertEquals("9 AM", AwayTime.clock(LocalTime.of(9, 0)))
        assertEquals("9:05 AM", AwayTime.clock(LocalTime.of(9, 5)))
        assertEquals("12 PM", AwayTime.clock(LocalTime.NOON))
        assertEquals("12 AM", AwayTime.clock(LocalTime.MIDNIGHT))
        assertEquals("11:45 PM", AwayTime.clock(LocalTime.of(23, 45)))
    }

    @Test fun theAwayPageEndsAtNineInTheMorning() {
        assertEquals(at(5, 9), AwayTime.endAt(AwayTime.End.TOMORROW, null, now, zone))
        assertEquals(at(11, 9), AwayTime.endAt(AwayTime.End.WEEK, null, now, zone))
        assertEquals(at(19, 9), AwayTime.endAt(AwayTime.End.DAY, LocalDate.of(2026, 12, 19), now, zone))
        assertEquals(at(5, 9), AwayTime.endAt(AwayTime.End.DAY, null, now, zone), "no day chosen yet is tomorrow")
        assertNull(AwayTime.endAt(AwayTime.End.OPEN, null, now, zone))
        // 9 AM by the clock on the wall, across the change to summer time.
        assertEquals(ZonedDateTime.of(2027, 3, 15, 9, 0, 0, 0, zone).toEpochSecond(), AwayTime.at(LocalDate.of(2027, 3, 15), zone))
    }

    @Test fun anAwayThatsOnShowsItsChoices() {
        assertEquals(AwayTime.End.OPEN to null, AwayTime.choice(null, now, zone))
        assertEquals(AwayTime.End.TOMORROW to null, AwayTime.choice(at(5, 9), now, zone))
        assertEquals(AwayTime.End.WEEK to null, AwayTime.choice(at(11, 9), now, zone))
        assertEquals(AwayTime.End.DAY to LocalDate.of(2026, 12, 8), AwayTime.choice(at(8, 9), now, zone))
        // Set yesterday for "tomorrow": today, as a day.
        assertEquals(AwayTime.End.DAY to LocalDate.of(2026, 12, 4), AwayTime.choice(at(4, 9), ZonedDateTime.of(2026, 12, 4, 8, 0, 0, 0, zone).toInstant(), zone))
    }

    @Test fun chooseADayOffersUpToNinetyDays() {
        assertEquals(LocalDate.of(2026, 12, 5), AwayTime.firstDay(now, zone), "9 AM has passed today")
        assertEquals(LocalDate.of(2026, 12, 4), AwayTime.firstDay(ZonedDateTime.of(2026, 12, 4, 8, 0, 0, 0, zone).toInstant(), zone))
        val last = AwayTime.lastDay(now, zone)
        assertEquals(LocalDate.of(2027, 3, 4), last, "9 AM ninety days on is before 10 AM, still within the limit")
        assertTrue(AwayTime.at(last, zone) <= now.epochSecond + 90 * 86_400)
        assertTrue(AwayTime.at(last.plusDays(1), zone) > now.epochSecond + 90 * 86_400)
        val early = ZonedDateTime.of(2026, 12, 4, 8, 0, 0, 0, zone).toInstant()
        assertEquals(LocalDate.of(2027, 3, 3), AwayTime.lastDay(early, zone), "9 AM ninety days from 8 AM is too late")
    }

    @Test fun aChosenDayReadsAsItsDay() {
        assertEquals("Today, 9 AM", AwayTime.dayLabel(LocalDate.of(2026, 12, 4), now, zone))
        assertEquals("Tomorrow, 9 AM", AwayTime.dayLabel(LocalDate.of(2026, 12, 5), now, zone))
        assertEquals("Saturday, 9 AM", AwayTime.dayLabel(LocalDate.of(2026, 12, 5), ZonedDateTime.of(2026, 12, 3, 10, 0, 0, 0, zone).toInstant(), zone))
        assertEquals("Wednesday, 9 AM", AwayTime.dayLabel(LocalDate.of(2026, 12, 9), now, zone))
        assertEquals("Dec 20, 9 AM", AwayTime.dayLabel(LocalDate.of(2026, 12, 20), now, zone))
    }

    @Test fun startSaysWhatAwayDoes() {
        assertEquals("Mom’s Porch won’t ring. Then it rings again by itself.", AwayTime.hint("Mom", ends = true))
        assertEquals("Mom’s Porch won’t ring until you end it.", AwayTime.hint("Mom", ends = false))
    }

    @Test fun theBedsideSaysItInItsLanguage() {
        assertEquals(listOf("Calls go to Lee", "Until Saturday 9 AM"), away(at(5, 9)).bedsideLines(BedsideLanguage.ENGLISH, "Saturday 9 AM"))
        assertEquals(listOf("Calls go to Lee"), away().bedsideLines(BedsideLanguage.ENGLISH, null))
        assertEquals(listOf("来电转给Lee", "到星期六 上午9时为止"), away(at(5, 9)).bedsideLines(BedsideLanguage.SIMPLIFIED_CHINESE, "星期六 上午9时"))
        // Hebrew isolates the name, so a Latin name keeps its order in a right-to-left line.
        assertEquals(listOf("השיחות מועברות אל ⁨Lee⁩", "עד ⁨שבת⁩"), away(at(5, 9)).bedsideLines(BedsideLanguage.HEBREW, "שבת"))
        for (language in BedsideLanguage.entries.filter { it != BedsideLanguage.ENGLISH }) {
            assertTrue(away().bedsideLines(language, null).single().contains("Lee"), language.code)
        }
    }

    @Test fun theBedsideWritesTheEndWithItsOwnFormatter() {
        val english = BedsideLanguage.ENGLISH
        assertEquals("j", AwayTime.bedsideSkeleton(at(4, 17), now, zone, english, twelveHour = true))
        assertEquals("jmm", AwayTime.bedsideSkeleton(at(4, 17, 30), now, zone, english, twelveHour = true))
        assertEquals("EEEEj", AwayTime.bedsideSkeleton(at(5, 9), now, zone, english, twelveHour = true))
        assertEquals("EEEEj", AwayTime.bedsideSkeleton(at(10, 9), now, zone, english, twelveHour = true))
        assertEquals("MMMMdj", AwayTime.bedsideSkeleton(at(11, 9), now, zone, english, twelveHour = true))
    }

    @Test fun onTheHourKoreanAndTwentyFourHourLanguagesKeepTheMinutes() {
        // As iOS: Korean's weekday pattern would drop the hour's 시, and "9" alone doesn't read as a time on a 24-hour clock.
        assertEquals("EEEEjmm", AwayTime.bedsideSkeleton(at(5, 9), now, zone, BedsideLanguage.KOREAN, twelveHour = true))
        assertEquals("EEEEjmm", AwayTime.bedsideSkeleton(at(5, 9), now, zone, BedsideLanguage.SPANISH, twelveHour = false))
        assertEquals("EEEEj", AwayTime.bedsideSkeleton(at(5, 9), now, zone, BedsideLanguage.TAGALOG, twelveHour = true))
    }

    @Test fun dropInsAreOffWhileAway() {
        val approved = snapshot(role = "family", dropInEnabled = true).let { it.copy(me = it.me.copy(permissions = DropInPermissions(audio = true, video = false))) }
        assertEquals(listOf(NativeCall.Mode.VOICE), approved.dropInModes)
        assertEquals(emptyList(), approved.copy(away = away()).dropInModes)
        val everyone = snapshot(role = "family", dropInEnabled = true, extra = mapOf("everyCall" to mapOf("by" to "Tom", "at" to 1)))
        assertEquals(listOf(NativeCall.Mode.VOICE, NativeCall.Mode.VIDEO), everyone.dropInModes)
        assertEquals(emptyList(), everyone.copy(away = away()).dropInModes)
        assertEquals(emptyList(), snapshot(role = "family", dropInEnabled = false).dropInModes)
    }

    @Test fun callsRingWhoeverTakesTheBedsidesCalls() {
        val family = snapshot(me = "ethan", role = "family")
        assertTrue(family.canCallBedside(bedsideOnline = true))
        assertFalse(family.canCallBedside(bedsideOnline = false))
        assertTrue(family.copy(away = away()).canCallBedside(bedsideOnline = false), "the server forwards it")
        assertFalse(family.copy(away = away(toID = "ethan")).canCallBedside(bedsideOnline = false), "the person taking them rings the bedside")
        assertTrue(family.copy(away = away(toID = "ethan")).canCallBedside(bedsideOnline = true))
        assertFalse(family.copy(away = away(), busy = true).canCallBedside(bedsideOnline = true), "busy still waits")
    }

    private fun forwardedCall(source: String = "porch", callerName: String = "Ethan", callerNumber: String? = null, forwarded: Boolean = true) =
        FamilyCallRecord(id = "call", from = "ethan", to = "lee", mode = NativeCall.Mode.VIDEO, kind = "call", state = "accepted", createdAt = 1,
            expiresAt = 100, callerName = callerName, source = source, callerNumber = callerNumber,
            forwarded = if (forwarded) ForwardedCall("Mom", "Lee") else null)

    @Test fun aForwardedCallHasNoBedsideToAddPeopleOrTranslateFor() {
        val call = forwardedCall()
        assertFalse(CallGuestRules.withBedside(call))
        assertNull(CallGuestRules.bedsideID(call, "ethan"), "the caller's end")
        assertNull(CallGuestRules.bedsideID(call, "lee"), "the end taking it")
        assertFalse(CallGuestRules.showsAdd(call, bedsideHere = true, listOf(FamilyRelative("sue", "Sue", true)), canDial = true))
        assertTrue(CallGuestRules.withBedside(forwardedCall(forwarded = false)))
        assertFalse(CallGuestRules.withBedside(forwardedCall(source = "phone", forwarded = false)))
        assertFalse(CallGuestRules.withBedside(forwardedCall(forwarded = false).copy(guest = true)))
    }

    @Test fun theForwardedCallSaysWhoItsFor() {
        val forwarded = ForwardedCall("Mom", "Lee")
        assertEquals("For Mom", forwarded.note)
        assertEquals("Ethan for Mom", forwarded.callerName("Ethan"))
        assertEquals("Calling Lee for Mom…", forwarded.calling)
        assertEquals(forwarded, parsed<FamilyCallRecord>("""{"id":"c","from":"a","to":"b","mode":"voice","kind":"call","state":"pending","createdAt":1,
            "expiresAt":2,"callerName":"Ethan","forwarded":{"for":"Mom","to":"Lee"}}""").forwarded)
    }

    @Test fun aPhoneCallerShowsTheirNumberAsPeopleWriteIt() {
        val format = { number: String -> PhoneNumberNormalization.display(number, "US") }
        assertEquals("(415) 555-0200", forwardedCall(source = "phone", callerName = "+14155550200", callerNumber = "+14155550200").callerTitle(format))
        assertEquals("(415) 555-0200", forwardedCall(source = "phone", callerName = "+14155550200").callerTitle(format))
        assertEquals("Phone caller", forwardedCall(source = "phone", callerName = "Phone caller").callerTitle(format), "a hidden number")
        assertEquals("Ethan", forwardedCall().callerTitle(format))
    }

    @Test fun callHistorySaysWhereAForwardedCallRang() {
        val forwarded = parsed<CallHistoryEntry>("""{"id":"a","direction":"incoming","via":"phone","name":"+14155550200","number":"+14155550200","mode":"voice","startedAt":100,"outcome":"ongoing","forwardedTo":"Lee"}""")
        assertEquals("Forwarded to Lee", forwarded.forwardedText)
        assertNull(parsed<CallHistoryEntry>("""{"id":"b","direction":"incoming","via":"porch","name":"Ethan","mode":"voice","startedAt":100,"outcome":"missed"}""").forwardedText)
    }
}
