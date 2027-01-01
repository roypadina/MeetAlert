import AppKit
import PadinaDesignSystem
import SwiftUI

@MainActor enum MeetingHistoryWindow {
    private static var window: NoticeHistoryWindow?

    static func show(_ store: Store) {
        if window == nil { window = NoticeHistoryWindow(MeetingHistoryPage(store: store).windowLook()) }
        if let window { AccessoryWindows.shared.show(window) }
    }
}

struct MeetingHistoryPage: View {
    let store: Store
    @ObservedObject private var updates = Updates.notice

    var body: some View {
        NoticeHistoryPage(feed: store.historyFeed, app: MeetingHistoryActions.app(store, update: {
            MeetingHistoryActions.update($0, offered: updates.offeredVersion, canOpen: updates.canCheck, open: updates.showWhatsNew)
        }), days: store.config.historyDays)
    }
}

@MainActor enum MeetingHistoryActions {
    static func app(_ store: Store, update: @escaping (NoticeEntry) -> NoticeLive = { _ in NoticeLive() }) -> NoticeHistoryApp {
        NoticeHistoryApp(live: { entry in
            switch entry.kind {
            case "newEvent": event(entry, store: store, at: Date())
            case "update": update(entry)
            case "video", "person", "meeting": meeting(entry, store: store, at: Date())
            default: NoticeLive()
            }
        }, words: MeetingNotices.words, icon: icon)
    }

    static func icon(_ kind: String) -> PDIcon {
        switch kind {
        case "video": "video.fill"
        case "person": "figure.walk"
        case "meeting": "calendar"
        case "newEvent": "calendar.badge.plus"
        case "update": "arrow.down.circle"
        default: "bell"
        }
    }

    static func meeting(_ entry: NoticeEntry, store: Store, at now: Date) -> NoticeLive {
        guard store.historyHasCalendarAccess, let list = store.historyCalendar,
              let start = entry.refs["start"], let end = entry.refs["end"].flatMap(Double.init), end.isFinite else {
            return NoticeLive()
        }
        let matches = list.filter { MeetingNotices.id($0.key) == entry.id }
        if matches.count > 1 || matches.first?.hasCalendarIdentifier == false { return NoticeLive() }
        if let m = matches.first, entry.refs != MeetingNotices.times(m.start, m.end) {
            return NoticeLive(why: "It has another time now.")
        }
        let endDate = Date(timeIntervalSince1970: end)
        if now >= (matches.first?.end ?? endDate) {
            return NoticeLive(why: "The meeting ended at \(NoticeWords.time(endDate)).")
        }
        guard let m = matches.first else {
            // For a one-off, see if this calendar id at the old time would have made the entry.
            // A series can have many other occurrences; none identifies the old one as moved.
            let moved = list.contains { candidate in
                guard candidate.hasCalendarIdentifier, candidate.seriesId == nil, let bar = candidate.key.lastIndex(of: "|") else { return false }
                return MeetingNotices.id(String(candidate.key[...bar]) + start) == entry.id
            }
            return NoticeLive(why: moved ? "It has another time now." : "MeetAlert no longer finds it at this time.")
        }
        guard !store.isIgnored(m, in: list) else { return NoticeLive(why: "You ignored it.") }

        if let alert = store.showingAlerts.first(where: { $0.meeting.key == m.key }),
           let buttons = AlertPanel.historyButtons(key: alert.key, at: now) {
            // Join as the calendar has it now: the alert keeps the link it opened with.
            let join = m.joinURL.map { url in { NSWorkspace.shared.open(url); store.join(m) } }
            return NoticeLive(buttons: buttons.compactMap { button($0, of: offset(alert.key), join: .some(join)) }, showing: true)
        }
        var buttons: [NoticeButton] = []
        if let url = m.joinURL {
            buttons.append(NoticeButton(id: "join", title: "Join \(Ntfy.provider(for: url))", symbol: "video.fill", prominent: true) {
                NSWorkspace.shared.open(url)
                store.join(m)
            })
        }
        let snoozed = store.historySnoozeKey(for: m)
        if let snoozed {
            buttons.append(NoticeButton(id: "\(offset(snoozed)).dismiss", title: "Dismiss") { store.ack(snoozed) })
        }
        if snoozed != nil || store.hasHistoryAlertStillToCome(m, at: now) {
            buttons.append(NoticeButton(id: "ignore", title: m.seriesId == nil ? "Ignore" : "Ignore Series") { store.ignoreForever(m) })
        }
        return NoticeLive(buttons: buttons)
    }

    static func event(_ entry: NoticeEntry, store: Store, at now: Date) -> NoticeLive {
        guard store.historyHasCalendarAccess else { return NoticeLive() }
        let events = store.newEvents
        if let item = events.items.first(where: { MeetingNotices.eventID($0.id) == entry.id }) {
            let event = item.event
            guard event.start > now, events.historyWasDrawn(item.id), isSame(entry, MeetingNotices.entry(event)),
                  events.historyHasCurrentEvent(event.id, copies: event.ids) else { return NoticeLive() }
            let visible = events.historyDrawnEventIDs.contains(item.id)
            let buttons = NewEvents.buttons(item, inGroup: visible && events.historyGroup,
                choose: { events.choose(item.id, $0) }, snooze: { events.snooze(item.id, seconds: $0) },
                close: { events.close([item.id]) })
            return NoticeLive(buttons: buttons.compactMap { button($0, of: item.isAsk ? "ask" : "told") }, showing: visible)
        }
        guard let decision = events.log.decisions.first(where: { MeetingNotices.eventID($0.id) == entry.id }),
              decision.start > now, entry.refs == MeetingNotices.times(decision.start, decision.end),
              entry.title == MeetingNotices.eventTitle(decision.title),
              events.historyHasCurrentEvent(decision.id, copies: decision.ids, basis: decision.isRepeating ? decision.basis : nil)
        else { return NoticeLive() }
        let alert = decision.action == .ignore
        let action: EventDecision.Action = alert ? .alert : .ignore
        let title = alert ? "Alert Instead" : "Ignore Instead"
        return NoticeLive(buttons: [NoticeButton(id: "decided.\(action.rawValue)",
            title: decision.isRepeating ? "\(title) for the Whole Series" : title, symbol: alert ? "bell" : "bell.slash") {
            events.choose(decision.id, action)
        }])
    }

    static func update(_ entry: NoticeEntry, offered: String?, canOpen: Bool, open: @escaping @MainActor () -> Void) -> NoticeLive {
        guard let version = entry.refs["version"], version == offered else { return NoticeLive() }
        return NoticeLive(buttons: [NoticeButton(id: "whatsNew", title: "What's New…", symbol: "sparkles",
            tip: "See what changed in version \(version)", disabled: !canOpen, run: open)])
    }

    private static func isSame(_ entry: NoticeEntry, _ now: NoticeEntry) -> Bool {
        entry.refs == now.refs && entry.title == now.title
    }

    /// Which alert of the meeting: Dismiss on the heads-up is another thing than on the alert after it.
    private static func offset(_ alertKey: String) -> String {
        alertKey.lastIndex(of: "@").map { String(alertKey[alertKey.index(after: $0)...]) } ?? ""
    }

    /// The kit looks for the id again at the click, so the id says what the button answers (`of`), not only its name.
    /// `join`: replaces the button's own Join; nil in it = there is no link any more.
    private static func button(_ action: AlertButton, of: String, join: (() -> Void)?? = nil) -> NoticeButton? {
        let id = "\(of).\(action.id)"
        if let menu = action.menu {
            return NoticeButton(id: id, title: action.title, symbol: action.symbol, tip: action.tip, menu: menu.compactMap {
                guard let run = $0.id == "join" ? join ?? $0.run : $0.run else { return nil }
                return NoticeButton.MenuItem(id: $0.id, title: $0.title, symbol: $0.symbol, run: run)
            })
        }
        guard let run = action.id == "join" ? join ?? action.run : action.run else { return nil }
        return NoticeButton(id: id, title: action.title, symbol: action.id == "close" ? "xmark" : action.symbol,
                            tip: action.tip, prominent: action.prominent, run: run)
    }
}

struct HistorySettingsGroup: View {
    let store: Store
    var exampleQuestion: NoticeDaysQuestion.Change? = nil

    var body: some View {
        PDGroup("Notification History", caption: "Kept on this Mac and never sent anywhere.") {
            NoticeDaysSetting(days: store.config.historyDays, countOlder: { store.countOlderHistory(days: $0) },
                              apply: { store.setHistoryDays($0) })
                .disabled(exampleQuestion != nil)
            if let exampleQuestion {
                NoticeDaysQuestion(change: exampleQuestion, cancel: {}, confirm: {})
            }
        }
    }
}

/// The Guide uses the same page and renderer, with an in-memory file and invented meetings.
struct HistoryGuidePicture: View {
    static let feed: NoticeFeed = {
        let history = NoticeHistory(url: nil)
        let day = Calendar.current.startOfDay(for: Date())
        func at(_ hour: Int, _ minute: Int) -> Date { day.addingTimeInterval(Double(hour * 3600 + minute * 60)) }
        let review = NoticeEntry(kind: "video", title: "Design review", place: "\(NoticeWords.time(at(10, 0))) – \(NoticeWords.time(at(10, 30))) · Google Meet", steps: [
            NoticeStep(at: at(9, 50), what: .shown, who: .app, code: "in10"),
            NoticeStep(at: at(9, 50), what: .phoneSent, who: .app),
            NoticeStep(at: at(10, 0), what: .acted, who: .you, code: "joined", name: "Google Meet")
        ])
        let missed = NoticeEntry(kind: "person", title: "Studio walkthrough", place: "\(NoticeWords.time(at(9, 0))) – \(NoticeWords.time(at(9, 30))) · In person", steps: [
            NoticeStep(at: at(8, 50), what: .shown, who: .app, code: "in10"),
            NoticeStep(at: at(9, 30), what: .timedOut, who: .app)
        ])
        history.begin(review)
        history.begin(missed)
        let feed = NoticeFeed(history: history)
        feed.openID = review.id
        return feed
    }()

    var body: some View {
        NoticeHistoryPage(feed: Self.feed, app: NoticeHistoryApp(words: MeetingNotices.words, icon: MeetingHistoryActions.icon))
            .windowLook()
            .frame(width: 510, height: 360, alignment: .top)
            .scaleEffect(0.68, anchor: .top)
            .frame(width: 347, height: 245, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: PDRadius.card))
    }
}
