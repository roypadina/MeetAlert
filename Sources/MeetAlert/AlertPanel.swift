import AppKit
import PadinaDesignSystem
import SwiftUI

/// A borderless nonactivating NSPanel can never become key by default. Overriding canBecomeKey lets a
/// click make it key WITHOUT calling makeKey/makeKeyAndOrderFront ourselves — no focus stealing, no
/// activating the app. Key keeps a compact panel open and holds a restyle. The alert has no keyboard
/// shortcuts (Roy): the menu-bar menu's Current Alert items are the keyboard path.
private final class KeyablePanel: PopupMovePanel {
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
    var dragging = false { didSet { if dragging != oldValue { update(pinned: true) } } }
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
        if target != style, !(pointerInside || isKey || dragging) {
            style = target
            onStyleChange()
        } else if pinned {
            onPinnedChange()
        }
    }
}

/// Per-style geometry. A fixed, always-expanded panel frame plus a transparent
/// inset for the SwiftUI shadow/glow; the shape opens inside it. The window server passes clicks
/// through fully transparent pixels (spike 2026-12-09), so the empty area never blocks what is below.
/// Never set `ignoresMouseEvents`: setting it, even to false, turns that per-pixel pass-through off.
extension Store.AlertStyle {
    /// The card at its most: an Island with a one-line title is lower.
    var expanded: CGSize {
        switch self {
        case .hairline: CGSize(width: 580, height: 166)
        case .capsule: CGSize(width: 580, height: 144)
        case .island: CGSize(width: 460, height: 148)
        }
    }

    var collapsed: CGSize? {
        switch self {
        case .hairline: nil
        case .capsule: CGSize(width: 580, height: AlertContent.rowHeight)
        case .island: CGSize(width: 460, height: 40)  // small on purpose (Roy)
        }
    }

    static let inset: CGFloat = 28     // sides and bottom
    var topInset: CGFloat { self == .island ? 0 : 12 }  // the gap to the menu bar: an Island hangs from it
    var panelSize: CGSize { CGSize(width: expanded.width + 2 * Self.inset, height: expanded.height + topInset + Self.inset) }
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
        var onShown: (() -> Void)?
    }

    /// The window on screen, the screen it was placed on (kept, so a later resize never jumps displays), and its
    /// key observers.
    private struct Window {
        let panel: NSPanel
        let shows: Presentation
        let screen: NSScreen
        let floats: PDFloatPanels
        var observers: [NSObjectProtocol] = []
    }

    @Observable final class Drawn {
        var keys: Set<String> = []
        var group = false
    }

    private static let drawn = Drawn()
    private static var items: [Item] = []  // arrival order
    private static var window: Window?
    private static var move = PopupMove()
    private static var presenting = false  // closeWindow() resets pointer flags, whose callbacks land back in refresh()
    /// The block's rows as they were when the pointer came in: rows never move under it (see `blockRows()`).
    private static var heldRows: [PopupRow]?
    /// When a change started waiting under the pointer (a swap, new or newly urgent rows); `holdLimit` caps the wait.
    private static var swapWaitingSince: Date?
    private static var rowsWaitingSince: Date?
    static let holdLimit: TimeInterval = 4
    private static var screenObserver: NSObjectProtocol?
    private static var waitingForScreen: Set<String> = []  // alertKeys whose show() retries until a display returns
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
                      onIgnore: @escaping () -> Void,
                      onShown: (() -> Void)? = nil) {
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
                show(m, alertKey: alertKey, styles: styles, sound: sound, escalated: escalated, onAck: onAck, onJoin: onJoin, onSnooze: onSnooze, onSnoozeStart: onSnoozeStart, onIgnore: onIgnore, onShown: onShown)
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
        items.append(Item(key: alertKey, meeting: m, state: state, actions: actions, onShown: onShown))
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
        defer {
            presenting = false
            recordDrawn()
        }
        // Its display went away (undocked): open again on a screen that is there.
        if let window, !NSScreen.screens.contains(window.screen), !move.isDragging { closeWindow() }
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
        if move.isDragging {
            held = true
        } else if next(current: current, wanted: wanted, held: held, alive: alive) != wanted {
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
        guard let target else { move = PopupMove(); return }
        guard let screen else { return }
        open(target, on: screen)
    }

    /// Rows behind "+N more" count too: the block announces them, and Dismiss All answers them. The callback travels
    /// with the item through display retries and layout changes, and is consumed the first time it draws.
    private static func recordDrawn() {
        let group = window?.shows == .block
        let keys = drawnKeys(window?.shows, rows: displayedBlockRows)
        if drawn.keys != keys { drawn.keys = keys }
        if drawn.group != group { drawn.group = group }
        for index in items.indices where keys.contains(items[index].key) {
            if let callback = items[index].onShown {
                items[index].onShown = nil
                callback()
            }
        }
    }

    private static var displayedBlockRows: [PopupRow] {
        (window?.panel.contentView as? NSHostingView<MeetingBlock>)?.rootView.rows ?? []
    }

    static func drawnKeys(_ presentation: Presentation?, rows: [PopupRow]) -> Set<String> {
        switch presentation {
        case .single(let key): return key == previewKey ? [] : [key]
        case .block: return Set(rows.map(\.id)).subtracting([previewKey])
        case nil: return []
        }
    }

    /// The alert keeps the meeting it opened with; here Join and Ignore are for the meeting as the calendar has it now.
    static func historyButtons(key: String, meeting: Store.Meeting, join: (() -> Void)?, ignore: @escaping () -> Void, at now: Date) -> [AlertButton]? {
        guard drawn.keys.contains(key), let item = items.first(where: { $0.key == key }) else { return nil }
        let own = item.actions
        let actions = RowActions(onJoin: join, onSnooze1: own.onSnooze1, onSnooze5: own.onSnooze5, onSnoozeStart: own.onSnoozeStart,
                                 onIgnore: ignore, onDismiss: own.onDismiss)
        let group = drawn.group, style = item.state.style
        let buttons = MeetingAlertButtons.make(meeting, actions: actions, shortJoin: group || style != .hairline,
                                               group: group, now: now)
        if group, let row = displayedBlockRows.first(where: { $0.id == key }) {
            return block.isOpen(row) ? buttons.expanded(group: true) : Array(buttons.expanded(group: true).prefix(buttons.primary.id == "join" ? 2 : 1))
        }
        if style == .hairline || item.state.pointerInside || item.state.isKey || item.state.escalated
            || meeting.start.timeIntervalSince(now) <= 60 {
            return buttons.expanded(group: false)
        }
        if style == .island { return [buttons.primary] }
        return [buttons.primary,
                AlertButton(id: "more", title: "More Actions", symbol: "ellipsis", tip: "More actions", menu: buttons.collapsedMenu)]
    }

    /// A state change (style, open, pointer) from an alert or the block.
    private static func refresh() {
        guard !presenting else { return }
        present()
        guard let window else { return }
        switch window.shows {
        case .single(let key):
            guard let item = items.first(where: { $0.key == key }) else { return }
            // Same panel (key state survives), new size at once. No announcement.
            let fallback = singleFrame(item, on: window.screen)
            move.setFrame(placed(fallback, style: item.state.style, move: move), on: window.panel)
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
        let panel: KeyablePanel
        let final: NSRect
        var observers: [NSObjectProtocol] = []
        let floats = PDFloatPanels(theme: Theme.look)  // the buttons' tooltips: the system shows none in a window that is not key
        switch presentation {
        case .single(let key):
            guard let item = items.first(where: { $0.key == key }) else { return }
            panel = makePanel(shadow: false)  // the card draws its own, inside the transparent inset
            let a = item.actions
            panel.contentView = NSHostingView(rootView: AlertContent(
                meeting: item.meeting, state: item.state, onJoin: a.onJoin, onSnooze1: a.onSnooze1, onSnooze5: a.onSnooze5,
                onSnoozeStart: a.onSnoozeStart, onIgnore: a.onIgnore, onDismiss: a.onDismiss).environment(\.pdFloats, floats.floats))
            observers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) { [weak state = item.state] note in
                    MainActor.assumeIsolated { state?.isKey = note.name == NSWindow.didBecomeKeyNotification }
                }
            }
            move.attach(to: panel, card: { _ in card(for: item.state.style) }, onDragChange: { dragging in
                item.state.dragging = dragging
            })
            final = placed(singleFrame(item, on: screen), style: item.state.style, move: move)
        case .block:
            panel = makePanel(shadow: true)
            panel.contentView = NSHostingView(rootView: blockView(floats.floats))
            move.attach(to: panel, card: { _ in blockCard }, onDragChange: { dragging in
                if !dragging { refresh() }
            })
            final = blockFrame(on: screen)
        }
        panel.popupMove = move
        window = Window(panel: panel, shows: presentation, screen: screen, floats: floats, observers: observers)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = 0
        panel.setFrame(reduce || move.hasPlacement ? final : final.offsetBy(dx: 0, dy: 14), display: false)
        panel.orderFrontRegardless()
        floats.attach(panel)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduce ? 0.12 : 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            move.setFrame(final, on: panel, animated: !reduce)
        }
    }

    private static func closeWindow() {
        guard let old = window else { return }
        window = nil
        move.detach()
        old.observers.forEach(NotificationCenter.default.removeObserver)
        // Its alerts may show again elsewhere (a row of the block, or alone): nothing of this window holds them.
        for item in items {
            item.state.isKey = false
            item.state.pointerInside = false
        }
        block.pointerInside = false
        let panel = old.panel
        old.floats.detach(panel)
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
        let live = items.reversed().map {
            let card = content($0), urgent = isUrgent($0.state), folds = !block.always && !urgent
            return PopupRow(id: $0.key, urgent: urgent, dismiss: $0.actions.onDismiss,
                            closedExtra: card.extraRowHeight(open: false, folds: folds), openExtra: card.extraRowHeight(open: true, folds: folds))
        }
        guard block.pointerInside || move.isDragging else {
            heldRows = nil
            rowsWaitingSince = nil
            return live
        }
        let held = rowsUnderPointer(live: live, held: heldRows ?? live)
        if held == live || (!move.isDragging && !mayHold(&rowsWaitingSince)) {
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
        let rows = blockRows(), open = rows.map(block.isOpen), extra = zip(rows, open).map { $0.extra(open: $1) }
        return PopupBlockLayout.height(open, shown: PopupBlockLayout.shown(open, room: block.room, extra: extra), extra: extra)
    }

    private static func blockView(_ floats: PDFloats) -> MeetingBlock {
        MeetingBlock(items: items.reversed().map { ($0.key, $0.meeting, $0.state, $0.actions) }, rows: blockRows(), block: block, floats: floats)
    }

    /// New rows: new content, then the height.
    private static func updateBlock() {
        if let window { (window.panel.contentView as? NSHostingView<MeetingBlock>)?.rootView = blockView(window.floats.floats) }
        layoutBlock(animated: true)
    }

    /// The block's height follows its rows, its top edge fixed (instant under Reduce Motion).
    private static func layoutBlock(animated: Bool) {
        guard let window, window.shows == .block else { return }
        let frame = blockFrame(on: window.screen)
        guard frame != window.panel.frame else { return }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let panel = window.panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = animated && !reduce ? 0.2 : 0
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            move.setFrame(frame, on: panel, animated: animated && !reduce)
        }, completionHandler: { panel.invalidateShadow() })
    }

    private static let blockCard = PopupMove.Card(width: PopupBlockLayout.width)

    private static func blockFrame(on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        let margin = PopupBlockLayout.margin
        let room = move.roomBelow(visible.height - 2 * margin, card: blockCard, bottomMargin: margin)
        if block.room != room { block.room = room }
        return placed(PopupBlockLayout.frame(height: blockHeight(), in: visible), style: nil, move: move)
    }

    static func placed(_ frame: NSRect, style: Store.AlertStyle?, move: PopupMove) -> NSRect {
        move.placed(frame, card: style.map(card(for:)) ?? blockCard)
    }

    static func card(for style: Store.AlertStyle) -> PopupMove.Card {
        PopupMove.Card(width: style.expanded.width, leftInset: Store.AlertStyle.inset, topInset: style.topInset)
    }

    private static func makePanel(shadow: Bool) -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: CGSize(width: 100, height: 100)),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false  // Swift owns it via `window`; avoid AppKit double-release on close()
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.hasShadow = shadow
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }

    /// An item's content, to measure with.
    private static func content(_ item: Item) -> AlertContent {
        let a = item.actions
        return AlertContent(meeting: item.meeting, state: item.state, onJoin: a.onJoin, onSnooze1: a.onSnooze1, onSnooze5: a.onSnooze5,
                            onSnoozeStart: a.onSnoozeStart, onIgnore: a.onIgnore, onDismiss: a.onDismiss)
    }

    private static func screenUnderMouse() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(location) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Top-centre, the card `topInset` under the menu bar, and under the notch where a full-screen app hides the menu bar.
    private static func singleFrame(_ item: Item, on screen: NSScreen) -> NSRect {
        let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
        var size = item.state.style.panelSize
        size.height += content(item).extraHeight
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
    var floats = EnvironmentValues().pdFloats  // pictures: no tooltips

    var body: some View {
        // The header takes the most urgent row's hue and symbol: unanswered, started, then the last minute.
        let escalated = items.contains { $0.state.escalated }
        let urgency: Urgency = items.contains { $0.state.started || $0.state.escalated } ? .started
            : items.contains { $0.state.lastMinute } ? .imminent : .upcoming
        let role: PDRole = urgency == .started ? .fix : urgency == .imminent ? .turn : .waiting
        PopupBlockView(symbol: escalated ? "bell.and.waves.left.and.right.fill" : urgency.symbol,
                       title: items.count == 1 ? "1 meeting" : "\(items.count) meetings",
                       role: role,
                       rows: rows,
                       block: block) { row, open, toggle in
            if let item = items.first(where: { $0.key == row.id }) {
                let a = item.actions
                AlertContent(meeting: item.meeting, state: item.state, fixedNow: fixedNow, row: (open, toggle),
                             onJoin: a.onJoin, onSnooze1: a.onSnooze1, onSnooze5: a.onSnooze5,
                             onSnoozeStart: a.onSnoozeStart, onIgnore: a.onIgnore, onDismiss: a.onDismiss)
            }
        }
        .environment(\.pdTheme, Theme.look)
        .environment(\.pdFloats, floats)
    }
}

/// How close the meeting is — drives hue, icon, state word and the numeral's unit together, so
/// urgency is never carried by colour alone.
enum Urgency {
    case upcoming, imminent, started

    var signal: Color {
        switch self {
        case .upcoming: Theme.look.accent
        case .imminent: Theme.imminent
        case .started: Theme.started
        }
    }

    /// Words on `signal`.
    var onSignal: Color {
        switch self {
        case .upcoming: Theme.look.onAccent
        case .imminent: Theme.onImminent
        case .started: Theme.onSignal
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
    var measuring = false  // a card at its natural height, to see what its title needs
    var extra: CGFloat = 0  // what it needs above its style's size; set by `body`
    let onJoin: (() -> Void)?
    let onSnooze1: () -> Void
    let onSnooze5: () -> Void
    let onSnoozeStart: () -> Void
    let onIgnore: () -> Void
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let theme = Theme.look
    @State var pulsing = false
    @State var hovering = false
    @State var hoverGeneration = 0

    var body: some View {
        let extra = row == nil ? extraHeight : 0
        var sized = self
        sized.extra = extra
        // ponytail: one tick a second regardless of distance — a single panel, negligible cost.
        return TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let remaining = meeting.start.timeIntervalSince(fixedNow ?? ctx.date)
            let urgency: Urgency = remaining > 60 ? .upcoming : remaining > 0 ? .imminent : .started
            Group {
                if let row {
                    rowCard(urgency, remaining, open: row.open, toggle: row.toggle)
                } else {
                    switch state.style {
                    case .hairline: sized.hairlineCard(urgency, remaining)
                    case .capsule: sized.capsuleCard(urgency, remaining)
                    case .island: sized.islandCard(urgency, remaining)
                    }
                }
            }
            .onChange(of: remaining <= 60, initial: true) { _, last in state.lastMinute = last }
            .onChange(of: remaining <= 0, initial: true) { _, started in state.started = started }
        }
        .padding(.top, row == nil ? state.style.topInset : 0)
        .frame(width: row == nil ? state.style.panelSize.width : nil, height: row == nil ? state.style.panelSize.height + extra : nil, alignment: .top)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: state.style)
        .onChange(of: state.style) { hovering = false }
        .onChange(of: hovering) { _, inside in state.pointerInside = inside }
        .environment(\.pdTheme, theme)
    }

    /// What a long title needs above the style's open size: the window grows by it, so nothing is cut.
    var extraHeight: CGFloat {
        var open = self
        open.forceExpanded = true
        open.measuring = true
        let card = Group {
            switch state.style {
            case .hairline: open.hairlineCard(.upcoming, 160)
            case .capsule: open.capsuleCard(.upcoming, 160)
            case .island: open.islandCard(.upcoming, 160)
            }
        }
        return max(0, Self.height(card, width: state.style.expanded.width) - state.style.expanded.height)
    }

    /// The same for a row of the group block, above `PopupBlockLayout.row` or `openRow`. `folds`: it has a chevron,
    /// which leaves the title less width.
    func extraRowHeight(open: Bool, folds: Bool) -> CGFloat {
        let width = PopupBlockLayout.width - 2 * PopupBlockLayout.gap
        return max(0, Self.height(rowCard(.upcoming, 160, open: open, toggle: folds ? {} : nil), width: width) - (open ? PopupBlockLayout.openRow : PopupBlockLayout.row))
    }

    /// The height a view takes at `width`, as SwiftUI lays it out: nothing is drawn.
    private static func height(_ view: some View, width: CGFloat) -> CGFloat {
        NSHostingController(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true))
            .sizeThatFits(in: CGSize(width: width, height: 10_000)).height.rounded(.up)
    }

    private var times: String {
        "\(meeting.start.formatted(date: .omitted, time: .shortened))–\(meeting.end.formatted(date: .omitted, time: .shortened))"
    }
    private var place: String? {
        meeting.joinURL.map { Ntfy.provider(for: $0) } ?? (meeting.hasPhysicalLocation ? "In person" : nil)
    }
    var metaWords: String {
        [times, meeting.calendarColor == nil ? "" : meeting.calendarTitle, place ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func metaRow(phoneAlerted: Bool = false) -> some View {
        HStack(spacing: 14) {
            Text(times).fixedSize()
            if let color = meeting.calendarColor, !meeting.calendarTitle.isEmpty {
                HStack(spacing: 5) {
                    Circle().fill(Color(nsColor: color)).frame(width: 8, height: 8)
                    Text(meeting.calendarTitle).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let place {
                Label(place, systemImage: meeting.joinURL != nil ? "video.fill" : "figure.walk").fixedSize()
            }
            if phoneAlerted { Label("Phone alerted", systemImage: "iphone.radiowaves.left.and.right").fixedSize() }
        }
        .font(PDType.font(13)).lineLimit(1)
        .foregroundStyle(theme.secondaryInk)
    }

    /// `skipPrimary`: the filled button (Join, or Dismiss) is in the top row instead.
    /// `skipDismiss`: a group block row has its ✕ in the top line.
    func actions(_ urgency: Urgency, skipPrimary: Bool = false, skipDismiss: Bool = false) -> some View {
        let buttons = alertButtons(shortJoin: skipPrimary, group: skipDismiss)
        return HStack(spacing: PDSpace.gap) {
            if !skipPrimary, buttons.primary.id == "join", meeting.joinURL != nil {
                Button {
                    buttons.primary.run?()
                } label: {
                    alertButtonLabel(buttons.primary)
                }
                .signalButton(loud(urgency), tip: buttons.primary.tip)
            }
            if !skipPrimary, !skipDismiss, buttons.primary.id == "dismiss" {
                Button(buttons.dismiss.title, action: buttons.dismiss.run ?? {})
                    .signalButton(loud(urgency), tip: buttons.dismiss.tip)
            }
            Button(buttons.snooze.title, action: buttons.snooze.run ?? {}).pdButton(tip: buttons.snooze.tip)
            if buttons.primary.id == "join", !skipDismiss {
                Button(buttons.dismiss.title, action: buttons.dismiss.run ?? {}).pdButton(tip: buttons.dismiss.tip)
            }
            Button(buttons.ignore.title, action: buttons.ignore.run ?? {}).pdButton(tip: buttons.ignore.tip)
            Spacer(minLength: 0)
            Menu(buttons.more.title) { alertMenu(buttons.more.menu ?? []) }
                .menuStyle(.button)
                .pdButton(tip: buttons.more.tip)
                .fixedSize()
        }
    }

    func alertButtons(shortJoin: Bool, group: Bool = false) -> MeetingAlertButtons {
        .make(meeting, actions: RowActions(onJoin: onJoin, onSnooze1: onSnooze1, onSnooze5: onSnooze5,
                                          onSnoozeStart: onSnoozeStart, onIgnore: onIgnore, onDismiss: onDismiss),
              shortJoin: shortJoin, group: group)
    }

    @ViewBuilder func alertButtonLabel(_ button: AlertButton) -> some View {
        if let symbol = button.symbol { Label(button.title, systemImage: symbol) }
        else { Text(button.title) }
    }

    func alertMenu(_ buttons: [AlertButton]) -> some View {
        ForEach(buttons) { button in Button(button.title, action: button.run ?? {}) }
    }

    func countdown(_ remaining: TimeInterval) -> (big: String, unit: String) {
        if remaining > 60 { return ("\(Int(ceil(remaining / 60)))", "min") }
        if remaining > 0 { return ("\(Int(ceil(remaining)))", "sec") }
        let late = -remaining
        return late < 60 ? ("now", "") : ("+\(Int(late / 60))", "min late")
    }
}

/// The alert's one filled button. Bigger than the design system's and in the urgency's own colour, so Join is what the eye finds first.
/// Custom on purpose: this app is never active and the panel is not key until clicked, so a system
/// `.borderedProminent` button would render in its gray inactive look.
private struct SignalButtonStyle: ButtonStyle {
    let urgency: Urgency
    /// On the Island's one line.
    let small: Bool

    func makeBody(configuration: Configuration) -> some View { Face(cfg: configuration, urgency: urgency, small: small) }

    private struct Face: View {
        let cfg: Configuration
        let urgency: Urgency
        let small: Bool
        @State private var hover = false

        var body: some View {
            cfg.label
                .font(PDType.font(small ? 13 : 14, .bold)).lineLimit(1)
                .padding(.horizontal, small ? 11 : 16)
                .frame(height: small ? 28 : 34).fixedSize()  // never cut
                .foregroundStyle(urgency.onSignal)
                .background(Capsule().fill(urgency.signal))
                // Hover never brightens the filled button: its words would lose contrast.
                .opacity(hover ? 0.92 : 1)
                .scaleEffect(cfg.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: hover)
                .contentShape(Capsule())
                .onHover { hover = $0 }
        }
    }
}

extension View {
    func signalButton(_ urgency: Urgency, small: Bool = false, tip: String) -> some View { buttonStyle(SignalButtonStyle(urgency: urgency, small: small)).pdTip(tip) }
}
