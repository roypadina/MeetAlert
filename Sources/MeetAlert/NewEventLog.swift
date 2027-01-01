import CryptoKit
import Foundation

struct ScannedEvent: Equatable, Sendable {
    var externalId: String?
    var localId: String?
    var title: String
    var start: Date
    var end: Date
    var isAllDay = false
    var calendarId: String
    var calendarTitle: String
    var isRepeating = false
    var guests = 0
    var hasVideoLink = false
    var hasLocation = false
    var availability = "unknown"
    var isFiltered = false

    var hashes: (id: String, known: String, print: String)?  // not private: with older compilers that hides the initializer

    /// With its two hashes made: a year of events is too many of them for the main thread.
    func hashed() -> ScannedEvent {
        var event = self
        if hashes == nil { event.hashes = (id, known, fingerprint) }
        return event
    }

    /// All that a decision can rest on. A copy in another calendar has the same; an event that differs in any of it is another one.
    var likeness: String {
        "\(fingerprint) \(isAllDay) \(isRepeating) \(guests) \(hasVideoLink) \(hasLocation) \(availability)"
    }

    /// This event in this calendar. The same event in another calendar is another one here: it can come much later and be something else to
    /// the user (a shared calendar's interview, and then the invitation to it), and two feeds can both number their events from 1.
    var id: String { hashes?.id ?? EventIdentity.placed(known, in: calendarId) }

    /// The event in whatever calendar: only good for "not new", never for an Ignore.
    var known: String {
        hashes?.known ?? EventIdentity.id(externalId: externalId, localId: localId, title: title, start: start, end: end)
    }

    /// What an agent's Ignore rests on.
    var basis: String { EventIdentity.basis(title: title, guests: guests, hasVideoLink: hasVideoLink, hasLocation: hasLocation) }

    fileprivate var fingerprint: String {
        hashes?.print ?? EventIdentity.fingerprint(title: title, start: start, end: end)
    }

    static func == (a: ScannedEvent, b: ScannedEvent) -> Bool {
        a.externalId == b.externalId && a.localId == b.localId && a.title == b.title && a.start == b.start && a.end == b.end && a.isAllDay == b.isAllDay
            && a.calendarId == b.calendarId && a.calendarTitle == b.calendarTitle && a.isRepeating == b.isRepeating && a.guests == b.guests
            && a.hasVideoLink == b.hasVideoLink && a.hasLocation == b.hasLocation && a.availability == b.availability && a.isFiltered == b.isFiltered
    }
}

struct NewEvent: Identifiable, Equatable, Sendable {
    var id: String
    var ids: Set<String>
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendarId: String
    var calendarTitle: String
    var isRepeating: Bool
    var guests: Int
    var hasVideoLink: Bool
    var hasLocation: Bool
    var availability: String
    var prints: Set<String> = []  // what else it is known by: its id in any calendar, and fingerprints of its next occurrences, for a series that comes back with another id
}

extension NewEvent {
    fileprivate var basis: String { EventIdentity.basis(title: title, guests: guests, hasVideoLink: hasVideoLink, hasLocation: hasLocation) }
}

enum EventIdentity {
    private static let occurrenceSuffix = #"_R[0-9]{8}(?:T[0-9]{6})?Z?(?=@google\.com$)"#  // "This and following events"

    static func id(externalId: String?, localId: String?, title: String, start: Date, end: Date) -> String {
        if let externalId = normalized(externalId) { return hash("x:\(externalId)") }
        if let localId = normalized(localId) { return hash("l:\(localId)") }
        return fingerprint(title: title, start: start, end: end)
    }

    static func fingerprint(title: String, start: Date, end: Date) -> String {
        hash("f:\(plain(title))|\(start.timeIntervalSince1970)|\(end.timeIntervalSince1970)")
    }

    static func placed(_ id: String, in calendar: String) -> String { hash("c:\(calendar)|\(id)") }

    static func basis(title: String, guests: Int, hasVideoLink: Bool, hasLocation: Bool) -> String {
        hash("b:\(plain(title))|\(guests > 0)|\(hasVideoLink)|\(hasLocation)")
    }

    private static func plain(_ title: String) -> String {
        title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func normalized(_ id: String?) -> String? {
        guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        let normalized = id.replacingOccurrences(of: #"/RID=[0-9]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: occurrenceSuffix, with: "", options: .regularExpression)
        return normalized.isEmpty ? nil : normalized
    }

    private static func hash(_ value: String) -> String {
        let digits = Array("0123456789abcdef")
        return String(SHA256.hash(data: Data(value.utf8)).prefix(8).flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] })
    }
}

struct EventDecision: Codable, Equatable, Identifiable {
    enum Action: String, Codable { case alert, ignore }
    enum Maker: String, Codable { case user, agent, nobody }

    var id: String
    var ids: Set<String>
    var title: String
    var calendarTitle: String
    var start: Date
    var end: Date
    var isRepeating: Bool
    var action: Action
    var maker: Maker
    var reason: String
    var date: Date
    var told: Bool
    var basis: String?  // EventIdentity.basis when it was made
    var agentTool: AgentTool? = nil  // who decided, including when the card is first shown after a restart
}

struct NewEventLog: Codable, Equatable {
    var calendars: [String: Date] = [:]
    var horizon: Date?
    var seen: [String: Int] = [:]
    var decisions: [EventDecision] = []
    var callDay = 0
    var calls = 0
    var pausedUntil: Date?

    static let freshCalendar: TimeInterval = 10 * 60
    static let dailyCalls = 20

    init() {}

    init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        calendars = (try? c?.decode([String: Date].self, forKey: .calendars)) ?? [:]
        horizon = try? c?.decode(Date.self, forKey: .horizon)
        seen = (try? c?.decode([String: Int].self, forKey: .seen)) ?? [:]
        decisions = ((try? c?.decode([DecisionEntry].self, forKey: .decisions)) ?? [])
            .compactMap(\.value).sorted { $0.date > $1.date }
        callDay = (try? c?.decode(Int.self, forKey: .callDay)) ?? 0
        calls = max(0, (try? c?.decode(Int.self, forKey: .calls)) ?? 0)
        pausedUntil = try? c?.decode(Date.self, forKey: .pausedUntil)
    }

    // A decoding attempt owns one array element even when its contents are invalid.
    private struct DecisionEntry: Decodable {
        var value: EventDecision?

        init(from decoder: Decoder) {
            value = try? EventDecision(from: decoder)
        }
    }

    mutating func scan(_ events: [ScannedEvent], calendars: Set<String>, now: Date, horizon: Date) -> [NewEvent] {
        guard !calendars.isEmpty else { return [] }
        self.calendars = Dictionary(uniqueKeysWithValues: calendars.map { ($0, self.calendars[$0] ?? now) })

        let byId = Dictionary(grouping: events.filter { calendars.contains($0.calendarId) }, by: \.id)
            .mapValues { $0.map { $0.hashed() } }
        func first(_ list: [ScannedEvent]) -> ScannedEvent? {
            list.min { ($0.start, $0.id, $0.calendarId) < ($1.start, $1.id, $1.calendarId) }
        }
        /// What stands for it: never an occurrence that a filter skips while another one is left.
        func face(_ occurrences: [ScannedEvent]) -> ScannedEvent? {
            let live = occurrences.filter { $0.end > now }
            return first(live.filter { !$0.isFiltered }) ?? first(live) ?? first(occurrences)
        }
        // One event in two calendars has two ids: asked about once. Two of one calendar are never copies, nor are two series that
        // only meet on some days: one calendar may show less far ahead than the other, but up to there they are the same.
        var groups: [String: Set<String>] = [:]
        for (id, occurrences) in byId {
            guard let face = face(occurrences) else { continue }
            groups[face.end > now ? "\(face.likeness) \(face.isFiltered)" : id, default: []].insert(id)
        }
        let copies = groups.values.flatMap { ids -> [Set<String>] in
            let places = ids.map { Set((byId[$0] ?? []).map(\.calendarId)) }
            let days = ids.map { (byId[$0] ?? []).filter { $0.end > now }.sorted { $0.start < $1.start }.map(\.fingerprint) }
            let most = days.max { $0.count < $1.count } ?? []
            let isOne = places.reduce(0) { $0 + $1.count } == places.reduce(Set()) { $0.union($1) }.count && days.allSatisfy { most.starts(with: $0) }
            return isOne ? [ids] : ids.map { [$0] }
        }

        let priorSeen = seen
        var fresh: [NewEvent] = []
        var scanned: [NewEvent] = []
        for ids in copies {
            let occurrences = ids.flatMap { byId[$0] ?? [] }
            let live = occurrences.filter { $0.end > now }
            guard let event = face(occurrences) else { continue }
            let next = Set(live.map(\.fingerprint)).union(occurrences.map(\.known))
            let item = NewEvent(id: event.id, ids: ids, title: event.title, start: event.start, end: event.end,
                                isAllDay: event.isAllDay, calendarId: event.calendarId, calendarTitle: event.calendarTitle,
                                isRepeating: event.isRepeating, guests: event.guests, hasVideoLink: event.hasVideoLink,
                                hasLocation: event.hasLocation, availability: event.availability, prints: next)
            scanned.append(item)

            if live.contains(where: { !$0.isFiltered }),
               live.allSatisfy({ now.timeIntervalSince(self.calendars[$0.calendarId] ?? now) > Self.freshCalendar }),
               event.start < (self.horizon ?? .distantPast),
               ids.allSatisfy({ priorSeen[$0] == nil }), next.allSatisfy({ priorSeen[$0] == nil }) {
                fresh.append(item)
            } else {
                markSeen(item, now: now)
            }
        }

        for index in decisions.indices {
            guard let event = scanned.first(where: { $0.ids.contains(decisions[index].id) }) else { continue }
            // The agent ignored something else: a hold became a meeting. `ignores` sees that by itself, here the list says so: a series
            // keeps the name of what was ignored. The user's own Ignore stays with the event.
            let old = decisions[index], isAnother = old.maker == .agent && old.action == .ignore && old.basis != nil && old.basis != event.basis
            if isAnother, event.isRepeating { continue }
            decisions[index].title = event.title
            decisions[index].start = event.start
            decisions[index].end = event.end
            if isAnother {
                (decisions[index].action, decisions[index].maker, decisions[index].told) = (.alert, .nobody, true)
                decisions[index].reason = "It changed after the agent ignored it."
                decisions[index].agentTool = nil
            }
        }

        self.horizon = horizon
        prune(now: now)
        return fresh.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    mutating func markSeen(_ event: NewEvent, now: Date) {
        let today = Self.day(now)
        for id in event.ids.union(event.prints).union([event.id, EventIdentity.fingerprint(title: event.title, start: event.start, end: event.end)]) {
            seen[id] = today
        }
    }

    mutating func record(_ event: NewEvent, action: EventDecision.Action, maker: EventDecision.Maker,
                         reason: String, told: Bool, now: Date, agentTool: AgentTool? = nil) {
        let ids = event.ids.union([event.id])
        decisions.removeAll { ids.contains($0.id) }
        decisions.insert(EventDecision(id: event.id, ids: ids, title: event.title, calendarTitle: event.calendarTitle,
                                       start: event.start, end: event.end, isRepeating: event.isRepeating,
                                       action: action, maker: maker, reason: reason, date: now, told: told, basis: event.basis, agentTool: agentTool),
                         at: decisions.firstIndex { $0.date <= now } ?? decisions.endIndex)
        markSeen(event, now: now)
    }

    mutating func setAction(_ id: String, _ action: EventDecision.Action, now: Date) {
        guard let index = decisions.firstIndex(where: { $0.id == id }) else { return }
        var decision = decisions.remove(at: index)
        decision.action = action
        decision.maker = .user
        decision.agentTool = nil
        decision.date = now
        decision.told = true
        decisions.insert(decision, at: decisions.firstIndex { $0.date <= now } ?? decisions.endIndex)
    }

    /// The event itself, also at another time or with another title. A copy that was asked about with it only while it still is one: `isTwin` says whether
    /// the event with this id is alike right now (`likeness`). A look-alike that came later is never silenced, nor is anything on a
    /// decision that nobody has seen yet. `basis` is that of the event now: an agent's Ignore holds only while it is what the agent saw
    /// (nil: only whether there is an Ignore).
    func ignores(_ id: String, basis: String? = nil, isTwin: (String) -> Bool = { _ in false }) -> Bool {
        decisions.contains { $0.action == .ignore && $0.told && (basis == nil || $0.maker == .user || $0.basis == basis) && ($0.id == id || ($0.ids.contains(id) && isTwin($0.id))) }
    }

    mutating func forgetCalendars() {
        calendars = [:]
        horizon = nil
        seen = [:]
    }

    mutating func takeCall(now: Date) -> Bool {
        let today = Self.day(now)
        if callDay != today {
            callDay = today
            calls = 0
        }
        guard pausedUntil.map({ $0 <= now }) ?? true, calls < Self.dailyCalls else { return false }
        calls += 1
        return true
    }

    mutating func prune(now: Date) {
        let today = Self.day(now)
        let yesterday = now.addingTimeInterval(-86_400)
        seen = seen.filter { $0.value >= today - 400 }
        var recent = 0
        decisions = decisions.sorted { $0.date > $1.date }.filter { decision in
            if !decision.told { return true }  // its pop-up is still to come
            if decision.action == .ignore, decision.isRepeating || decision.end > yesterday { return true }
            recent += 1
            return recent <= 20
        }
    }

    private static func day(_ date: Date) -> Int {
        Int(floor(date.timeIntervalSince1970 / 86_400))
    }
}
