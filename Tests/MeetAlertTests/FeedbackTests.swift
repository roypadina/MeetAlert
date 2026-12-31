import AppKit
import XCTest
@testable import MeetAlert

final class FeedbackPromptTests: XCTestCase {
    private let day: TimeInterval = 86400
    private let install = Date(timeIntervalSince1970: 1_800_000_000)

    private func may(_ s: FeedbackPromptState, days: Double, uses: Int = 20, other: Date? = nil) -> Bool {
        s.mayAsk(now: install.addingTimeInterval(days * day), installDate: install, uses: uses, otherCardShownAt: other)
    }

    func testFirstAskNeedsSevenDaysAndTenUses() {
        let s = FeedbackPromptState()
        XCTAssertFalse(may(s, days: 6.9))
        XCTAssertFalse(may(s, days: 8, uses: 9))
        XCTAssertTrue(may(s, days: 7, uses: 10))
    }

    func testSentBugHoldsTipAskUntilNewVersionOrThirtyDays() throws {
        var s = FeedbackPromptState()
        XCTAssertFalse(s.holdsSupportAsk(now: install, appVersion: "1.17.0"))
        s.recordBugSent(now: install, appVersion: "1.17.0")
        XCTAssertTrue(s.holdsSupportAsk(now: install.addingTimeInterval(29 * day), appVersion: "1.17.0"))
        XCTAssertFalse(s.holdsSupportAsk(now: install.addingTimeInterval(30 * day), appVersion: "1.17.0"))
        XCTAssertFalse(s.holdsSupportAsk(now: install.addingTimeInterval(day), appVersion: "1.17.1"))
        let decoded = try JSONDecoder().decode(FeedbackPromptState.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(decoded, s)
        XCTAssertNil(try JSONDecoder().decode(FeedbackPromptState.self, from: Data("{}".utf8)).bugSentAt)
    }

    func testSixtyDaysBetweenAsksAndQuietAfterAnswers() {
        var s = FeedbackPromptState()
        let shown = install.addingTimeInterval(8 * day)
        s.recordShown(shown)
        s.record(.notNow, now: shown)
        XCTAssertFalse(may(s, days: 8 + 59))
        XCTAssertTrue(may(s, days: 8 + 60))
        s.record(.report(.bug), now: shown)
        XCTAssertFalse(may(s, days: 8 + 119))
        XCTAssertTrue(may(s, days: 8 + 120))
    }

    func testNeverIsForeverAndThreeAsksPerInstall() {
        var s = FeedbackPromptState()
        s.record(.never, now: install)
        XCTAssertFalse(may(s, days: 5000))
        s = FeedbackPromptState()
        for i in 0..<3 { s.recordShown(install.addingTimeInterval(Double(10 + i * 100) * day)) }
        XCTAssertFalse(may(s, days: 1000))
    }

    func testFourteenDaysAwayFromTheOtherCard() {
        let other = install.addingTimeInterval(10 * day)
        XCTAssertFalse(may(FeedbackPromptState(), days: 23.9, other: other))
        XCTAssertTrue(may(FeedbackPromptState(), days: 24, other: other))
    }

    func testOldStateWithoutFeedbackKeysStillDecodes() throws {
        let json = #"{"ignoredKeys":["a|1"],"meetingsCaught":40}"#
        let p = try JSONDecoder().decode(Store.Persisted.self, from: Data(json.utf8))
        XCTAssertEqual(p.meetingsCaught, 40)
        XCTAssertEqual(p.feedbackPrompt, FeedbackPromptState())
    }

    func testLogLinesHideTheTopic() {
        let line = "2026-12-10T09:29:19Z ntfy event=20261210-112919-27b7 topic=my-secret-topic http=200 id=dIhMi84j5BIL"
        XCTAssertEqual(Ntfy.redact(line), "2026-12-10T09:29:19Z ntfy event=20261210-112919-27b7 topic=<hidden> http=200 id=dIhMi84j5BIL")
    }

    func testGitHubFallbackStaysShortForHebrewAndEmoji() {
        let app = FeedbackApp(name: "MeetAlert", slug: "meetalert", repo: "roypadina/MeetAlert")
        let url = FeedbackClient.githubURL(app, kind: .bug, title: "באג", details: String(repeating: "התראה 🔔 ", count: 600), diagnostics: ["v1"])
        XCTAssertLessThanOrEqual(url.absoluteString.utf8.count, 6000)
        XCTAssertTrue(url.absoluteString.contains("what-happened="))
    }

    func testGitHubFallbackPrefillsTheTemplateField() {
        let app = FeedbackApp(name: "MeetAlert", slug: "meetalert", repo: "roypadina/MeetAlert")
        let url = FeedbackClient.githubURL(app, kind: .feature, title: "Zoom & Meet", details: "x", diagnostics: ["v1"])
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.first { $0.name == "template" }?.value, "feature_request.yml")
        XCTAssertEqual(items.first { $0.name == "title" }?.value, "Zoom & Meet")
        XCTAssertEqual(items.first { $0.name == "problem" }?.value, "x\n\nv1")
    }
}

@MainActor
final class UsageDataTests: XCTestCase {
    func testNeverSendsOrCountsUnderXCTest() {
        XCTAssertTrue(UsageData.blocked)
    }

    /// The report is the whole list of what is ever sent: this pins its keys and the settings snapshot's values.
    func testReportHoldsOnlyTheDocumentedKeys() throws {
        let store = Store(configDir: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        store.config.ntfyTopic = "secret-topic"
        store.config.ignoreKeywords = ["Private 1:1"]
        store.config.calendarIds = ["B37BB885-CAL"]
        store.config.ntfyServer = "https://ntfy.example.org"
        let settings = store.usageSettings()
        let report = UsageData.report(installDate: Date(timeIntervalSinceNow: -10 * 86400), settings: settings,
                                      counts: ["alerts": 3], now: Date())
        XCTAssertEqual(Set(report.keys), ["app", "install", "day", "version", "build", "os", "arch", "lang",
                                          "installAge", "settings", "counts", "otherApps"])
        XCTAssertEqual(Set(settings.keys), ["alertTimes", "lateNag", "autoDismiss", "phonePush", "phoneSelfHosted", "phoneToken",
                                            "phoneFallback", "urgentAtDesk", "escalationDefault", "agenda", "ignoreAllDay",
                                            "ignoreKeywords", "ignoredSeries", "askNewEvents", "agentDecides", "agentTool", "allCalendars", "calendarAccess", "styleUpcoming",
                                            "styleStarted", "styleUnanswered", "groupAlwaysExpanded", "menuBarBuiltIn",
                                            "menuBarExternal", "launchAtLogin", "alertAtStart", "alertEarly", "lateCatchUp",
                                            "dismissMinutes", "awayIdle", "urgentNear", "headsUp", "travelLead", "calendarsOn",
                                            "calendarColors"])
        // The kit adds the same install/update keys in every app; the app's own keys win on a clash.
        XCTAssertTrue(Set((report["settings"] as? [String: String] ?? [:]).keys)
            .isSuperset(of: ["installSource", "updateChecks"]))
        XCTAssertEqual(report["installAge"] as? String, "8-30")
        let text = String(data: try JSONSerialization.data(withJSONObject: report), encoding: .utf8)!
        XCTAssertFalse(text.contains("secret-topic"))
        XCTAssertFalse(text.contains("Private"))
        XCTAssertFalse(text.contains("B37BB885"))
        XCTAssertFalse(text.contains("example.org"))
        XCTAssertTrue(settings.values.allSatisfy { $0.count <= 12 }, "settings carry enums/bools/buckets only")
    }

    func testBuckets() {
        XCTAssertEqual(UsageData.bucket(0), "0")
        XCTAssertEqual(UsageData.bucket(4), "3-5")
        XCTAssertEqual(UsageData.bucket(50), "11+")
    }
}


final class UsageDataWelcomeTests: XCTestCase {
    @MainActor func testWelcomeHoldsSendChecksUntilCloseAndKeepsOptOut() async {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let defaults = UserDefaults.standard
        let keys = ["usageDataEnabled", "usageDataInstallID", "usageDataCounts", "usageDataSentDay",
                    UsageData.lastReportKey, "usageDataRunning"]
        let saved = keys.compactMap { key in defaults.object(forKey: key).map { (key, $0) } }
        let endpoint = UsageData.endpoint
        defer {
            UsageData.endpoint = endpoint
            for key in keys { defaults.removeObject(forKey: key) }
            for (key, value) in saved { defaults.set(value, forKey: key) }
        }

        var endpointChecks = 0
        UsageData.endpoint = { endpointChecks += 1; return "" }  // no relay can be reached
        UsageData.holdUntilClosed(window)
        UsageData.sendIfDue(installDate: nil, settings: [:])
        XCTAssertTrue(UsageData.awaitingWelcome)
        XCTAssertEqual(endpointChecks, 0)

        UsageData.enabled = false
        window.close()
        XCTAssertFalse(UsageData.awaitingWelcome)
        UsageData.sendIfDue(installDate: nil, settings: [:])
        XCTAssertGreaterThan(endpointChecks, 0)
        XCTAssertEqual(defaults.object(forKey: "usageDataEnabled") as? Bool, false)

        let reopened = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        reopened.isReleasedWhenClosed = false
        UsageData.holdUntilClosed(reopened)
        XCTAssertFalse(UsageData.enabled)
        reopened.close()
        XCTAssertFalse(UsageData.awaitingWelcome)
    }
}
