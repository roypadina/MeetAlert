import AppKit
import PadinaDesignSystem
import SwiftUI
import XCTest
@testable import MeetAlert

/// Dev-only: renders the README screenshots offscreen with fake data.
/// `RENDER_SCREENSHOTS=1 MEETALERT_TEST=1 swift test --filter ScreenshotTests`
/// MEETALERT_TEST=1 points Store at ~/.config/meetalert-test, never the real config.
@MainActor
final class ScreenshotTests: XCTestCase {
    @discardableResult
    private func png<V: View>(_ view: V, size: CGSize, name: String, dark: Bool = false, dir: URL? = nil) throws -> NSBitmapImageRep {
        if PDApp.icon == nil {  // the test runner has no app icon: show MeetAlert's
            PDApp.icon = NSImage(contentsOf: Self.repo.appendingPathComponent("AppIcon.icns"))
        }
        let host = NSHostingView(rootView: view.padding(0))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host  // never ordered front: nothing appears on screen
        host.layoutSubtreeIfNeeded()
        let scale: CGFloat = 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let dir = dir ?? Self.repo.appendingPathComponent("docs/screenshots")
        try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("\(name).png"))
        return rep
    }

    private static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Review renders of every alert style: `RENDER_STYLES=1 MEETALERT_TEST=1 swift test --filter ScreenshotTests`
    /// → build/popup-styles/<style>-<state>-<c|x>-<light|dark>.png + index.html (gitignored).
    func testRenderStyles() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RENDER_STYLES"] == "1", "dev-only")
        guard ProcessInfo.processInfo.environment["MEETALERT_TEST"] == "1" else { return XCTFail("refusing to touch the real config") }
        let dir = Self.repo.appendingPathComponent("build/popup-styles")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let states: [(name: String, offset: TimeInterval, escalated: Bool)] =
            [("upcoming", 160, false), ("imminent", 40, false), ("started", -150, false), ("escalated", 160, true), ("worst", 160, true), ("long", 160, false)]
        var rows: [String] = []
        for style in Store.AlertStyle.allCases {
            for st in states {
                // Compact styles are only ever collapsed while upcoming and unanswered (see AlertContent.isExpanded).
                let forms = style.collapsed != nil && !st.escalated && st.offset > 60 ? ["c", "x"] : ["x"]
                var cells: [String] = []
                for form in forms {
                    for dark in [false, true] {
                        let start = Date().addingTimeInterval(st.offset)
                        let state = PanelState()
                        state.styles = Dictionary(uniqueKeysWithValues: Store.AlertState.allCases.map { ($0, style) })
                        state.started = st.offset <= 0
                        state.escalated = st.escalated
                        // "worst": long title + calendar, Teams link, a series, escalated.
                        let worst = st.name == "worst" || st.name == "long"
                        let meeting = Store.Meeting(key: "d", title: worst ? "Quarterly planning sync with the platform, design and partner integrations teams" : "Design review",
                                                    start: start, end: start.addingTimeInterval(1800), hasPhysicalLocation: false,
                                                    joinURL: URL(string: worst ? "https://teams.microsoft.com/l/meetup-join/abc" : "https://meet.google.com/abc-defg-hij"),
                                                    seriesId: "series", calendarTitle: worst ? "Engineering leadership (shared)" : "Work", calendarColor: .systemBlue)
                        let view = AlertContent(meeting: meeting, state: state, forceExpanded: form == "x",
                                                onJoin: {}, onSnooze1: {}, onSnooze5: {}, onSnoozeStart: {}, onIgnore: {}, onDismiss: {})
                        let name = "\(style.rawValue)-\(st.name)-\(form)-\(dark ? "dark" : "light")"
                        let rep = try png(view, size: style.panelSize, name: name, dark: dark, dir: dir)
                        if form == "c", let collapsed = style.collapsed {
                            // Click-through guard: the area only the expanded shape covers must be fully transparent.
                            let probe = style == .island ? NSPoint(x: Store.AlertStyle.inset + 10, y: style.panelSize.height - style.topInset - collapsed.height - 50)
                                                         : NSPoint(x: style.panelSize.width / 2, y: style.panelSize.height - style.topInset - collapsed.height - 60)
                            let alpha = rep.colorAt(x: Int(probe.x * 2), y: Int((style.panelSize.height - probe.y) * 2))?.alphaComponent ?? 1
                            XCTAssertEqual(alpha, 0, "\(name): collapsed panel paints outside its shape, clicks there would not pass through")
                        }
                        cells.append("<figure class=\"\(dark ? "dark" : "light")\"><img src=\"\(name).png\" width=\"\(Int(style.panelSize.width))\"><figcaption>\(name)</figcaption></figure>")
                    }
                }
                rows.append("<h3>\(style.rawValue) · \(st.name)</h3><div class=\"row\">\(cells.joined())</div>")
            }
        }
        // The default ladder, as a real alert moves through its states (no forced opening).
        var ladder: [String] = []
        for (alertState, offset, escalated) in [(Store.AlertState.upcoming, 160.0, false), (.started, -30, false), (.unanswered, 160, true)] {
            for dark in [false, true] {
                let start = Date().addingTimeInterval(offset)
                let state = PanelState()
                state.started = offset <= 0
                state.escalated = escalated
                let meeting = Store.Meeting(key: "d", title: "Design review", start: start, end: start.addingTimeInterval(1800),
                                            hasPhysicalLocation: false, joinURL: URL(string: "https://meet.google.com/abc-defg-hij"),
                                            seriesId: nil, calendarTitle: "Work", calendarColor: .systemBlue)
                let name = "ladder-\(alertState.rawValue)-\(dark ? "dark" : "light")"
                try png(AlertContent(meeting: meeting, state: state, onJoin: {}, onSnooze1: {}, onSnooze5: {}, onSnoozeStart: {}, onIgnore: {}, onDismiss: {}),
                        size: state.style.panelSize, name: name, dark: dark, dir: dir)
                ladder.append("<figure class=\"\(dark ? "dark" : "light")\"><img src=\"\(name).png\" width=\"\(Int(state.style.panelSize.width))\"><figcaption>\(name) (\(state.style.rawValue))</figcaption></figure>")
            }
        }
        rows.insert("<h2>Default ladder</h2><div class=\"row\">\(ladder.joined())</div><h2>Every style</h2>", at: 0)
        try png(AlertStyleTab(store: Store()), size: CGSize(width: 520, height: 460), name: "settings-alert-style", dir: dir)
        try png(AlertStyleTab(store: Store()), size: CGSize(width: 520, height: 460), name: "settings-alert-style-dark", dark: true, dir: dir)
        // Group block: one opened by a click, every row open, and a started meeting (urgent: open without a click).
        var blocks: [String] = []
        for (name, always, started) in [("click", false, false), ("always", true, false), ("started", false, true)] {
            for dark in [false, true] {
                let file = "block-\(name)-\(dark ? "dark" : "light")"
                let view = GuidePicture.group(scale: 1, always: always, started: started).padding(20)
                let host = NSHostingView(rootView: view)
                try png(view, size: host.fittingSize, name: file, dark: dark, dir: dir)
                blocks.append("<figure class=\"\(dark ? "dark" : "light")\"><img src=\"\(file).png\" width=\"\(Int(host.fittingSize.width))\"><figcaption>\(file)</figcaption></figure>")
            }
        }
        try png(MenuBarTab(store: Store()), size: CGSize(width: 520, height: 340), name: "settings-menu-bar", dir: dir)  // holds the Guide section
        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            for (name, view) in [("welcome", AnyView(WelcomeView(onOpenSettings: {}, onDone: {}))), ("about", AnyView(AboutView()))] {
                let window = view.background(Color(nsColor: .windowBackgroundColor))
                try png(window, size: NSHostingView(rootView: window).fittingSize, name: "\(name)-\(mode)", dark: dark, dir: dir)
            }
        }
        let html = """
            <!doctype html><meta charset="utf-8"><title>MeetAlert alert styles</title>
            <style>body{font:13px -apple-system,sans-serif;margin:24px;background:#f4f4f6}h3{margin:28px 0 8px}
            .row{display:flex;flex-wrap:wrap;gap:16px}figure{margin:0;padding:16px;border-radius:10px}
            .light{background:#dfe4ec}.dark{background:#1c1f26;color:#ccc}figcaption{margin-top:6px;font:11px ui-monospace,monospace}</style>
            <h1>MeetAlert alert styles</h1><p>Default ladder: Island before the meeting, Capsule after it starts, Hairline when unanswered.
            Every style: c = collapsed, x = expanded; Capsule/Island are collapsed only before the meeting (not in
            the last minute); started and unanswered alerts are always open. Material renders flat offscreen.</p>
            \(rows.joined(separator: "\n"))
            <h3>Group block (2+ alerts)</h3><div class="row">\(blocks.joined())</div>
            <h3>Settings → Alert Style</h3><div class="row"><figure class="light"><img src="settings-alert-style.png" width="520"></figure>
            <figure class="dark"><img src="settings-alert-style-dark.png" width="520"></figure></div>
            """
        try html.write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    }

    /// The notice stack with "Dismiss All" in the header and a ✕ on every row, light and dark:
    /// `RENDER_DISMISS=<dir> MEETALERT_TEST=1 swift test --filter testRenderDismissControls` (RENDER_DISMISS=1 → build/dismiss-controls).
    func testRenderDismissControls() throws {
        let target = ProcessInfo.processInfo.environment["RENDER_DISMISS"] ?? ""
        try XCTSkipIf(target.isEmpty, "dev-only")
        guard ProcessInfo.processInfo.environment["MEETALERT_TEST"] == "1" else { return XCTFail("refusing to touch the real config") }
        let dir = target == "1" ? Self.repo.appendingPathComponent("build/dismiss-controls") : URL(fileURLWithPath: target, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for dark in [false, true] {
            let view = GuidePicture.group(scale: 1).padding(20)
            let size = NSHostingView(rootView: view).fittingSize
            try png(view, size: size, name: "stack-\(dark ? "dark" : "light")", dark: dark, dir: dir)
        }
        print("wrote \(dir.path)")
    }

    /// Every Guide and What's New page, light and dark: `RENDER_GUIDE=<dir> MEETALERT_TEST=1 swift test --filter ScreenshotTests`
    /// (RENDER_GUIDE=1 → build/guide-renders). `tour-<id>[-dark].png`, `news-<id>[-dark].png`. Shows no window.
    func testRenderGuide() throws {
        let target = ProcessInfo.processInfo.environment["RENDER_GUIDE"] ?? ""
        try XCTSkipIf(target.isEmpty, "dev-only")
        let dir = target == "1" ? Self.repo.appendingPathComponent("build/guide-renders") : URL(fileURLWithPath: target, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func pages(_ list: [GuidePage], _ prefix: String, labels: [GuidePageLabel]? = nil) throws {
            for i in list.indices {
                for dark in [false, true] {
                    let model = GuideModel(pages: list, labels: labels, isNews: prefix == "news")
                    model.page = i
                    try png(GuideView(model: model, close: {}).background(Color(nsColor: .windowBackgroundColor)),
                            size: CGSize(width: 560, height: 520), name: "\(prefix)-\(list[i].id)\(dark ? "-dark" : "")", dark: dark, dir: dir)
                }
            }
        }
        try pages(GuideApp.tour, "tour")
        try pages(GuideApp.news, "news", labels: GuideApp.news.map { GuidePageLabel(badge: GuideSchedule.badge($0, seen: "0").text) })
        print("wrote \(dir.path)")
    }

    func testRender() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RENDER_SCREENSHOTS"] == "1", "dev-only")
        XCTAssertEqual(ProcessInfo.processInfo.environment["MEETALERT_TEST"], "1", "refusing to touch the real config")
        let soon = Date().addingTimeInterval(2 * 60 + 40)
        let m = Store.Meeting(key: "demo", title: "Design review", start: soon, end: soon.addingTimeInterval(1800),
                              hasPhysicalLocation: false, joinURL: URL(string: "https://meet.example.com/abc-defg-hij"),
                              seriesId: nil, calendarTitle: "Work", calendarColor: .systemBlue)
        // The default style before a meeting (Island), drawn open as on hover or in the last minute.
        let popup = AlertContent(meeting: m, state: PanelState(), forceExpanded: true,
                                 onJoin: {}, onSnooze1: {}, onSnooze5: {}, onSnoozeStart: {}, onIgnore: {}, onDismiss: {})
        try png(popup, size: Store.AlertStyle.island.panelSize, name: "popup")
        // A throwaway config dir: setting config saves it, and ~/.config/meetalert-test is shared with live test runs.
        let configDir = FileManager.default.temporaryDirectory.appendingPathComponent("meetalert-render-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: configDir) }
        let store = Store(configDir: configDir)
        store.config.ntfyTopic = "example-topic"
        store.config.agendaTime = 8 * 60
        try png(AlertsTab(store: store), size: CGSize(width: 520, height: 480), name: "settings-alerts")
        try png(PhoneTab(store: store), size: CGSize(width: 520, height: 400), name: "settings-phone")
    }

    /// Review renders of the feedback card and form: `RENDER_FEEDBACK=1 MEETALERT_TEST=1 swift test --filter ScreenshotTests`
    /// → build/feedback/*.png (gitignored).
    func testRenderFeedback() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RENDER_FEEDBACK"] == "1", "dev-only")
        let dir = Self.repo.appendingPathComponent("build/feedback")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let app = FeedbackApp(name: "MeetAlert", slug: "meetalert", repo: "roypadina/MeetAlert", compiledEndpoint: "http://127.0.0.1:8787",
                              diagnostics: { ["Calendar access: granted", "Phone push: on"] },
                              supporterNote: "Tipped on Ko-fi? Add your Ko-fi name and your request goes to the front of my queue.")
        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            let card = FeedbackCardView(appName: "MeetAlert", accent: Theme.look.accent, onAccent: Theme.look.onAccent)
            try png(card.background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 396, height: 250), name: "card-\(mode)", dark: dark, dir: dir)
            for kind in FeedbackKind.allCases {
                let model = FeedbackFormModel(app: app, kind: kind)
                if kind == .bug { model.title = "Alert didn't show for a Teams meeting"; model.details = "The 3-minute alert never appeared." }
                try png(FeedbackForm(model: model).background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 500, height: 470),
                        name: "form-\(kind.rawValue)-\(mode)", dark: dark, dir: dir)
            }
            let sent = FeedbackFormModel(app: app, kind: .bug)
            sent.phase = .sent(42, URL(string: "https://github.com/roypadina/MeetAlert/issues/42")!)
            try png(FeedbackForm(model: sent).background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 500, height: 220), name: "form-sent-\(mode)", dark: dark, dir: dir)
            let failed = FeedbackFormModel(app: app, kind: .bug)
            failed.title = "Crash on wake"; failed.details = "x"; failed.phase = .failed(.offline)
            try png(FeedbackForm(model: failed).background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 500, height: 510), name: "form-failed-\(mode)", dark: dark, dir: dir)
        }
    }
}
