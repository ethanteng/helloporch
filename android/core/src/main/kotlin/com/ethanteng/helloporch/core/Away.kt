package com.ethanteng.helloporch.core

import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.TextStyle
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Away (lib/family/away.ts): while the bedside's person is in hospital or on a trip, a caregiver sends calls to the
 * bedside to one family member's phone, `toID` named `to`, until `until` (seconds since 1970) or, without it, until
 * someone ends it. `by` set it at `at`; with `atBedside` it was set at the bedside and `by` is the bedside's name. Every
 * snapshot carries it while it's on, so every app shows where calls go. Older servers never send it.
 */
@Serializable
data class BedsideAway(
    val toID: String,
    val to: String,
    val until: Long? = null,
    val by: String,
    val at: Long,
    val atBedside: Boolean? = null,
) {
    /** This phone is the one taking the bedside's calls. */
    fun ringsMe(myID: String?): Boolean = myID != null && toID == myID

    /** The bedside's card on the Call tab: "Calls ring you" on the phone taking them, "Calls go to Lee" on the rest. */
    fun status(myID: String?): String = if (ringsMe(myID)) "Calls ring you" else "Calls go to $to"

    /** "Until tomorrow, 9 AM", or null when it lasts until someone ends it. */
    fun untilText(now: Instant, zone: ZoneId, clock: (LocalTime) -> String = AwayTime::clock): String? =
        until?.let { "Until ${AwayTime.phrase(it, now, zone, clock)}" }

    /** The Call tab banner's title: "Away until Sat, 9 AM", or "Away" with no end. */
    fun title(now: Instant, zone: ZoneId, clock: (LocalTime) -> String = AwayTime::clock): String =
        until?.let { "Away until ${AwayTime.phrase(it, now, zone, clock)}" } ?: "Away"

    /** Away's row on caregiver mode's Calls page: "Until Sat, 9 AM", or "On" with no end. */
    fun summary(now: Instant, zone: ZoneId, clock: (LocalTime) -> String = AwayTime::clock): String = untilText(now, zone, clock) ?: "On"

    /** What the bedside's clock says while it's away, in its language: where calls go, then until when, `until` written
     * by the platform's own formatter in that language, such as "Saturday, 9 AM". */
    fun bedsideLines(language: BedsideLanguage, until: String?): List<String> =
        listOfNotNull(language.format("Calls go to %@", to), until?.let { language.format("Until %@", it) })
}

/** A call to the bedside that rang a family member instead while it was away: who it was `for`, by the bedside's name,
 * and who it rang. Both ends' call records carry it, and neither has the bedside on it. */
@Serializable
data class ForwardedCall(@SerialName("for") val forName: String, val to: String) {
    /** Under the caller, on the phone taking the call: "For Mom". */
    val note: String get() = "For $forName"

    /** The caller as a notification names them, as the server's call push already does: "Ethan for Mom". */
    fun callerName(caller: String): String = "$caller for $forName"

    /** The caller's status while it rings: "Calling Lee for Mom…". */
    val calling: String get() = "Calling $to for $forName…"
}

/** When Away ends, as Porch writes it and as the Away page offers it, in this phone's own time zone. */
object AwayTime {
    /** The Away page's ends are all at 9 AM. */
    val endTime: LocalTime = LocalTime.of(9, 0)

    /** Away can last up to this many days, or until someone ends it (`awayLimits` on the server). */
    const val MAXIMUM_DAYS = 90L

    /** How far off the end is, which decides how it's written. */
    enum class Day { TODAY, TOMORROW, THIS_WEEK, LATER }

    /** How the Away page ends it: tomorrow or a week from today at 9 AM, 9 AM on a chosen day, or until someone ends it. */
    enum class End { TOMORROW, WEEK, DAY, OPEN }

    fun day(until: Long, now: Instant, zone: ZoneId): Day {
        val days = ChronoUnit.DAYS.between(now.atZone(zone).toLocalDate(), Instant.ofEpochSecond(until).atZone(zone).toLocalDate())
        return when {
            days <= 0 -> Day.TODAY
            days == 1L -> Day.TOMORROW
            days <= 6 -> Day.THIS_WEEK
            else -> Day.LATER
        }
    }

    /** "9 AM", or "9:30 AM" off the hour. */
    fun clock(time: LocalTime): String {
        val hour = if (time.hour % 12 == 0) 12 else time.hour % 12
        val minutes = if (time.minute == 0) "" else ":%02d".format(time.minute)
        return "$hour$minutes ${if (time.hour < 12) "AM" else "PM"}"
    }

    /** "today, 5 PM", "tomorrow, 9 AM", "Sat, 9 AM" within the week, and "Dec 20, 9 AM" further off. */
    fun phrase(until: Long, now: Instant, zone: ZoneId, clock: (LocalTime) -> String = ::clock): String {
        val end = Instant.ofEpochSecond(until).atZone(zone)
        val time = clock(end.toLocalTime())
        return when (day(until, now, zone)) {
            Day.TODAY -> "today, $time"
            Day.TOMORROW -> "tomorrow, $time"
            Day.THIS_WEEK -> "${end.dayOfWeek.getDisplayName(TextStyle.SHORT, Locale.US)}, $time"
            Day.LATER -> "${end.month.getDisplayName(TextStyle.SHORT, Locale.US)} ${end.dayOfMonth}, $time"
        }
    }

    /** The bedside's own formatter's pattern for the end, in its language: the time today, the weekday and time this
     * week, the date and time further off. An ICU skeleton, which puts each part where that language does. On the hour, a
     * language that says AM and PM (`twelveHour`) leaves out ":00", as iOS does, except Korean, whose weekday pattern
     * would then drop the hour's 시; a 24-hour language keeps it, since "9" alone doesn't read as a time. */
    fun bedsideSkeleton(until: Long, now: Instant, zone: ZoneId, language: BedsideLanguage, twelveHour: Boolean): String {
        val onTheHour = Instant.ofEpochSecond(until).atZone(zone).minute == 0
        val minutes = if (onTheHour && twelveHour && language != BedsideLanguage.KOREAN) "" else "mm"
        return when (day(until, now, zone)) {
            Day.TODAY -> "j$minutes"
            Day.TOMORROW, Day.THIS_WEEK -> "EEEEj$minutes"
            Day.LATER -> "MMMMdj$minutes"
        }
    }

    /** 9 AM on `date`, in seconds since 1970. */
    fun at(date: LocalDate, zone: ZoneId): Long = date.atTime(endTime).atZone(zone).toEpochSecond()

    private fun today(now: Instant, zone: ZoneId): LocalDate = now.atZone(zone).toLocalDate()

    /** The first day Choose a day offers: today while 9 AM is still to come, otherwise tomorrow. */
    fun firstDay(now: Instant, zone: ZoneId): LocalDate =
        today(now, zone).let { if (at(it, zone) > now.epochSecond) it else it.plusDays(1) }

    /** The last day Choose a day offers: 9 AM that day is within 90 days. */
    fun lastDay(now: Instant, zone: ZoneId): LocalDate {
        val limit = now.epochSecond + MAXIMUM_DAYS * 86_400
        val day = Instant.ofEpochSecond(limit).atZone(zone).toLocalDate()
        return if (at(day, zone) <= limit) day else day.minusDays(1)
    }

    /** When the chosen end is, or null for until someone ends it. A day not chosen yet is tomorrow. */
    fun endAt(end: End, day: LocalDate?, now: Instant, zone: ZoneId): Long? = when (end) {
        End.TOMORROW -> at(today(now, zone).plusDays(1), zone)
        End.WEEK -> at(today(now, zone).plusDays(7), zone)
        End.DAY -> at(day ?: today(now, zone).plusDays(1), zone)
        End.OPEN -> null
    }

    /** The choice an Away that's already on shows: Tomorrow or In a week when it ends then, Until you turn it off with no
     * end, and otherwise that day. */
    fun choice(until: Long?, now: Instant, zone: ZoneId): Pair<End, LocalDate?> = when (until) {
        null -> End.OPEN to null
        endAt(End.TOMORROW, null, now, zone) -> End.TOMORROW to null
        endAt(End.WEEK, null, now, zone) -> End.WEEK to null
        else -> End.DAY to Instant.ofEpochSecond(until).atZone(zone).toLocalDate()
    }

    /** Choose a day once it's chosen: "Tomorrow, 9 AM", "Saturday, 9 AM" within the week, "Dec 20, 9 AM" further off. */
    fun dayLabel(day: LocalDate, now: Instant, zone: ZoneId, clock: (LocalTime) -> String = ::clock): String {
        val time = clock(endTime)
        return when (day(at(day, zone), now, zone)) {
            Day.TODAY -> "Today, $time"
            Day.TOMORROW -> "Tomorrow, $time"
            Day.THIS_WEEK -> "${day.dayOfWeek.getDisplayName(TextStyle.FULL, Locale.US)}, $time"
            Day.LATER -> "${day.month.getDisplayName(TextStyle.SHORT, Locale.US)} ${day.dayOfMonth}, $time"
        }
    }

    /** Under Start, what Away does to the bedside, `name`. */
    fun hint(name: String, ends: Boolean): String =
        if (ends) "$name’s Porch won’t ring. Then it rings again by itself." else "$name’s Porch won’t ring until you end it."
}
