import AppKit
import SwiftUI

@main
struct MeetAlertApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    // Plain let, not @State: reading a @State in init() isn't the installed value — SwiftUI builds a
    // fresh Store on each such read, so start() ran on a throwaway Store (deallocated after its first
    // tick) while the menu and Settings bound an unstarted one with default config.
    private let store: Store

    init() {
        let store = Store()
        self.store = store
        SettingsWindow.shared.store = store
        Updates.notice.observer = { [weak store] version, event in store?.recordUpdateNotice(version, event: event) }
        UsageData.endpoint = { FeedbackWindow.app.endpoint }
        Task { @MainActor in
            FeedbackWindow.app = FeedbackApp(
                name: "MeetAlert", slug: "meetalert", repo: "roypadina/MeetAlert",
                diagnostics: {
                    ["Calendar access: \(store.calendarAccessDenied ? "denied" : "granted")",
                     "Phone push: \(store.config.ntfyTopic.isEmpty ? "off" : "on")"]
                },
                recentLog: { Ntfy.recentLog() },
                present: { AccessoryWindows.shared.show($0) },
                supporterNote: "Tipped on Ko-fi? Add your Ko-fi name and your request goes to the front of my queue.",
                onBugSent: { store.recordBugSent() })
            UsageData.slug = "meetalert"
            if ProcessInfo.processInfo.environment["MEETALERT_TEST"] == "1" { UsageData.blocked = true }
            UsageData.start()
            store.start()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(store: store)
        } label: {
            Image(systemName: store.menuBarSymbol)
                .accessibilityLabel(store.menuBarAccessibilityLabel)  // app name (+ full state when trimmed), not the symbol's name
            Text(store.menuBarText)
        }
        .commands {  // App menu while a window is open (policy .regular)
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { SettingsWindow.shared.show() }.keyboardShortcut(",")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        let quietLaunch = GuideLauncher.launchedAtLogin  // guide: read while launching (Open at Login = SMAppService)
        let existingInstall = UserDefaults.standard.bool(forKey: "didShowWelcome")  // ran before; read before Welcome writes it
        // Sparkle asks on the second launch before any check; never in test runs or a bare `swift run`.
        if ProcessInfo.processInfo.environment["MEETALERT_TEST"] != "1", Bundle.main.bundleIdentifier != nil {
            _ = Updates.controller
        }
        // Never in the headless test pipeline.
        guard ProcessInfo.processInfo.environment["MEETALERT_TEST"] != "1" else { return }
        if !existingInstall {  // first launch only (MBX-18)
            UserDefaults.standard.set(true, forKey: "didShowWelcome")
            WelcomeWindow.show()
        }
        GuideLauncher.start(existingInstall: existingInstall, quietLaunch: quietLaunch)  // waits for Welcome
    }

    /// Automation surface (STR-6) for Shortcuts, Raycast, `open`: meetalert://settings,
    /// meetalert://snooze (current alert, 5 min), meetalert://dismiss (current alert).
    @MainActor func application(_ application: NSApplication, open urls: [URL]) {
        guard let store = SettingsWindow.shared.store else { return }
        for url in urls where url.scheme == "meetalert" {
            let alert = store.showingAlerts.first
            switch url.host {
            case "settings": SettingsWindow.shared.show()
            case "snooze": if let alert { store.snooze(alert.meeting, alertKey: alert.key, minutes: 5, origin: .link) }
            case "dismiss": if let alert { store.ack(alert.key, origin: .link) }
            default: break
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { EventAgent.stop() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening MeetAlert again (Finder, Raycast) shows Settings: the way in when the icon is hidden (MBX-8).
    @MainActor func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { SettingsWindow.shared.show() }
        if ProcessInfo.processInfo.environment["MEETALERT_TEST"] != "1" { GuideLauncher.userOpenedApp() }  // opens what a login launch held back
        return true
    }
}

struct MenuContent: View {
    let store: Store
    @ObservedObject private var notice = Updates.notice
    /// GuideKit's seen-version key: closing What's New changes it, so the "New" title refreshes (statics aren't tracked).
    @AppStorage("guide.newsSeenVersion") private var guideNewsSeen: String?

    var body: some View {
        // Every panel action is also here: the panel never takes keyboard focus on its own (A11Y-8, MNU-2).
        if let alert = store.showingAlerts.first {
            Section("Current Alert") {
                if let url = alert.meeting.joinURL {
                    Button("Join \(Ntfy.provider(for: url))") { NSWorkspace.shared.open(url); store.ack(alert.key, joined: true) }
                }
                Button("Snooze 5 Minutes") { store.snooze(alert.meeting, alertKey: alert.key, minutes: 5) }
                Button("Dismiss \(alert.meeting.title)") { store.ack(alert.key) }
            }
            Divider()
        }
        if !store.newEvents.items.isEmpty {  // that pop-up is mouse-only too, and this is also there while it waits for a quiet moment
            Section("New Events") {
                ForEach(store.newEvents.items.prefix(5)) { item in
                    switch item.kind {
                    case .ask:
                        Menu {
                            Button("Alert") { store.newEvents.choose(item.id, .alert) }
                            Button("Ignore") { store.newEvents.choose(item.id, .ignore) }
                            Menu("Snooze") { snoozeNewEvent(item.id) }
                        } label: { Text(verbatim: "\(item.event.title), \(NewEventPanel.when(item.event))") }
                    case .told(let action, let reason):
                        Menu {
                            if !reason.isEmpty { Text(verbatim: reason) }
                            Button(action == .alert ? "Ignore Instead" : "Alert Instead") { store.newEvents.choose(item.id, action == .alert ? .ignore : .alert) }
                            Button("OK") { store.newEvents.close([item.id]) }
                            Menu("Snooze") { snoozeNewEvent(item.id) }
                        } label: { Text(verbatim: "\(action == .alert ? "Will alert" : "Ignored"): \(item.event.title)") }
                    }
                }
            }
            Divider()
        }
        if store.feedbackCardShowing {  // the feedback card is mouse-only; same four answers here
            Section("Feedback for MeetAlert") {
                Button("Report a Bug…") { FeedbackCardPanel.answer(.report(.bug)) }
                Button("Request a Feature…") { FeedbackCardPanel.answer(.report(.feature)) }
                Button("Not Now") { FeedbackCardPanel.answer(.notNow) }
                Button("Don't Ask Again") { FeedbackCardPanel.answer(.never) }
            }
            Divider()
        }
        if store.supportPromptShowing {  // the receipt card is mouse-only; same three answers here
            Section("Support MeetAlert") {
                Button("Tip a Coffee on Ko-fi ☕") { SupportPanel.respond(.support); SupportPanel.close() }
                Button("Ask Me in 2 Weeks") { SupportPanel.respond(.snooze); SupportPanel.close() }
                Button("Don't Ask Again") { SupportPanel.respond(.never); SupportPanel.close() }
            }
            Divider()
        }
        Section("Next Up") {
            if store.upcomingList.isEmpty {
                Text("No upcoming meetings")
            }
            ForEach(store.upcomingList) { m in
                let row = "\(m.start.formatted(date: .omitted, time: .shortened))  \(m.title)"
                // Meetings with an online link are clickable straight from the menu; joining here
                // ends this occurrence's alerts like a Join on its alert (the next occurrence still alerts).
                if let url = m.joinURL {
                    Button { NSWorkspace.shared.open(url); store.join(m) } label: {
                        Label("\(row)  — Join \(Ntfy.provider(for: url))", systemImage: "video")
                    }
                } else {
                    Label(row, systemImage: m.hasPhysicalLocation ? "figure.walk" : "calendar")
                }
            }
        }
        .labelStyle(.titleAndIcon)  // macOS 27 hides menu item images unless opted in; in-person vs. plain lives in the icon
        if let snoozed = store.upcomingList.first(where: { store.snoozedUntilDate(for: $0.key) != nil }),
           let until = store.snoozedUntilDate(for: snoozed.key) {
            Label("Snoozed: \(snoozed.title) until \(until.formatted(date: .omitted, time: .shortened))",
                  systemImage: "zzz")
                .labelStyle(.titleAndIcon)
        }
        // Demoted into a submenu so a long "ignore forever" sentence never dominates the top level.
        if let next = store.upcomingList.first {
            Menu("Ignore") {
                Button(next.seriesId != nil ? "Ignore \(next.title) forever (whole series)"
                                            : "Ignore \(next.title) forever") { store.ignoreForever(next) }
            }
        }
        if store.calendarSelectionBroken {
            Label("Calendar selection invalid — open Settings", systemImage: "exclamationmark.triangle")
                .labelStyle(.titleAndIcon)
        }
        // The menu-bar warning triangle always says why here (FLW-11, FLW-17).
        if store.calendarAccessDenied {
            Button("Calendar Access Is Off — Open System Settings…") { CalendarsTab.openCalendarPrivacy() }
        }
        if store.lastPushFailed {
            Button("Phone Push Failed — Check Settings…") { SettingsWindow.shared.show() }
        }
        Divider()
        Button(Updates.menuTitle) { Updates.menuAction() }
            .disabled(!notice.canCheck)
        Button("Notification History") { MeetingHistoryWindow.show(store) }.keyboardShortcut("y")
        Button("Settings…") { SettingsWindow.shared.show() }.keyboardShortcut(",")
        Button("Edit Config File…") { NSWorkspace.shared.open(Store.configURL) }
        Divider()
        if #available(macOS 15, *) {  // hold ⌥: preview the feedback card without recording an ask
            Button(FeedbackKind.bug.menuTitle) { FeedbackWindow.show(.bug) }
                .modifierKeyAlternate(.option) {
                    Button("Show Feedback Prompt Now") { store.presentFeedbackCard(record: false) }
                }
        } else {
            Button(FeedbackKind.bug.menuTitle) { FeedbackWindow.show(.bug) }
        }
        Button(FeedbackKind.feature.menuTitle) { FeedbackWindow.show(.feature) }
        Divider()
        Button("About MeetAlert") { AboutWindow.show() }
        Button("Welcome Guide…") { WelcomeWindow.show() }
        if #available(macOS 15, *) {  // hold ⌥: every What's New page, unreleased ones too, for review
            Button("MeetAlert Guide") { GuideWindow.showTour() }
                .modifierKeyAlternate(.option) {
                    Button("Show All What's New Pages") { GuideWindow.showAllNews() }
                }
        } else {
            Button("MeetAlert Guide") { GuideWindow.showTour() }
        }
        if GuideLauncher.hasNews {
            let _ = guideNewsSeen  // read here so SwiftUI tracks it
            // shortcut: "New" in the title, as a SwiftUI menu badge isn't verified to render here; try .badge if it matters.
            Button(GuideLauncher.hasPendingNews ? "What's New in MeetAlert · New" : "What's New in MeetAlert") { GuideWindow.showNews() }
        }
        if #available(macOS 15, *) {  // hold ⌥: preview the support card without recording an ask
            Button("Support on Ko-fi ☕") { NSWorkspace.shared.open(AboutInfo.kofi) }
                .modifierKeyAlternate(.option) {
                    Button("Show Support Prompt Now") { store.presentSupportPrompt(record: false) }
                }
        } else {
            Button("Support on Ko-fi ☕") { NSWorkspace.shared.open(AboutInfo.kofi) }
        }
        Button("Quit MeetAlert") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func snoozeNewEvent(_ id: String) -> some View {
        ForEach(NewEvents.snoozeChoices, id: \.0) { title, seconds in
            Button(title) { store.newEvents.snooze(id, seconds: seconds) }
        }
    }
}
