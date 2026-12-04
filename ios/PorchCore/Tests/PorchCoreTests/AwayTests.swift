import XCTest
@testable import PorchCore

/// Away: calls to the bedside ring one family member's phone until a set time (lib/family/away.ts), and what each screen
/// says about it.
final class AwayTests: XCTestCase {
    /// Pacific time, so days and 9 AM fall where a caregiver in California sees them.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }
    private let english = Locale(identifier: "en_US")
    /// Thursday, December 3, 2026, 2:15 PM Pacific.
    private var thursday: Date { date(2026, 12, 3, 14, 15) }
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    private func fixture(_ name: String) throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("tests/fixtures/\(name).json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testUntilSaysTodayTomorrowTheWeekdayOrTheDate() {
        func until(_ end: Date) -> String? { AwayText.until(end.timeIntervalSince1970, now: thursday, calendar: calendar, locale: english) }
        XCTAssertEqual(until(date(2026, 12, 3, 17)), "Until today, 5 PM")
        XCTAssertEqual(until(date(2026, 12, 4, 9)), "Until tomorrow, 9 AM")
        XCTAssertEqual(until(date(2026, 12, 5, 9)), "Until Sat, 9 AM")
        XCTAssertEqual(until(date(2026, 12, 9, 9, 30)), "Until Wed, 9:30 AM", "six days on is still the weekday")
        XCTAssertEqual(until(date(2026, 12, 10, 9)), "Until Dec 10, 9 AM", "a week on would read as today")
        XCTAssertEqual(until(date(2027, 1, 20, 9)), "Until Jan 20, 9 AM")
        XCTAssertNil(AwayText.until(nil, now: thursday, calendar: calendar, locale: english), "until someone ends it")
        XCTAssertEqual(AwayText.title(date(2026, 12, 5, 9).timeIntervalSince1970, now: thursday, calendar: calendar, locale: english), "Away until Sat, 9 AM")
        XCTAssertEqual(AwayText.title(nil), "Away")
        // A clock that writes 24-hour times keeps its own way.
        XCTAssertEqual(AwayText.until(date(2026, 12, 5, 9).timeIntervalSince1970, now: thursday, calendar: calendar, locale: Locale(identifier: "en_GB")), "Until Sat, 09:00")
    }

    func testTheCardSaysWhereCallsGo() {
        let away = FamilyAway(toID: "lee", to: "Lee", until: nil, by: "Ethan", at: 0)
        XCTAssertEqual(AwayText.status(away, me: "ethan"), "Calls go to Lee")
        XCTAssertEqual(AwayText.status(away, me: "lee"), "Calls ring you")
    }

    func testThePagesTimesAreNineInTheMorningOnThisClock() {
        XCTAssertEqual(AwayText.nineAM(daysFromToday: 1, now: thursday, calendar: calendar), date(2026, 12, 4, 9))
        XCTAssertEqual(AwayText.nineAM(daysFromToday: 7, now: thursday, calendar: calendar), date(2026, 12, 10, 9))
        // Past 9 AM, the first day to choose is tomorrow; before it, today. The last is the one whose 9 AM is within 90 days.
        XCTAssertEqual(AwayText.dayRange(now: thursday, calendar: calendar), 1...90)
        let early = date(2026, 12, 3, 7)
        XCTAssertEqual(AwayText.dayRange(now: early, calendar: calendar), 0...89)
        XCTAssertLessThanOrEqual(AwayText.nineAM(daysFromToday: 89, now: early, calendar: calendar).timeIntervalSince(early), AwayText.maximumSeconds)
        XCTAssertEqual(AwayText.dayLabel(date(2026, 12, 5, 9), now: thursday, calendar: calendar, locale: english), "Saturday, 9 AM")
        XCTAssertEqual(AwayText.dayLabel(date(2026, 12, 19, 9), now: thursday, calendar: calendar, locale: english), "Sat, Dec 19, 9 AM")
    }

    func testTheBedsideClockSaysItInItsOwnLanguage() {
        let away = FamilyAway(toID: "lee", to: "Lee", until: date(2026, 12, 5, 9).timeIntervalSince1970, by: "Ethan", at: 0)
        XCTAssertEqual(AwayText.bedsideLines(away, language: .english, now: thursday, calendar: calendar), ["Calls go to Lee", "Until Saturday 9 AM"])
        XCTAssertEqual(AwayText.bedsideLines(away, language: .spanish, now: thursday, calendar: calendar), ["Las llamadas van a Lee", "Hasta sábado, 9:00"])
        // Hebrew keeps the name apart from the right-to-left words around it.
        XCTAssertEqual(AwayText.bedsideLines(away, language: .hebrew, now: thursday, calendar: calendar).first, "השיחות מועברות אל \u{2068}Lee\u{2069}")
        let later = FamilyAway(toID: "lee", to: "Lee", until: date(2026, 12, 20, 9, 30).timeIntervalSince1970, by: "Ethan", at: 0)
        XCTAssertEqual(AwayText.bedsideLines(later, language: .english, now: thursday, calendar: calendar).last, "Until December 20 at 9:30 AM")
        XCTAssertEqual(AwayText.bedsideLines(FamilyAway(toID: "lee", to: "Lee", by: "Ethan", at: 0), language: .english), ["Calls go to Lee"],
                       "no end, no second line")
        // Every language names who takes the calls and when Away ends.
        for language in BedsideLanguage.allCases {
            let lines = AwayText.bedsideLines(away, language: language, now: thursday, calendar: calendar)
            XCTAssertEqual(lines.count, 2, language.rawValue)
            XCTAssertTrue(lines[0].contains("Lee"), language.rawValue)
            XCTAssertTrue(lines[1].contains("9"), language.rawValue)
        }
    }

    func testDropInsAreOffWhileAway() throws {
        var state = try XCTUnwrap(try fixture("family-poll")["state"] as? [String: Any])
        state["dropInEnabled"] = true
        state["everyCall"] = ["by": "Tom", "at": 1]
        XCTAssertTrue(try JSONDecoder().decode(FamilySnapshot.self, from: JSONSerialization.data(withJSONObject: state)).canDropIn(.video))
        state["away"] = ["toID": "lee", "to": "Lee", "by": "Ethan", "at": 1]
        let away = try JSONDecoder().decode(FamilySnapshot.self, from: JSONSerialization.data(withJSONObject: state))
        XCTAssertEqual(away.away, FamilyAway(toID: "lee", to: "Lee", by: "Ethan", at: 1))
        XCTAssertFalse(away.canDropIn(.video), "whatever the server sent")
        XCTAssertFalse(away.canDropIn(.voice))
    }

    func testForwardedCallsNameTheCallerAndWhoTheyCalled() throws {
        func call(_ values: [String: Any]) throws -> FamilyCallRecord {
            let base: [String: Any] = ["id": "c", "from": "ethan", "to": "lee", "mode": "voice", "kind": "call", "state": "pending", "createdAt": 1, "expiresAt": 46]
            return try JSONDecoder().decode(FamilyCallRecord.self, from: JSONSerialization.data(withJSONObject: base.merging(values) { $1 }))
        }
        let porch = try call(["callerName": "Ethan", "source": "porch", "forwarded": ["for": "Mom", "to": "Lee"]])
        XCTAssertEqual(porch.forwarded, FamilyCallForward(bedside: "Mom", to: "Lee"))
        XCTAssertEqual(porch.systemCallerName, "Ethan for Mom", "as the server's call push names it")
        let phone = try call(["callerName": "+14155550200", "callerNumber": "+14155550200", "source": "phone", "forwarded": ["for": "Mom", "to": "Lee"]])
        XCTAssertEqual(PhoneNumberNormalization.display("+14155550200", region: "US"), "(415) 555-0200")
        XCTAssertEqual(phone.callerDisplayName, PhoneNumberNormalization.display("+14155550200"))
        XCTAssertEqual(phone.systemCallerName, "\(PhoneNumberNormalization.display("+14155550200")) for Mom")
        let ordinary = try call(["callerName": "Mom", "source": "porch"])
        XCTAssertNil(ordinary.forwarded)
        XCTAssertEqual(ordinary.systemCallerName, "Mom")
    }

    func testCallHistorySaysWhoAForwardedCallRang() throws {
        let entry = try JSONDecoder().decode(CallHistoryEntry.self, from: Data(#"{"id":"a","direction":"incoming","via":"phone","name":"+14155550200","number":"+14155550200","mode":"voice","startedAt":100,"outcome":"answered","forwardedTo":"Lee"}"#.utf8))
        XCTAssertEqual(entry.forwardedText, "Forwarded to Lee")
        XCTAssertNil(try JSONDecoder().decode(CallHistoryEntry.self, from: Data(#"{"id":"b","direction":"incoming","via":"porch","name":"Ethan","mode":"voice","startedAt":100,"outcome":"missed"}"#.utf8)).forwardedText)
    }

    func testCaregiverStateCarriesAwayAndForgetsItWhenEnded() throws {
        var admin = try XCTUnwrap(try fixture("caregiver-admin")["admin"] as? [String: Any])
        XCTAssertNil(try JSONDecoder().decode(FamilyAdminState.self, from: JSONSerialization.data(withJSONObject: admin)).away, "Older servers don't send it")
        admin["away"] = ["toID": "lee", "to": "Lee", "until": 1_800_087_000, "by": "Rose", "at": 1_800_000_600, "atBedside": true]
        var state = try JSONDecoder().decode(FamilyAdminState.self, from: JSONSerialization.data(withJSONObject: admin))
        XCTAssertEqual(state.away, FamilyAway(toID: "lee", to: "Lee", until: 1_800_087_000, by: "Rose", at: 1_800_000_600, atBedside: true))
        state.away = nil
        XCTAssertNil(state.away)
    }
}
