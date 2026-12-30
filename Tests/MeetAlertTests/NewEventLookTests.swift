import AppKit
import PadinaDesignSystem
import SwiftUI
import XCTest
@testable import MeetAlert

/// Pictures of the new-event pop-ups and their Settings, offscreen, with invented events:
/// `RENDER_NEW_EVENTS=<dir> MEETALERT_TEST=1 swift test --filter NewEventLookTests`.
@MainActor
final class NewEventLookTests: XCTestCase {
    static func event(_ title: String, day: Int = 5, hour: Int = 14, minute: Int = 30, minutes: Double = 30, calendar: String = "Work", repeats: Bool = false) -> NewEvent {
        let start = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
        let end = start.addingTimeInterval(minutes * 60), id = EventIdentity.id(externalId: title, localId: nil, title: title, start: start, end: end)
        return NewEvent(id: id, ids: [id], title: title, start: start, end: end, isAllDay: false, calendarId: "work", calendarTitle: calendar,
                        isRepeating: repeats, guests: 0, hasVideoLink: false, hasLocation: false, availability: "busy")
    }

    func testRender() throws {
        let target = ProcessInfo.processInfo.environment["RENDER_NEW_EVENTS"] ?? ""
        try XCTSkipIf(target.isEmpty, "dev-only")
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MEETALERT_TEST"] == "1", "never the real calendars")
        _ = NSApplication.shared
        _ = SettingsLookTests.drawAsFront
        PDApp.name = "MeetAlert"
        PDApp.icon = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AppIcon.icns"))
        let dir = URL(fileURLWithPath: target, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let config = FileManager.default.temporaryDirectory.appendingPathComponent("meetalert-new-events-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: config) }
        let events = NewEvents(directory: config)
        let review = Self.event("Design review"), focus = Self.event("Focus time", day: 6, hour: 9, minute: 0, minutes: 120, repeats: true)
        let dentist = Self.event("Dentist", day: 7, hour: 8, minute: 15, calendar: "Home"), hold = Self.event("Hold: Q1 planning with the platform and partner teams", day: 8, hour: 11, minute: 0)
        let lunch = Self.event("Lunch", day: 6, hour: 12, minute: 30), sync = Self.event("Weekly sync", day: 11, hour: 10, minute: 0, repeats: true), drive = Self.event("Drive to the airport", day: 12, hour: 6, minute: 0, calendar: "Home")
        typealias Item = NewEvents.Item
        let pictures: [(String, [Item])] = [
            ("ask", [Item(event: review, kind: .ask(note: ""))]),
            ("ask-series", [Item(event: sync, kind: .ask(note: ""))]),
            ("ask-unsure", [Item(event: hold, kind: .ask(note: "Claude isn't sure."))]),
            ("told-ignored", [Item(event: focus, kind: .told(.ignore, reason: "Focus time, nobody else is in it."))]),
            ("told-alert", [Item(event: dentist, kind: .told(.alert, reason: "An appointment at a place."))]),
            ("group-ask", [review, dentist, hold, lunch, sync, drive, focus].map { Item(event: $0, kind: .ask(note: "")) }),
            ("group-told", [Item(event: hold, kind: .ask(note: "Claude isn't sure.")), Item(event: review, kind: .told(.alert, reason: "Other people and a video link.")),
                            Item(event: focus, kind: .told(.ignore, reason: "Focus time, nobody else is in it.")), Item(event: drive, kind: .told(.ignore, reason: "A driving block."))]),
        ]
        for dark in [false, true] {
            for (name, items) in pictures {
                let view = NewEventPanel.view(items, events, block: PDNoticeBlock(compact: true)).fixedSize(horizontal: false, vertical: true)
                try png(view, "\(name)-\(dark ? "dark" : "light")", dark: dark, dir)
            }
            try png(GuidePicture(art: .newEvents).frame(width: 512, height: 250).environment(\.pdTheme, Theme.look).background(Theme.look.window), "guide-\(dark ? "dark" : "light")", dark: dark, dir)
            let store = Store(configDir: config)
            store.config.askAboutNewEvents = true
            store.newEvents.findTool = { _ in "/opt/homebrew/bin/claude" }
            store.newEvents.checkTool = { _, _ in .signedOut }
            try png(settings(store), "settings-signed-out-\(dark ? "dark" : "light")", dark: dark, dir)
            store.newEvents.checkTool = { _, _ in nil }
            try png(settings(store), "settings-ask-\(dark ? "dark" : "light")", dark: dark, dir)
            store.config.agentDecides = true
            for (item, action, maker, reason) in [(sync, EventDecision.Action.alert, EventDecision.Maker.nobody, ""), (lunch, .ignore, .user, ""),
                                                  (focus, .ignore, .agent, "Focus time, nobody else is in it."), (review, .alert, .agent, "Other people and a video link.")] {
                store.newEvents.keep(item, action, maker, reason)
            }
            try png(settings(store), "settings-agent-\(dark ? "dark" : "light")", dark: dark, dir)
        }
    }

    private func settings(_ store: Store) -> some View {
        VStack(alignment: .leading, spacing: 18) { NewEventSettings(store: store) }.padding(20).frame(width: 600).fixedSize(horizontal: false, vertical: true)
            .environment(\.pdTheme, Theme.look).background(Theme.look.window)
    }

    private func png(_ view: some View, _ name: String, dark: Bool, _ dir: URL) throws {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = host.appearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host  // never ordered front: nothing appears on screen
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * 2, pixelsHigh: Int(host.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("\(name).png"))
        window.contentView = nil
    }
}
