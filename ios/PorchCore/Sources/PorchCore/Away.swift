import Foundation

/// Away: while the person at the bedside is in hospital or on a trip, a caregiver sends calls to the bedside to one family
/// member's Porch app, until a time they choose or until someone ends it (lib/family/away.ts). Phone calls to the Porch
/// number and Porch calls from the rest of the family ring that person instead, and drop-ins are off. Every snapshot
/// carries it while it's on, so everyone sees where calls go.
public struct FamilyAway: Codable, Equatable {
    /// The family member calls ring instead, and their name.
    public let toID: String
    public let to: String
    /// When it ends by itself, in server time. Nil: until someone ends it.
    public let until: TimeInterval?
    /// Who set it, and when: a family member's name, or the bedside's when it was set there (`atBedside`).
    public let by: String
    public let at: TimeInterval
    public let atBedside: Bool?
    public init(toID: String, to: String, until: TimeInterval? = nil, by: String, at: TimeInterval, atBedside: Bool? = nil) {
        self.toID = toID; self.to = to; self.until = until; self.by = by; self.at = at; self.atBedside = atBedside
    }
}

/// A call to the bedside that rang a family member instead while it was away: who it was for, and who it rang. Both ends
/// of the call see it.
public struct FamilyCallForward: Codable, Equatable {
    /// The bedside's name, such as Mom.
    public let bedside: String
    public let to: String
    public init(bedside: String, to: String) { self.bedside = bedside; self.to = to }
    enum CodingKeys: String, CodingKey { case bedside = "for", to }
}

/// What Porch says about Away. Family screens are in English, with days and times as this device writes them; the bedside
/// clock's lines are in its own language.
public enum AwayText {
    /// The longest Away the server takes, after which it ends by itself.
    public static let maximumSeconds: TimeInterval = 90 * 86400

    /// On the bedside's card: where its calls go now, or "Calls ring you" on the phone taking them.
    public static func status(_ away: FamilyAway, me: String) -> String {
        away.toID == me ? "Calls ring you" : "Calls go to \(away.to)"
    }
    /// When it ends: "today, 5 PM", "tomorrow, 9 AM", "Sat, 9 AM" within the week, then "Dec 20, 9 AM". Nil when it lasts
    /// until someone ends it.
    public static func end(_ until: TimeInterval?, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let until else { return nil }
        let date = Date(timeIntervalSince1970: until)
        let day: String
        switch days(from: now, to: date, calendar: calendar) {
        case ...0: day = "today"
        case 1: day = "tomorrow"
        case 2...6: day = format(date, "EEE", calendar: calendar, locale: locale)
        default: day = format(date, "MMMd", calendar: calendar, locale: locale)
        }
        return "\(day), \(time(date, calendar: calendar, locale: locale))"
    }
    /// The Calls page's Away row and the like: "Until tomorrow, 9 AM", or nil until someone ends it.
    public static func until(_ until: TimeInterval?, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String? {
        end(until, now: now, calendar: calendar, locale: locale).map { "Until \($0)" }
    }
    /// The notice on the bedside's card: "Away until Sat, 9 AM", or just "Away".
    public static func title(_ until: TimeInterval?, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        end(until, now: now, calendar: calendar, locale: locale).map { "Away until \($0)" } ?? "Away"
    }

    /// The bedside clock's lines while it's away, in its language: "Calls go to Lee", and "Until Saturday 9 AM" when it
    /// ends by itself.
    public static func bedsideLines(_ away: FamilyAway, language: BedsideLanguage, now: Date = Date(), calendar: Calendar = .current) -> [String] {
        var lines = [language.format("Calls go to %@", arguments: [away.to])]
        if let until = away.until {
            lines.append(language.format("Until %@", arguments: [bedsideEnd(Date(timeIntervalSince1970: until), language: language, now: now, calendar: calendar)]))
        }
        return lines
    }
    /// The end as the bedside's language writes it: just the time today, the weekday and time within the week, else the
    /// date and time. On the hour, a language that says AM and PM leaves out ":00", except Korean, whose weekday pattern
    /// would then drop the hour's 시.
    static func bedsideEnd(_ date: Date, language: BedsideLanguage, now: Date, calendar: Calendar) -> String {
        let locale = language.locale
        let hourOnly = calendar.component(.minute, from: date) == 0 && language != .korean && twelveHour(locale)
        let time = hourOnly ? "j" : "jmm"
        let template: String
        switch days(from: now, to: date, calendar: calendar) {
        case ...0: template = time
        case 1...6: template = "EEEE" + time
        default: template = "MMMMd" + time
        }
        return format(date, template, calendar: calendar, locale: locale)
    }

    /// 9 AM `days` after today on this device's clock: the times the Away page offers.
    public static func nineAM(daysFromToday days: Int, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }
    /// The days a caregiver can choose, counted from today: today while its 9 AM is still to come, else tomorrow,
    /// through the last day whose 9 AM the server takes.
    public static func dayRange(now: Date = Date(), calendar: Calendar = .current) -> ClosedRange<Int> {
        let first = nineAM(daysFromToday: 0, now: now, calendar: calendar) > now ? 0 : 1
        var last = 90
        while last > first, nineAM(daysFromToday: last, now: now, calendar: calendar).timeIntervalSince(now) > maximumSeconds { last -= 1 }
        return first...last
    }
    /// A chosen day as the Away page says it: "Saturday, 9 AM" within the week, then "Sat, Dec 20, 9 AM".
    public static func dayLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let day = days(from: now, to: date, calendar: calendar) <= 6 ? format(date, "EEEE", calendar: calendar, locale: locale)
            : format(date, "EEEMMMd", calendar: calendar, locale: locale)
        return "\(day), \(time(date, calendar: calendar, locale: locale))"
    }

    /// Whole days between the two dates' days on this clock.
    static func days(from now: Date, to date: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }
    /// "9 AM" on the hour where the clock says AM and PM, else the usual short time, such as "9:30 AM" or "09:00".
    static func time(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        guard calendar.component(.minute, from: date) == 0, twelveHour(locale) else { return format(date, "jmm", calendar: calendar, locale: locale) }
        return format(date, "j", calendar: calendar, locale: locale)
    }
    static func twelveHour(_ locale: Locale) -> Bool {
        DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains("a") == true
    }
    /// Spaces that keep a time together read as plain spaces, as on the clock.
    static func format(_ date: Date, _ template: String, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar; formatter.timeZone = calendar.timeZone; formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date).replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}

extension FamilyCallRecord {
    /// Who's calling as a family phone shows them: a phone caller by their number, formatted as people write it.
    public var callerDisplayName: String {
        guard source == "phone" else { return callerName }
        return PhoneNumberNormalization.display(callerNumber ?? callerName)
    }
    /// What a family phone's system call screen names the caller. On a call forwarded while the bedside is away, who it's
    /// for too, "Ethan for Mom", as the server's call push does.
    public var systemCallerName: String {
        forwarded.map { "\(callerDisplayName) for \($0.bedside)" } ?? callerName
    }
}
