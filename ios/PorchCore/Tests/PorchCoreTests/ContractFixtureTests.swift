import XCTest
@testable import PorchCore

/// The server's own responses, saved by tests/contract-fixtures.test.mjs. The Android app's tests decode the same files,
/// so a server change that breaks either app fails CI.
final class ContractFixtureTests: XCTestCase {
    private func fixture(_ name: String) throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("tests/fixtures/\(name).json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    private func decode<T: Decodable>(_ type: T.Type, _ value: Any?) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: try XCTUnwrap(value)))
    }

    func testEverySavedSnapshotDecodes() throws {
        let bedside = try decode(FamilySnapshot.self, try fixture("bedside-poll")["state"])
        XCTAssertEqual(bedside.me.role, .bedside)
        XCTAssertEqual(bedside.people.map(\.name), ["Ethan", "Lee"])
        XCTAssertEqual(bedside.invitations?.map(\.name), ["Sam"])
        // Keys follow invitations accepted in the last day, so the bedside learns when each person joined.
        XCTAssertEqual(bedside.people.map(\.joinedAt), [bedside.serverTime, bedside.serverTime])
        let family = try decode(FamilySnapshot.self, try fixture("family-poll")["state"])
        XCTAssertEqual(family.me.caregiver, true); XCTAssertNil(family.call)
        XCTAssertEqual(family.waitingMessages, 0); XCTAssertNil(family.messagePlayedAt)
        // The bedside's phone has been out for 10 minutes, through the adapter.
        XCTAssertEqual(family.bedsidePhone, BedsidePhone(since: 1_800_000_000, kind: "adapter")); XCTAssertEqual(family.bedsidePhone?.phoneKind, .adapter)
        XCTAssertNil(bedside.bedsidePhone)
        let ringing = try decode(FamilySnapshot.self, try fixture("family-incoming-call")["state"])
        XCTAssertEqual(ringing.call?.state, "pending"); XCTAssertEqual(ringing.call?.callerName, "Mom")
        // An answered call has no time limit: Number.MAX_SAFE_INTEGER.
        let answered = try decode(FamilySnapshot.self, try fixture("family-answered-call")["state"])
        XCTAssertEqual(answered.call?.state, "accepted"); XCTAssertEqual(answered.call?.expiresAt, 9007199254740991)
        XCTAssertNil(family.away); XCTAssertNil(answered.call?.forwarded)
        // Mom is on these calls from the moment hers rings, and on none before.
        XCTAssertFalse(family.bedsideIsOnCall); XCTAssertTrue(ringing.bedsideIsOnCall); XCTAssertTrue(answered.bedsideIsOnCall)
        XCTAssertEqual(family.bedsideOnCall, false, "sent when it's false, so it isn't taken for an older server")
    }

    /// Lee's phone rings with Ethan's video call to Mom, who is away until a day later: calls ring Lee instead.
    func testForwardedCallWhileAwayDecodes() throws {
        let lee = try decode(FamilySnapshot.self, try fixture("family-forwarded-call")["state"])
        XCTAssertEqual(lee.away, FamilyAway(toID: lee.me.id, to: "Lee", until: 1_800_087_000, by: "Ethan", at: 1_800_000_600))
        XCTAssertNil(lee.away?.atBedside)
        let call = try XCTUnwrap(lee.call)
        XCTAssertEqual(call.forwarded, FamilyCallForward(bedside: "Mom", to: "Lee"))
        XCTAssertEqual(call.to, lee.me.id); XCTAssertEqual(call.kind, "call"); XCTAssertEqual(call.source, "porch")
        XCTAssertEqual(call.callerName, "Ethan"); XCTAssertEqual(call.systemCallerName, "Ethan for Mom")
        // Drop-ins are off while away.
        XCTAssertFalse(lee.dropInEnabled); XCTAssertFalse(lee.canDropIn(.voice)); XCTAssertFalse(lee.canDropIn(.video))
        XCTAssertEqual(AwayText.status(try XCTUnwrap(lee.away), me: lee.me.id), "Calls ring you")
        // The household is busy, but not with Mom.
        XCTAssertTrue(lee.busy); XCTAssertFalse(lee.bedsideIsOnCall)
    }

    func testCaregiverStateAndErrorsDecode() throws {
        let response = try fixture("caregiver-admin")
        _ = try decode(FamilySnapshot.self, response["state"])
        let admin = try decode(FamilyAdminState.self, response["admin"])
        XCTAssertEqual(admin.people.map(\.name), ["Ethan", "Lee"])
        XCTAssertEqual(try fixture("error-busy")["error"] as? String, "Another call is already in progress.")
    }
}
