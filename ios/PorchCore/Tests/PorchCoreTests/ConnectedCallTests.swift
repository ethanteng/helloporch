import XCTest
@testable import PorchCore

/// The call screen's line once a call is connected, and how long it has been on.
final class ConnectedCallTests: XCTestCase {
    private func fixture(_ name: String) throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("tests/fixtures/\(name).json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testTheLineCountsOnceTheAnswerTimeIsKnown() {
        XCTAssertEqual(ConnectedCall.video.status(seconds: nil, in: .english), "Video call connected")
        XCTAssertEqual(ConnectedCall.video.status(seconds: 252.9, in: .english), "Video call · 4:12")
        XCTAssertEqual(ConnectedCall.voice.status(seconds: 7, in: .english), "Voice call · 0:07")
        XCTAssertEqual(ConnectedCall.phone.status(seconds: 3723, in: .english), "Phone call · 1:02:03")
        XCTAssertEqual(ConnectedCall.phone.status(seconds: -4, in: .english), "Phone call · 0:00", "A clock a little behind never counts backwards")
    }

    func testEveryLanguageSaysTheLineWithTheTimeLeftToRight() {
        for language in BedsideLanguage.allCases where language != .english {
            for kind in [ConnectedCall.video, .voice, .phone] {
                XCTAssertNotEqual(kind.status(seconds: nil, in: language), "\(kind.rawValue) connected", language.rawValue)
                let line = kind.status(seconds: 252, in: language)
                XCTAssertTrue(line.contains("4:12"), "\(language): \(line)")
                XCTAssertFalse(line.contains(kind.rawValue), "\(language): \(line)")
            }
        }
        XCTAssertEqual(ConnectedCall.video.status(seconds: 252, in: .spanish), "Videollamada · 4:12")
        // Hebrew isolates the time, so 4:12 keeps its own direction in a right-to-left line.
        XCTAssertEqual(ConnectedCall.video.status(seconds: 252, in: .hebrew), "שיחת וידאו · \u{2068}4:12\u{2069}")
    }

    func testSomeoneRungInCountsFromWhenTheCallWasAnswered() throws {
        var call = try XCTUnwrap(try fixture("family-answered-call")["state"] as? [String: Any])["call"] as? [String: Any]
        let answered = try JSONDecoder().decode(FamilyCallRecord.self, from: JSONSerialization.data(withJSONObject: try XCTUnwrap(call)))
        XCTAssertEqual(answered.answeredAt, 1_800_000_600)
        XCTAssertNil(answered.callAcceptedAt, "Only someone rung in gets it")
        call?["acceptedAt"] = 1_800_000_900
        call?["callAcceptedAt"] = 1_800_000_600
        let rungIn = try JSONDecoder().decode(FamilyCallRecord.self, from: JSONSerialization.data(withJSONObject: try XCTUnwrap(call)))
        XCTAssertEqual(rungIn.answeredAt, 1_800_000_600)
    }
}
