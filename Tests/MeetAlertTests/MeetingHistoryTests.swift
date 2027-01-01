import AppKit
import PadinaDesignSystem
import SwiftUI
import XCTest
@testable import MeetAlert

@MainActor
final class MeetingHistoryTests: XCTestCase {
    private var directory: URL!
    private let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MEETALERT_TEST"] == "1", "Run with the isolated MeetAlert test harness")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("meetalert-history-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func store(_ state: Store.Persisted = Store.Persisted()) -> Store {
        let store = Store(configDir: directory, persisted: state)
        store.presentPanelForTesting = { _ in }
        store.newEvents.free = { false }
        return store
    }

    private func meeting(_ id: String = "private-identifier", start: TimeInterval = -60, end: TimeInterval = 1800,
                         recurring: Bool = false, video: Bool = true) -> Store.Meeting {
        let start = now.addingTimeInterval(start)
        return Store.Meeting(key: "\(id)|\(MeetingNotices.seconds(start))", title: "Design review", start: start,
            end: now.addingTimeInterval(end), hasPhysicalLocation: false,
            joinURL: video ? URL(string: "https://meet.google.com/LINK_MARKER") : nil,
            seriesId: recurring ? id : nil, calendarTitle: "CALENDAR_MARKER", calendarColor: nil)
    }

    private func open(_ meeting: Store.Meeting, _ store: Store, offset: Int = 0, at date: Date? = nil, returning: Bool = false) -> String {
        let key = "\(meeting.key)@\(offset)"
        XCTAssertTrue(store.preparePanel(meeting, alertKey: key, resumingSnooze: returning))
        store.recordMeetingShown(meeting, returning: returning, at: date ?? now)
        return key
    }

    private func entry(_ store: Store, _ id: UUID) throws -> NoticeEntry {
        try XCTUnwrap(store.history.loadNow().entries.first { $0.id == id })
    }

    func testMeetingEndAndSnoozeReasons() throws {
        struct Case {
            let name: String
            let start: TimeInterval
            let run: (Store, Store.Meeting, String) -> Void
            let what: NoticeStep.What
            let who: NoticeStep.Who
            let code: String?
            let words: String?
        }
        let cases: [Case] = [
            .init(name: "Mac join", start: -10, run: { $0.ack($2, joined: true, meeting: $1) }, what: .acted, who: .you, code: "joined", words: "You joined on Google Meet"),
            .init(name: "Next Up join", start: -10, run: { store, m, _ in store.join(m) }, what: .acted, who: .you, code: "joined", words: "You joined on Google Meet"),
            .init(name: "Dismiss", start: -10, run: { store, _, key in store.ack(key) }, what: .dismissed, who: .you, code: nil, words: "You dismissed it"),
            .init(name: "Link dismiss", start: -10, run: { store, _, key in store.ack(key, origin: .link) }, what: .dismissed, who: .elsewhere, code: nil, words: "Dismissed from a link"),
            .init(name: "Phone dismiss", start: -10, run: { store, _, key in store.ack(key, onMac: false, origin: .phone) }, what: .dismissed, who: .phone, code: nil, words: "Dismissed on your phone"),
            .init(name: "Snooze 1", start: 600, run: { $0.snooze($1, alertKey: $2, minutes: 1) }, what: .snoozed, who: .you, code: "minutes1", words: "You snoozed it for 1 minute"),
            .init(name: "Snooze 5", start: 600, run: { $0.snooze($1, alertKey: $2, minutes: 5) }, what: .snoozed, who: .you, code: "minutes5", words: "You snoozed it for 5 minutes"),
            .init(name: "Snooze phone", start: 600, run: { $0.snooze($1, alertKey: $2, minutes: 5, onMac: false, origin: .phone) }, what: .snoozed, who: .phone, code: "minutes5", words: "Snoozed on your phone for 5 minutes"),
            .init(name: "Snooze link", start: 600, run: { $0.snooze($1, alertKey: $2, minutes: 5, origin: .link) }, what: .snoozed, who: .elsewhere, code: "minutes5", words: "Snoozed from a link for 5 minutes"),
            .init(name: "Snooze until start", start: 600, run: { $0.snoozeUntilStart($1, alertKey: $2) }, what: .snoozed, who: .you, code: nil, words: nil),
            .init(name: "Until start already passed", start: -10, run: { $0.snoozeUntilStart($1, alertKey: $2) }, what: .dismissed, who: .you, code: nil, words: "You dismissed it"),
            .init(name: "Ignore this time", start: 600, run: { store, meeting, _ in store.ignoreOccurrence(meeting) }, what: .dismissed, who: .you, code: "ignored", words: "You ignored it"),
            .init(name: "Ignore series", start: 600, run: { store, meeting, _ in store.ignoreSeries(meeting) }, what: .dismissed, who: .you, code: "ignoredSeries", words: "You ignored every one of this series"),
        ]
        let store = store()
        for row in cases {
            let m = meeting(row.name, start: row.start, recurring: row.name == "Ignore series")
            let key = open(m, store)
            row.run(store, m, key)
            let last = try XCTUnwrap(entry(store, MeetingNotices.id(m.key)).steps.last, row.name)
            XCTAssertEqual(last.what, row.what, row.name)
            XCTAssertEqual(last.who, row.who, row.name)
            XCTAssertEqual(last.code, row.code, row.name)
            if let words = row.words { XCTAssertEqual(NoticeWords.sentence(last, words: MeetingNotices.words), words, row.name) }
            XCTAssertTrue(store.showingAlerts.isEmpty, row.name)
            if row.what == .snoozed {
                let saved = try XCTUnwrap(store.snoozedUntilDate(for: m.key))
                XCTAssertEqual(try XCTUnwrap(last.until).timeIntervalSince(saved), 0, accuracy: 0.002)
            }
        }
        let noLink = meeting("no-link", video: false)
        store.ack(open(noLink, store), joined: true, meeting: noLink)
        let joined = try XCTUnwrap(entry(store, MeetingNotices.id(noLink.key)).steps.last)
        XCTAssertEqual(MeetingNotices.words(joined), "You joined")
    }

    func testDismissAllRecordsEveryDrawnMeeting() throws {
        let store = store()
        let meetings = [meeting("first"), meeting("second"), meeting("third")]
        let rows = meetings.map { m in
            let key = open(m, store)
            return PopupRow(id: key, dismiss: { store.ack(key) })
        }
        PopupBlockView<EmptyView>.dismissAll(rows)
        XCTAssertTrue(store.showingAlerts.isEmpty)
        for m in meetings {
            XCTAssertEqual(try entry(store, MeetingNotices.id(m.key)).steps.map(\.what), [.shown, .dismissed])
        }
    }

    func testTwoOffsetsAndSnoozeWithAnEarlierPhoneToken() throws {
        let store = store()
        store.config.alertMinutesBefore = [10, 0]
        let m = meeting(start: 600)
        var drawTime = now
        store.presentPanelForTesting = { [weak store] key in
            store?.recordMeetingShown(m, returning: key.hasSuffix("@10") && drawTime > self.now, at: drawTime)
        }
        store.processAlerts(m, now: drawTime)
        let early = try XCTUnwrap(store.showingAlerts.first?.key)
        store.snooze(m, alertKey: early, minutes: 1)
        drawTime = try XCTUnwrap(store.snoozedUntilDate(for: m.key))
        store.processAlerts(m, now: drawTime)
        drawTime = m.start
        store.processAlerts(m, now: drawTime)
        let current = try XCTUnwrap(store.showingAlerts.first?.key)
        XCTAssertNotEqual(early, current)
        let reply = Data("{\"message\":\"meetack \(Store.hashToken(early))\"}".utf8)
        XCTAssertEqual(Ntfy.ackOutcome(in: reply, tokens: store.occurrenceTokens(m)), .acked)
        store.ack(current, onMac: false, origin: .phone)
        let steps = try entry(store, MeetingNotices.id(m.key)).steps
        XCTAssertEqual(steps.map(\.what), [.shown, .snoozed, .shownAgain, .shownAgain, .dismissed])
        XCTAssertEqual(steps.map(\.code), ["in10", "minutes1", "back", "now", nil])
        XCTAssertEqual(steps.last?.who, .phone)
    }

    func testHeadsUpDismissalKeepsStartAlertAndTimeoutUsesHandling() throws {
        for (name, answered, afterStart) in [("unanswered", false, false), ("heads-up", true, false), ("after start", false, true)] {
            let store = store()
            store.config.alertMinutesBefore = [0]
            store.config.headsUpMinutes = answered ? 10 : nil
            if afterStart { store.config.autoDismiss = .afterStart }
            let m = meeting(name, start: 600, end: 2400)
            var date = now
            store.presentPanelForTesting = { [weak store] _ in store?.recordMeetingShown(m, returning: false, at: date) }
            if answered {
                store.processAlerts(m, now: date)
                store.ack(try XCTUnwrap(store.showingAlerts.first?.key))
            }
            date = m.start
            store.processAlerts(m, now: date)
            XCTAssertEqual(store.showingAlerts.map(\.key), ["\(m.key)@0"])
            store.dismissExpiredAlerts(meetings: [m], now: try XCTUnwrap(store.config.autoDismissDate(for: m)))
            let notice = try entry(store, MeetingNotices.id(m.key))
            XCTAssertEqual(notice.steps.map(\.what), answered ? [.shown, .dismissed, .shownAgain, .timedOut] : [.shown, .timedOut])
            XCTAssertEqual(notice.outcome(showing: false), answered ? .quiet : .missed)
            XCTAssertTrue(store.showingAlerts.isEmpty)
        }
    }

    func testEndOfADismissedMeetingAddsNothing() throws {
        let store = store()
        store.config.alertMinutesBefore = [10]
        let m = meeting(start: 600, end: 2400)
        store.presentPanelForTesting = { [weak store] _ in store?.recordMeetingShown(m, returning: false, at: self.now) }
        store.processAlerts(m, now: now)
        store.ack(try XCTUnwrap(store.showingAlerts.first?.key))
        store.dismissExpiredAlerts(meetings: [m], now: m.end)
        XCTAssertEqual(try entry(store, MeetingNotices.id(m.key)).steps.map(\.what), [.shown, .dismissed])
    }

    func testAnEndedEventIsNotGone() throws {
        let store = store()
        let source = newEvent("ended")
        discover(store, [source])
        let item = try XCTUnwrap(store.newEvents.items.first)
        store.newEvents.recordDrawn([item], inGroup: false, at: now)
        store.newEvents.choose(item.id, .alert)
        scan(store, [], at: source.end.addingTimeInterval(60))
        XCTAssertEqual(try entry(store, MeetingNotices.eventID(item.id)).steps.map(\.what), [.shown, .acted])
    }

    func testAnOldQuestionNeverAnswersWhatIsOnlyWaitingNow() throws {
        let before = store()
        let source = newEvent("again")
        discover(before, [source])
        before.newEvents.recordDrawn(before.newEvents.items, inGroup: false, at: now)
        let notice = try entry(before, MeetingNotices.eventID(source.id))
        let later = store()  // a new run: the same event is asked again and its row is not on screen yet
        discover(later, [source])
        let item = try XCTUnwrap(later.newEvents.items.first)
        XCTAssertTrue(MeetingHistoryActions.event(notice, store: later, at: now).buttons.isEmpty)
        later.newEvents.recordDrawn([item], inGroup: false, at: now)
        let app = NoticeHistoryApp(live: { MeetingHistoryActions.event($0, store: later, at: self.now) })
        XCTAssertEqual(app.live(notice).buttons.map(\.id), ["ask.alert", "ask.ignore", "ask.snooze", "ask.close"])

        var renamed = source
        renamed.title = "Client call"
        scan(later, [renamed], at: now.addingTimeInterval(1))
        XCTAssertTrue(app.live(notice).buttons.isEmpty)
        scan(later, [source], at: now.addingTimeInterval(2))
        later.newEvents.choose(item.id, .alert)
        XCTAssertFalse(app.invoke("ask.ignore", for: notice))  // drawn before the answer, clicked after it
        XCTAssertEqual(later.newEvents.log.decisions.first?.action, .alert)
        XCTAssertEqual(app.live(notice).buttons.map(\.id), ["decided.ignore"])
    }

    func testASeriesThatBecameAnotherOneHasNoButtons() async throws {
        let store = store(), events = store.newEvents
        store.config.agentDecides = true
        events.findTool = { _ in "/fake/claude" }
        events.decide = { list, _, _ in
            AgentResult(answers: [list[0].id: AgentAnswer(verdict: .ignore, reason: "")], overPlanUntil: nil)
        }
        let source = newEvent("series", repeating: true)
        discover(store, [source])
        for _ in 0..<100 where events.items.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let item = try XCTUnwrap(events.items.first)
        events.recordDrawn([item], inGroup: false, at: now)
        let notice = try entry(store, MeetingNotices.eventID(item.id))
        func ids() -> [String] { MeetingHistoryActions.event(notice, store: store, at: now).buttons.map(\.id) }
        XCTAssertEqual(ids(), ["told.alert", "told.snooze", "told.close"])
        events.snooze(item.id, seconds: 900, now: now)
        var past = source, moved = source  // what was stays in the scan
        past.start.addTimeInterval(-7 * 86400)
        past.end.addTimeInterval(-7 * 86400)
        moved.start.addTimeInterval(3600)
        moved.end.addTimeInterval(3600)
        moved.guests += 4
        scan(store, [past, moved], at: now.addingTimeInterval(1))
        XCTAssertEqual(ids(), [])
    }

    func testUntickedCalendarIsNotGoneAndAFilterSaysSo() throws {
        var filtered = newEvent("filtered")
        let filtering = self.store()
        discover(filtering, [filtered])
        filtering.newEvents.recordDrawn(filtering.newEvents.items, inGroup: false, at: now)
        filtered.isFiltered = true
        scan(filtering, [filtered], at: now.addingTimeInterval(1))
        XCTAssertTrue(filtering.newEvents.items.isEmpty)
        XCTAssertEqual(try entry(filtering, MeetingNotices.eventID(filtered.id)).steps.last?.code, "filtered")

        let store = store()
        var first = newEvent("first")
        first.title = "Review"
        discover(store, [first])
        store.newEvents.recordDrawn(store.newEvents.items, inGroup: true, at: now)
        store.newEvents.choose(first.id, .alert)
        store.newEvents.scanned([], calendars: ["other"], horizon: now.addingTimeInterval(365 * 86400), now: now)
        XCTAssertEqual(try entry(store, MeetingNotices.eventID(first.id)).steps.last?.what, .acted)
    }

    func testASnoozeLostInSleepIsMissedOnce() throws {
        let m = meeting(start: -7200, end: -5400), here = meeting("here", start: -60)
        var state = Store.Persisted()
        state.snoozedUntil = ["\(m.key)@0": now.addingTimeInterval(-6900), "\(here.key)@0": now.addingTimeInterval(-10)]
        for run in 0..<2 {  // the saved snooze outlives a restart
            let store = store(state)
            store.historyCalendar = [here]
            if run == 0 {
                for meeting in [m, here] {
                    store.recordMeetingShown(meeting, returning: false, at: now.addingTimeInterval(-7200))
                    store.history.step(MeetingNotices.id(meeting.key), MeetingNotices.snooze(.mac, minutes: 5, at: now.addingTimeInterval(-7100), until: now.addingTimeInterval(-6900)))
                }
            }
            // Not over yet: it may still come back. Then once, however often it looks.
            for date in [m.end.addingTimeInterval(-700), now, now.addingTimeInterval(700)] {
                store.recordLostSnoozes(at: date)
                store.history.flush()
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                store.history.flush()
            }
            XCTAssertEqual(try entry(store, MeetingNotices.id(m.key)).steps.map(\.what), [.shown, .snoozed, .timedOut])
            XCTAssertEqual(try entry(store, MeetingNotices.id(here.key)).steps.map(\.what), [.shown, .snoozed])
        }
    }

    func testDisplayBoundaryQuitAndLateActions() throws {
        var state = Store.Persisted()
        let hidden = meeting("no display", start: 0), shown = meeting("shown", start: 0)
        let snoozed = meeting("snoozed", start: 0), previous = meeting("before alert", start: 0)
        state.snoozedUntil["\(snoozed.key)@0"] = now.addingTimeInterval(30)
        let store = store(state)
        store.join(previous)
        XCTAssertTrue(store.preparePanel(hidden, alertKey: "\(hidden.key)@0", resumingSnooze: false))
        store.waitingPhoneSteps[hidden.key] = []
        store.recordPhoneResult(hidden, success: true, repeatPush: false, topicSet: true, test: false,
                                at: now.addingTimeInterval(-30))
        XCTAssertTrue(store.history.loadNow().entries.isEmpty)
        store.recordMeetingShown(hidden, returning: false, at: now)  // a display came back
        store.recordMeetingShown(shown, returning: false, at: now)
        store.recordMeetingShown(snoozed, returning: false, at: now)
        store.recordPhoneResult(shown, success: true, repeatPush: false, topicSet: true, test: false)
        store.recordPhoneResult(shown, success: false, repeatPush: true, topicSet: true, test: false)
        store.recordPhoneResult(shown, success: true, repeatPush: true, topicSet: false, test: false)
        store.recordPhoneResult(shown, success: true, repeatPush: false, topicSet: true, test: true)
        store.startHistory(at: now)
        store.startHistory(at: now)
        XCTAssertEqual(try entry(store, MeetingNotices.id(shown.key)).steps.map(\.what), [.shown, .phoneSent, .phoneFailed, .interrupted])
        XCTAssertEqual(try entry(store, MeetingNotices.id(snoozed.key)).steps.map(\.what), [.shown])
        XCTAssertEqual(try entry(store, MeetingNotices.id(hidden.key)).steps.map(\.what), [.phoneSent, .shown, .interrupted])
        let codes: [(TimeInterval, Bool, String)] = [(600, false, "in10"), (0, false, "now"), (-65, false, "started"), (-65, true, "back")]
        for (seconds, returning, code) in codes {
            XCTAssertEqual(MeetingNotices.shownCode(start: now.addingTimeInterval(seconds), at: now, returning: returning), code)
        }
    }

    func testLiveMeetingsAreExactAcrossCalendarsAndTimeChanges() throws {
        let store = store()
        store.config.alertMinutesBefore = [-30]
        let m = meeting("same-title-a", start: -1800, end: 0, recurring: true)
        let twin = meeting("same-title-b", start: -1800, end: 0)
        store.historyCalendar = [m, twin]
        store.recordMeetingShown(m, returning: false, at: m.start)
        let old = try entry(store, MeetingNotices.id(m.key))
        let before = now.addingTimeInterval(-60), after = now.addingTimeInterval(60)
        func live(_ at: Date) -> NoticeLive { MeetingHistoryActions.meeting(old, store: store, at: at) }
        XCTAssertEqual(live(before).buttons.map(\.id), ["join", "ignore"])
        XCTAssertTrue(live(after).buttons.isEmpty)
        XCTAssertEqual(live(after).why, "The meeting ended at \(NoticeWords.time(m.end)).")
        store.historyCalendar = [twin]
        XCTAssertEqual(live(before).why, "MeetAlert no longer finds it at this time.")
        XCTAssertTrue(live(before).buttons.isEmpty)
        store.historyCalendar = [meeting("same-title-a", start: -1800, end: 900), twin]
        XCTAssertEqual(live(before).why, "It has another time now.")
        store.calendarAccessDenied = true
        XCTAssertNil(live(before).why)
        XCTAssertTrue(live(before).buttons.isEmpty)
        store.calendarAccessDenied = false

        let oneOff = meeting("moved-one-off", start: 1800, end: 3600)
        let notice = MeetingNotices.entry(oneOff)
        store.historyCalendar = [oneOff]
        var clock = before
        let app = NoticeHistoryApp(live: { MeetingHistoryActions.meeting($0, store: store, at: clock) })
        XCTAssertEqual(app.live(notice).buttons.first?.id, "join")
        store.historyCalendar = [meeting("moved-one-off", start: 2000, end: 3800), twin]
        XCTAssertEqual(app.live(notice).why, "It has another time now.")
        XCTAssertFalse(app.invoke("join", for: notice))
        clock = oneOff.end
        store.historyCalendar = [oneOff]
        XCTAssertFalse(app.invoke("join", for: notice))
    }

    func testSnoozedDismissAndIgnoreAndDismissedJoin() throws {
        let store = store()
        let m = meeting("snoozed", start: 600, recurring: true)
        let key = open(m, store)
        store.snooze(m, alertKey: key, minutes: 5)
        let entry = try entry(store, MeetingNotices.id(m.key))
        store.historyCalendar = [m]
        let app = NoticeHistoryApp(live: { MeetingHistoryActions.meeting($0, store: store, at: self.now) })
        XCTAssertEqual(app.live(entry).buttons.map(\.title), ["Join Google Meet", "Dismiss", "Ignore Series"])
        XCTAssertTrue(app.invoke("ignore", for: entry))
        XCTAssertNil(store.snoozedUntilDate(for: m.key))
        store.historyCalendar = [m]
        XCTAssertEqual(app.live(entry).why, "You ignored it.")
        XCTAssertTrue(app.live(entry).buttons.isEmpty)
        let other = meeting("dismissed", start: 600)
        store.ack(open(other, store))
        store.historyCalendar = [other]
        XCTAssertEqual(app.live(MeetingNotices.entry(other)).buttons.map(\.id), ["join"])
    }

    func testDisplaySelectionExcludesPreviewAndDoesNotRedrawOnLayoutChanges() {
        let rows = (0..<6).map { PopupRow(id: "key-\($0)") }
        XCTAssertTrue(AlertPanel.drawnKeys(nil, rows: rows).isEmpty)
        XCTAssertTrue(AlertPanel.drawnKeys(.single("preview"), rows: rows).isEmpty)
        XCTAssertEqual(AlertPanel.drawnKeys(.single("key-0"), rows: []), ["key-0"])
        XCTAssertEqual(AlertPanel.drawnKeys(.block, rows: rows), Set(rows.map(\.id)))  // also the ones behind "+1 more"
        XCTAssertEqual(AlertPanel.drawnKeys(.single("key-0"), rows: rows), ["key-0"])
    }

    func testSharedButtonsByLayout() {
        let none = {}
        let m = meeting(start: 600, recurring: true)
        let actions = RowActions(onJoin: none, onSnooze1: none, onSnooze5: none, onSnoozeStart: none, onIgnore: none, onDismiss: none)
        let single = MeetingAlertButtons.make(m, actions: actions, shortJoin: false, group: false, now: now)
        XCTAssertEqual(single.expanded(group: false).map(\.title), ["Join Google Meet", "Snooze 5 Min", "Dismiss", "Ignore Series", "More"])
        XCTAssertEqual(single.more.menu?.map(\.id), ["join", "snooze1", "snoozeStart"])
        XCTAssertEqual(single.collapsedMenu.map(\.id), ["snooze5", "snooze1", "snoozeStart", "dismiss", "ignore"])
        let group = MeetingAlertButtons.make(m, actions: actions, shortJoin: true, group: true, now: m.start)
        XCTAssertEqual(group.expanded(group: true).map(\.title), ["Join", "Dismiss", "Snooze 5 Min", "Ignore Series", "More"])
        XCTAssertEqual(group.dismiss.symbol, "xmark")
        XCTAssertEqual(group.more.menu?.map(\.id), ["join", "snooze1"])
    }

    private func scan(_ store: Store, _ events: [ScannedEvent], at date: Date) {
        store.newEvents.scanned(events, calendars: ["id-cal"], horizon: date.addingTimeInterval(365 * 86400), now: date)
    }

    private func newEvent(_ id: String = "private-event", repeating: Bool = false) -> ScannedEvent {
        ScannedEvent(externalId: id, localId: id, title: "Planning", start: now.addingTimeInterval(2 * 86400),
                     end: now.addingTimeInterval(2 * 86400 + 1800), calendarId: "id-cal", calendarTitle: "CALENDAR_MARKER", isRepeating: repeating)
    }

    private func discover(_ store: Store, _ list: [ScannedEvent]) {
        store.config.askAboutNewEvents = true
        scan(store, [], at: now.addingTimeInterval(-3600))
        scan(store, list, at: now.addingTimeInterval(-30))
        store.newEvents.step(now: now)
    }

    func testEventAnswersCloseTimeoutSnoozeReturnAndGone() throws {
        let store = store()
        let events = store.newEvents
        let sources = (0..<6).map { newEvent("question-\($0)") }
        discover(store, sources)
        let items = events.items
        XCTAssertEqual(items.count, 6)
        XCTAssertTrue(store.history.loadNow().entries.isEmpty)
        events.recordDrawn(Array(items.prefix(5)), inGroup: true, at: now)
        events.recordDrawn([items[5]], inGroup: false, at: now)  // switching pages does not reopen a row
        events.recordDrawn(Array(items.prefix(5)), inGroup: true, at: now)
        events.recordDrawn([items[0]], inGroup: false, at: now)  // same item switches from group to single
        XCTAssertTrue(store.history.loadNow().entries.allSatisfy { $0.steps.count == 1 })
        events.historyPanelHidden()
        events.recordDrawn([items[0]], inGroup: false, at: now)
        events.choose(items[0].id, .alert)
        events.choose(items[1].id, .ignore)
        events.close([items[2].id], at: now)
        events.close([items[3].id], timedOut: true, at: now)
        events.snooze(items[4].id, seconds: 900, now: now)
        events.recordDrawn([items[4]], inGroup: false, at: now.addingTimeInterval(900))
        scan(store, sources.filter { $0.id != items[5].id }, at: now.addingTimeInterval(60))
        let expected: [[NoticeStep.What]] = [
            [.shown, .shownAgain, .acted], [.shown, .acted], [.shown, .closed],
            [.shown, .timedOut], [.shown, .snoozed, .shownAgain], [.shown, .resolved]
        ]
        for (item, steps) in zip(items, expected) {
            XCTAssertEqual(try entry(store, MeetingNotices.eventID(item.id)).steps.map(\.what), steps)
        }
        XCTAssertEqual(try entry(store, MeetingNotices.eventID(items[3].id)).outcome(showing: false), .missed)
    }

    func testAgentDecisionAndOverrideAndPrivacy() async throws {
        let store = store(), events = store.newEvents
        let source = newEvent("EVENT_MARKER", repeating: true)
        store.config.agentDecides = true
        events.findTool = { _ in "/fake/claude" }
        events.decide = { list, _, _ in
            AgentResult(answers: [list[0].id: AgentAnswer(verdict: .ignore, reason: "REASON_MARKER")], overPlanUntil: nil)
        }
        discover(store, [source])
        for _ in 0..<100 where events.items.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let item = try XCTUnwrap(events.items.first)
        XCTAssertTrue(store.history.loadNow().entries.isEmpty)
        events.recordDrawn([item], inGroup: false)
        let id = MeetingNotices.eventID(item.id)
        let notice = try entry(store, id)
        XCTAssertEqual(notice.steps.map(\.what), [.agentMark, .shown])
        XCTAssertEqual(notice.steps.first?.name, "Claude")
        XCTAssertEqual(notice.steps.last?.code, "willIgnore")
        XCTAssertEqual(notice.steps.first.flatMap(MeetingNotices.words), "Claude chose Ignore")
        let app = NoticeHistoryApp(live: { MeetingHistoryActions.event($0, store: store, at: self.now) })
        XCTAssertEqual(app.live(notice).buttons.map(\.title), ["Alert Instead", "Snooze", "Close"])
        events.close([item.id], timedOut: true)
        XCTAssertEqual(try entry(store, id).steps.last?.what, .closed)
        XCTAssertEqual(try entry(store, id).steps.last?.who, .app)
        XCTAssertEqual(app.live(notice).buttons.map(\.title), ["Alert Instead for the Whole Series"])
        XCTAssertTrue(app.invoke("decided.alert", for: notice))
        XCTAssertEqual(try entry(store, id).steps.last?.code, "alert")
        var moved = source
        moved.start.addTimeInterval(1800)
        moved.end.addTimeInterval(1800)
        scan(store, [moved], at: now.addingTimeInterval(90))
        XCTAssertTrue(app.live(notice).buttons.isEmpty)
        XCTAssertFalse(app.invoke("decided.ignore", for: notice))

        let location = "PLACE_MARKER", notes = "NOTES_MARKER https://meet.google.com/LINK_MARKER?note=NOTES_MARKER"
        let calendarEvent = Store.Meeting(key: "private-identifier|\(MeetingNotices.seconds(now))", title: "Standup", start: now,
            end: now.addingTimeInterval(1800), hasPhysicalLocation: Store.hasPhysicalLocation(location),
            joinURL: Store.extractJoinURL(url: nil, location: location, notes: notes),
            seriesId: nil, calendarTitle: "CALENDAR_MARKER", calendarColor: nil)
        XCTAssertEqual(calendarEvent.joinURL?.query, "note=NOTES_MARKER")
        store.config.ntfyTopic = "TOPIC_MARKER"
        let encoding = MeetingNotices.entry(calendarEvent)
        store.recordMeetingShown(calendarEvent, returning: false, at: now)
        store.recordPhoneResult(calendarEvent, success: false, repeatPush: true, topicSet: true, test: false)
        store.history.flush()
        let content = try String(contentsOf: directory.appendingPathComponent("notices.jsonl"), encoding: .utf8)
        for marker in ["LINK_MARKER", "PLACE_MARKER", "NOTES_MARKER", "CALENDAR_MARKER", "REASON_MARKER",
                       "TOPIC_MARKER", "EVENT_MARKER", "private-identifier"] {
            XCTAssertFalse(content.contains(marker), marker)
        }
        XCTAssertEqual(Set(encoding.refs.keys), ["start", "end"])
        XCTAssertFalse(store.usageSettings().keys.contains("historyDays"))
    }

    func testAgentWillAlertAndWaitingButtons() async throws {
        let store = store(), events = store.newEvents
        store.config.agentDecides = true
        store.config.agentTool = .codex
        events.findTool = { _ in "/fake/codex" }
        events.decide = { list, _, _ in
            AgentResult(answers: [list[0].id: AgentAnswer(verdict: .alert, reason: "REASON_MARKER")], overPlanUntil: nil)
        }
        discover(store, [newEvent("codex")])
        for _ in 0..<100 where events.items.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let item = try XCTUnwrap(events.items.first)
        events.recordDrawn([item], inGroup: true)
        let notice = try entry(store, MeetingNotices.eventID(item.id))
        XCTAssertEqual(notice.steps.map(\.code), ["alert", "willAlert"])
        XCTAssertEqual(notice.steps.first.flatMap(MeetingNotices.words), "Codex chose Alert")
        let live = MeetingHistoryActions.event(notice, store: store, at: now)
        XCTAssertEqual(live.buttons.map(\.title), ["Ignore Instead", "Snooze", "Close"])
        XCTAssertTrue(live.showing)
        XCTAssertEqual(live.buttons[1].menu?.map(\.title), ["15 minutes", "1 hour", "4 hours"])
        XCTAssertTrue(MeetingHistoryActions.event(notice, store: store, at: item.event.start).buttons.isEmpty)
    }

    func testRetentionAndFeedFollowWritesAndClear() async throws {
        let store = store()
        let old = meeting("old"), current = meeting("current")
        store.recordMeetingShown(old, returning: false, at: now.addingTimeInterval(-4 * 86400))
        store.recordMeetingShown(current, returning: false, at: now)
        let feed = store.historyFeed
        func waitForCount(_ count: Int) async throws {
            for _ in 0..<100 where feed.loading || feed.loaded.entries.count != count {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(feed.loaded.entries.count, count)
        }
        try await waitForCount(2)
        XCTAssertEqual(store.countOlderHistory(days: 3, at: now), 1)
        XCTAssertNil(store.setHistoryDays(3, at: now))
        try await waitForCount(1)
        XCTAssertEqual(feed.loaded.entries.first?.id, MeetingNotices.id(current.key))
        let saved = try Data(contentsOf: directory.appendingPathComponent("config.json"))
        XCTAssertEqual(try JSONDecoder().decode(Store.Config.self, from: saved).historyDays, 3)
        await feed.clear()
        store.join(current)
        try await waitForCount(0)
        XCTAssertTrue(store.history.loadNow().entries.isEmpty)
    }

    func testUpdateOffersAndConfigAndUnwritableHistory() throws {
        for (json, days) in [("{}", 7), ("{\"historyDays\": 21}", 21), ("{\"historyDays\": \"bad\"}", 7),
                             ("{\"historyDays\": 0}", 1), ("{\"historyDays\": 999}", 365)] {
            let decoded = try JSONDecoder().decode(Store.Config.self, from: Data(json.utf8))
            XCTAssertEqual(decoded.historyDays, days)
            let encoded = try JSONEncoder().encode(decoded)
            XCTAssertEqual(try JSONDecoder().decode(Store.Config.self, from: encoded).historyDays, days)
        }
        let store = store()
        store.recordUpdateNotice("3.1", event: .shown, at: now)
        store.recordUpdateNotice("3.1", event: .later(until: now.addingTimeInterval(1800)), at: now)
        store.recordUpdateNotice("3.1", event: .shown, at: now)
        store.recordUpdateNotice("3.1", event: .closed, at: now)
        store.recordUpdateNotice("3.1", event: .openedWhatsNew, at: now)
        let notice = try entry(store, NoticeHistory.id(from: "update@3.1"))
        XCTAssertEqual(notice.steps.map(\.what), [.shown, .snoozed, .shownAgain, .closed, .acted])
        var offered = "3.1", calls = 0
        let app = NoticeHistoryApp(live: { MeetingHistoryActions.update($0, offered: offered, canOpen: true, open: { calls += 1 }) })
        XCTAssertTrue(app.invoke("whatsNew", for: notice))
        offered = "3.2"
        XCTAssertFalse(app.invoke("whatsNew", for: notice))
        XCTAssertEqual(calls, 1)

        let blocked = directory.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        let unwritable = Store(configDir: blocked)
        let m = meeting()
        let key = open(m, unwritable)
        unwritable.ack(key)
        XCTAssertTrue(unwritable.showingAlerts.isEmpty)
        XCTAssertNotNil(unwritable.history.loadNow().problem)
    }

    func testRenderHistory() async throws {
        guard let path = ProcessInfo.processInfo.environment["RENDER_HISTORY"] else {
            throw XCTSkip("Set RENDER_HISTORY to render the history page")
        }
        XCTAssertTrue(path.hasPrefix("/"))
        let pictures = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        let store = store()
        let finished = meeting("finished", start: -2500, end: -700)
        let missed = meeting("missed", start: -4400, end: -2600, video: false)
        let snoozed = meeting("snoozed", start: 480, end: 2300, recurring: true)
        for (m, title) in [(finished, "Design review"), (missed, "Studio walkthrough"), (snoozed, "Launch checklist")] {
            var entry = MeetingNotices.entry(m)
            entry.title = title
            entry.steps = [NoticeStep(at: m.start.addingTimeInterval(-600), what: .shown, who: .app, code: "in10")]
            if m.key == finished.key {
                entry.steps.append(NoticeStep(at: m.start, what: .acted, who: .you, code: "joined", name: "Google Meet"))
            } else if m.key == missed.key {
                entry.steps.append(NoticeStep(at: m.end, what: .timedOut, who: .app))
            }
            store.history.begin(entry)
        }
        let key = "\(snoozed.key)@10"
        store.snooze(snoozed, alertKey: key, minutes: 5)
        store.historyCalendar = [finished, missed, snoozed]
        var decided = NoticeEntry(id: MeetingNotices.eventID("art"), kind: "newEvent", title: "New event: Focus time",
                                  place: "Tomorrow, 14:00", steps: [
            NoticeStep(at: now.addingTimeInterval(-3600), what: .shown, who: .app, code: "willIgnore"),
            NoticeStep(at: now.addingTimeInterval(-3599), what: .agentMark, who: .agent, code: "ignore", name: "Claude")
        ])
        decided.refs = MeetingNotices.times(now.addingTimeInterval(86_400), now.addingTimeInterval(88_200))
        store.history.begin(decided)
        let empty = Store(configDir: directory.appendingPathComponent("empty"))
        var snoozedState = Store.Persisted()
        snoozedState.snoozedUntil[key] = now.addingTimeInterval(300)
        let live = Store(configDir: directory.appendingPathComponent("live"), persisted: snoozedState)
        live.historyCalendar = [snoozed]
        live.history.begin(try entry(store, MeetingNotices.id(snoozed.key)))
        let guide = HistoryGuidePicture.feed
        let tour = try XCTUnwrap(GuideApp.tour.first { $0.id == "notification-history" })
        let news = try XCTUnwrap(GuideApp.news.first { $0.id == "notification-history" })
        for feed in [store.historyFeed, empty.historyFeed, live.historyFeed, guide] {
            for _ in 0..<100 where feed.loading { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertFalse(feed.loading)
        }
        for dark in [false, true] {
            store.historyFeed.openID = MeetingNotices.id(finished.key)
            try render(MeetingHistoryPage(store: store).windowLook(), in: pictures, name: "history", dark: dark)
            live.historyFeed.openID = MeetingNotices.id(snoozed.key)
            try render(MeetingHistoryPage(store: live).windowLook(), in: pictures, name: "live-buttons", dark: dark)
            try render(MeetingHistoryPage(store: empty).windowLook(), in: pictures, name: "empty", dark: dark)
            try render(PDPane { HistorySettingsGroup(store: store, exampleQuestion: .init(days: 3, count: 2)) }.windowLook(),
                       in: pictures, name: "retention", dark: dark, size: CGSize(width: 610, height: 225))
            let size = CGSize(width: 560, height: 520)
            try render(GuideView(model: GuideModel(pages: [tour]), close: {}), in: pictures, name: "guide-history", dark: dark, size: size)
            try render(GuideView(model: GuideModel(pages: [news], isNews: true), close: {}), in: pictures, name: "whats-new-history", dark: dark, size: size)
        }
    }

    private func render(_ view: some View, in path: URL, name: String, dark: Bool, size: CGSize = CGSize(width: 510, height: 680)) throws {
        let window = NoticeHistoryWindow(view)
        defer { window.close() }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.setContentSize(size)
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(
            to: path.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }
}
