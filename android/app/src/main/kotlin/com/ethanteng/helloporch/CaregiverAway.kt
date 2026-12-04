package com.ethanteng.helloporch

import android.icu.text.DateFormat as IcuDateFormat
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.ethanteng.helloporch.core.AwayTime
import com.ethanteng.helloporch.core.FamilyLinks
import com.ethanteng.helloporch.core.PorchExperience
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.util.Date
import java.util.Locale
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive

/** A time as this phone writes it, such as 9 AM or 09:00, for when Away ends. */
internal fun awayClock(time: LocalTime): String =
    IcuDateFormat.getInstanceForSkeleton(if (time.minute == 0) "j" else "jmm", Locale.getDefault())
        .format(Date.from(LocalDate.of(2026, 1, 1).atTime(time).atZone(ZoneId.systemDefault()).toInstant()))

/**
 * Away (design C), on the bedside and caregivers' phones alike: while the bedside's person is in hospital or on a trip,
 * calls to the bedside ring one family member's Porch instead, until 9 AM on a day chosen here or until someone ends it.
 * Start and Save send `setAway` with the PIN. End Away sends `endAway`, which needs none, and answers without caregiver
 * details, so a phone reads them again. Each goes back to Calls once it's through.
 */
@Composable
internal fun AwayScreen(app: PorchApplication, admin: CaregiverAdmin, links: FamilyLinks, onDone: () -> Unit) {
    BackHandler(onBack = onDone)
    val state = admin.state(links)
    val away = state?.away
    val name = state?.householdName ?: "your loved one"
    val zone = ZoneId.systemDefault()
    // Read as the page opens, so Tomorrow and In a week don't move while it's open.
    val opened = remember { Instant.now() }
    val people = state?.people.orEmpty().filter { it.role == PorchExperience.FAMILY }
    // An Away that's on shows its own choices, and they start again from it once it changes.
    val current = remember(away?.until) { AwayTime.choice(away?.until, opened, zone) }
    var memberID by rememberSaveable(away?.toID) { mutableStateOf(away?.toID) }
    var end by rememberSaveable(away?.until, away == null) { mutableStateOf(if (away == null) AwayTime.End.TOMORROW else current.first) }
    var day by rememberSaveable(away?.until) { mutableStateOf(current.second?.toEpochDay()) }
    var picking by remember { mutableStateOf(false) }
    val chosenDay = day?.let(LocalDate::ofEpochDay)
    val until = AwayTime.endAt(end, chosenDay, opened, zone)
    val changed = away == null || memberID != away.toID || until != away.until
    val ready = state != null && !admin.busy

    fun save() {
        val id = memberID ?: return
        // A day chosen while the page was open is still 9 AM that day; Tomorrow and In a week count from now.
        val at = AwayTime.endAt(end, chosenDay, Instant.now(), zone)
        admin.perform("setAway", mapOf("memberID" to JsonPrimitive(id), "until" to (at?.let(::JsonPrimitive) ?: JsonNull))) { saved -> if (saved) onDone() }
    }

    FormScreen("Away", navigation = { TextButton(onClick = onDone) { Text("Back") } }) {
        CaregiverGroup("Calls ring") {
            Column(Modifier.selectableGroup()) {
                if (people.isEmpty()) CaregiverRow { Text("No family members yet.", color = MaterialTheme.colorScheme.onSurfaceVariant) }
                people.forEachIndexed { index, person ->
                    if (index > 0) HorizontalDivider()
                    val photo = memberPhoto(app, admin, person)
                    ChoiceRow(memberID == person.id, ready, onClick = { memberID = person.id }) {
                        Avatar(person.name, photo, 40.dp)
                        Text(person.name, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                        // A caregiver's phone can send the calls to itself.
                        if (person.id == admin.myID) YouTag()
                    }
                }
            }
        }
        CaregiverGroup("Until") {
            Column(Modifier.selectableGroup()) {
                ChoiceRow(end == AwayTime.End.TOMORROW, ready, onClick = { end = AwayTime.End.TOMORROW }) {
                    Text("Tomorrow, ${awayClock(AwayTime.endTime)}", style = MaterialTheme.typography.titleMedium)
                }
                HorizontalDivider()
                ChoiceRow(end == AwayTime.End.WEEK, ready, onClick = { end = AwayTime.End.WEEK }) {
                    Text("In a week", style = MaterialTheme.typography.titleMedium)
                }
                HorizontalDivider()
                // The day itself is chosen in a calendar, then the row says which.
                ChoiceRow(end == AwayTime.End.DAY, ready, onClick = { picking = true }) {
                    Text(chosenDay?.let { AwayTime.dayLabel(it, opened, zone, ::awayClock) } ?: "Choose a day", style = MaterialTheme.typography.titleMedium)
                }
                HorizontalDivider()
                ChoiceRow(end == AwayTime.End.OPEN, ready, onClick = { end = AwayTime.End.OPEN }) {
                    Text("Until you turn it off", style = MaterialTheme.typography.titleMedium)
                }
            }
        }
        if (away == null) {
            FormButton(if (admin.busy) "Starting…" else "Start", onClick = ::save, enabled = ready && memberID != null)
            Text(AwayTime.hint(name, ends = end != AwayTime.End.OPEN), style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            FormButton(if (admin.busy) "Saving…" else "Save", onClick = ::save, enabled = ready && changed && memberID != null)
            FormPlainButton("End Away", enabled = ready, color = MaterialTheme.colorScheme.error, onClick = {
                admin.perform("endAway") { ended -> if (ended) { admin.refresh(); onDone() } }
            })
        }
    }
    if (picking) DayPicker(chosenDay ?: AwayTime.firstDay(opened, zone), AwayTime.firstDay(opened, zone), AwayTime.lastDay(opened, zone),
        onPick = { day = it.toEpochDay(); end = AwayTime.End.DAY; picking = false }, onDismiss = { picking = false })
}

/** One answer of a single choice: a radio button, then what it is. */
@Composable
private fun ChoiceRow(selected: Boolean, enabled: Boolean, onClick: () -> Unit, content: @Composable RowScope.() -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).selectable(selected, enabled = enabled, role = Role.RadioButton, onClick = onClick)
        .padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        RadioButton(selected, onClick = null, enabled = enabled)
        content()
    }
}

/** The small "You" beside a caregiver's own name. */
@Composable
private fun YouTag() {
    Surface(shape = RoundedCornerShape(8.dp), color = PorchBrand.honey, contentColor = PorchBrand.ink) {
        Text("You", Modifier.padding(horizontal = 8.dp, vertical = 2.dp), style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold)
    }
}

/** A calendar from `first` to `last`, the days Away can end on. The picker counts days in UTC. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DayPicker(initial: LocalDate, first: LocalDate, last: LocalDate, onPick: (LocalDate) -> Unit, onDismiss: () -> Unit) {
    fun millis(date: LocalDate) = date.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
    val state = rememberDatePickerState(initialSelectedDateMillis = millis(initial.coerceIn(first, last)),
        yearRange = first.year..last.year,
        selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long): Boolean = Instant.ofEpochMilli(utcTimeMillis).atZone(ZoneOffset.UTC).toLocalDate() in first..last
            override fun isSelectableYear(year: Int): Boolean = year in first.year..last.year
        })
    DatePickerDialog(onDismissRequest = onDismiss,
        confirmButton = {
            TextButton(onClick = { state.selectedDateMillis?.let { onPick(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()) } },
                enabled = state.selectedDateMillis != null) { Text("Choose") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } }) {
        DatePicker(state, showModeToggle = false)
    }
}
