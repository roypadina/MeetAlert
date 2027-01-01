import Foundation
import Observation

/// New events in the calendar: asks the user about each one, or lets their own agent tool decide and says what it decided.
/// Silence never silences: only a click on Ignore does, or an agent's plain "ignore" that was on screen. No answer, a failure, a doubt,
/// a decision nobody saw or an event about to start = it alerts as always.
@MainActor @Observable final class NewEvents {
    /// Something to show: a question, or a decision to tell.
    struct Item: Identifiable, Equatable {
        enum Kind: Equatable { case ask(note: String), told(EventDecision.Action, reason: String) }
        var event: NewEvent
        var kind: Kind
        var agent: String? = nil  // who decided, for the history; not known any more after a restart
        var id: String { event.id }
        var isAsk: Bool { if case .ask = kind { true } else { false } }
    }

    private struct Pending { var event: NewEvent; var since: Date }

    static let recentCount = 10
    /// An event must look the same this long before anyone is asked: the calendar saves "New Event" before its title is typed,
    /// and a sync brings its events in one by one. A sync that never rests is cut off at `longestWait`.
    static let settle: TimeInterval = 20, longestWait: TimeInterval = 180

    private(set) var log = NewEventLog() { didSet { if log != oldValue { save() } } }
    /// The disk said no: tried again with every tick, also while the setting is off.
    private(set) var unsaved = false
    /// Oldest first.
    private(set) var items: [Item] = []
    /// Why the agent did not decide last time. nil: it did, or was never asked.
    private(set) var problem: AgentProblem?
    /// What stands in the tool's way before anything was asked: Settings looks when it opens, also while the agent is still off.
    private(set) var signIn: AgentProblem?
    // shortcut: snoozes belong to this run, while the existing calendar and decision lists stay on disk.
    @ObservationIgnored private var snoozedUntil: [String: Date] = [:]
    @ObservationIgnored private var pending: [String: Pending] = [:]  // new, neither asked nor decided yet
    @ObservationIgnored private var agentTask: Task<Void, Never>?
    @ObservationIgnored private var agentConfig: Store.Config?  // what the running call was started with
    private var changed = false  // the calendar did, after the last scan
    @ObservationIgnored private var scannedConfig: Store.Config?  // the settings of the last scan
    @ObservationIgnored private var recheck: Task<Void, Never>?

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let history: NoticeHistory?
    @ObservationIgnored private var presentedNotices: Set<String> = []
    @ObservationIgnored private var returningNotices: Set<String> = []
    private(set) var historyLive: Set<String>?  // every id of the scan
    private(set) var historyBasis: [String: String] = [:]  // of the next occurrence of what was asked or decided
    @ObservationIgnored private var historyCalendars: Set<String> = []
    private(set) var historyDrawnEventIDs: Set<String> = []
    private(set) var historyGroup = false
    @ObservationIgnored var config: () -> Store.Config = { Store.Config() }
    @ObservationIgnored var free: () -> Bool = { false }  // someone is at the desk and nothing else is going on
    @ObservationIgnored var onChoice: (EventDecision?) -> Void = { _ in }  // the user's own; nil: the agent decided some
    @ObservationIgnored var present: ([Item]) -> Void = { _ in }  // empty: close
    @ObservationIgnored var isShowing: () -> Bool = { false }
    @ObservationIgnored var findTool: (Store.Config) -> String? = { EventAgent.find($0.agentTool, custom: $0.agentPath) }
    @ObservationIgnored var decide: ([NewEvent], Store.Config, String) async throws -> AgentResult = {
        try await EventAgent.decide($0, rules: $1.agentRules, tool: $1.agentTool, executable: $2, now: Date())
    }

    @ObservationIgnored var checkTool: (AgentTool, String) async -> AgentProblem? = { await EventAgent.signInProblem($0, executable: $1) }

    init(directory: URL, history: NoticeHistory? = nil) {
        self.history = history
        file = directory.appendingPathComponent("new-events.json")
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(NewEventLog.self, from: data) else { return }
        log = saved
        // Decided, but the app quit before it could say so.
        items = log.decisions.filter { $0.maker == .agent && !$0.told }.reversed().map { Item(event: Self.event($0), kind: .told($0.action, reason: $0.reason)) }
    }

    func ignores(_ id: String, basis: String? = nil, isTwin: (String) -> Bool = { _ in false }) -> Bool { log.ignores(id, basis: basis, isTwin: isTwin) }

    /// Asks the tool whether it is signed in. Sends nothing.
    func checkSignIn() async {
        let c = config()
        guard c.askAboutNewEvents, let path = findTool(c) else { return signIn = nil }
        let found = await checkTool(c.agentTool, path)
        guard !Task.isCancelled, c.agentTool == config().agentTool, c.agentPath == config().agentPath else { return }
        signIn = found
        if found == nil, problem == .signedOut || problem == .apiKey { problem = nil }  // put right meanwhile
    }

    // MARK: - Finding

    /// The calendar changed, or what the user ignores in it. Until the next scan nothing is sent, asked or decided, and a running call stops.
    func calendarChanged() {
        changed = true
        dropCall()
    }

    /// Settings, or config.json by hand: at once, not with the next tick.
    func configChanged(from old: Store.Config, to new: Store.Config) {
        if !Self.sameCalendar(old, new) { calendarChanged() }
        if !Self.sameAgent(old, new) || old.askAboutNewEvents != new.askAboutNewEvents {
            dropCall()
            problem = nil  // what went wrong before says nothing any more
        }
    }

    var visibleItems: [Item] { items.filter { snoozedUntil[$0.id] == nil } }

    private var outdated: Bool { changed || scannedConfig.map { !Self.sameCalendar($0, config()) } ?? true }

    /// The same events come out of the calendar.
    static func sameCalendar(_ a: Store.Config, _ b: Store.Config) -> Bool {
        a.calendarIds == b.calendarIds && a.ignoreAllDay == b.ignoreAllDay && a.ignoreKeywords == b.ignoreKeywords
    }

    /// The whole calendar as it is now.
    func scanned(_ events: [ScannedEvent], calendars: Set<String>, horizon: Date, now: Date = Date()) {
        guard config().askAboutNewEvents, !calendars.isEmpty else { return }
        if history != nil {
            let live = Set(events.lazy.filter { calendars.contains($0.calendarId) }.map(\.id))
            // One that has ended leaves the scan too: that is not "gone".
            let known = Dictionary((items.filter { $0.event.end > now }.map { ($0.id, $0.event.ids.union([$0.id])) }
                                    + log.decisions.filter { $0.end > now }.map { ($0.id, $0.ids.union([$0.id])) }),
                                   uniquingKeysWith: { a, b in a.union(b) })
            // Other calendars than last time: what is missing may only be unticked.
            for (id, copies) in known where calendars == historyCalendars && copies.isDisjoint(with: live) {
                if historyLive.map({ !copies.isDisjoint(with: $0) }) ?? presentedNotices.contains(id) {
                    record(id, NoticeStep(at: now, what: .resolved, who: .app, code: "gone"))
                }
            }
            let ids = known.values.reduce(into: Set<String>()) { $0.formUnion($1) }
            var next: [String: ScannedEvent] = [:]
            for event in events where ids.contains(event.id) && !event.isFiltered && calendars.contains(event.calendarId) && event.end > now {
                if next[event.id].map({ event.start < $0.start }) ?? true { next[event.id] = event }
            }
            historyBasis = known.compactMapValues { copies in copies.compactMap { next[$0] }.min { $0.start < $1.start }?.basis }
            (historyLive, historyCalendars) = (live, calendars)
        }
        let fresh = Dictionary(log.scan(events, calendars: calendars, now: now, horizon: horizon).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Deleted, or ignored by a filter meanwhile.
        for item in items where item.isAsk && fresh[item.id] == nil && events.contains(where: { $0.isFiltered && $0.id == item.id }) {
            record(item.id, NoticeStep(at: now, what: .resolved, who: .app, code: "filtered"))
        }
        items.removeAll { $0.isAsk && fresh[$0.id] == nil }
        pending = pending.filter { fresh[$0.key] != nil }
        let live = Set(events.lazy.filter { !$0.isFiltered && $0.end > now && calendars.contains($0.calendarId) }.map(\.id))
        let gone = Set(items.filter { !$0.isAsk && snoozedUntil[$0.id] != nil && $0.event.ids.isDisjoint(with: live) }.map(\.id))
        for id in gone where events.contains(where: { $0.isFiltered && $0.id == id }) {
            record(id, NoticeStep(at: now, what: .resolved, who: .app, code: "filtered"))
        }
        if !gone.isEmpty { log.decisions.removeAll { gone.contains($0.id) && !$0.told } }
        // Decided and not told yet: as it is now, or not at all when the decision fell.
        items = items.compactMap { item in
            guard case .told(let action, _) = item.kind else { return item }
            guard let d = log.decisions.first(where: { $0.id == item.id }), d.action == action else { return nil }
            var item = item
            (item.event.title, item.event.start, item.event.end) = (d.title, d.start, d.end)
            return item
        }
        for (id, event) in fresh {
            if let index = items.firstIndex(where: { $0.id == id }) {
                items[index].event = event
            } else if pending[id]?.event != event {
                pending[id] = Pending(event: event, since: now)
            }
        }
        (changed, scannedConfig) = (false, config())
        step(now: now)
    }

    /// The setting went off: nothing is asked any more. What was decided stays, unless nobody has seen it.
    func turnedOff() {
        dropCall()
        let closed = NoticeStep(what: .closed, who: .app)
        for item in items { record(item.id, closed) }
        pending = [:]
        items = []
        snoozedUntil = [:]
        historyLive = nil
        presentedNotices = []
        returningNotices = []
        var log = log
        log.forgetCalendars()
        log.decisions.removeAll { !$0.told }
        self.log = log
        present([])
    }

    private func dropCall() {
        agentTask?.cancel()
        (agentTask, agentConfig) = (nil, nil)
    }

    /// The same question to the same tool.
    private static func sameAgent(_ a: Store.Config, _ b: Store.Config) -> Bool {
        a.agentDecides == b.agentDecides && a.agentTool == b.agentTool && a.agentPath == b.agentPath && a.agentRules == b.agentRules
    }

    /// Its alert comes, or could: too late to ask.
    private func isSoon(_ event: NewEvent, now: Date) -> Bool {
        let c = config()
        let first = max((c.alertMinutesBefore + [c.headsUpMinutes ?? 0, event.hasLocation ? c.travelLeadMinutes : 0]).max() ?? 0, 5) + 5
        return event.start <= now.addingTimeInterval(Double(first) * 60)
    }

    /// Moves everything one step on: pending → agent or question, question → screen. Called by every tick and scan.
    func step(now: Date = Date()) {
        guard config().askAboutNewEvents else { return }
        if let asked = agentConfig, !Self.sameAgent(asked, config()) { dropCall() }  // off, or another tool or rules: that answer is void
        // Too late to ask: it alerts, and is no longer new. A series may ask after this occurrence.
        for event in pending.values.map(\.event) + items.filter({ $0.isAsk && (!isShowing() || snoozedUntil[$0.id] != nil) }).map(\.event) where isSoon(event, now: now) {
            if !event.isRepeating { log.markSeen(event, now: now) }
            if !event.isRepeating || items.contains(where: { $0.id == event.id }) { pending[event.id] = nil }
            if items.contains(where: { $0.id == event.id && $0.isAsk }) {
                record(event.id, NoticeStep(at: now, what: .timedOut, who: .app))
            }
            items.removeAll { $0.id == event.id && $0.isAsk }
        }
        // Decided, and nobody saw it in time: the same. A series keeps its decision for the next time.
        let late = Set(items.filter {
            !$0.isAsk && !$0.event.isRepeating && (!isShowing() || snoozedUntil[$0.id] != nil) && isSoon($0.event, now: now)
        }.map(\.id))
        if !late.isEmpty {
            for id in late { record(id, NoticeStep(at: now, what: .closed, who: .app)) }
            log.decisions.removeAll { late.contains($0.id) }
            items.removeAll { late.contains($0.id) }
        }
        let ids = Set(items.map(\.id))
        presentedNotices.formIntersection(ids)
        returningNotices.formIntersection(ids)
        let current = !outdated
        snoozedUntil = snoozedUntil.filter { ids.contains($0.key) }
        let open = pending.values.filter { !isSoon($0.event, now: now) }
        if let newest = open.map(\.since).max(), let oldest = open.map(\.since).min(), agentTask == nil, !outdated,
           now >= newest.addingTimeInterval(Self.settle) || now >= oldest.addingTimeInterval(Self.longestWait) {
            let events = open.map(\.event).sorted { $0.start < $1.start }
            if config().agentDecides { ask(agent: events, now: now) } else { ask(user: events) }
        }
        let ready = items.filter { item in
            snoozedUntil[item.id].map { current && $0 <= now } ?? true
        }
        if isShowing() || (!ready.isEmpty && agentTask == nil && free()) { present(ready) }
        scheduleRecheck(open: !open.isEmpty && !outdated)
    }

    /// The 30 s tick is slow for someone who types on and off: look again soon while something waits.
    private func scheduleRecheck(open: Bool) {
        guard recheck == nil, !snoozedUntil.isEmpty || (!isShowing() && (!items.isEmpty || open)) else { return }
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.recheck = nil
            self?.step()
        }
    }

    // MARK: - Deciding

    private func ask(user events: [NewEvent], note: @escaping (NewEvent) -> String = { _ in "" }) {
        for event in events {
            guard let now = pending.removeValue(forKey: event.id)?.event else { continue }  // as it is now, not as it was sent
            items.append(Item(event: now, kind: .ask(note: note(now))))
        }
    }

    private func ask(agent events: [NewEvent], now: Date) {
        let c = config(), name = c.agentTool.name
        guard let path = findTool(c) else {
            problem = .notFound
            return ask(user: events)
        }
        guard log.takeCall(now: now) else { return ask(user: events) }  // Settings says why
        agentConfig = c
        agentTask = Task { [weak self, decide] in
            let result: Result<AgentResult, Error>
            do { result = .success(try await decide(events, c, path)) } catch { result = .failure(error) }
            guard let self else { return }
            switch result {  // paid extra use counts also when the call was stopped
            case .success(let answer): if let until = answer.overPlanUntil { log.pausedUntil = until }
            case .failure(let error): if case AgentProblem.overPlan(let until) = error { log.pausedUntil = until }
            }
            guard !Task.isCancelled else { return }
            finish(events, result, name: name)
        }
    }

    private func finish(_ events: [NewEvent], _ result: Result<AgentResult, Error>, name: String) {
        let now = Date()
        var log = log, decided = false  // one save and one tick for the batch
        defer {  // last: telling Store runs a tick, and that comes back to `step`
            dropCall()
            self.log = log
            if decided { onChoice(nil) }
            step(now: now)
        }
        switch result {
        case .success: problem = nil
        case .failure(let error):
            problem = error as? AgentProblem ?? .failed
        }
        // Turned off, other rules, another calendar: the answer is void, and the next step looks at the events as they are then.
        if let asked = agentConfig, !config().askAboutNewEvents || !Self.sameAgent(asked, config()) || outdated { return }
        guard case .success(let answer) = result else { return ask(user: events) { _ in "\(name) couldn't decide." } }
        for event in events where pending[event.id]?.event == event {  // gone or changed meanwhile: the same
            guard let its = answer.answers[event.id], let action = EventDecision.Action(rawValue: its.verdict.rawValue) else {
                ask(user: [event]) { _ in "\(name) isn't sure." }
                continue
            }
            guard !isSoon(event, now: now) else { continue }
            pending[event.id] = nil
            log.record(event, action: action, maker: .agent, reason: its.reason, told: false, now: now)
            items.append(Item(event: event, kind: .told(action, reason: its.reason), agent: name))
            decided = true
        }
    }

    // MARK: - Answers

    /// A click on Alert or Ignore, in the pop-up, the menu or Settings.
    func choose(_ id: String, _ action: EventDecision.Action) {
        let now = Date()
        if let item = items.first(where: { $0.id == id }), item.isAsk || !log.decisions.contains(where: { $0.id == id }) {
            log.record(item.event, action: action, maker: .user, reason: "", told: true, now: now)
        } else {
            log.setAction(id, action, now: now)
        }
        if log.decisions.contains(where: { $0.id == id }) {
            record(id, NoticeStep(at: now, what: .acted, who: .you, code: action.rawValue))
        }
        remove([id])
        if let decision = log.decisions.first(where: { $0.id == id }) { onChoice(decision) }
    }

    static let snoozeChoices = [("15 minutes", 15 * 60), ("1 hour", 60 * 60), ("4 hours", 4 * 60 * 60)]

    func snooze(_ id: String, seconds: Int, now: Date = Date()) {
        guard items.contains(where: { $0.id == id }) else { return }
        let until = now.addingTimeInterval(TimeInterval(seconds))
        snoozedUntil[id] = until
        if presentedNotices.contains(id) { returningNotices.insert(id) }
        record(id, NoticeStep(at: now, what: .snoozed, who: .you, until: until))
        if isShowing() { present(visibleItems) }
        scheduleRecheck(open: false)
    }

    // Keep due snoozes eligible for calendar validation until their rows actually fit on screen.
    func didShow(_ ids: Set<String>) {
        for id in ids { snoozedUntil[id] = nil }
    }

    /// Drawn ids are separate from the timer's page. Redrawing and paging cannot reopen an
    /// entry, but returning after the whole panel hid (or after a snooze) can.
    func recordDrawn(_ page: [Item], inGroup: Bool, at now: Date = Date()) {
        guard let history else { return }
        let ids = Set(page.map(\.id))
        if historyDrawnEventIDs != ids { historyDrawnEventIDs = ids }
        if historyGroup != inGroup { historyGroup = inGroup }
        for item in page {
            let first = presentedNotices.insert(item.id).inserted
            let returning = returningNotices.remove(item.id) != nil
            guard first || returning else { continue }
            var entry = MeetingNotices.entry(item.event)
            switch item.kind {
            case .ask:
                history.present(entry, code: "asked", at: now)
            case .told(let action, _):
                let code = action == .alert ? "willAlert" : "willIgnore"
                if first, let agent = item.agent, let decision = log.decisions.first(where: { $0.id == item.id }) {
                    // The decision happened before this notification. Keep it only once there was a row to tell it.
                    entry.steps = [
                        NoticeStep(at: decision.date, what: .agentMark, who: .agent, code: action.rawValue, name: agent),
                        NoticeStep(at: now, what: .shown, who: .app, code: code)
                    ]
                    history.begin(entry)
                } else {
                    history.present(entry, code: code, at: now)
                }
            }
        }
    }

    func historyPanelHidden() {
        returningNotices.formUnion(historyDrawnEventIDs.intersection(visibleItems.map(\.id)))
        if !historyDrawnEventIDs.isEmpty { historyDrawnEventIDs = [] }
    }

    /// A series that became something else keeps its old decision and its old times: then its basis is another one.
    func historyHasCurrentEvent(_ id: String, copies: Set<String>) -> Bool {
        guard !outdated, let historyLive, !historyLive.isDisjoint(with: copies.union([id])) else { return false }
        guard let decision = log.decisions.first(where: { $0.id == id }), decision.isRepeating,
              let was = decision.basis, let now = historyBasis[id] else { return true }
        return was == now
    }

    /// Its row was really seen in this run: an entry of an earlier run never answers what is only waiting now.
    func historyWasDrawn(_ id: String) -> Bool { presentedNotices.contains(id) }

    private func record(_ id: String, _ step: NoticeStep) {
        history?.step(MeetingNotices.eventID(id), step)
    }

    /// Closed without an answer: a question alerts as always, a decision has been read.
    func close(_ ids: [String], timedOut: Bool = false, at now: Date = Date()) {
        var log = log  // one save for all of them
        for item in items where ids.contains(item.id) {
            record(item.id, NoticeStep(at: now, what: timedOut && item.isAsk ? .timedOut : .closed, who: timedOut ? .app : .you))
            switch item.kind {
            case .ask: log.record(item.event, action: .alert, maker: .nobody, reason: "", told: true, now: now)
            case .told: if let i = log.decisions.firstIndex(where: { $0.id == item.id }) { log.decisions[i].told = true }
            }
        }
        self.log = log
        remove(ids)
    }

    private func remove(_ ids: [String]) {
        items.removeAll { ids.contains($0.id) }
        for id in ids {
            snoozedUntil[id] = nil
            presentedNotices.remove(id)
            returningNotices.remove(id)
        }
        if isShowing() || items.isEmpty { present(visibleItems) }
    }

    /// For pictures and tests: a decision without a pop-up.
    func keep(_ event: NewEvent, _ action: EventDecision.Action, _ maker: EventDecision.Maker, _ reason: String) {
        log.record(event, action: action, maker: maker, reason: reason, told: true, now: Date())
    }

    /// The latest decisions, for Settings.
    var recent: [EventDecision] { Array(log.decisions.prefix(Self.recentCount)) }

    private static func event(_ d: EventDecision) -> NewEvent {
        NewEvent(id: d.id, ids: d.ids, title: d.title, start: d.start, end: d.end, isAllDay: false, calendarId: "", calendarTitle: d.calendarTitle,
                 isRepeating: d.isRepeating, guests: 0, hasVideoLink: false, hasLocation: false, availability: "unknown")
    }

    func saveAgain() { if unsaved { save() } }

    private func save() {
        do {
            try JSONEncoder().encode(log).write(to: file, options: .atomic)
            unsaved = false
        } catch { unsaved = true }
    }
}
