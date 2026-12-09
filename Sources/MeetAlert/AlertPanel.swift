import AppKit
import SwiftUI

/// A borderless nonactivating NSPanel can never become key by default, which silently kills the
/// Return-key shortcut on its Dismiss button. Overriding canBecomeKey fixes that WITHOUT calling
/// makeKey/makeKeyAndOrderFront ourselves — no focus stealing, no activating the app. Return only
/// starts working once the user has already clicked into the panel.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Per-panel presentational state the view observes. `escalated` is flipped by Store's escalation
/// loop (see `AlertPanel.escalated(key:)`), `started` by the view's clock; together they pick the
/// AlertState and so the style. `isKey`/`lastMinute` keep a compact panel open.
@MainActor @Observable final class PanelState {
    var escalated = false { didSet { update(pinned: escalated != oldValue) } }
    var started = false { didSet { update(pinned: started != oldValue) } }
    var isKey = false { didSet { if isKey != oldValue { onPinnedChange(); update(pinned: false) } } }
    var lastMinute = false { didSet { if lastMinute != oldValue { onPinnedChange() } } }
    /// Pointer over the panel (set by the view after its 0.3 s close delay).
    var pointerInside = false { didSet { if pointerInside != oldValue { update(pinned: false) } } }
    // shortcut: an open panel keeps the style map it opened with; a Settings change applies to the next alert.
    @ObservationIgnored var styles: [Store.AlertState: Store.AlertStyle] = [:] { didSet { update(pinned: false) } }
    @ObservationIgnored var onPinnedChange: () -> Void = {}  // stack height may have changed
    @ObservationIgnored var onStyleChange: () -> Void = {}   // panel size/shadow must follow the new style
    @ObservationIgnored var raise: () -> Void = {}  // hovered compact panel comes to the front of the stack
    @ObservationIgnored var observers: [NSObjectProtocol] = []

    /// The style on screen. It follows the state's style, except while the pointer is over the panel or it is
    /// key: a restyle then would move the buttons under the cursor (Island's Join lands on Capsule's Snooze), so it
    /// waits until the pointer leaves or focus goes. Escalation's sound and phone push are not held back.
    private(set) var style: Store.AlertStyle = Store.AlertState.upcoming.defaultStyle

    /// Height the stack reserves: collapsed unless pinned open (hover-expansion overlaps the panel below).
    var visualHeight: CGFloat {
        guard let collapsed = style.collapsed, !(escalated || started || isKey || lastMinute) else { return style.expanded.height }
        return collapsed.height
    }

    private static func resolve(_ styles: [Store.AlertState: Store.AlertStyle], started: Bool, escalated: Bool) -> Store.AlertStyle {
        let state = Store.AlertState.of(started: started, escalated: escalated)
        return styles[state] ?? state.defaultStyle
    }

    private func update(pinned: Bool) {
        let target = Self.resolve(styles, started: started, escalated: escalated)
        if target != style, !(pointerInside || isKey) {
            style = target
            onStyleChange()
        } else if pinned {
            onPinnedChange()
        }
    }
}

/// Per-style geometry. Capsule and Island keep a fixed, always-expanded panel frame plus a transparent
/// inset for the SwiftUI shadow/glow; the shape animates inside it. The window server passes clicks
/// through fully transparent pixels (spike 2026-12-09), so the empty area never blocks what is below.
/// Never set `ignoresMouseEvents`: setting it, even to false, turns that per-pixel pass-through off.
extension Store.AlertStyle {
    var expanded: CGSize {
        switch self {
        case .hairline: CGSize(width: 560, height: 152)
        case .capsule: CGSize(width: 580, height: 140)
        case .island: CGSize(width: 560, height: 148)
        }
    }

    var collapsed: CGSize? {
        switch self {
        case .capsule: CGSize(width: 580, height: 56)
        case .island: CGSize(width: 340, height: 40)
        case .hairline: nil
        }
    }

    var inset: CGFloat { collapsed == nil ? 0 : 28 }  // sides and bottom; the top edge stays put
    var panelSize: CGSize { CGSize(width: expanded.width + 2 * inset, height: expanded.height + inset) }
}

/// Floating, non-activating panel that stays up until the user acts on it.
/// Multiple panels stack vertically; dismissing one closes the gap for the ones below it.
@MainActor
enum AlertPanel {
    private static var active: [(key: String, panel: NSPanel, state: PanelState)] = []
    private static var waitingForScreen: Set<String> = []  // alertKeys whose show() retries until a display returns
    private static let gap: CGFloat = 10
    private static let margin: CGFloat = 12
    private static let previewKey = "preview"

    private(set) static var lastPreviewState: Store.AlertState = .upcoming

    /// Settings › Alert Style: a fake meeting in `state` whose buttons only close it. Never goes through Store,
    /// so no ntfy, escalation, showingAlerts or alertedKeys, and no timers. Dismiss first: show() only re-fronts
    /// an existing key.
    static func showPreview(state: Store.AlertState, styles: [Store.AlertState: Store.AlertStyle], sound: Bool = true) {
        dismiss(key: previewKey)
        lastPreviewState = state
        let start = Date().addingTimeInterval(state == .started ? -30 : 150)
        let m = Store.Meeting(key: previewKey, title: "Design review", start: start, end: start.addingTimeInterval(1800),
                              hasPhysicalLocation: false, joinURL: URL(string: "https://meet.google.com/abc-defg-hij"),
                              seriesId: nil, calendarTitle: "Work", calendarColor: .systemBlue)
        show(m, alertKey: previewKey, styles: styles, sound: sound, escalated: state == .unanswered,
             onAck: {}, onSnooze: { _ in }, onSnoozeStart: {}, onIgnore: {})
    }

    static var isPreviewShowing: Bool { active.contains { $0.key == previewKey } }

    /// `escalated`: open already unanswered (preview only; real escalation goes through `escalated(key:)`).
    static func show(_ m: Store.Meeting, alertKey: String, styles: [Store.AlertState: Store.AlertStyle] = [:],
                      sound: Bool = true, escalated: Bool = false,
                      onAck: @escaping () -> Void,
                      onSnooze: @escaping (Int) -> Void,
                      onSnoozeStart: @escaping () -> Void,
                      onIgnore: @escaping () -> Void) {
        if let existing = active.first(where: { $0.key == alertKey }) {
            existing.panel.orderFrontRegardless()  // already showing (e.g. re-tick) — don't stack a duplicate
            return
        }
        // No screen at all (e.g. woke from sleep with displays not yet re-attached) — the alertKey
        // is already marked fired, so dropping the panel here would lose the alert for good. Retry
        // instead of un-marking anything; it self-heals once a display shows up.
        guard let screen = screenUnderMouse() else {
            waitingForScreen.insert(alertKey)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(30))
                // Stopped meanwhile (ACK, snooze, a newer offset of this meeting): no stale popup.
                guard waitingForScreen.remove(alertKey) != nil else { return }
                show(m, alertKey: alertKey, styles: styles, sound: sound, escalated: escalated, onAck: onAck, onSnooze: onSnooze, onSnoozeStart: onSnoozeStart, onIgnore: onIgnore)
            }
            return
        }
        // State first, so the first frame already has the right style (no flicker on the first tick).
        let state = PanelState()
        state.styles = styles
        state.started = m.start <= Date()
        state.escalated = escalated
        state.lastMinute = m.start.timeIntervalSinceNow <= 60
        let panel = makePanel(state.style)
        state.onPinnedChange = { reflow() }
        state.onStyleChange = { [weak panel, weak state] in
            guard let panel, let state else { return }
            restyle(panel, state)
        }
        state.raise = { [weak panel] in panel?.orderFrontRegardless() }
        state.observers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) { [weak state] note in
                MainActor.assumeIsolated { state?.isKey = note.name == NSWindow.didBecomeKeyNotification }
            }
        }
        func closeThen(_ action: @escaping () -> Void) {
            dismiss(panel)
            action()
        }

        let onJoin: (() -> Void)? = m.joinURL.map { url in { closeThen { if alertKey != previewKey { NSWorkspace.shared.open(url) }; onAck() } } }

        panel.contentView = NSHostingView(rootView: AlertContent(
            meeting: m,
            state: state,
            onJoin: onJoin,
            onSnooze1: { closeThen { onSnooze(1) } },
            onSnooze5: { closeThen { onSnooze(5) } },
            onSnoozeStart: { closeThen(onSnoozeStart) },
            onIgnore: { closeThen(onIgnore) },
            onDismiss: { closeThen(onAck) }
        ))
        let final = frames(for: active.map(\.state) + [state], screen: screen).last!
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = 0
        panel.setFrame(reduce ? final : final.offsetBy(dx: 0, dy: 14), display: false)
        panel.orderFrontRegardless()
        active.append((alertKey, panel, state))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduce ? 0.12 : 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(final, display: true)
        }

        // The panel never takes VoiceOver focus (non-activating, app never active): speak it (A11Y-6).
        let when = m.start <= Date() ? "started" : "starts at \(m.start.formatted(date: .omitted, time: .shortened))"
        AccessibilityNotification.Announcement("Meeting alert: \(m.title), \(when)").post()

        // Rising fanfare for an alert that is already late, the familiar Funk for one still ahead.
        if sound { NSSound(named: m.start <= Date() ? "Hero" : "Funk")?.play() }
    }

    /// Closes the panel for `key` if one is open — e.g. an ACK or snooze that arrived via the phone
    /// push, which previously stopped escalation but left the desktop panel sitting there forever.
    static func dismiss(key: String) {
        waitingForScreen.remove(key)
        guard let idx = active.firstIndex(where: { $0.key == key }) else { return }
        remove(at: idx)
    }

    /// Escalation reached the phone and the alert is still unacknowledged — say so on the desktop
    /// panel too (the unanswered style, state word, one more sound) instead of leaving it looking untouched.
    static func escalated(key: String) {
        guard let entry = active.first(where: { $0.key == key }), !entry.state.escalated else { return }
        entry.state.escalated = true
        NSSound(named: "Sosumi")?.play()
    }

    private static func makePanel(_ style: Store.AlertStyle) -> NSPanel {
        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: style.panelSize),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false  // Swift owns it via `active`; avoid AppKit double-release on close()
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.hasShadow = style.inset == 0  // compact styles draw their own shadow inside the transparent inset
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }

    /// The alert moved to a state with another style: same panel (key state and shortcuts survive),
    /// new size and shadow at once, then the rest of the stack slides into place. No announcement.
    private static func restyle(_ panel: NSPanel, _ state: PanelState) {
        panel.hasShadow = state.style.inset == 0
        panel.invalidateShadow()
        if let screen = screenUnderMouse(), let idx = active.firstIndex(where: { $0.panel == panel }) {
            panel.setFrame(frames(for: active.map(\.state), screen: screen)[idx], display: true)
        }
        reflow()
    }

    private static func dismiss(_ panel: NSPanel) {
        guard let idx = active.firstIndex(where: { $0.panel == panel }) else { return }
        remove(at: idx)
    }

    private static func remove(at idx: Int) {
        let panel = active[idx].panel
        active[idx].state.observers.forEach(NotificationCenter.default.removeObserver)
        active.remove(at: idx)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 0
        }, completionHandler: {
            // close, not orderOut: a hidden panel keeps its TimelineView/pulse rendering forever (CPU leak)
            panel.contentView = nil
            panel.close()
            Task { @MainActor in reflow() }
        })
    }

    // ponytail: reflow repositions ALL currently-open panels onto whichever screen has the mouse
    // right now — correct for the common case (one alert at a time), but if several panels are
    // stacked across different screens and the mouse has since moved, a dismiss can jump the
    // survivors to the new screen. Upgrade to a per-panel screen if that turns out to matter.
    private static func reflow() {
        guard let screen = screenUnderMouse() else { return }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduce ? 0 : 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for (entry, rect) in zip(active, frames(for: active.map(\.state), screen: screen)) {
                entry.panel.animator().setFrame(rect, display: true)
            }
        }
    }

    private static func screenUnderMouse() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(location) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Top-down stack, each panel `gap` below the visible height of the one above. An Island hugs the
    /// menu bar (and notch) only when it is first.
    private static func frames(for states: [PanelState], screen: NSScreen) -> [NSRect] {
        guard let first = states.first else { return [] }
        let top = first.style == .island
            ? min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
            : screen.visibleFrame.maxY - margin
        let offsets = stackOffsets(states.map(\.visualHeight), gap: gap, room: top - screen.visibleFrame.minY)
        return zip(states, offsets).map { state, offset in
            let size = state.style.panelSize
            return NSRect(x: screen.visibleFrame.midX - size.width / 2, y: top - offset - size.height,
                          width: size.width, height: size.height)
        }
    }

    /// Distance from the stack top for each panel. Clamps to the last fully-visible slot — beyond that,
    /// extra panels overlap the last slot instead of computing a Y coordinate below the screen's bottom edge.
    static func stackOffsets(_ heights: [CGFloat], gap: CGFloat, room: CGFloat) -> [CGFloat] {
        var next: CGFloat = 0
        var lastFit: CGFloat = 0
        return heights.map { height in
            if next == 0 || next + height + gap <= room { lastFit = next }
            next += height + gap
            return lastFit
        }
    }
}

/// How close the meeting is — drives hue, icon, state word and the numeral's unit together, so
/// urgency is never carried by colour alone.
enum Urgency {
    case upcoming, imminent, started

    var signal: Color {
        switch self {
        case .upcoming: Theme.calm
        case .imminent: Theme.imminent
        case .started: Theme.started
        }
    }

    var symbol: String {
        switch self {
        case .upcoming: "clock"
        case .imminent: "clock.badge.exclamationmark"
        case .started: "exclamationmark.circle.fill"
        }
    }

    var word: String { self == .started ? "Started" : "Starting in" }
}

struct AlertContent: View {
    let meeting: Store.Meeting
    let state: PanelState
    var forceExpanded = false  // review renders only: draw Capsule/Island open without hover or focus
    var fixedNow: Date? = nil  // Guide pictures: a stopped clock, so a picture never counts down or changes style
    let onJoin: (() -> Void)?
    let onSnooze1: () -> Void
    let onSnooze5: () -> Void
    let onSnoozeStart: () -> Void
    let onIgnore: () -> Void
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.self) var environment  // Island resolves its hue as dark
    @State var pulsing = false
    @State var hovering = false
    @State var hoverGeneration = 0

    var body: some View {
        // ponytail: one tick a second regardless of distance — a single panel, negligible cost.
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let remaining = meeting.start.timeIntervalSince(fixedNow ?? ctx.date)
            let urgency: Urgency = remaining > 60 ? .upcoming : remaining > 0 ? .imminent : .started
            Group {
                switch state.style {
                case .hairline: hairlineCard(urgency, remaining)
                case .capsule: capsuleCard(urgency, remaining)
                case .island: islandCard(urgency, remaining)
                }
            }
            .onChange(of: remaining <= 60, initial: true) { _, last in state.lastMinute = last }
            .onChange(of: remaining <= 0, initial: true) { _, started in state.started = started }
        }
        .frame(width: state.style.panelSize.width, height: state.style.panelSize.height, alignment: .top)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: state.style)
        .onChange(of: state.style) { hovering = false }
        .onChange(of: hovering) { _, inside in state.pointerInside = inside }
    }

    func stateRow(_ urgency: Urgency) -> some View {
        HStack(spacing: 5) {
            Image(systemName: state.escalated ? "bell.and.waves.left.and.right.fill" : urgency.symbol)
                .font(.system(size: 12, weight: .semibold))
            Text(state.escalated ? "Not acknowledged — phone alerted" : urgency.word)
                .font(Theme.state)
        }
        .foregroundStyle(urgency.signal)
    }

    var metaRow: some View {
        HStack(spacing: 14) {
            Text("\(meeting.start.formatted(date: .omitted, time: .shortened))–\(meeting.end.formatted(date: .omitted, time: .shortened))")
            if let color = meeting.calendarColor, !meeting.calendarTitle.isEmpty {
                HStack(spacing: 5) {
                    Circle().fill(Color(nsColor: color)).frame(width: 8, height: 8)
                    Text(meeting.calendarTitle).font(Theme.calendarTag)
                }
            }
            if let url = meeting.joinURL {
                Label(Ntfy.provider(for: url), systemImage: "video.fill")
            } else if meeting.hasPhysicalLocation {
                Label("In person", systemImage: "figure.walk")
            }
        }
        .font(Theme.meta)
        .foregroundStyle(.secondary)
    }

    /// `skipPrimary`: Capsule keeps its filled button (Join, or Dismiss) in the top row instead.
    func actions(_ urgency: Urgency, plain: Bool = false, short: Bool = false, skipPrimary: Bool = false) -> some View {
        HStack(spacing: 8) {
            if let onJoin, let url = meeting.joinURL, !skipPrimary {
                Button {
                    onJoin()
                } label: {
                    Label(short ? "Join" : "Join \(Ntfy.provider(for: url))", systemImage: "video.fill")
                }
                .buttonStyle(SignalButtonStyle(signal: urgency.signal, prominent: true, plain: plain))
                .keyboardShortcut(.defaultAction)
                .help("Join the meeting (Return)")
            }
            Button("Snooze 5 Min", action: onSnooze5)
                .buttonStyle(SignalButtonStyle(signal: urgency.signal, plain: plain))
                .keyboardShortcut("5", modifiers: [])
                .help("Snooze 5 minutes (5 or Esc)")
            if !(skipPrimary && onJoin == nil) {
            Button("Dismiss", action: onDismiss)
                // Exactly one filled button: Dismiss takes it when there is nothing to join.
                .buttonStyle(SignalButtonStyle(signal: urgency.signal, prominent: onJoin == nil, plain: plain))
                // ⌘D, never a bare "d" or Return: dismiss is FINAL (it acks the occurrence), and a
                // clicked card is key, so a bare letter would let ordinary typing kill the alert.
                .keyboardShortcut("d", modifiers: .command)
                .help("Done with this meeting, no more alerts (⌘D)")
            }
            Button(meeting.seriesId != nil ? "Ignore Series" : "Ignore", action: onIgnore)
                .buttonStyle(SignalButtonStyle(signal: urgency.signal, plain: plain))
                // ⌘⇧I, same reasoning as Dismiss and then some: ignoring is final AND wide-reaching.
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .help("Never alert for this again (⌘⇧I)")
            Spacer(minLength: 0)
            Menu("More") {
                if let onJoin {
                    Button("Join Meeting", action: onJoin).keyboardShortcut("j", modifiers: [])
                }
                Button("Snooze 1 Minute", action: onSnooze1).keyboardShortcut("1", modifiers: [])  // snooze is reversible
                if meeting.start > Date() {
                    Button("Snooze Until Start (\(meeting.start.formatted(date: .omitted, time: .shortened)))",
                           action: onSnoozeStart).keyboardShortcut("t", modifiers: [])
                }
            }
            .menuStyle(.button)
            .buttonStyle(SignalButtonStyle(signal: urgency.signal, plain: plain))
            .fixedSize()
            // esc means "go away, come back" — never a silent final dismissal.
            Button("", action: onSnooze5).keyboardShortcut(.cancelAction).opacity(0).frame(width: 0)
                .accessibilityHidden(true)
        }
    }

    func countdown(_ remaining: TimeInterval) -> (big: String, unit: String) {
        if remaining > 60 { return ("\(Int(ceil(remaining / 60)))", "min") }
        if remaining > 0 { return ("\(Int(ceil(remaining)))", "sec") }
        let late = -remaining
        return late < 60 ? ("now", "") : ("+\(Int(late / 60))", "min late")
    }
}

/// One button look for the whole panel: capsule, hover highlight, press shrink. `prominent` fills
/// with the urgency hue (exactly one per panel); the rest are quiet outlines in the same hue.
/// Custom on purpose: this app is never active and the panel is not key until clicked, so system
/// `.borderedProminent` buttons would render in their gray inactive look and lose the signal hue.
struct SignalButtonStyle: ButtonStyle {
    var signal: Color
    var prominent = false
    var plain = false  // Hairline: flat text buttons, the prominent one a filled rounded rectangle

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if plain {
            PlainButtonBody(cfg: configuration, signal: signal, prominent: prominent)
        } else {
            SignalButtonBody(cfg: configuration, signal: signal, prominent: prominent)
        }
    }

    private struct PlainButtonBody: View {
        let cfg: Configuration
        let signal: Color
        let prominent: Bool
        @State private var hover = false
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            cfg.label
                .font(.system(size: 13, weight: prominent ? .semibold : .medium))
                .padding(.horizontal, prominent ? 12 : 8)
                .frame(height: 28)
                .foregroundStyle(prominent ? AnyShapeStyle(Theme.onSignal) : AnyShapeStyle(.primary))
                .background(shape.fill(prominent ? AnyShapeStyle(signal) : AnyShapeStyle(Color.primary.opacity(hover ? 0.08 : 0))))
                // Text-only buttons get an edge under Increase Contrast so they still read as buttons.
                .overlay(shape.strokeBorder(contrast == .increased && !prominent ? Color.primary : .clear, lineWidth: 1.5))
                .opacity(prominent && hover ? 0.92 : 1)
                .scaleEffect(cfg.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: hover)
                .contentShape(shape)
                .onHover { hover = $0 }
        }
    }

    private struct SignalButtonBody: View {
        let cfg: Configuration
        let signal: Color
        let prominent: Bool
        @State private var hover = false
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            cfg.label
                .font(Theme.button)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .foregroundStyle(prominent ? AnyShapeStyle(Theme.onSignal) : AnyShapeStyle(.primary))
                .background(
                    Capsule()
                        .fill(prominent ? AnyShapeStyle(signal) : AnyShapeStyle(Color.primary.opacity(hover ? 0.14 : 0.08)))
                        .overlay(Capsule().strokeBorder(
                            prominent ? AnyShapeStyle(.clear)
                                : contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(signal.opacity(hover ? 0.7 : 0.35)),
                            lineWidth: contrast == .increased ? 1.5 : 1))
                )
                // Hover never brightens the filled button: white on a lighter fill fell to ~4.1:1.
                .opacity(prominent && hover ? 0.92 : 1)
                .scaleEffect(cfg.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: hover)
                .onHover { hover = $0 }
        }
    }
}
