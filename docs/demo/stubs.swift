// Stand-ins for the app types AlertPanel.swift and AlertStyles.swift refer to, so the REAL AlertContent/Theme compile unchanged.
// Store.Meeting mirrors the app's struct; Ntfy.provider(for:) is the app's function verbatim.
import AppKit

enum Store {
    struct Meeting: Identifiable {
        let key: String
        let title: String
        let start: Date
        let end: Date
        let hasPhysicalLocation: Bool
        let joinURL: URL?
        let seriesId: String?
        let calendarTitle: String
        let calendarColor: NSColor?
        var id: String { key }
    }

    // Store.AlertStyle / Store.AlertState verbatim (the per-state style ladder AlertPanel.swift resolves).
    enum AlertStyle: String, Codable, CaseIterable {
        case hairline, capsule, island
    }

    enum AlertState: String, CaseIterable {
        case upcoming, started, unanswered

        static func of(remaining: TimeInterval, escalated: Bool) -> AlertState {
            of(started: remaining <= 0, escalated: escalated)
        }

        static func of(started: Bool, escalated: Bool) -> AlertState {
            escalated ? .unanswered : started ? .started : .upcoming
        }

        var defaultStyle: AlertStyle {
            switch self {
            case .upcoming: .island
            case .started: .capsule
            case .unanswered: .hairline
            }
        }
    }
}

enum Ntfy {
    static func provider(for url: URL) -> String {
        let host = url.host()?.lowercased() ?? ""
        if host.contains("zoom") { return "Zoom" }
        if host.contains("meet.google") { return "Google Meet" }
        if host.contains("teams") { return "Teams" }
        if host.contains("webex") { return "Webex" }
        if host.contains("whereby") { return "Whereby" }
        return "Video call"
    }
}
