import AppKit
import SwiftUI

/// A borderless nonactivating NSPanel can never become key by default. Overriding canBecomeKey lets a
/// click make it key WITHOUT calling makeKey/makeKeyAndOrderFront ourselves — no focus stealing, no
/// activating the app. Key keeps a compact panel open and holds a restyle. The alert has no keyboard
/// shortcuts (Roy): the menu-bar menu's Current Alert items are the keyboard path.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Per-alert presentational state the view observes, alone or as a block row. `escalated` is flipped by Store's
/// escalation loop (see `AlertPanel.escalated(key:)`), `started` by the view's clock; together they pick the
/// AlertState and so the style (and make a block row urgent). `isKey`/`lastMinute` keep a compact panel open.
@MainActor @Observable final class PanelState {
    var escalated = false { didSet { update(pinned: escalated != oldValue) } }
    var started = false { didSet { update(pinned: started != oldValue) } }
    var isKey = false { didSet { if isKey != oldValue { onPinnedChange(); update(pinned: false) } } }
    var lastMinute = false { didSet { if lastMinute != oldValue { onPinnedChange() } } }
    /// Pointer over the panel (set by the view after its 0.3 s close delay).
    var pointerInside = false { didSet { if pointerInside != oldValue { update(pinned: true) } } }
    // shortcut: an open panel keeps the style map it opened with; a Settings change applies to the next alert.
    @ObservationIgnored var styles: [Store.AlertState: Store.AlertStyle] = [:] { didSet { update(pinned: false) } }
    @ObservationIgnored var onPinnedChange: () -> Void = {}  // open state or pointer changed: a block row's height, a held swap
    @ObservationIgnored var onStyleChange: () -> Void = {}   // panel size/shadow must follow the new style

    /// The style on screen. It follows the state's style, except while the pointer is over the panel or it is
    /// key: a restyle then would move the buttons under the cursor (Island's Join lands on Capsule's Snooze), so it
    /// waits until the pointer leaves or focus goes. Escalation's sound and phone push are not held back.
    private(set) var style: Store.AlertStyle = Store.AlertState.upcoming.defaultStyle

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
        case .island: CGSize(width: 460, height: 40)  // wide enough for the title (Roy)
        case .hairline: nil
        }
    }

    var inset: CGFloat { collapsed == nil ? 0 : 28 }  // sides and bottom; the top edge stays put
    var panelSize: CGSize { CGSize(width: expanded.width + 2 * inset, height: expanded.height + inset) }
}

/// Floating, non-activating panel that stays up until the user acts on it. One alert shows alone in its style
/// (Island, Capsule or Hairline); two or more show as one group block (`PopupBlockView`), newest first, whose rows
/// open on a click. Nothing ever moves another window, and hover never resizes anything in the block.
@MainActor
enum AlertPanel {
    /// What the one window shows.
    enum Presentation: Equatable { case single(String), block }

    private struct Item {
        let key: String
        let meeting: Store.Meeting
        let state: PanelState
        let actions: RowActions
    }

    /// The window on screen, the screen it was placed on (kept, so a later resize never jumps displays), and its
    /// key observers.
    private struct Window {
        let panel: NSPanel
        let shows: Presentation
        let screen: NSScreen
        var observers: [NSObjectProtocol] = []
    }

    private static var items: [Item] = []  // arrival order
    private static var window: Window?
    private static var presenting = false  // closeWindow() resets pointer flags, whose callbacks land back in refresh()
    /// The block's rows as they were when the pointer came in: rows never move under it (see `blockRows()`).
    private static var heldRows: [PopupRow]?
    /// When a change started waiting under the pointer (a swap, new or newly urgent rows); `holdLimit` caps the wait.
    private static var swapWaitingSince: Date?
    private static var rowsWaitingSince: Date?
    static let holdLimit: TimeInterval = 4
    private static var screenObserver: NSObjectProtocol?
    private static var waitingForScreen: Set<String> = []  // alertKeys whose show() retries until a display returns
    private static let margin: CGFloat = 12
    private static let previewKey = "preview"
    static let block: PopupBlockState = {
        let block = PopupBlockState()
        block.onChange = { refresh() }
        return block
    }()

    private(set) static var lastPreviewState: Store.AlertState = .upcoming

    /// Settings › Alert Style: a fake meeting in `state` whose buttons only close it. Never goes through Store,
    /// so no ntfy, escalation, showingAlerts or alertedKeys, and no timers. Dismiss first: show() only re-fronts
    /// an existing key. With a real alert up, the preview joins the group block like any other alert.
    static func showPreview(state: Store.AlertState, styles: [Store.AlertState: Store.AlertStyle], sound: Bool = true) {
        dismiss(key: previewKey)
        lastPreviewState = state
        let start = Date().addingTimeInterval(state == .started ? -30 : 150)
        let m = Store.Meeting(key: previewKey, title: "Design review", start: start, end: start.addingTimeInterval(1800),
                              hasPhysicalLocation: false, joinURL: URL(string: "https://meet.google.com/abc-defg-hij"),
                              seriesId: nil, calendarTitle: "Work", calendarColor: .systemBlue)
        show(m, alertKey: previewKey, styles: styles, sound: sound, escalated: state == .unanswered,
             onAck: {}, onJoin: {}, onSnooze: { _ in }, onSnoozeStart: {}, onIgnore: {})
    }

    static var isPreviewShowing: Bool { items.contains { $0.key == previewKey } }

    /// `escalated`: open already unanswered (preview only; real escalation goes through `escalated(key:)`).
    static func show(_ m: Store.Meeting, alertKey: String, styles: [Store.AlertState: Store.AlertStyle] = [:],
                      sound: Bool = true, escalated: Bool = false,
                      onAck: @escaping () -> Void,
                      onJoin: @escaping () -> Void,
                      onSnooze: @escaping (Int) -> Void,
                      onSnoozeStart: @escaping () -> Void,
                      onIgnore: @escaping () -> Void) {
        if items.contains(where: { $0.key == alertKey }) {
            window?.panel.orderFrontRegardless()  // already showing (e.g. re-tick) — don't add a duplicate
            return
        }
        // No screen at all (e.g. woke from sleep with displays not yet re-attached) — the alertKey
        // is already marked fired, so dropping the panel here would lose the alert for good. Retry
        // instead of un-marking anything; it self-heals once a display shows up.
        guard screenUnderMouse() != nil else {
            waitingForScreen.insert(alertKey)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(30))
                // Stopped meanwhile (ACK, snooze, a newer offset of this meeting): no stale popup.
                guard waitingForScreen.remove(alertKey) != nil else { return }
                show(m, alertKey: alertKey, styles: styles, sound: sound, escalated: escalated, onAck: onAck, onJoin: onJoin, onSnooze: onSnooze, onSnoozeStart: onSnoozeStart, onIgnore: onIgnore)
            }
            return
        }
        // State first, so the first frame already has the right style (no flicker on the first tick).
        let state = PanelState()
        state.styles = styles
        state.started = m.start <= Date()
        state.escalated = escalated
        state.lastMinute = m.start.timeIntervalSinceNow <= 60
        // Style or open state changed: restyle a single panel, resize the block, or apply a held swap.
        state.onStyleChange = { refresh() }
        state.onPinnedChange = { refresh() }

        // Every action closes this alert first (its row, or the window), then tells Store.
        func closeThen(_ action: @escaping () -> Void) -> () -> Void {
            { dismiss(key: alertKey); action() }
        }
        let actions = RowActions(
            onJoin: m.joinURL.map { url in closeThen { if alertKey != previewKey { NSWorkspace.shared.open(url) }; onJoin() } },
            onSnooze1: closeThen { onSnooze(1) },
            onSnooze5: closeThen { onSnooze(5) },
            onSnoozeStart: closeThen(onSnoozeStart),
            onIgnore: closeThen(onIgnore),
            onDismiss: closeThen(onAck))
        items.append(Item(key: alertKey, meeting: m, state: state, actions: actions))
        present()

        // The panel never takes VoiceOver focus (non-activating, app never active): speak it (A11Y-6).
        let when = m.start <= Date() ? "started" : "starts at \(m.start.formatted(date: .omitted, time: .shortened))"
        let group = items.count > 1 ? ". \(items.count) meeting alerts open" : ""
        AccessibilityNotification.Announcement("Meeting alert: \(m.title), \(when)\(group)").post()

        // Rising fanfare for an alert that is already late, the familiar Funk for one still ahead.
        if sound { NSSound(named: m.start <= Date() ? "Hero" : "Funk")?.play() }
    }

    /// Closes the alert for `key` if one is open — e.g. an ACK or snooze that arrived via the phone
    /// push, which previously stopped escalation but left the desktop panel sitting there forever.
    static func dismiss(key: String) {
        waitingForScreen.remove(key)
        guard let idx = items.firstIndex(where: { $0.key == key }) else { return }
        items.remove(at: idx)
        if block.expanded == key { block.expanded = nil }
        present()
    }

    /// Escalation reached the phone and the alert is still unacknowledged — say so on the desktop
    /// alert too (the unanswered style or an open row, state word, one more sound) instead of leaving it looking untouched.
    static func escalated(key: String) {
        guard let item = items.first(where: { $0.key == key }), !item.state.escalated else { return }
        item.state.escalated = true
        NSSound(named: "Sosumi")?.play()
    }

    /// One alert alone, two or more as the block.
    static func presentation(for keys: [String]) -> Presentation? {
        keys.count > 1 ? .block : keys.first.map(Presentation.single)
    }

    /// The presentation to show now. `held` (the pointer is over the window): a single pop-up never turns into the block
    /// or back under the pointer — the buttons would move under it; it does once the pointer leaves. A single pop-up
    /// whose alert is gone (`alive` false) is never held.
    static func next(current: Presentation?, wanted: Presentation?, held: Bool, alive: Bool) -> Presentation? {
        guard held, alive, let current, let wanted, (current == .block) != (wanted == .block) else { return wanted }
        return current
    }

    /// A started or unanswered meeting: its block row is always open.
    static func isUrgent(_ state: PanelState) -> Bool { state.started || state.escalated }

    /// A change waits under the pointer at most `holdLimit`, then applies anyway: a new alert must show. Starts the
    /// clock (and a refresh when it runs out) on the first wait.
    private static func mayHold(_ since: inout Date?) -> Bool {
        guard let start = since else {
            since = Date()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(holdLimit))
                refresh()
            }
            return true
        }
        return Date().timeIntervalSince(start) < holdLimit
    }

    /// Bring the window in line with `items`: keep it, swap it (single ↔ block, or another single), or close it.
    private static func present() {
        guard !presenting else { return }
        presenting = true
        defer { presenting = false }
        // Its display went away (undocked): open again on a screen that is there.
        if let window, !NSScreen.screens.contains(window.screen) { closeWindow() }
        let current = window?.shows
        var held = false, alive = true
        switch current {
        case .single(let key)?:
            let item = items.first { $0.key == key }
            alive = item != nil
            held = item?.state.pointerInside ?? false
        case .block?: held = block.pointerInside
        case nil: break
        }
        let wanted = presentation(for: items.map(\.key))
        if next(current: current, wanted: wanted, held: held, alive: alive) != wanted {
            held = mayHold(&swapWaitingSince)  // a swap waits under the pointer, not for ever
        } else {
            swapWaitingSince = nil
        }
        let target = next(current: current, wanted: wanted, held: held, alive: alive)
        if target == current {
            if target == .block { updateBlock() }
            return
        }
        let screen = window?.screen ?? screenUnderMouse()  // a swap stays on the window's display
        swapWaitingSince = nil
        closeWindow()
        guard let target, let screen else { return }
        open(target, on: screen)
    }

    /// A state change (style, open, pointer) from an alert or the block.
    private static func refresh() {
        guard !presenting else { return }
        present()
        guard let window else { return }
        switch window.shows {
        case .single(let key):
            guard let item = items.first(where: { $0.key == key }) else { return }
            // Same panel (key state survives), new size and shadow at once. No announcement.
            window.panel.hasShadow = item.state.style.inset == 0
            window.panel.invalidateShadow()
            window.panel.setFrame(singleFrame(item.state.style, on: window.screen), display: true)
        case .block: layoutBlock(animated: true)
        }
    }

    private static func open(_ presentation: Presentation, on screen: NSScreen) {
        if screenObserver == nil {  // a display change re-checks the window's screen
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                    object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { refresh() }
            }
        }
        let panel: NSPanel
        let final: NSRect
        var observers: [NSObjectProtocol] = []
        switch presentation {
        case .single(let key):
            guard let item = items.first(where: { $0.key == key }) else { return }
            panel = makePanel(shadow: item.state.style.inset == 0)
            let a = item.actions
            panel.contentView = NSHostingView(rootView: AlertContent(
                meeting: item.meeting, state: item.state, onJoin: a.onJoin, onSnooze1: a.onSnooze1, onSnooze5: a.onSnooze5,
                onSnoozeStart: a.onSnoozeStart, onIgnore: a.onIgnore, onDismiss: a.onDismiss))
            observers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) { [weak state = item.state] note in
                    MainActor.assumeIsolated { state?.isKey = note.name == NSWindow.didBecomeKeyNotification }
                }
            }
            final = singleFrame(item.state.style, on: screen)
        case .block:
            panel = makePanel(shadow: true)
            panel.contentView = NSHostingView(rootView: blockView())
            block.room = screen.visibleFrame.height - 2 * PopupBlockLayout.margin
            final = PopupBlockLayout.frame(height: blockHeight(), in: screen.visibleFrame)
        }
        window = Window(panel: panel, shows: presentation, screen: screen, observers: observers)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = 0
        panel.setFrame(reduce ? final : final.offsetBy(dx: 0, dy: 14), display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduce ? 0.12 : 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(final, display: true)
        }
    }

    private static func closeWindow() {
        guard let old = window else { return }
        window = nil
        old.observers.forEach(NotificationCenter.default.removeObserver)
        // Its alerts may show again elsewhere (a row of the block, or alone): nothing of this window holds them.
        for item in items {
            item.state.isKey = false
            item.state.pointerInside = false
        }
        block.pointerInside = false
        let panel = old.panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 0
        }, completionHandler: {
            // close, not orderOut: a hidden panel keeps its TimelineView/pulse rendering forever (CPU leak)
            panel.contentView = nil
            panel.close()
        })
    }

    /// The block's rows, newest first. While the pointer is over the block they keep their place: a removed row goes,
    /// but new rows and rows that just became urgent (open) wait until it leaves, at most `holdLimit`.
    private static func blockRows() -> [PopupRow] {
        let live = items.reversed().map { PopupRow(id: $0.key, urgent: isUrgent($0.state), dismiss: $0.actions.onDismiss) }
        guard block.pointerInside else {
            heldRows = nil
            rowsWaitingSince = nil
            return live
        }
        let held = rowsUnderPointer(live: live, held: heldRows ?? live)
        if held == live || !mayHold(&rowsWaitingSince) {
            heldRows = live
            rowsWaitingSince = nil
            return live
        }
        heldRows = held
        return held
    }

    /// The held rows that are still alive, as they were (place and open state); new ones wait.
    static func rowsUnderPointer(live: [PopupRow], held: [PopupRow]) -> [PopupRow] {
        held.filter { row in live.contains { $0.id == row.id } }
    }

    private static func blockHeight() -> CGFloat {
        let open = blockRows().map(block.isOpen)
        return PopupBlockLayout.height(open, shown: PopupBlockLayout.shown(open, room: block.room))
    }

    private static func blockView() -> MeetingBlock {
        MeetingBlock(items: items.reversed().map { ($0.key, $0.meeting, $0.state, $0.actions) }, rows: blockRows(), block: block)
    }

    /// New rows: new content, then the height.
    private static func updateBlock() {
        (window?.panel.contentView as? NSHostingView<MeetingBlock>)?.rootView = blockView()
        layoutBlock(animated: true)
    }

    /// The block's height follows its rows, its top edge fixed (instant under Reduce Motion).
    private static func layoutBlock(animated: Bool) {
        guard let window, window.shows == .block else { return }
        let frame = PopupBlockLayout.frame(height: blockHeight(), in: window.screen.visibleFrame)
        guard frame != window.panel.frame else { return }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let panel = window.panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = animated && !reduce ? 0.2 : 0
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: { panel.invalidateShadow() })
    }

    private static func makePanel(shadow: Bool) -> NSPanel {
        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: CGSize(width: 100, height: 100)),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false  // Swift owns it via `window`; avoid AppKit double-release on close()
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.hasShadow = shadow  // compact styles draw their own shadow inside the transparent inset
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }

    private static func screenUnderMouse() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(location) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Top-centre. An Island hugs the menu bar (and notch); the others sit `margin` under it.
    private static func singleFrame(_ style: Store.AlertStyle, on screen: NSScreen) -> NSRect {
        let top = style == .island
            ? min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
            : screen.visibleFrame.maxY - margin
        let size = style.panelSize
        return NSRect(x: screen.visibleFrame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
    }
}

/// One alert's actions, each closing the alert first.
struct RowActions {
    let onJoin: (() -> Void)?
    let onSnooze1: () -> Void
    let onSnooze5: () -> Void
    let onSnoozeStart: () -> Void
    let onIgnore: () -> Void
    let onDismiss: () -> Void
}

/// MeetAlert's group block: "N meetings", a row per meeting (newest first) with its state, time and Join.
struct MeetingBlock: View {
    let items: [(key: String, meeting: Store.Meeting, state: PanelState, actions: RowActions)]
    /// Newest first; may hold back new rows while the pointer is over the block.
    let rows: [PopupRow]
    let block: PopupBlockState
    var fixedNow: Date? = nil  // Guide pictures: a stopped clock

    var body: some View {
        // The header takes the most urgent row's hue and symbol: unanswered, started, then the last minute.
        let escalated = items.contains { $0.state.escalated }
        let urgency: Urgency = items.contains { $0.state.started || $0.state.escalated } ? .started
            : items.contains { $0.state.lastMinute } ? .imminent : .upcoming
        PopupBlockView(symbol: escalated ? "bell.and.waves.left.and.right.fill" : urgency.symbol,
                       title: items.count == 1 ? "1 meeting" : "\(items.count) meetings",
                       signal: urgency.signal,
                       rows: rows,
                       block: block) { row, open, toggle in
            if let item = items.first(where: { $0.key == row.id }) {
                let a = item.actions
                AlertContent(meeting: item.meeting, state: item.state, fixedNow: fixedNow, row: (open, toggle),
                             onJoin: a.onJoin, onSnooze1: a.onSnooze1, onSnooze5: a.onSnooze5,
                             onSnoozeStart: a.onSnoozeStart, onIgnore: a.onIgnore, onDismiss: a.onDismiss)
            }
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
    /// A row of the group block: no shape, size or hover of its own; open and the toggle come from the block.
    var row: (open: Bool, toggle: (() -> Void)?)? = nil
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
                if let row {
                    rowCard(urgency, remaining, open: row.open, toggle: row.toggle)
                } else {
                    switch state.style {
                    case .hairline: hairlineCard(urgency, remaining)
                    case .capsule: capsuleCard(urgency, remaining)
                    case .island: islandCard(urgency, remaining)
                    }
                }
            }
            .onChange(of: remaining <= 60, initial: true) { _, last in state.lastMinute = last }
            .onChange(of: remaining <= 0, initial: true) { _, started in state.started = started }
        }
        .frame(width: row == nil ? state.style.panelSize.width : nil, height: row == nil ? state.style.panelSize.height : nil, alignment: .top)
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
    /// `skipDismiss`: a group block row has its ✕ in the top line.
    func actions(_ urgency: Urgency, plain: Bool = false, short: Bool = false, skipPrimary: Bool = false, skipDismiss: Bool = false) -> some View {
        HStack(spacing: 8) {
            if let onJoin, let url = meeting.joinURL, !skipPrimary {
                Button {
                    onJoin()
                } label: {
                    Label(short ? "Join" : "Join \(Ntfy.provider(for: url))", systemImage: "video.fill")
                }
                .buttonStyle(SignalButtonStyle(signal: urgency.signal, prominent: true, plain: plain))
                .help("Join the meeting")
            }
            Button("Snooze 5 Min", action: onSnooze5)
                .buttonStyle(SignalButtonStyle(signal: urgency.signal, plain: plain))
                .help("Snooze 5 minutes")
            if !skipDismiss && !(skipPrimary && onJoin == nil) {
            Button("Dismiss", action: onDismiss)
                // Exactly one filled button: Dismiss takes it when there is nothing to join.
                .buttonStyle(SignalButtonStyle(signal: urgency.signal, prominent: onJoin == nil, plain: plain))
                .help("Done with this meeting, no more alerts")
            }
            Button(meeting.seriesId != nil ? "Ignore Series" : "Ignore", action: onIgnore)
                .buttonStyle(SignalButtonStyle(signal: urgency.signal, plain: plain))
                .help("Never alert for this again")
            Spacer(minLength: 0)
            Menu("More") {
                if let onJoin {
                    Button("Join Meeting", action: onJoin)
                }
                Button("Snooze 1 Minute", action: onSnooze1)
                if meeting.start > Date() {
                    Button("Snooze Until Start (\(meeting.start.formatted(date: .omitted, time: .shortened)))",
                           action: onSnoozeStart)
                }
            }
            .menuStyle(.button)
            .buttonStyle(SignalButtonStyle(signal: urgency.signal, plain: plain))
            .fixedSize()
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
                        // No outline (Roy): soft fill only; an edge under Increase Contrast so it still reads as a button.
                        .overlay(Capsule().strokeBorder(contrast == .increased && !prominent ? Color.primary : .clear, lineWidth: 1.5))
                )
                // Hover never brightens the filled button: white on a lighter fill fell to ~4.1:1.
                .opacity(prominent && hover ? 0.92 : 1)
                .scaleEffect(cfg.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: hover)
                .onHover { hover = $0 }
        }
    }
}
