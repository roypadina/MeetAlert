import XCTest
@testable import MeetAlert

final class NewEventLogTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_057_600)
    private let day: TimeInterval = 86_400
    private var horizon: Date { base.addingTimeInterval(30 * day) }
    private var later: Date { base.addingTimeInterval(601) }

    private func event(_ id: String?, _ days: Double = 3, title: String = "Invented planning",
                       calendar: String = "work", repeating: Bool = false, filtered: Bool = false) -> ScannedEvent {
        let start = base.addingTimeInterval(days * day)
        return ScannedEvent(externalId: id, localId: nil, title: title, start: start, end: start.addingTimeInterval(1800),
                            calendarId: calendar, calendarTitle: calendar.capitalized, isRepeating: repeating,
                            isFiltered: filtered)
    }

    private func scan(_ events: [ScannedEvent], _ log: inout NewEventLog, at now: Date? = nil,
                      calendars: Set<String> = ["work"], until end: Date? = nil) -> [NewEvent] {
        log.scan(events, calendars: calendars, now: now ?? later, horizon: end ?? horizon)
    }

    private func identity(_ event: ScannedEvent) -> String { event.id }

    func testIdentityNormalizesOccurrenceSuffixesAndSeparatesKinds() {
        let plain = event("abc@google.com")
        for id in ["abc@google.com/RID=123456", "abc_R20270105@google.com", "abc_R20270105Z@google.com",
                   "abc_R20270105T090000@google.com", "abc_R20270105T090000Z@google.com/RID=22"] {
            XCTAssertEqual(identity(event(id, 4, title: "Edited")), identity(plain))
        }
        XCTAssertEqual(identity(event("abc/RID=123")), identity(event("abc")))
        // Only Google writes it like that: elsewhere two ids are two events.
        for id in ["abc_R20270105", "abc_R20270105T090000Z", "abc_R20270105@feed.example"] {
            XCTAssertNotEqual(identity(event(id)), identity(event("abc")))
            XCTAssertNotEqual(identity(event(id)), identity(event("abc@feed.example")))
        }
        XCTAssertNotEqual(identity(event("ab_R20270105c@google.com")), identity(plain))
        XCTAssertNotEqual(identity(event("ABC@google.com")), identity(plain))
        XCTAssertNotEqual(identity(event("abc@google.com", calendar: "personal")), identity(plain))
        XCTAssertEqual(event("abc@google.com", calendar: "personal").known, plain.known)
        let title = "  INVENTED\n\t Planning "
        XCTAssertEqual(identity(event(nil, title: title)), identity(event(nil)))
        XCTAssertNotEqual(identity(event(nil, 4, title: title)), identity(event(nil)))
        XCTAssertEqual(identity(plain).count, 16)
        var local = plain
        local.localId = plain.externalId
        XCTAssertEqual(identity(local), identity(plain))
        local.externalId = ""
        XCTAssertNotEqual(identity(local), identity(plain))
        XCTAssertNotEqual(identity(local), identity(event(nil)))
    }

    func testFirstScanAndChangesToKnownEventsStaySilent() throws {
        var log = NewEventLog()
        let original = event("same")
        XCTAssertTrue(scan([original], &log, at: base, calendars: ["work", "personal"]).isEmpty)
        let edited = event("same", 4, title: "Rescheduled")
        XCTAssertTrue(scan([edited], &log, calendars: ["work", "personal"]).isEmpty)
        let resynced = event("other-id", 4, title: "  RESCHEDULED\n", calendar: "personal")
        XCTAssertTrue(scan([resynced], &log, calendars: ["work", "personal"]).isEmpty)
        XCTAssertNotNil(log.seen[identity(resynced)])

        let added = event("new", 5)
        let result = try XCTUnwrap(scan([added], &log, calendars: ["work", "personal"]).first)
        log.markSeen(result, now: later)
        XCTAssertTrue(scan([added], &log, calendars: ["work", "personal"]).isEmpty)
    }

    func testPendingEventsSurviveRestartUntilMarkedSeen() throws {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        let added = event("added")
        let pending = try XCTUnwrap(scan([added], &log).first)
        XCTAssertNil(log.seen[pending.id])
        var restarted = try JSONDecoder().decode(NewEventLog.self, from: JSONEncoder().encode(log))
        XCTAssertEqual(scan([added], &restarted), [pending])
        restarted.markSeen(pending, now: later)
        log = try JSONDecoder().decode(NewEventLog.self, from: JSONEncoder().encode(restarted))
        XCTAssertTrue(scan([added], &log).isEmpty)
    }

    func testSeriesUsesEarliestLiveOccurrenceAndAsksOnce() throws {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        let ended = event("series@server/RID=1", 0, title: "Old", repeating: true)
        var first = event("series@server/RID=7", 2, title: "Edited", repeating: true)
        first.guests = 4
        first.hasLocation = true
        first.hasVideoLink = true
        first.availability = "busy"
        let second = event("series@server/RID=2", 6, repeating: true)
        let result = scan([second, ended, first], &log, at: base.addingTimeInterval(3600))
        XCTAssertEqual(result.count, 1)
        let item = try XCTUnwrap(result.first)
        XCTAssertEqual(item.start, first.start)
        XCTAssertEqual(item.title, first.title)
        XCTAssertEqual(item.guests, 4)
        XCTAssertTrue(item.hasLocation && item.hasVideoLink && item.isRepeating)
        XCTAssertEqual(item.availability, "busy")
        log.markSeen(item, now: later)
        let changed = event("series@server/RID=42", 8, title: "Changed", repeating: true)
        XCTAssertTrue(scan([changed], &log).isEmpty)
    }

    func testCopiesAreReturnedOnceAndKnownCopiesKeepNewIDsSilent() throws {
        var log = NewEventLog()
        let calendars: Set<String> = ["work", "personal"]
        _ = scan([], &log, at: base, calendars: calendars)
        let first = event("first")
        let copy = event("copy", calendar: "personal")
        let result = scan([copy, first], &log, calendars: calendars)
        XCTAssertEqual(result.count, 1)
        let item = try XCTUnwrap(result.first)
        XCTAssertEqual(item.ids, [identity(first), identity(copy)])
        log.markSeen(item, now: later)

        let changed = event("first", 4, title: "Moved")
        let newCopy = event("another-copy", 4, title: "Moved", calendar: "personal")
        XCTAssertTrue(scan([changed, newCopy], &log, calendars: calendars).isEmpty)
        XCTAssertNotNil(log.seen[identity(newCopy)])
    }

    /// An Ignore holds for its own event, wherever that moves, and never spreads to a look-alike.
    func testAnIgnoreFollowsItsEventAndNeverSpreads() throws {
        var log = NewEventLog()
        let calendars: Set<String> = ["work", "personal"]
        _ = scan([], &log, at: base, calendars: calendars)
        let personal = event("mine", title: "Review", calendar: "personal")
        let item = try XCTUnwrap(scan([personal], &log, calendars: calendars).first)
        log.record(item, action: .ignore, maker: .user, reason: "", told: true, now: later)
        // Another meeting that only looks the same: not asked about, and it alerts.
        let work = event("theirs", title: "Review")
        XCTAssertTrue(scan([personal, work], &log, calendars: calendars).isEmpty)
        XCTAssertFalse(log.ignores(identity(work), isTwin: { _ in true }))
        let moved = event("mine", 5, title: "Moved", calendar: "personal")
        XCTAssertTrue(scan([moved, work], &log, calendars: calendars).isEmpty)
        XCTAssertTrue(log.ignores(identity(moved)))
        XCTAssertFalse(log.ignores(identity(work), isTwin: { _ in true }))
        XCTAssertEqual(log.decisions.first?.title, "Moved")
        XCTAssertEqual(log.decisions.first?.start, moved.start)
        XCTAssertEqual(log.decisions.first?.end, moved.end)
        log.forgetCalendars()
        XCTAssertTrue(log.calendars.isEmpty && log.seen.isEmpty)
        XCTAssertNil(log.horizon)
        XCTAssertTrue(log.ignores(identity(moved)))
    }

    /// Dana's interview in a shared calendar is ignored. A week later the user is invited to it: same id, their own calendar.
    func testTheSameIdInAnotherCalendarIsNotSilenced() throws {
        var log = NewEventLog()
        let calendars: Set<String> = ["shared", "work"]
        _ = scan([], &log, at: base, calendars: calendars)
        let shared = event("interview", title: "Interview", calendar: "shared")
        let item = try XCTUnwrap(scan([shared], &log, calendars: calendars).first)
        log.record(item, action: .ignore, maker: .user, reason: "", told: true, now: later)
        var invited = event("interview", title: "Interview")
        invited.guests = 4
        XCTAssertTrue(scan([shared, invited], &log, calendars: calendars).isEmpty, "it is not new")
        XCTAssertTrue(log.ignores(shared.id))
        XCTAssertFalse(log.ignores(invited.id, isTwin: { _ in true }))
        // The same when the shared one is gone, or the event was moved to the other calendar.
        XCTAssertTrue(scan([invited], &log, calendars: calendars).isEmpty)
        XCTAssertFalse(log.ignores(invited.id, isTwin: { _ in true }))
    }

    /// Two feeds that number their events from 1: two questions, and two answers.
    func testTwoFeedsWithTheSameIdsAreTwoEvents() throws {
        var log = NewEventLog()
        let calendars: Set<String> = ["holidays", "matches"]
        _ = scan([], &log, at: base, calendars: calendars)
        let holiday = event("1", title: "Bank holiday", calendar: "holidays"), match = event("1", 5, title: "Cup final", calendar: "matches")
        let both = scan([holiday, match], &log, calendars: calendars)
        XCTAssertEqual(both.map(\.title), ["Bank holiday", "Cup final"])
        log.record(both[0], action: .ignore, maker: .user, reason: "", told: true, now: later)
        XCTAssertTrue(log.ignores(holiday.id))
        XCTAssertFalse(log.ignores(match.id, isTwin: { _ in true }))
    }

    /// The same event in two calendars at once is still one question, and its Ignore holds for both while they are alike.
    func testTheSameIdInTwoCalendarsAsksOnce() throws {
        var log = NewEventLog()
        let calendars: Set<String> = ["work", "personal"]
        _ = scan([], &log, at: base, calendars: calendars)
        let result = scan([event("same"), event("same", calendar: "personal")], &log, calendars: calendars)
        XCTAssertEqual(result.map(\.ids), [[event("same").id, event("same", calendar: "personal").id]])
    }

    /// What was remembered before ids knew their calendar is still known.
    func testEventsKnownByTheirPlainIdAreNotNew() {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        log.seen = [event("old").known: Int(base.timeIntervalSince1970 / day)]
        XCTAssertEqual(scan([event("old"), event("new", 4, title: "Other")], &log).map(\.title), ["Other"])
    }

    /// A hold the agent ignored becomes a meeting: it alerts. A new time alone changes nothing, nor does anything on the user's own Ignore.
    func testAnAgentsIgnoreEndsWhenTheEventBecomesAnother() throws {
        let hold = event("hold", title: "Hold")
        var guests = hold, link = hold, place = hold, renamed = hold
        (guests.guests, link.hasVideoLink, place.hasLocation, renamed.title) = (5, true, true, "Contract signing")
        for (changed, maker, silent) in [(guests, EventDecision.Maker.agent, false), (link, .agent, false), (place, .agent, false), (renamed, .agent, false),
                                         (event("hold", 6, title: " hold "), .agent, true), (renamed, .user, true)] {
            var log = NewEventLog()
            _ = scan([], &log, at: base)
            log.record(try XCTUnwrap(scan([hold], &log).first), action: .ignore, maker: maker, reason: "Nobody else.", told: true, now: later)
            log = try JSONDecoder().decode(NewEventLog.self, from: JSONEncoder().encode(log))
            XCTAssertEqual(log.ignores(hold.id, basis: changed.basis), silent, "before the next scan, and while the setting is off")
            XCTAssertTrue(scan([changed], &log).isEmpty)
            XCTAssertEqual(log.ignores(hold.id, basis: changed.basis), silent, changed.title)
            XCTAssertEqual(log.decisions.first?.action, silent ? .ignore : .alert)
        }
    }

    /// No scan runs while the setting is off. In a series only the changed occurrence alerts.
    func testAChangedOccurrenceAlertsWithoutAScanAndTheOthersStaySilent() throws {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        let weekly = [2.0, 9, 16].map { event("weekly", $0, title: "Hold", repeating: true) }
        log.record(try XCTUnwrap(scan(weekly, &log).first), action: .ignore, maker: .agent, reason: "Nobody else.", told: true, now: later)
        var signing = event("weekly", 2, title: "Contract signing", repeating: true)
        signing.guests = 5
        XCTAssertFalse(log.ignores(signing.id, basis: signing.basis))
        XCTAssertTrue(scan([signing] + weekly.dropFirst(), &log).isEmpty)
        XCTAssertFalse(log.ignores(signing.id, basis: signing.basis))
        XCTAssertTrue(log.ignores(weekly[1].id, basis: weekly[1].basis))
        XCTAssertEqual(log.decisions.first?.title, "Hold", "what was ignored, not what alerts")
        log.setAction(signing.id, .ignore, now: later)
        XCTAssertTrue(log.ignores(signing.id, basis: signing.basis), "the user's own")
    }

    func testACopyIsSilentOnlyWhileItIsOne() throws {
        var log = NewEventLog()
        let calendars: Set<String> = ["work", "personal"]
        _ = scan([], &log, at: base, calendars: calendars)
        let pair = [event("a"), event("b", calendar: "personal")]
        let item = try XCTUnwrap(scan(pair, &log, calendars: calendars).first)
        log.record(item, action: .ignore, maker: .agent, reason: "", told: true, now: later)
        let copy = try XCTUnwrap(item.ids.first { $0 != item.id })
        XCTAssertTrue(log.ignores(copy, isTwin: { $0 == item.id }))
        XCTAssertFalse(log.ignores(copy, isTwin: { _ in false }), "it moved away from the other one")
        log.setAction(item.id, .alert, now: later.addingTimeInterval(1))
        XCTAssertFalse(log.ignores(copy, isTwin: { _ in true }))
        XCTAssertEqual(log.decisions.map(\.maker), [.user])
    }

    func testTwoSourcesOfASeriesAskOnceAndAResyncLaterDoesNot() throws {
        var log = NewEventLog()
        let calendars: Set<String> = ["work", "personal"]
        _ = scan([], &log, at: base, calendars: calendars)
        let series = [2.0, 9, 16].map { event("series", $0, repeating: true) }
        let shorter = [2.0, 9].map { event("other", $0, calendar: "personal", repeating: true) }
        let item = try XCTUnwrap(scan(series + shorter, &log, calendars: calendars).first)
        XCTAssertEqual(item.ids.count, 2)
        log.markSeen(item, now: later)
        // MeetAlert quits here. The first occurrence is over, and the account came back with other ids.
        let resynced = [9.0, 16].map { event("resynced", $0, repeating: true) }
        XCTAssertTrue(scan(resynced, &log, at: base.addingTimeInterval(4 * day), calendars: calendars).isEmpty)
    }

    func testAFilteredOccurrenceNeverStandsForItsSeries() throws {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        let declined = event("series", 2, title: "Private words", repeating: true, filtered: true)
        let item = try XCTUnwrap(scan([declined, event("series", 9, title: "Sync", repeating: true)], &log).first)
        XCTAssertEqual(item.title, "Sync")
        XCTAssertEqual(item.start, base.addingTimeInterval(9 * day))
    }

    /// The question is about the one-off: its answer never lands on the declined series beside it.
    func testADeclinedLookAlikeIsNoCopy() throws {
        for (oneOff, series) in [("a", "b"), ("b", "a")] {
            var log = NewEventLog()
            _ = scan([], &log, at: base)
            let mine = event(oneOff, title: "Review")
            let item = try XCTUnwrap(scan([mine, event(series, title: "Review", repeating: true, filtered: true)], &log).first)
            XCTAssertEqual(item.id, identity(mine))
            XCTAssertEqual(item.ids, [identity(mine)])
        }
    }

    /// A lunch block and a lunch with clients at the same time are two events.
    func testOnlyTheSameKindOfEventInAnotherCalendarIsACopy() {
        let calendars: Set<String> = ["work", "personal"]
        var client = event("client", title: "Lunch", calendar: "personal")
        client.guests = 3
        var free = event("free", title: "Lunch", calendar: "personal")
        free.availability = "free"
        for other in [client, free, event("one-off", title: "Lunch"), event("weekly", title: "Lunch", calendar: "personal", repeating: true)] {
            var log = NewEventLog()
            _ = scan([], &log, at: base, calendars: calendars)
            let mine = event("mine", title: "Lunch")
            XCTAssertEqual(Set(scan([mine, other], &log, calendars: calendars).map(\.ids)), [[identity(mine)], [identity(other)]])
        }
    }

    func testTwoSeriesThatOnlyMeetSometimesAreNotCopies() {
        var log = NewEventLog()
        let calendars: Set<String> = ["work", "personal"]
        _ = scan([], &log, at: base, calendars: calendars)
        let weekly = [2.0, 9, 16, 23].map { event("weekly", $0, title: "Review", calendar: "personal", repeating: true) }
        let monthly = [2.0, 27].map { event("monthly", $0, title: "Review", repeating: true) }
        XCTAssertEqual(scan(weekly + monthly, &log, calendars: calendars).map(\.ids.count), [1, 1])
        // Every second week of the same series of days.
        let biweekly = [2.0, 16].map { event("biweekly", $0, title: "Review", repeating: true) }
        log = NewEventLog()
        _ = scan([], &log, at: base, calendars: calendars)
        XCTAssertEqual(scan(weekly + biweekly, &log, calendars: calendars).map(\.ids.count), [1, 1])
    }

    func testADailySeriesResyncedAfterTwoWeeksIsKnown() {
        var log = NewEventLog()
        let end = base.addingTimeInterval(365 * day)
        _ = scan((0..<360).map { event("daily", Double($0) + 0.5, repeating: true) }, &log, at: base, until: end)
        let back = base.addingTimeInterval(14 * day)
        XCTAssertTrue(scan((14..<360).map { event("other-id", Double($0) + 0.5, repeating: true) }, &log, at: back, until: back.addingTimeInterval(365 * day)).isEmpty)
    }

    /// A full calendar: 30 daily series and 1,000 single events over a year.
    func testAYearOfEventsIsQuick() {
        var log = NewEventLog()
        let events = (0..<30).flatMap { series in (0..<365).map { event("series-\(series)", Double($0) + Double(series) / 48, title: "Daily \(series)", repeating: true) } }
            + (0..<1000).map { event("single-\($0)", Double($0) / 3, title: "Single \($0)") }
        let hashed = events.map { $0.hashed() }
        let end = base.addingTimeInterval(365 * day)
        _ = scan(hashed, &log, at: base, until: end)
        let began = Date()
        _ = scan(hashed, &log, until: end)
        let seconds = Date().timeIntervalSince(began)
        print("SCAN", hashed.count, "events", Int(seconds * 1000), "ms,", (try? JSONEncoder().encode(log).count / 1024) ?? 0, "KB")
        XCTAssertLessThan(seconds, 1)
    }

    func testAnUntoldDecisionIsNotPruned() throws {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        for (index, item) in scan((0..<25).map { event("alert-\($0)", 3, title: "Fixture \($0)") }, &log).enumerated() {
            log.record(item, action: .alert, maker: .agent, reason: "", told: false, now: later.addingTimeInterval(Double(index)))
        }
        log.prune(now: later)
        XCTAssertEqual(log.decisions.count, 25)
    }

    func testFreshCalendarsEmptyScanAndReenabledCalendars() {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        let before = log
        XCTAssertTrue(scan([event("event")], &log, calendars: []).isEmpty)
        XCTAssertEqual(log, before)
        let personal = event("new-calendar", calendar: "personal")
        let calendars: Set<String> = ["work", "personal"]
        let work = event("work-event", 4)
        XCTAssertEqual(scan([personal, work], &log, calendars: calendars).map(\.id), [identity(work)])
        XCTAssertNotNil(log.seen[identity(personal)])
        _ = scan([], &log)
        XCTAssertNil(log.calendars["personal"])
        XCTAssertTrue(scan([event("returning-calendar", calendar: "personal")], &log, calendars: calendars).isEmpty)
        XCTAssertEqual(log.calendars["personal"], later)
    }

    func testHorizonAndLongGapBetweenScans() {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        let reopened = base.addingTimeInterval(14 * day)
        let slidIntoView = event("slide", 30)
        let first = event("first", 15)
        let second = event("second", 20)
        let ended = event("ended", 12)
        XCTAssertEqual(scan([second, slidIntoView, ended, first], &log, at: reopened,
                            until: reopened.addingTimeInterval(30 * day)).map(\.id), [identity(first), identity(second)])
        XCTAssertNotNil(log.seen[identity(slidIntoView)])
        XCTAssertNotNil(log.seen[identity(ended)])
    }

    func testFilteredEventBecomesKnownButPartiallyFilteredSeriesStillAsks() {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        let filtered = event("filtered", filtered: true)
        let partial = event("partial", 2, repeating: true, filtered: true)
        let unfiltered = event("partial", 4, repeating: true)
        XCTAssertEqual(scan([filtered, partial, unfiltered], &log).map(\.id), [identity(partial)])
        XCTAssertTrue(scan([event("filtered", title: "Renamed")], &log).isEmpty)
    }

    func testTolerantDecodeDropsOnlyBadDecisionsAndDefaultsWrongFields() throws {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        let item = try XCTUnwrap(scan([event("added")], &log).first)
        log.record(item, action: .alert, maker: .nobody, reason: "", told: false, now: later)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(log)) as? [String: Any])
        let decisions = try XCTUnwrap(json["decisions"] as? [[String: Any]])
        json["calendars"] = "bad"
        json["horizon"] = []
        json["calls"] = "wrong"
        json["pausedUntil"] = false
        json["decisions"] = [["action": "bad"], decisions[0], NSNull(), "bad"]
        let decoded = try JSONDecoder().decode(NewEventLog.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.decisions, log.decisions)
        XCTAssertEqual(decoded.seen, log.seen)
        XCTAssertTrue(decoded.calendars.isEmpty)
        XCTAssertNil(decoded.horizon)
        XCTAssertNil(decoded.pausedUntil)
        XCTAssertEqual(decoded.calls, 0)
        XCTAssertEqual(try JSONDecoder().decode(NewEventLog.self, from: Data("{}".utf8)), NewEventLog())
    }

    func testPruneKeepsLiveIgnoresAndNewestTwentyOtherDecisions() throws {
        var log = NewEventLog()
        _ = scan([], &log, at: base)
        let inputs = (0..<25).map { event("alert-\($0)", 3, title: "Fixture \($0)") }
        let oneOff = event("one-off", 2)
        let repeatEvent = event("repeat", 2, title: "Weekly", repeating: true)
        let active = event("active", 4)
        let output = scan(inputs + [oneOff, repeatEvent, active], &log)
        for input in inputs + [oneOff, repeatEvent, active] {
            let item = try XCTUnwrap(output.first { $0.id == identity(input) })
            let isIgnore = [oneOff, repeatEvent, active].contains(input)
            let timestamp = isIgnore ? later.addingTimeInterval(-1) : later.addingTimeInterval(Double(log.decisions.count))
            log.record(item, action: isIgnore ? .ignore : .alert, maker: .user, reason: "", told: true, now: timestamp)
        }
        log.seen["old"] = 0
        let pruneDate = base.addingTimeInterval(4 * day)
        let dayNumber = Int(pruneDate.timeIntervalSince1970 / day)
        log.seen["boundary"] = dayNumber - 400
        log.prune(now: pruneDate)
        XCTAssertNil(log.seen["old"])
        XCTAssertNotNil(log.seen["boundary"])
        XCTAssertEqual(log.decisions.count, 22)
        XCTAssertTrue(log.ignores(identity(repeatEvent)))
        XCTAssertTrue(log.ignores(identity(active)))
        XCTAssertFalse(log.ignores(identity(oneOff)))
        XCTAssertEqual(log.decisions.first?.id, identity(inputs[24]))
    }

    func testCallLimitResetsAndPauseExpires() {
        var log = NewEventLog()
        for _ in 0..<NewEventLog.dailyCalls { XCTAssertTrue(log.takeCall(now: base)) }
        XCTAssertFalse(log.takeCall(now: base))
        let tomorrow = base.addingTimeInterval(day)
        log.pausedUntil = tomorrow.addingTimeInterval(1)
        XCTAssertFalse(log.takeCall(now: tomorrow))
        XCTAssertEqual(log.calls, 0)
        XCTAssertTrue(log.takeCall(now: tomorrow.addingTimeInterval(1)))
        XCTAssertEqual(log.calls, 1)
    }
}
