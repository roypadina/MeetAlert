import PadinaDesignSystem
import SwiftUI
import XCTest
@testable import MeetAlert

/// The shared look with this app's accent and its own loud fills.
@MainActor
final class LookTests: XCTestCase {
    func testTheAccentIsReadableEverywhere() {
        XCTAssertEqual(Theme.look.contrastProblems(), [])
    }

    func testTheCountdownAndJoinAreReadableInEveryUrgency() {
        for look in PDContrast.appearances {
            for urgency in [Urgency.upcoming, .imminent, .started] {
                XCTAssertGreaterThanOrEqual(PDContrast.ratio(urgency.onSignal, urgency.signal, look), 4.5, "\(urgency) \(look.rawValue)")
            }
        }
    }

    private func content(escalated: Bool, provider: String = "https://meet.google.com/a") -> AlertContent {
        let state = PanelState()
        state.escalated = escalated
        let start = Date().addingTimeInterval(170)
        let meeting = Store.Meeting(key: "k", title: "Design review", start: start, end: start.addingTimeInterval(1800), hasPhysicalLocation: false,
                                    joinURL: URL(string: provider), seriesId: "s", calendarTitle: "Work", calendarColor: .systemBlue)
        return AlertContent(meeting: meeting, state: state, forceExpanded: true, onJoin: {}, onSnooze1: {}, onSnooze5: {}, onSnoozeStart: {}, onIgnore: {}, onDismiss: {})
    }

    /// "Join Google Meet" beside every other button, at its longest, fits the card: a too wide row would run off its edge.
    func testTheButtonsFitTheCard() {
        let row = NSHostingView(rootView: content(escalated: false).actions(.upcoming).environment(\.pdTheme, Theme.look)).fittingSize.width
        XCTAssertLessThanOrEqual(row, Store.AlertStyle.hairline.expanded.width - 32)
    }

    /// The unanswered row (its longest words) with the countdown and Join.
    func testTheUnansweredRowFitsTheCard() {
        let view = content(escalated: true)
        let capsule = NSHostingView(rootView: view.topRow(.upcoming, 170, expanded: true).environment(\.pdTheme, Theme.look)).fittingSize.width
        XCTAssertLessThanOrEqual(capsule, Store.AlertStyle.capsule.expanded.width - 28)
        // The Island's widest countdown: an hour and more late.
        let island = NSHostingView(rootView: view.islandRow(.started, -7500, expanded: true).environment(\.pdTheme, Theme.look)).fittingSize.width
        XCTAssertLessThanOrEqual(island, Store.AlertStyle.island.expanded.width - 22)
    }

    /// The Island stays as small as it was (460 x 40 closed), and open with a two-line title it fits its window.
    func testTheIslandIsSmall() {
        XCTAssertEqual(Store.AlertStyle.island.collapsed, CGSize(width: 460, height: 40))
        let start = Date().addingTimeInterval(170)
        let meeting = Store.Meeting(key: "k", title: "Quarterly planning sync with the platform, design and partner integrations teams", start: start, end: start.addingTimeInterval(1800),
                                    hasPhysicalLocation: false, joinURL: URL(string: "https://meet.google.com/a"), seriesId: "s", calendarTitle: "Work", calendarColor: .systemBlue)
        let view = AlertContent(meeting: meeting, state: PanelState(), forceExpanded: true, onJoin: {}, onSnooze1: {}, onSnooze5: {}, onSnoozeStart: {}, onIgnore: {}, onDismiss: {})
        let height = NSHostingView(rootView: view.islandCard(.upcoming, 170).environment(\.pdTheme, Theme.look)).fittingSize.height
        XCTAssertLessThanOrEqual(height, Store.AlertStyle.island.expanded.height)
    }

    func testAnUnansweredAlertIsAsLoudAsALateOne() {
        XCTAssertEqual(content(escalated: true).loud(.upcoming), .started)
        XCTAssertEqual(content(escalated: false).loud(.imminent), .imminent)
    }
}
