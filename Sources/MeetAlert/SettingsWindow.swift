import AppKit
import OSLog
import PadinaDesignSystem
import SwiftUI

/// Real windows from a menu-bar-only app (MBX-15): Dock icon and menu bar while one is open, back to
/// `.accessory` when the last one closes. Alert panels can't become main, so they don't count.
@MainActor
final class AccessoryWindows: NSObject, NSWindowDelegate {
    static let shared = AccessoryWindows()
    static let log = Logger(subsystem: "com.roy.meetalert", category: "activation")

    func show(_ window: NSWindow) {
        window.delegate = self
        NSApp.setActivationPolicy(.regular)
        // Forceful: a user action, and on macOS 14+ the front app can refuse the activate() request (window opens behind).
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        keepFront(window)
    }

    /// shortcut: ~0.5 s after the .accessory → .regular switch macOS hands activation back to the previous app (traced:
    /// Settings behind Ghostex, no click). Take it back once, within 1.5 s of the show, and only if there was no click or key
    /// press anywhere since (asked of the window server when activation goes, so no event monitor can lose the race: a click in
    /// Edge stole focus back, traced); drop when macOS stops. nil = Sparkle's update window.
    func keepFront(_ window: NSWindow?) {
        let shown = Date()
        var done = false
        let observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let elapsed = Date().timeIntervalSince(shown)
                let input = [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
                    .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
                guard !done, elapsed < 1.5, input > elapsed, NSApp.activationPolicy() == .regular, window?.isVisible ?? true else { return }
                done = true
                Self.log.notice("keepFront: took activation back from \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-", privacy: .public) \(Int(elapsed * 1000)) ms after showing \(window?.title ?? "the update window", privacy: .public)")
                NSApp.activate(ignoringOtherApps: true)
                window?.makeKeyAndOrderFront(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NotificationCenter.default.removeObserver(observer) }
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        let others = NSApp.windows.contains { $0 !== closing && $0.isVisible && $0.canBecomeMain }
        if !others { NSApp.setActivationPolicy(.accessory) }
    }
}

/// Own Settings window (MBX-16): `SettingsLink`/`openSettings` are unreliable in a menu-bar-only app.
/// The pages stand in a sidebar; the window reopens on the last one (SET-3) and is named by it (SET-2).
@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()
    var store: Store?  // set once in MeetAlertApp.init
    private var window: NSWindow?

    func show() {
        guard let store else { return }
        if window?.isVisible != true { UsageData.count("settingsOpened") }  // a re-show of an open window is not an open
        if window == nil { window = makeWindow(store) }
        if let window { AccessoryWindows.shared.show(window) }
    }

    /// Built but not shown, so tests can draw it offscreen.
    func makeWindow(_ store: Store) -> NSWindow {
        PDSettingsWindow.make(SettingsRoot(store: store), autosave: "SettingsWindow")
    }
}

struct SettingsRoot: View {
    static let pageKey = "settingsTab"
    let store: Store
    @AppStorage(SettingsRoot.pageKey) private var page = "Alerts"

    var body: some View {
        PDSettings([
            PDSettingsPage("Alerts", symbol: "bell.badge") { AlertsTab(store: store) },
            PDSettingsPage("Alert Style", symbol: "rectangle.topthird.inset.filled") { AlertStyleTab(store: store) },
            PDSettingsPage("Ignore", symbol: "bell.slash") { IgnoreTab(store: store) },
            PDSettingsPage("Calendars", symbol: "calendar") { CalendarsTab(store: store) },
            PDSettingsPage("Phone", symbol: "bell.and.waves.left.and.right") { PhoneTab(store: store) },
            PDSettingsPage("Menu Bar", symbol: "menubar.rectangle") { MenuBarTab(store: store) },
        ], selection: $page)
        .windowLook()
    }
}
