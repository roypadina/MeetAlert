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
        for style in [Store.AlertStyle.island, .capsule] {
            let view = content(escalated: true)
            view.state.styles = [.unanswered: style]
            let row = NSHostingView(rootView: view.topRow(.upcoming, 170, expanded: true).environment(\.pdTheme, Theme.look)).fittingSize.width
            XCTAssertLessThanOrEqual(row, style.expanded.width - 28)
        }
    }

    func testAnUnansweredAlertIsAsLoudAsALateOne() {
        XCTAssertEqual(content(escalated: true).loud(.upcoming), .started)
        XCTAssertEqual(content(escalated: false).loud(.imminent), .imminent)
    }
}
