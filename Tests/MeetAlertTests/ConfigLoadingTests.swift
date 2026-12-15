import Foundation
import XCTest
@testable import MeetAlert

@MainActor
final class ConfigLoadingTests: XCTestCase {
    func testStartupCredentialsDoNotOverwriteSavedPreferences() throws {
        for token in ["", "synthetic-token"] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let url = dir.appendingPathComponent("config.json")
            var saved = Store.Config()
            saved.alertMinutesBefore = [10, 2]
            saved.ignoreAllDay = false
            saved.autoDismiss = .afterStart
            saved.autoDismissMinutes = 7
            saved.calendarIds = ["synthetic-calendar"]
            saved.ntfyTopic = "synthetic-topic"
            try JSONEncoder().encode(saved).write(to: url)

            let store = Store(configDir: dir)
            let fallback = token.isEmpty ? "" : "https://example.com/synthetic-fallback"
            store.loadConfig(token: token, fallbackURL: fallback)
            var expected = saved
            expected.ntfyToken = token
            expected.ntfyFallbackURL = fallback
            XCTAssertEqual(store.config, expected)
            XCTAssertEqual(try JSONDecoder().decode(Store.Config.self, from: Data(contentsOf: url)), saved)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            XCTAssertNil(json["ntfyToken"])
            XCTAssertNil(json["ntfyFallbackURL"])
        }
    }
    func testAutoDismissDefaultsForExistingConfigsAndRoundTripsEveryMode() throws {
        let old = try JSONDecoder().decode(Store.Config.self, from: Data("{}".utf8))
        XCTAssertEqual(old.autoDismiss, .meetingEnd)
        XCTAssertEqual(old.autoDismissMinutes, 15)
        for mode in Store.AutoDismiss.allCases {
            var config = old
            config.autoDismiss = mode
            config.autoDismissMinutes = 42
            let restored = try JSONDecoder().decode(Store.Config.self, from: JSONEncoder().encode(config))
            XCTAssertEqual(restored, config)
        }
    }

    func testUrgentAtDeskDefaultsOffAndRoundTrips() throws {
        var config = try JSONDecoder().decode(Store.Config.self, from: Data("{}".utf8))
        XCTAssertFalse(config.urgentAtDesk)
        config.urgentAtDesk = true
        XCTAssertTrue(try JSONDecoder().decode(Store.Config.self, from: JSONEncoder().encode(config)).urgentAtDesk)
    }

    func testUrgentNearStartDefaultsOffAndRoundTrips() throws {
        var config = try JSONDecoder().decode(Store.Config.self, from: Data("{}".utf8))
        XCTAssertNil(config.urgentMinutesBefore)
        XCTAssertFalse(config.urgentNearStart(alertKey: "cal|123@0"))  // off = today's priorities
        config.urgentMinutesBefore = 1
        XCTAssertEqual(try JSONDecoder().decode(Store.Config.self, from: JSONEncoder().encode(config)).urgentMinutesBefore, 1)
    }

    func testHeadsUpDefaultsOffAndRoundTrips() throws {
        var config = try JSONDecoder().decode(Store.Config.self, from: Data("{}".utf8))
        XCTAssertNil(config.headsUpMinutes)
        config.headsUpMinutes = 10
        XCTAssertEqual(try JSONDecoder().decode(Store.Config.self, from: JSONEncoder().encode(config)).headsUpMinutes, 10)
    }

    func testUrgentNearStartPicksOnlyAlertsAtOrPastTheLimit() {
        var config = Store.Config()
        config.urgentMinutesBefore = 1
        XCTAssertFalse(config.urgentNearStart(alertKey: "cal|123@3"))  // the 3-min alert stays high
        XCTAssertTrue(config.urgentNearStart(alertKey: "cal|123@1"))
        XCTAssertTrue(config.urgentNearStart(alertKey: "cal|123@0"))   // at start
        XCTAssertTrue(config.urgentNearStart(alertKey: "cal|123@-5"))  // after start, still unanswered
        XCTAssertFalse(config.urgentNearStart(alertKey: "cal|123@30")) // travel lead
        config.urgentMinutesBefore = 0
        XCTAssertFalse(config.urgentNearStart(alertKey: "cal|123@1"))
        XCTAssertTrue(config.urgentNearStart(alertKey: "cal|123@0"))
    }

    func testAlertStylesDefaultToTheLadderAndRoundTrip() throws {
        func decode(_ json: String) throws -> Store.Config { try JSONDecoder().decode(Store.Config.self, from: Data(json.utf8)) }
        func styles(_ c: Store.Config) -> [Store.AlertStyle] { Store.AlertState.allCases.map(c.alertStyle(for:)) }
        XCTAssertEqual(styles(try decode("{}")), [.island, .capsule, .hairline])
        // The never-released single-style key loads, is ignored and is not written back.
        let old = try decode("{\"alertStyle\":\"capsule\"}")
        XCTAssertEqual(styles(old), [.island, .capsule, .hairline])
        XCTAssertNil(try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])["alertStyle"])
        // Unknown states and styles (incl. the removed "classic") are dropped; that state uses its default.
        XCTAssertEqual(styles(try decode("{\"alertStyles\":{\"upcoming\":\"hairline\",\"started\":\"classic\",\"bogus\":\"capsule\",\"unanswered\":\"hairline\"}}")),
                       [.hairline, .capsule, .hairline])
        // A wrong type never resets the rest of the config.
        let wrong = try decode("{\"alertStyles\":\"island\",\"lateAlertMinutes\":12}")
        XCTAssertEqual(styles(wrong), [.island, .capsule, .hairline])
        XCTAssertEqual(wrong.lateAlertMinutes, 12)
        var config = Store.Config()
        config.alertStyles = [.upcoming: .capsule, .unanswered: .island]
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(Store.Config.self, from: data), config)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["alertStyles"] as? [String: String], ["upcoming": "capsule", "unanswered": "island"])
    }

    func testAutoDismissNormalizesOutOfRangeAndUnknownConfigValues() throws {
        for (minutes, expected) in [(-10, 1), (0, 1), (5000, 1440)] {
            let data = Data("{\"autoDismiss\":\"unknown\",\"autoDismissMinutes\":\(minutes),\"lateAlertMinutes\":12}".utf8)
            let config = try JSONDecoder().decode(Store.Config.self, from: data)
            XCTAssertEqual(config.autoDismiss, .meetingEnd)
            XCTAssertEqual(config.autoDismissMinutes, expected)
            XCTAssertEqual(config.lateAlertMinutes, 12)
        }
    }

}
