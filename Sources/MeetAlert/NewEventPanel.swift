import AppKit
import PadinaDesignSystem
import SwiftUI

/// The small pop-up about new events, top right under the menu bar: one card, or one group for several. It never takes the keyboard;
/// everything in it is also in the menu (New Events) and in Settings › Ignore.
@MainActor
final class NewEventPanel {
    private let events: NewEvents
    private var panel: PopupMovePanel?
    private var screen: NSScreen?
    private var screenObserver: NSObjectProtocol?
    private var timer: Timer?
    private var shown: Set<String> = []
    private var left = 0  // seconds on screen that remain; stands still under the pointer and while nobody is there
    private var overCard = false, overMenu = false
    private let floats = PDFloatPanels(theme: Theme.look)
    private let block = PDNoticeBlock(compact: true)

    init(_ events: NewEvents) { self.events = events }

    var isShowing: Bool { panel != nil }

    func show(_ items: [NewEvents.Item]) {
        guard !items.isEmpty else { return hide() }
        let host: PDFirstMouseHostingView<AnyView>
        if let panel { host = panel.contentView as! PDFirstMouseHostingView<AnyView> } else {
            let mouse = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
            self.screen = screen
            let p = PopupMovePanel(contentRect: Self.frame(in: screen.visibleFrame),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.isReleasedWhenClosed = false
            p.level = .floating  // under a meeting alert
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false  // the card draws its own
            host = PDFirstMouseHostingView(rootView: AnyView(EmptyView()))
            host.sizingOptions = []  // the window keeps its size, the card opens inside it
            p.contentView = host
            let move = PopupMove()
            p.popupMove = move
            move.attach(to: p, card: { _ in Self.card }, onDragChange: { [weak self] dragging in
                if !dragging, let self, isShowing { show(events.visibleItems) }
            })
            panel = p
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isShowing else { return }
                    self.show(self.events.visibleItems)
                }
            }
            p.orderFrontRegardless()
            floats.attach(p) { [weak self] in self?.overMenu = $0 }
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            // VoiceOver doesn't notice a window that is never key.
            AccessibilityNotification.Announcement(items.count == 1 ? Self.notice(items[0], events).spoken : "\(items.count) new events. They are in the MeetAlert menu.").post()
        }
        layout()
        let page = Self.page(items, events, block: block)
        left = Self.seconds(left: left, page, shown: shown)
        shown = Set(page.map(\.id))
        events.didShow(shown)
        host.rootView = AnyView(Self.view(items, events, block: block, hover: { [weak self] in self?.overCard = $0 }).environment(\.pdFloats, floats.floats))
    }

    /// Takes it off the screen without an answer: a meeting alert comes, or a call. It shows again later.
    func hide() {
        timer?.invalidate()
        timer = nil
        (left, overCard, overMenu, shown) = (0, false, false, [])
        guard let p = panel else { return }
        panel = nil
        p.popupMove?.detach()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        screen = nil
        floats.detach(p)
        p.contentView = nil  // a hidden panel keeps rendering otherwise
        p.close()
    }

    private static let card = PopupMove.Card(width: PDNoticeStyle.width, leftInset: PDNoticeStyle.group.inset)

    private static func frame(in visible: NSRect) -> NSRect {
        let most = PDNoticeStyle.group.windowSize
        let size = CGSize(width: most.width, height: min(most.height, visible.height - 24))
        return NSRect(x: visible.maxX - size.width + 12, y: visible.maxY - size.height - 12,
                      width: size.width, height: size.height)
    }

    private func layout() {
        guard let panel, let move = panel.popupMove,
              let screen = NSScreen.screens.first(where: { $0 == self.screen }) ?? NSScreen.main else { return }
        let fallback = Self.frame(in: screen.visibleFrame)
        let inset = PDNoticeStyle.group.inset
        let room = min(fallback.height - inset, move.roomBelow(fallback.height - inset, card: Self.card, bottomMargin: 12))
        if block.room != room { block.room = room }
        let frame = move.placed(fallback, card: Self.card)
        if frame != panel.frame { move.setFrame(frame, on: panel) }
    }

    /// Time to read what is new in it. Drawn again without anything new, as every tick does, its time runs on.
    static func seconds(left: Int, _ items: [NewEvents.Item], shown: Set<String>) -> Int {
        items.allSatisfy { shown.contains($0.id) } ? left : max(left, items.contains(where: \.isAsk) ? 60 : 12 + 3 * (items.count - 1))
    }

    /// What fits on the card. The rest comes after it, with its own time: what was never drawn is never closed.
    static func page(_ items: [NewEvents.Item], _ events: NewEvents, block: PDNoticeBlock) -> [NewEvents.Item] {
        items.count < 2 ? items : Array(items.prefix(block.shown(items.map { notice($0, events, inGroup: true) })))
    }

    /// The rows on screen now. A row closed by a click makes room, but the card draws the next one only when it is shown again.
    static func drawn(_ items: [NewEvents.Item], _ events: NewEvents, block: PDNoticeBlock, shown: Set<String>) -> [String] {
        page(items, events, block: block).map(\.id).filter(shown.contains)
    }

    /// Its time runs only while someone is there: a closed decision counts as seen. Who reads without touching anything just gets longer.
    static func someoneIsThere(idle: TimeInterval, locked: Bool) -> Bool { idle < 10 && !locked }

    private func tick() {
        guard panel?.popupMove?.isDragging != true else { return }
        if SupportPanel.micInUse() { return hide() }
        guard !overCard, !overMenu, Self.someoneIsThere(idle: SupportPanel.idleSeconds(), locked: isScreenLocked() || isSwitchedOut()) else { return }
        left -= 1
        if left <= 0 { events.close(Self.drawn(events.visibleItems, events, block: block, shown: shown)) }
    }

    /// The second click of a double-click: a row goes with the first one, and the next row's button is under the pointer by then.
    static func isSecondClick(_ event: NSEvent?) -> Bool {
        guard let event, event.type == .leftMouseUp || event.type == .leftMouseDown else { return false }
        return event.clickCount > 1
    }

    // MARK: - What it says

    static func view(_ items: [NewEvents.Item], _ events: NewEvents, block: PDNoticeBlock, hover: @escaping (Bool) -> Void = { _ in }) -> some View {
        let page = Self.page(items, events, block: block), rows = page.map { notice($0, events, inGroup: items.count > 1) }
        let view: PDNoticeView
        if items.count == 1 {
            view = PDNoticeView(rows[0], style: .hairline, compact: true, onDismiss: { events.close([items[0].id]) }, onHover: hover)
        } else {
            let asks = page.contains(where: \.isAsk), isAll = page.count == items.count
            var all = PDNotice("\(items.count) new events", role: .news, symbol: "calendar.badge.plus")
            all.rows = rows
            if !isAll { all.stateDetail = "first \(page.count)" }
            all.close = PDNoticeAction(isAll ? "Close All" : "Close These", tip: asks ? "Close; what you didn't answer alerts as usual" : "Close; the decisions stay")
            view = PDNoticeView(all, style: .group, compact: true, block: block, onDismiss: {}, onHover: hover)
        }
        return view.environment(\.pdTheme, Theme.look)
    }

    static func notice(_ item: NewEvents.Item, _ events: NewEvents, inGroup: Bool = false) -> PDNotice {
        let event = item.event, series = event.isRepeating
        let title = event.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")  // a line break would hide the rest of it
        func button(_ title: String, _ action: EventDecision.Action, prominent: Bool = false, short: String? = nil) -> PDNoticeAction {
            // A row of a group draws a second button that has a symbol as the symbol alone, so there the words come without one.
            PDNoticeAction(title, symbol: inGroup && short == nil ? nil : action == .alert ? "bell" : "bell.slash", prominent: prominent,
                           tip: (action == .alert ? "MeetAlert alerts you before it" : "MeetAlert stays silent for it") + (series ? ", every time it repeats" : ""),
                           short: short) { if !isSecondClick(NSApplication.shared.currentEvent) { events.choose(item.id, action) } }
        }
        var n: PDNotice
        switch item.kind {
        case .ask(let note):
            n = PDNotice("New event", role: .turn, symbol: "calendar.badge.plus")
            n.quote = note.isEmpty ? nil : note
            n.primary = button("Alert", .alert, prominent: true)
            n.actions = [button("Ignore", .ignore)]
            n.urgent = true  // both answers show in a group without a click
        case .told(let action, let reason):
            n = PDNotice(action == .alert ? "Will alert" : "Ignored", role: action == .alert ? .ready : .waiting, symbol: action == .alert ? "bell" : "bell.slash")
            n.quote = reason.isEmpty ? nil : reason
            if inGroup { n.who = [when(event), reason].filter { !$0.isEmpty }.joined(separator: " · ") }  // a closed row has no place line
            n.primary = action == .alert ? button("Ignore Instead", .ignore, short: "Ignore") : button("Alert Instead", .alert, short: "Alert")
        }
        n.actions.append(PDNoticeAction("Snooze", display: .title, tip: "Show this event again later",
                                        menu: NewEvents.snoozeChoices.map { title, seconds in
            PDMenuItem(title) { events.snooze(item.id, seconds: seconds) }
        }))
        n.id = item.id
        n.headline = title
        n.title = inGroup ? title : nil
        n.place = "\(when(event)) · \(event.calendarTitle)"
        n.close = PDNoticeAction("Close", tip: item.isAsk ? "Close; it alerts as usual" : "Close; the decision stays") {
            if !isSecondClick(NSApplication.shared.currentEvent) { events.close([item.id]) }
        }
        return n
    }

    static func when(_ e: NewEvent) -> String {
        let day = e.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return (e.isAllDay ? "\(day), all day" : "\(day), \(e.start.formatted(date: .omitted, time: .shortened))") + (e.isRepeating ? ", repeats" : "")
    }
}
