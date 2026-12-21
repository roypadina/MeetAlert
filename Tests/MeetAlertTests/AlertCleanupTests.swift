import Foundation
import XCTest
@testable import MeetAlert

@MainActor
final class AlertCleanupTests: XCTestCase {
    private func meeting(_ id: String, start: Date = Date().addingTimeInterval(600),
                         series: String? = nil) -> Store.Meeting {
        Store.Meeting(key: "\(id)|\(Int(start.timeIntervalSince1970))", title: "Synthetic meeting",
                      start: start, end: start.addingTimeInterval(1800), hasPhysicalLocation: false,
                      joinURL: nil, seriesId: series, calendarTitle: "Test", calendarColor: nil)
    }

    private func withStore(state: Store.Persisted = Store.Persisted(),
                           tasks: [String: Task<Void, Never>] = [:],
                           _ body: (Store, URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            for task in tasks.values { task.cancel() }
            try? FileManager.default.removeItem(at: dir)
        }
        let store = Store(configDir: dir, persisted: state, escalationTasks: tasks)
        // Ignore refreshes the menu through tick(); keep that refresh away from EventKit.
        store.calendarAccessDenied = true
        try body(store, dir.appendingPathComponent("state.json"))
    }

    private func savedState(_ url: URL) throws -> Store.Persisted {
        try JSONDecoder().decode(Store.Persisted.self, from: Data(contentsOf: url))
    }

    private func pendingTask() -> Task<Void, Never> {
        Task { try? await Task.sleep(for: .seconds(3600)) }
    }

    func testTravelLeadAlertNeverRingsUntilNextOffset() throws {
        let start = Date().addingTimeInterval(3600)
        let m = Store.Meeting(key: "travel|\(Int(start.timeIntervalSince1970))", title: "Office visit",
                              start: start, end: start.addingTimeInterval(1800), hasPhysicalLocation: true,
                              joinURL: nil, seriesId: nil, calendarTitle: "Test", calendarColor: nil)
        try withStore { store, _ in
            store.config.alertMinutesBefore = [3, 0]
            store.config.travelLeadMinutes = 30
            XCTAssertEqual(store.quietUntil(m, alertKey: "\(m.key)@30"), start.addingTimeInterval(-180))
            XCTAssertNil(store.quietUntil(m, alertKey: "\(m.key)@3"))
            XCTAssertNil(store.quietUntil(m, alertKey: "\(m.key)@0"))
            store.config.alertMinutesBefore = [30, 0]  // same minute is also a regular offset → may ring
            XCTAssertNil(store.quietUntil(m, alertKey: "\(m.key)@30"))
            store.config.alertMinutesBefore = [60]  // travel lead is the last alert → nothing takes over, may ring
            XCTAssertNil(store.quietUntil(m, alertKey: "\(m.key)@30"))
        }
    }

    func testHeadsUpAlertIsQuietUntilTheNextOffset() throws {
        let start = Date().addingTimeInterval(3600)
        let m = Store.Meeting(key: "heads|\(Int(start.timeIntervalSince1970))", title: "Sync",
                              start: start, end: start.addingTimeInterval(1800), hasPhysicalLocation: false,
                              joinURL: nil, seriesId: nil, calendarTitle: "Test", calendarColor: nil)
        try withStore { store, _ in
            store.config.alertMinutesBefore = [3, 0]
            XCTAssertEqual(store.offsets(for: m), [3, 0])  // off = today's offsets
            store.config.headsUpMinutes = 10
            XCTAssertEqual(store.offsets(for: m), [3, 0, 10])
            XCTAssertEqual(store.quietUntil(m, alertKey: "\(m.key)@10"), start.addingTimeInterval(-180))
            XCTAssertNil(store.quietUntil(m, alertKey: "\(m.key)@3"))
            store.config.headsUpMinutes = 3  // same minute as a regular offset → no duplicate, stays regular
            XCTAssertEqual(store.offsets(for: m), [3, 0])
            XCTAssertNil(store.quietUntil(m, alertKey: "\(m.key)@3"))
            store.config.alertMinutesBefore = [30]
            store.config.headsUpMinutes = 10  // heads-up is the last alert → nothing takes over, may ring
            XCTAssertNil(store.quietUntil(m, alertKey: "\(m.key)@10"))
        }
    }

    func testDismissedHeadsUpSkipsTheRingButKeepsTheAtStartAlert() throws {
        let m = meeting("headsup", start: Date().addingTimeInterval(3600))
        try withStore { store, url in
            store.config.alertMinutesBefore = [3, 0]
            store.config.headsUpMinutes = 10
            store.ack("\(m.key)@10", onMac: false)
            let keys = try savedState(url).alertedKeys
            XCTAssertFalse(keys.contains("\(m.key)@dismissed"))
            XCTAssertTrue(keys.isSuperset(of: ["\(m.key)@3", "\(m.key)@quiet"]))  // 3-min alert skipped, no ring
            var shown: [String] = []
            store.presentPanelForTesting = { shown.append($0) }
            store.processAlerts(m, now: m.start.addingTimeInterval(-180))
            XCTAssertEqual(shown, [])
            store.processAlerts(m, now: m.start)
            XCTAssertEqual(shown, ["\(m.key)@0"])  // the at-start alert still comes
            store.ack("\(m.key)@0", onMac: false)  // answering that one ends the meeting as before
            XCTAssertTrue(try savedState(url).alertedKeys.contains("\(m.key)@dismissed"))
        }
    }

    func testDismissedHeadsUpWithoutAnAtStartAlertEndsTheMeeting() throws {
        let m = meeting("headsup-only", start: Date().addingTimeInterval(3600))
        try withStore { store, url in
            store.config.alertMinutesBefore = [3]
            store.config.headsUpMinutes = 10
            store.ack("\(m.key)@10", onMac: false)
            XCTAssertTrue(try savedState(url).alertedKeys.contains("\(m.key)@dismissed"))
        }
    }

    func testJoinFromHeadsUpEndsTheMeetingAndLeavesOthersAlone() throws {
        let m = meeting("joined", start: Date().addingTimeInterval(3600))
        let other = meeting("other", start: m.start)
        let key = "\(m.key)@10", otherKey = "\(other.key)@10"
        let task = pendingTask(), otherTask = pendingTask()
        try withStore(tasks: [key: task, otherKey: otherTask]) { store, url in
            store.config.alertMinutesBefore = [3, 0]
            store.config.headsUpMinutes = 10
            store.showingAlerts = [(key, m), (otherKey, other)]
            store.ack(key, joined: true)  // panel Join and the Current Alert menu's Join
            let keys = try savedState(url).alertedKeys
            XCTAssertTrue(keys.contains("\(m.key)@dismissed"))
            XCTAssertFalse(keys.contains("\(m.key)@quiet"))  // not the heads-up Dismiss path
            XCTAssertTrue(task.isCancelled)
            XCTAssertFalse(otherTask.isCancelled)
            XCTAssertEqual(store.showingAlerts.map(\.key), [otherKey])
            var shown: [String] = []
            store.presentPanelForTesting = { shown.append($0) }
            for now in [m.start.addingTimeInterval(-180), m.start] {
                store.processAlerts(m, now: now)
                store.processAlerts(other, now: now)
            }
            XCTAssertEqual(shown, ["\(other.key)@3", "\(other.key)@0"])  // no more alerts for the joined one
        }
    }

    func testJoinFromNextUpBeforeAnyAlertEndsOnlyThisOccurrence() throws {
        let m = meeting("standup", series: "standup")
        let next = meeting("standup", start: m.start.addingTimeInterval(24 * 3600), series: "standup")
        try withStore { store, url in
            store.config.alertMinutesBefore = [3, 0]
            store.join(m)
            XCTAssertTrue(try savedState(url).alertedKeys.contains("\(m.key)@dismissed"))
            var shown: [String] = []
            store.presentPanelForTesting = { shown.append($0) }
            store.processAlerts(m, now: m.start.addingTimeInterval(-180))
            store.processAlerts(m, now: m.start)
            XCTAssertEqual(shown, [])
            store.processAlerts(next, now: next.start.addingTimeInterval(-180))
            XCTAssertEqual(shown, ["\(next.key)@3"])  // the next occurrence still alerts
        }
    }

    func testJoinFromNextUpStopsTheShowingAlertAndItsSnooze() throws {
        let m = meeting("live")
        let key = "\(m.key)@3", task = pendingTask()
        var state = Store.Persisted()
        state.alertedKeys = [key]
        state.snoozedUntil = ["\(m.key)@10": m.start]
        try withStore(state: state, tasks: [key: task]) { store, url in
            store.config.alertMinutesBefore = [3, 0]
            store.config.headsUpMinutes = 10
            store.showingAlerts = [(key, m)]
            store.join(m)
            XCTAssertTrue(task.isCancelled)
            XCTAssertTrue(store.showingAlerts.isEmpty)
            let saved = try savedState(url)
            XCTAssertTrue(saved.snoozedUntil.isEmpty)
            XCTAssertTrue(saved.alertedKeys.contains("\(m.key)@dismissed"))
        }
    }

    func testAckForgetsTheUrgentPushEitherWay() throws {
        let m = meeting("rang"), other = meeting("other")
        try withStore { store, _ in
            store.lastUrgentPush = [m.key: Date(), other.key: Date()]
            store.ack("\(m.key)@3", onMac: false)
            XCTAssertNil(store.lastUrgentPush[m.key])
            XCTAssertNotNil(store.lastUrgentPush[other.key])
        }
    }

    func testDismissClearsAllOffsetsButPreservesOtherOccurrences() throws {
        let m = meeting("series", series: "series")
        let next = meeting("series", start: m.start.addingTimeInterval(3600), series: "series")
        let other = meeting("other", start: m.start)
        let selected = "\(m.key)@3", reShown = "\(m.key)@0", taskOnly = "\(m.key)@10"
        let otherKey = "\(other.key)@3", nextKey = "\(next.key)@3"
        let selectedTask = pendingTask(), hiddenTask = pendingTask(), otherTask = pendingTask()
        var state = Store.Persisted()
        state.alertedKeys = [selected, reShown, taskOnly]
        state.snoozedUntil = ["\(m.key)@30": m.start, otherKey: other.start, nextKey: next.start]

        try withStore(state: state, tasks: [selected: selectedTask, taskOnly: hiddenTask, otherKey: otherTask]) { store, url in
            store.showingAlerts = [(selected, m), (reShown, m), (otherKey, other), (nextKey, next)]
            store.ack(selected)

            XCTAssertEqual(Set(store.showingAlerts.map(\.key)), [otherKey, nextKey])
            XCTAssertTrue(selectedTask.isCancelled)
            XCTAssertTrue(hiddenTask.isCancelled)
            XCTAssertFalse(otherTask.isCancelled)
            let saved = try savedState(url)
            XCTAssertTrue(saved.alertedKeys.contains("\(m.key)@dismissed"))
            XCTAssertFalse(saved.alertedKeys.contains("\(next.key)@dismissed"))
            XCTAssertEqual(saved.snoozedUntil, [otherKey: other.start, nextKey: next.start])
        }
    }

    func testIgnoreOccurrenceClearsTasklessPanelsAndPendingSnoozes() throws {
        let m = meeting("series", series: "series")
        let next = meeting("series", start: m.start.addingTimeInterval(3600), series: "series")
        let panelKey = "\(m.key)@3", taskKey = "\(m.key)@0", nextKey = "\(next.key)@3"
        let task = pendingTask(), nextTask = pendingTask()
        var state = Store.Persisted()
        state.snoozedUntil = ["\(m.key)@10": m.start, nextKey: next.start]

        try withStore(state: state, tasks: [taskKey: task, nextKey: nextTask]) { store, url in
            store.showingAlerts = [(panelKey, m), (nextKey, next)]
            store.ignoreOccurrence(m)

            XCTAssertEqual(store.showingAlerts.map(\.key), [nextKey])
            XCTAssertTrue(task.isCancelled)
            XCTAssertFalse(nextTask.isCancelled)
            let saved = try savedState(url)
            XCTAssertEqual(saved.ignoredKeys, [m.key])
            XCTAssertTrue(saved.ignoredSeriesIds.isEmpty)
            XCTAssertEqual(saved.snoozedUntil, [nextKey: next.start])
        }
    }

    func testIgnoreSeriesClearsEveryOccurrenceIncludingSnoozedOnlyOnes() throws {
        let m = meeting("series", series: "series")
        let next = meeting("series", start: m.start.addingTimeInterval(3600), series: "series")
        let later = meeting("series", start: m.start.addingTimeInterval(7200), series: "series")
        let other = meeting("series-other", start: m.start, series: "series-other")
        let selected = "\(m.key)@3", nextKey = "\(next.key)@0", laterKey = "\(later.key)@3"
        let otherKey = "\(other.key)@3"
        let selectedTask = pendingTask(), nextTask = pendingTask(), otherTask = pendingTask()
        var state = Store.Persisted()
        state.snoozedUntil = [selected: m.start, laterKey: later.start, otherKey: other.start]

        try withStore(state: state, tasks: [selected: selectedTask, nextKey: nextTask, otherKey: otherTask]) { store, url in
            store.showingAlerts = [(selected, m), ("\(next.key)@3", next), (otherKey, other)]
            store.ignoreForever(m)

            XCTAssertEqual(store.showingAlerts.map(\.key), [otherKey])
            XCTAssertTrue(selectedTask.isCancelled)
            XCTAssertTrue(nextTask.isCancelled)
            XCTAssertFalse(otherTask.isCancelled)
            let saved = try savedState(url)
            XCTAssertEqual(saved.ignoredSeriesIds, ["series"])
            XCTAssertEqual(saved.snoozedUntil, [otherKey: other.start])
        }
    }

    func testIgnoreForeverForOneOffUsesOccurrenceCleanup() throws {
        let m = meeting("one-off")
        let key = "\(m.key)@3"
        try withStore { store, url in
            store.showingAlerts = [(key, m)]
            store.ignoreForever(m)
            XCTAssertTrue(store.showingAlerts.isEmpty)
            XCTAssertEqual(try savedState(url).ignoredKeys, [m.key])
        }
    }

    func testSnoozeOnlyStopsSelectedOffset() throws {
        let m = meeting("meeting")
        let key = "\(m.key)@3", sibling = "\(m.key)@0"
        let task = pendingTask(), siblingTask = pendingTask()
        try withStore(tasks: [key: task, sibling: siblingTask]) { store, url in
            store.showingAlerts = [(key, m), (sibling, m)]
            let before = Date()
            store.snooze(m, alertKey: key, minutes: 1)

            XCTAssertEqual(store.showingAlerts.map(\.key), [sibling])
            XCTAssertTrue(task.isCancelled)
            XCTAssertFalse(siblingTask.isCancelled)
            let saved = try savedState(url)
            let due = try XCTUnwrap(saved.snoozedUntil[key])
            XCTAssertGreaterThanOrEqual(due, before.addingTimeInterval(60))
            XCTAssertLessThanOrEqual(due, Date().addingTimeInterval(60))
            XCTAssertFalse(saved.alertedKeys.contains("\(m.key)@dismissed"))
        }
    }

    func testSnoozeUntilStartOnlyStopsSelectedOffset() throws {
        let m = meeting("meeting")
        let key = "\(m.key)@3", sibling = "\(m.key)@0"
        let task = pendingTask(), siblingTask = pendingTask()
        try withStore(tasks: [key: task, sibling: siblingTask]) { store, url in
            store.showingAlerts = [(key, m), (sibling, m)]
            store.snoozeUntilStart(m, alertKey: key)

            XCTAssertEqual(store.showingAlerts.map(\.key), [sibling])
            XCTAssertTrue(task.isCancelled)
            XCTAssertFalse(siblingTask.isCancelled)
            let saved = try savedState(url)
            XCTAssertEqual(saved.snoozedUntil[key], m.start)
            XCTAssertFalse(saved.alertedKeys.contains("\(m.key)@dismissed"))
        }
    }
    func testNewOffsetReplacesEarlierPopupAndItsEscalation() throws {
        let m = meeting("series", series: "series")
        let next = meeting("series", start: m.start.addingTimeInterval(3600), series: "series")
        let earlier = "\(m.key)@3", current = "\(m.key)@0", nextKey = "\(next.key)@3"
        let earlierTask = pendingTask(), nextTask = pendingTask()
        var state = Store.Persisted()
        state.snoozedUntil = [earlier: m.start, nextKey: next.start]
        try withStore(state: state, tasks: [earlier: earlierTask, nextKey: nextTask]) { store, url in
            store.showingAlerts = [(earlier, m), (nextKey, next)]
            XCTAssertTrue(store.preparePanel(m, alertKey: current, resumingSnooze: false))
            XCTAssertEqual(Set(store.showingAlerts.map(\.key)), [current, nextKey])
            XCTAssertTrue(earlierTask.isCancelled)
            XCTAssertFalse(nextTask.isCancelled)
            let saved = try savedState(url)
            XCTAssertEqual(saved.snoozedUntil, [nextKey: next.start])
            XCTAssertFalse(saved.alertedKeys.contains("\(m.key)@dismissed"))
        }
    }

    func testSnoozeResumingDoesNotReplaceAnAlreadyVisibleReminder() throws {
        let m = meeting("meeting")
        let current = "\(m.key)@0", snoozed = "\(m.key)@3"
        let currentTask = pendingTask()
        try withStore(tasks: [current: currentTask]) { store, _ in
            store.showingAlerts = [(current, m)]
            XCTAssertFalse(store.preparePanel(m, alertKey: snoozed, resumingSnooze: true))
            XCTAssertEqual(store.showingAlerts.map(\.key), [current])
            XCTAssertFalse(currentTask.isCancelled)
        }
    }

    func testRepeatedPresentationDoesNotDuplicateOrCancelCurrentReminder() throws {
        let m = meeting("meeting")
        let key = "\(m.key)@0"
        let task = pendingTask()
        try withStore(tasks: [key: task]) { store, _ in
            store.showingAlerts = [(key, m)]
            XCTAssertFalse(store.preparePanel(m, alertKey: key, resumingSnooze: false))
            XCTAssertEqual(store.showingAlerts.map(\.key), [key])
            XCTAssertFalse(task.isCancelled)
        }
    }

    func testDifferentMeetingsWithSameTitleStillGetSeparatePopups() throws {
        let a = meeting("a"), b = meeting("b")
        try withStore { store, _ in
            XCTAssertTrue(store.preparePanel(a, alertKey: "\(a.key)@3", resumingSnooze: true))
            XCTAssertTrue(store.preparePanel(b, alertKey: "\(b.key)@3", resumingSnooze: true))
            XCTAssertEqual(store.showingAlerts.count, 2)
        }
    }

    func testOffsetDueWhenASnoozeEndsOpensOnlyTheNewPopup() throws {
        let m = meeting("meeting")
        let earlier = "\(m.key)@3", current = "\(m.key)@0"
        var state = Store.Persisted()
        state.alertedKeys = [earlier]
        state.snoozedUntil = [earlier: m.start]  // Snooze 5m on the 3-min alert is capped to the start
        try withStore(state: state) { store, url in
            var shown: [String] = []
            store.presentPanelForTesting = { shown.append($0) }
            store.processAlerts(m, now: m.start)
            XCTAssertEqual(shown, [current])  // the snoozed popup never reopens just to be replaced
            XCTAssertEqual(store.showingAlerts.map(\.key), [current])
            XCTAssertTrue(try savedState(url).snoozedUntil.isEmpty)
        }
    }

    func testOccurrenceTokensCoverEveryOffsetOfThatOccurrenceOnly() throws {
        let m = meeting("series", series: "series")
        let next = meeting("series", start: m.start.addingTimeInterval(3600), series: "series")
        try withStore { store, _ in
            XCTAssertEqual(store.occurrenceTokens(m), [Store.hashToken("\(m.key)@3"), Store.hashToken("\(m.key)@0")])
            XCTAssertTrue(store.occurrenceTokens(m).isDisjoint(with: store.occurrenceTokens(next)))
        }
    }

    func testAutoDismissAtEndCancelsAllOffsetsAndPreservesOtherMeetings() throws {
        let m = meeting("series", series: "series")
        let next = meeting("series", start: m.start.addingTimeInterval(3600), series: "series")
        let key = "\(m.key)@3", nextKey = "\(next.key)@3"
        let task = pendingTask(), nextTask = pendingTask()
        var state = Store.Persisted()
        state.alertedKeys = [key]
        state.snoozedUntil = ["\(m.key)@0": m.end.addingTimeInterval(60), nextKey: next.start]
        try withStore(state: state, tasks: [key: task, nextKey: nextTask]) { store, url in
            store.showingAlerts = [(key, m), (nextKey, next)]
            store.dismissExpiredAlerts(meetings: [m, next], now: m.end.addingTimeInterval(-1))
            XCTAssertEqual(store.showingAlerts.count, 2)
            XCTAssertFalse(task.isCancelled)
            store.dismissExpiredAlerts(meetings: [m, next], now: m.end)
            XCTAssertEqual(store.showingAlerts.map(\.key), [nextKey])
            XCTAssertTrue(task.isCancelled)
            XCTAssertFalse(nextTask.isCancelled)
            let saved = try savedState(url)
            XCTAssertEqual(saved.snoozedUntil, [nextKey: next.start])
            XCTAssertTrue(saved.alertedKeys.contains("\(m.key)@dismissed"))
            XCTAssertFalse(saved.alertedKeys.contains("\(next.key)@dismissed"))
        }
    }

    func testWakeCleanupClosesTasklessAlertOutsideCalendarQuery() throws {
        let m = meeting("old", start: Date().addingTimeInterval(-4 * 3600))
        try withStore { store, _ in
            store.showingAlerts = [("\(m.key)@0", m)]
            // tick() must sweep visible windows even when upcoming() no longer returns the event.
            store.tick()
            XCTAssertTrue(store.showingAlerts.isEmpty)
        }
    }

    func testRefreshedMeetingEndExtendsVisibleAlert() throws {
        let m = meeting("extended")
        let extended = Store.Meeting(key: m.key, title: m.title, start: m.start,
                                    end: m.end.addingTimeInterval(3600), hasPhysicalLocation: false,
                                    joinURL: nil, seriesId: nil, calendarTitle: "Test", calendarColor: nil)
        try withStore { store, _ in
            store.showingAlerts = [("\(m.key)@0", m)]
            store.dismissExpiredAlerts(meetings: [extended], now: m.end)
            XCTAssertEqual(store.showingAlerts.count, 1)
            store.dismissExpiredAlerts(meetings: [], now: m.end.addingTimeInterval(60))
            XCTAssertEqual(store.showingAlerts.count, 1)  // retain refreshed dates if access disappears
            store.dismissExpiredAlerts(meetings: [], now: extended.end)
            XCTAssertTrue(store.showingAlerts.isEmpty)
        }
    }

    func testCustomTimeoutUsesMeetingStartAndDoesNotRestartForLaterOffset() throws {
        let m = meeting("custom")
        try withStore { store, _ in
            store.config.autoDismiss = .afterStart
            store.config.autoDismissMinutes = 5
            let key = "\(m.key)@-4"
            store.showingAlerts = [(key, m)]
            store.dismissExpiredAlerts(meetings: [], now: m.start.addingTimeInterval(299))
            XCTAssertEqual(store.showingAlerts.map(\.key), [key])
            store.dismissExpiredAlerts(meetings: [], now: m.start.addingTimeInterval(300))
            XCTAssertTrue(store.showingAlerts.isEmpty)
        }
    }

    func testExpiredRestoredSnoozeNeverPresentsOrRearms() throws {
        let m = meeting("snoozed")
        let key = "\(m.key)@3"
        var state = Store.Persisted()
        state.alertedKeys = [key]
        state.snoozedUntil = [key: m.start.addingTimeInterval(301)]
        try withStore(state: state) { store, url in
            store.config.autoDismiss = .afterStart
            store.config.autoDismissMinutes = 5
            store.presentPanelForTesting = { _ in XCTFail("An expired snooze must not reopen") }
            store.processAlerts(m, now: m.start.addingTimeInterval(301))
            XCTAssertTrue(store.showingAlerts.isEmpty)
            let saved = try savedState(url)
            XCTAssertTrue(saved.snoozedUntil.isEmpty)
            XCTAssertTrue(saved.alertedKeys.contains("\(m.key)@dismissed"))
            XCTAssertEqual(saved.meetingsCaught, 0)
        }
    }

    func testCatchUpDoesNotFireAfterAutoDismissDeadline() throws {
        let m = meeting("catch-up")
        try withStore { store, _ in
            store.config.autoDismiss = .afterStart
            store.config.autoDismissMinutes = 5
            store.config.lateAlertMinutes = 30
            store.presentPanelForTesting = { _ in XCTFail("Catch-up must respect auto-dismiss") }
            store.processAlerts(m, now: m.start.addingTimeInterval(300))
            XCTAssertTrue(store.showingAlerts.isEmpty)
        }
    }

    func testNeverKeepsOldAlertAndAllowsSnoozes() throws {
        let m = meeting("never")
        let key = "\(m.key)@0"
        var state = Store.Persisted()
        state.alertedKeys = [key]
        state.snoozedUntil = [key: m.end.addingTimeInterval(60)]
        try withStore(state: state) { store, _ in
            store.config.autoDismiss = .never
            var shown: [String] = []
            store.presentPanelForTesting = { shown.append($0) }
            store.processAlerts(m, now: m.end.addingTimeInterval(60))
            XCTAssertEqual(shown, [key])
            store.dismissExpiredAlerts(meetings: [], now: m.end.addingTimeInterval(3600))
            XCTAssertEqual(store.showingAlerts.map(\.key), [key])
        }
    }

    func testZeroLengthEventStillFiresAtStartAlert() throws {
        let start = Date().addingTimeInterval(600)
        let m = Store.Meeting(key: "zero|\(Int(start.timeIntervalSince1970))", title: "Synthetic meeting",
                              start: start, end: start, hasPhysicalLocation: false,
                              joinURL: nil, seriesId: nil, calendarTitle: "Test", calendarColor: nil)
        try withStore { store, _ in
            var shown: [String] = []
            store.presentPanelForTesting = { shown.append($0) }
            store.processAlerts(m, now: m.start)
            XCTAssertEqual(shown, ["\(m.key)@0"])
            store.dismissExpiredAlerts(meetings: [m], now: m.start.addingTimeInterval(299))
            XCTAssertEqual(store.showingAlerts.count, 1)
            store.dismissExpiredAlerts(meetings: [m], now: m.start.addingTimeInterval(300))
            XCTAssertTrue(store.showingAlerts.isEmpty)
        }
    }

    func testLateOffsetPastTimeoutStillFires() throws {
        let m = meeting("late-nag")
        try withStore { store, _ in
            store.config.alertMinutesBefore = [0, -10]
            store.config.autoDismiss = .afterStart
            store.config.autoDismissMinutes = 1
            var shown: [String] = []
            store.presentPanelForTesting = { shown.append($0) }
            store.processAlerts(m, now: m.start.addingTimeInterval(600))
            XCTAssertEqual(shown, ["\(m.key)@-10"])
            store.dismissExpiredAlerts(meetings: [m], now: m.start.addingTimeInterval(899))
            XCTAssertEqual(store.showingAlerts.count, 1)
            store.dismissExpiredAlerts(meetings: [m], now: m.start.addingTimeInterval(900))
            XCTAssertTrue(store.showingAlerts.isEmpty)
        }
    }

    func testMissedMeetingSkipsSupportPromptButKeepsLaterMeetingsChance() throws {
        let m = meeting("missed")
        let later = meeting("later", start: m.start.addingTimeInterval(3600))
        try withStore { store, _ in
            store.presentPanelForTesting = { _ in }
            store.processAlerts(m, now: m.start)
            XCTAssertNotNil(store.supportPromptAfter)
            store.dismissExpiredAlerts(meetings: [m], now: m.end)
            XCTAssertNil(store.supportPromptAfter)
            // Answered-then-later meeting already pushed the chance past this one: keep it.
            store.processAlerts(m, now: m.start)  // dismissed occurrence: no refire
            store.processAlerts(later, now: later.start)
            store.showingAlerts.append(("\(m.key)@0", m))
            store.dismissExpiredAlerts(meetings: [m, later], now: m.end.addingTimeInterval(60))
            XCTAssertEqual(store.supportPromptAfter, later.end.addingTimeInterval(120))
        }
    }

    func testChangingTimeoutAppliesToAlreadyOpenAlert() throws {
        let m = meeting("changed")
        try withStore { store, _ in
            store.config.autoDismiss = .never
            store.showingAlerts = [("\(m.key)@0", m)]
            store.dismissExpiredAlerts(meetings: [], now: m.end)
            XCTAssertEqual(store.showingAlerts.count, 1)
            store.config.autoDismiss = .meetingEnd
            store.dismissExpiredAlerts(meetings: [], now: m.end)
            XCTAssertTrue(store.showingAlerts.isEmpty)
        }
    }

    func testAlertStateFollowsStartAndEscalation() {
        XCTAssertEqual(Store.AlertState.of(remaining: 61, escalated: false), .upcoming)
        XCTAssertEqual(Store.AlertState.of(remaining: 0.5, escalated: false), .upcoming)
        XCTAssertEqual(Store.AlertState.of(remaining: 0, escalated: false), .started)
        XCTAssertEqual(Store.AlertState.of(remaining: -5, escalated: false), .started)
        XCTAssertEqual(Store.AlertState.of(remaining: 61, escalated: true), .unanswered)
        XCTAssertEqual(Store.AlertState.of(remaining: -5, escalated: true), .unanswered)
    }

    func testRestyleWaitsWhileThePointerIsOverThePanelOrItIsKey() {
        let state = PanelState()
        var styleChanges = 0
        state.onStyleChange = { styleChanges += 1 }
        state.pointerInside = true
        state.started = true
        state.escalated = true
        XCTAssertEqual(state.style, .island)  // held: the buttons stay where the pointer is
        XCTAssertEqual(styleChanges, 0)
        state.pointerInside = false
        XCTAssertEqual(state.style, .hairline)  // applied once, straight to the latest state's style
        XCTAssertEqual(styleChanges, 1)

        let key = PanelState()
        key.isKey = true
        key.started = true
        XCTAssertEqual(key.style, .island)
        key.isKey = false
        XCTAssertEqual(key.style, .capsule)
    }

    func testPanelStyleFollowsTheLadderAndReportsOnlyRealChanges() {
        let state = PanelState()
        var styleChanges = 0
        state.onStyleChange = { styleChanges += 1 }
        XCTAssertEqual(state.style, .island)
        state.started = true
        XCTAssertEqual(state.style, .capsule)
        state.escalated = true
        XCTAssertEqual(state.style, .hairline)
        XCTAssertEqual(styleChanges, 2)

        // Both states on the same style: no restyle, only an open-state update (a block row's height).
        let same = PanelState()
        same.styles = [.upcoming: .capsule, .started: .capsule]
        var pinned = 0
        same.onStyleChange = { styleChanges += 1 }
        same.onPinnedChange = { pinned += 1 }
        same.started = true
        XCTAssertEqual(same.style, .capsule)
        XCTAssertEqual(styleChanges, 2)
        XCTAssertEqual(pinned, 1)
    }
}
