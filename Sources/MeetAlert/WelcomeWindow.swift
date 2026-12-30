import PadinaDesignSystem
import ServiceManagement
import SwiftUI

/// First-launch welcome (MBX-18): where the icon is, what an alert looks like, how to get back in
/// without the icon (MBX-8, MBX-9), and the login item (MBX-17). Shown once from AppDelegate, and again from "Welcome Guide…".
@MainActor
enum WelcomeWindow {
    private static var window: NSWindow?
    static var isShowing: Bool { window != nil }  // the support prompt never shows over setup

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: WelcomeView(
                onOpenSettings: { window?.close(); SettingsWindow.shared.show() },
                onDone: { window?.close() })))
            w.title = "Welcome"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
            // Release on close: a kept-alive window keeps the login toggle's activation subscription running.
            Task { @MainActor in
                for await _ in NotificationCenter.default.notifications(named: NSWindow.willCloseNotification, object: w) { break }
                window = nil
            }
        }
        if let window {
            UsageData.holdUntilClosed(window)
            AccessoryWindows.shared.show(window)
        }
    }
}

struct WelcomeView: View {
    let onOpenSettings: () -> Void
    let onDone: () -> Void
    private let theme = Theme.look

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: PDApp.icon ?? NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to MeetAlert").font(PDType.sentence).foregroundStyle(theme.ink)
                    Text("A calendar reminder is easy to miss when you are deep in work. MeetAlert puts a panel on screen before each meeting that stays until you act, and can ring your phone too.")
                        .foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
            }
            row("calendar", "MeetAlert lives in the menu bar.",
                "Its icon shows your next meeting. Click it for today's list and Settings.")
            row("bell.badge", "Alerts stay until you act.",
                "A panel appears at the top of the screen before each meeting: Join, Snooze 5 Min or Dismiss.")
            row("questionmark.circle", "Icon missing?",
                "Open MeetAlert again from Applications to get Settings, or check System Settings > Menu Bar.")
            LaunchAtLoginToggle()
            UsageDataWelcomeToggle()
            SupportBox()
            HStack {
                Button("Open Settings", action: onOpenSettings).pdButton(tip: "Set up alerts, calendars and phone push")
                Spacer()
                Button("Done", action: onDone).keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Close this window (↩)")
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(theme.window)
        .windowLook()
    }

    private func row(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            PDCircle(.news, icon: PDIcon(symbol), size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PDType.title).foregroundStyle(theme.ink)
                Text(detail).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Free-and-open-source note with the Ko-fi link; the welcome window's own next step stays the primary action.
struct SupportBox: View {
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Free and open source").font(PDType.title).foregroundStyle(Theme.look.ink)
                Text("If MeetAlert saves you time, a coffee on Ko-fi keeps the next one coming.")
                    .font(PDType.meta).foregroundStyle(Theme.look.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Link("Support on Ko-fi ☕", destination: AboutInfo.kofi).pdButton(tip: "Open Ko-fi in the browser").fixedSize()
        }
        .padding(12)
        .pdCard()
    }
}

/// The switch with one short line, for the Welcome window. The same in every app.
struct UsageDataWelcomeToggle: View {
    @AppStorage(UsageData.enabledKey) private var on = true

    var body: some View {
        if !UsageData.endpoint().isEmpty {
            PDGroup {
                PDToggle(
                    "Share anonymous usage data",
                    caption: "Once a day, with a random ID: app and macOS versions, settings, use counts and which of my other apps are installed. Change it later in Settings › Alerts › Usage Data.",
                    isOn: Binding(get: { on }, set: { UsageData.enabled = $0 })
                )
            }
        }
    }
}

/// Settings > Alerts and the welcome window (MBX-17): user action only, status re-read on activation.
struct LaunchAtLoginToggle: View {
    static var readStatus: () -> SMAppService.Status = { SMAppService.mainApp.status }  // tests draw each state
    static let moveFirst = "Move MeetAlert to Applications to open it at login."
    @State private var status = LaunchAtLoginToggle.readStatus()
    var inSettings = false  // a line of a Settings group

    var body: some View {
        Group {
            if inSettings {
                PDToggle("Open at Login", caption: status == .notFound ? Self.moveFirst : "", isOn: isOn)
                if status == .requiresApproval {
                    PDBlock { allow.buttonStyle(PDButtonStyle(small: true)) }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Open at Login", isOn: isOn)
                    if status == .requiresApproval {
                        allow
                    } else if status == .notFound {
                        Text(Self.moveFirst).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = Self.readStatus()  // the user may change it in System Settings
        }
    }

    private var isOn: Binding<Bool> {
        Binding(get: { status == .enabled },
                set: { on in
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    status = Self.readStatus()
                })
    }

    private var allow: some View {
        Button("Allow in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
    }
}
