import AppKit
import SwiftUI
import XCTest
@testable import MeetAlert

/// Two or more alerts at once: one block, rows open on a click, nothing else moves (Roy, 2026-12-10).
@MainActor
final class GroupBlockTests: XCTestCase {
    typealias L = PopupBlockLayout

    func testASingleAlertUsesTheSinglePanelAndTwoOrMoreTheBlock() {
        XCTAssertNil(AlertPanel.presentation(for: []))
        XCTAssertEqual(AlertPanel.presentation(for: ["a"]), .single("a"))
        XCTAssertEqual(AlertPanel.presentation(for: ["a", "b"]), .block)
        XCTAssertEqual(AlertPanel.presentation(for: ["a", "b", "c", "d", "e", "f", "g"]), .block)
    }

    func testTheSwapBetweenSingleAndBlockWaitsWhileThePointerIsOverIt() {
        // A second alert while the pointer is on the first one's buttons: the block waits until it leaves.
        XCTAssertEqual(AlertPanel.next(current: .single("a"), wanted: .block, held: true, alive: true), .single("a"))
        XCTAssertEqual(AlertPanel.next(current: .single("a"), wanted: .block, held: false, alive: true), .block)
        // Back from the block to one alert: the same.
        XCTAssertEqual(AlertPanel.next(current: .block, wanted: .single("b"), held: true, alive: true), .block)
        XCTAssertEqual(AlertPanel.next(current: .block, wanted: .single("b"), held: false, alive: true), .single("b"))
        // The alert under the pointer is gone (phone ACK): never held. Nothing left: always closes.
        XCTAssertEqual(AlertPanel.next(current: .single("a"), wanted: .block, held: true, alive: false), .block)
        XCTAssertNil(AlertPanel.next(current: .block, wanted: nil, held: true, alive: true))
        // Another single (a replaced b) is a new window, not a held swap.
        XCTAssertEqual(AlertPanel.next(current: .single("a"), wanted: .single("b"), held: true, alive: false), .single("b"))
    }

    func testRowsNeverMoveUnderThePointer() {
        // Pointer came in over b and a. Then c arrives on top and b starts (urgent, so it would open): both wait.
        let held = [PopupRow(id: "b"), PopupRow(id: "a")]
        let live = [PopupRow(id: "c"), PopupRow(id: "b", urgent: true), PopupRow(id: "a")]
        XCTAssertEqual(AlertPanel.rowsUnderPointer(live: live, held: held), held)
        // A phone ACK closes a: it goes at once, the rest keep their place.
        XCTAssertEqual(AlertPanel.rowsUnderPointer(live: [PopupRow(id: "c"), PopupRow(id: "b")], held: held), [PopupRow(id: "b")])
        XCTAssertGreaterThan(AlertPanel.holdLimit, 0)  // and nothing waits for ever (applied after holdLimit)
    }

    func testAtMostFiveRowsThenMore() {
        let closed = Array(repeating: false, count: 7)
        XCTAssertEqual(L.shown(closed, room: 10_000), 5)
        XCTAssertEqual(L.height(closed, shown: 5), L.header + 5 * (L.gap + L.row) + L.gap + L.more)
        XCTAssertEqual(L.shown([false, false, false], room: 10_000), 3)
        XCTAssertEqual(L.height([false, false, false], shown: 3), L.header + 3 * (L.gap + L.row))  // no "+N more"
    }

    func testTheBlockFitsTheVisibleFrame() {
        // A short screen: open rows fold into "+N more" until the block fits; the frame never leaves the visible frame.
        let visible = NSRect(x: 0, y: 0, width: 1280, height: 400)
        let room = visible.height - 2 * L.margin
        let open = Array(repeating: true, count: 5)
        let shown = L.shown(open, room: room)
        XCTAssertLessThan(shown, 5)
        XCTAssertGreaterThanOrEqual(shown, 1)
        XCTAssertLessThanOrEqual(L.height(open, shown: shown), room)
        for height in [L.height(open, shown: shown), 5_000] {
            let frame = L.frame(height: height, in: visible)
            XCTAssertTrue(visible.contains(frame), "\(frame) outside \(visible)")
            XCTAssertEqual(frame.maxY, visible.maxY - L.margin)  // top edge fixed: it grows downward
            XCTAssertEqual(frame.midX, visible.midX)
        }
    }

    /// A short title fits each style's and row's set size; a long one makes it taller, never cut.
    func testALongTitleMakesTheAlertTaller() {
        let start = Date()
        func content(_ title: String, _ style: Store.AlertStyle = .hairline) -> AlertContent {
            let state = PanelState()
            state.styles = Dictionary(uniqueKeysWithValues: Store.AlertState.allCases.map { ($0, style) })
            let meeting = Store.Meeting(key: "k", title: title, start: start, end: start.addingTimeInterval(1800), hasPhysicalLocation: false,
                                        joinURL: URL(string: "https://meet.example.com/abc"), seriesId: nil, calendarTitle: "Work", calendarColor: .systemBlue)
            return AlertContent(meeting: meeting, state: state, onJoin: {}, onSnooze1: {}, onSnooze5: {}, onSnoozeStart: {}, onIgnore: {}, onDismiss: {})
        }
        let long = String(repeating: "Quarterly planning review with the design teams ", count: 4)
        for style in Store.AlertStyle.allCases {
            XCTAssertEqual(content("Standup", style).extraHeight, 0, "\(style)")
            XCTAssertGreaterThan(content(long, style).extraHeight, 0, "\(style)")
        }
        XCTAssertEqual(content("Standup").extraRowHeight(open: false, folds: true), 0)
        XCTAssertGreaterThan(content(long).extraRowHeight(open: false, folds: true), 0, "two lines need more than one")
        XCTAssertGreaterThan(content(long).extraRowHeight(open: true, folds: true), content(long).extraRowHeight(open: false, folds: true) - 2)
        XCTAssertEqual(L.height([false, true], shown: 2, extra: [10, 30]), L.height([false, true], shown: 2) + 40)
    }

    func testRowsOpenOneAtATimeOnAClick() {
        let block = PopupBlockState()
        var changes = 0
        block.onChange = { changes += 1 }
        let a = PopupRow(id: "a"), b = PopupRow(id: "b")
        XCTAssertFalse(block.isOpen(a))
        block.toggle("a")
        XCTAssertTrue(block.isOpen(a))
        block.toggle("b")  // accordion: b opens, a closes
        XCTAssertTrue(block.isOpen(b))
        XCTAssertFalse(block.isOpen(a))
        block.toggle("b")
        XCTAssertFalse(block.isOpen(b))
        XCTAssertEqual(changes, 3)  // each click asks for a new height
        // Expanding a row changes only the block's height, never its top edge.
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let closed = L.frame(height: L.height([false, false], shown: 2), in: visible)
        let opened = L.frame(height: L.height([true, false], shown: 2), in: visible)
        XCTAssertEqual(opened.maxY, closed.maxY)
        XCTAssertEqual(opened.height - closed.height, L.openRow - L.row)
        XCTAssertEqual(opened.minX, closed.minX)
    }

    /// "Dismiss All" runs every row's ✕ except a disabled one, rows behind "+N more" included.
    func testDismissAllRunsEveryEnabledDismissAndSkipsDisabledOnes() {
        var dismissed: [String] = []
        func row(_ id: String, disabled: Bool = false) -> PopupRow {
            PopupRow(id: id, dismiss: { dismissed.append(id) }, dismissDisabled: disabled)
        }
        let rows = (1...7).map { row("r\($0)", disabled: $0 == 2) }  // 7 rows: only 5 fit, the rest are under "+N more"
        PopupBlockView<EmptyView>.dismissAll(rows + [PopupRow(id: "none")])  // a row without a ✕ is skipped quietly
        XCTAssertEqual(dismissed, ["r1", "r3", "r4", "r5", "r6", "r7"])
    }

    func testAlwaysExpandedOpensEveryRowAndUrgentRowsStartOpen() {
        let block = PopupBlockState()
        XCTAssertTrue(block.isOpen(PopupRow(id: "started", urgent: true)))  // urgent: open without a click
        XCTAssertFalse(block.isOpen(PopupRow(id: "later")))
        block.always = true
        XCTAssertTrue(block.isOpen(PopupRow(id: "later")))
        // Hover never opens or resizes anything in the block: only the pointer flag changes.
        block.always = false
        block.pointerInside = true
        XCTAssertFalse(block.isOpen(PopupRow(id: "later")))
        XCTAssertNil(block.expanded)
    }

    func testAStartedOrUnansweredMeetingIsAnUrgentRow() {
        // AlertPanel's row rule: started or escalated, not the last minute.
        let urgent = AlertPanel.isUrgent
        let upcoming = PanelState()
        upcoming.lastMinute = true
        XCTAssertFalse(urgent(upcoming))
        let started = PanelState()
        started.started = true
        XCTAssertTrue(urgent(started))
        let unanswered = PanelState()
        unanswered.escalated = true
        XCTAssertTrue(urgent(unanswered))
    }

    func testGroupSettingDefaultsToClickAndRoundTrips() throws {
        let old = try JSONDecoder().decode(Store.Config.self, from: Data("{}".utf8))
        XCTAssertFalse(old.groupAlwaysExpanded)
        var config = old
        config.groupAlwaysExpanded = true
        let back = try JSONDecoder().decode(Store.Config.self, from: JSONEncoder().encode(config))
        XCTAssertTrue(back.groupAlwaysExpanded)
        // A wrong type never resets the rest of the config.
        let bad = try JSONDecoder().decode(Store.Config.self, from: Data(#"{"groupAlwaysExpanded": "yes", "ntfyTopic": "t"}"#.utf8))
        XCTAssertFalse(bad.groupAlwaysExpanded)
        XCTAssertEqual(bad.ntfyTopic, "t")
    }

    /// The block moves to a shared pop-up kit later: it reads Theme tokens only and knows no app types.
    func testTheBlockFileUsesNoAppTypes() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/MeetAlert/PopupBlock.swift")
        let code = try String(contentsOf: file, encoding: .utf8)
            .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        for appType in ["Store", "Meeting", "PanelState", "AlertContent", "AlertPanel", "Urgency"] {
            XCTAssertFalse(code.contains(appType), "PopupBlock.swift uses \(appType)")
        }
    }
}
