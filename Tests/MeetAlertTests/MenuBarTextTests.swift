import Foundation
import XCTest
@testable import MeetAlert

@MainActor
final class MenuBarTextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func meeting(_ title: String, startsIn minutes: Double, lasts: Double = 30) -> Store.Meeting {
        let start = now.addingTimeInterval(minutes * 60)
        return Store.Meeting(key: title, title: title, start: start, end: start.addingTimeInterval(lasts * 60),
                             hasPhysicalLocation: false, joinURL: nil, seriesId: nil, calendarTitle: "Work", calendarColor: nil)
    }

    private func text(_ list: [Store.Meeting], _ mode: Store.MenuBarMode) -> String {
        Store.menuBarText(list, now: now, mode: mode)
    }

    func testUpcomingInEveryMode() {
        let m = [meeting("Standup", startsIn: 12)]
        XCTAssertEqual(text(m, .full), "in 12m · Standup")
        XCTAssertEqual(text(m, .timeOnly), "in 12m")
        XCTAssertEqual(text(m, .minimal), "12m")
    }

    func testMinimalHourBoundaries() {
        for (mins, expected) in [(59.0, "59m"), (60.0, "1h"), (119.0, "1h"), (120.0, "2h")] {
            XCTAssertEqual(text([meeting("A", startsIn: mins)], .minimal), expected, "\(mins) min")
        }
        XCTAssertEqual(text([meeting("A", startsIn: 121)], .minimal), "")  // past the 2 h window, like full
        XCTAssertEqual(text([meeting("A", startsIn: 0.5)], .minimal), "1m")  // ceil, never "0m"
    }

    func testStartingNow() {
        let m = [meeting("Review", startsIn: 0, lasts: 0)]  // "now" = a zero-length event at its start
        XCTAssertEqual(text(m, .full), "now · Review")
        XCTAssertEqual(text(m, .timeOnly), "now")
        XCTAssertEqual(text(m, .minimal), "now")
        XCTAssertEqual(text([meeting("Sync", startsIn: 0)], .minimal), "30m")  // started → time left in it
    }

    func testInProgress() {
        let alone = [meeting("Design", startsIn: -10, lasts: 30)]
        XCTAssertEqual(text(alone, .full), "20m left · Design")
        XCTAssertEqual(text(alone, .timeOnly), "20m left")
        XCTAssertEqual(text(alone, .minimal), "20m")
        let long = [meeting("Offsite", startsIn: -10, lasts: 200)]
        XCTAssertEqual(text(long, .minimal), "3h")
        let withNext = alone + [meeting("Next", startsIn: 45)]
        XCTAssertTrue(text(withNext, .timeOnly).hasPrefix("20m left → "))
        XCTAssertEqual(text(withNext, .minimal), "20m")
    }

    func testNothingSoon() {
        for mode in Store.MenuBarMode.allCases {
            XCTAssertEqual(text([], mode), "")
            XCTAssertEqual(text([meeting("Later", startsIn: 300)], mode), "")
        }
    }

    func testModesDefaultToFullAndRoundTrip() throws {
        let old = try JSONDecoder().decode(Store.Config.self, from: Data("{\"menuBarModeExternal\":\"bogus\"}".utf8))
        XCTAssertEqual(old.menuBarModeBuiltIn, .full)
        XCTAssertEqual(old.menuBarModeExternal, .full)
        var config = old
        config.menuBarModeBuiltIn = .minimal
        config.menuBarModeExternal = .timeOnly
        XCTAssertEqual(try JSONDecoder().decode(Store.Config.self, from: JSONEncoder().encode(config)), config)
    }
}
