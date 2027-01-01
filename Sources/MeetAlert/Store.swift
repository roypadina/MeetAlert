import AppKit
import CoreGraphics
import EventKit
import Foundation
import Observation
import ServiceManagement

// Private API, no public header. @_silgen_name would hard-link the symbol at load time — if it
// ever vanishes from a future macOS, the WHOLE APP fails to launch. Resolve it lazily via dlsym
// instead: missing symbol just means isAway() falls back to idle-only (screen lock untestable).
private typealias CGSessionCopyCurrentDictionaryFn = @convention(c) () -> CFDictionary?
private let cgSessionCopyCurrentDictionary: CGSessionCopyCurrentDictionaryFn? = {
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSessionCopyCurrentDictionary") else { return nil }
    return unsafeBitCast(sym, to: CGSessionCopyCurrentDictionaryFn.self)
}()

func isScreenLocked() -> Bool {
    guard let fn = cgSessionCopyCurrentDictionary,
          let session = fn() as? [String: Any] else { return false }
    return (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
}

/// Another user is at this Mac (fast user switching): what we show, nobody sees.
func isSwitchedOut() -> Bool {
    (cgSessionCopyCurrentDictionary?() as? [String: Any])?["kCGSSessionOnConsoleKey"] as? Bool == false
}

@Observable @MainActor
final class Store {
    struct Meeting: Identifiable {
        let key: String
        let title: String
        let start: Date
        let end: Date
        let hasPhysicalLocation: Bool
        let joinURL: URL?
        let seriesId: String?  // event identifier when the event recurs; nil for one-offs
        let calendarTitle: String
        let calendarColor: NSColor?  // Settings override, else the calendar's own macOS colour
        var eventId = ""  // ScannedEvent.id: the same when it is moved or renamed, and for every occurrence
        var likeness = ""  // ScannedEvent.likeness: the same for a copy in another calendar
        var basis = ""  // ScannedEvent.basis: what an agent's Ignore rests on
        var hasCalendarIdentifier = true  // a title-only fallback is safe to display, not to match in history
        var id: String { key }
    }

    /// What Settings shows of a calendar.
    struct CalendarInfo: Identifiable {
        let id: String
        let title: String
        let color: NSColor?  // the calendar's own macOS colour
    }

    enum AutoDismiss: String, Codable, CaseIterable {
        case meetingEnd, afterStart, never
    }

    /// What the menu-bar label shows; one item is drawn on every display, so Config picks it by what's connected.
    enum MenuBarMode: String, Codable, CaseIterable {
        case full, timeOnly, minimal
    }

    /// How the desktop alert panel looks. Chosen per AlertState in Settings › Alert Style.
    enum AlertStyle: String, Codable, CaseIterable {
        case hairline, capsule, island
    }

    /// Which part of an alert's life a panel is in; each can have its own style.
    /// Precedence unanswered > started > upcoming (the last minute counts as upcoming).
    enum AlertState: String, CaseIterable {
        case upcoming, started, unanswered

        static func of(remaining: TimeInterval, escalated: Bool) -> AlertState {
            of(started: remaining <= 0, escalated: escalated)
        }

        static func of(started: Bool, escalated: Bool) -> AlertState {
            escalated ? .unanswered : started ? .started : .upcoming
        }

        /// The default ladder: quieter while there is time, a fuller card as the alert gets more urgent.
        var defaultStyle: AlertStyle {
            switch self {
            case .upcoming: .island
            case .started: .capsule
            case .unanswered: .hairline
            }
        }
    }

    struct Config: Codable, Equatable {
        var alertMinutesBefore: [Int] = [3, 0]  // positive = before start, 0 = at start, negative = after start
        var lateAlertMinutes = 10  // fire a missed alert up to this long past its scheduled time (covers Google→macOS sync lag)
        var autoDismiss: AutoDismiss = .meetingEnd
        var autoDismissMinutes = 15  // after the meeting starts, not after each popup or snooze
        var escalationSeconds = 120
        var escalationRepeats = 3  // urgent re-pushes before giving up; raise it if the phone's insistent ring is off
        var awayIdleSeconds = 120  // idle (or screen-locked) this long → treat as away from the Mac
        var urgentAtDesk = false  // true = every regular alert's first push is urgent, as if away
        var urgentMinutesBefore: Int? = nil  // alerts this many minutes before start or later go out urgent; nil = off
        var travelLeadMinutes = 30  // extra alert offset for meetings with a physical location
        var headsUpMinutes: Int? = nil  // extra early alert for every meeting that never rings the phone; nil = off
        var agendaTime: Int? = nil  // minutes since midnight to push today's agenda; nil = off
        var ignoreAllDay = true
        var ignoreKeywords: [String] = []
        var ntfyServer = "https://ntfy.sh"
        var ntfyTopic = ""  // empty = phone notifications disabled; set your private topic
        var calendarIds: [String]? = nil  // nil = all calendars
        var calendarColors: [String: String] = [:]  // calendarIdentifier → "#RRGGBB"; missing = the calendar's own colour
        var menuBarModeBuiltIn: MenuBarMode = .full  // only the built-in display active
        var menuBarModeExternal: MenuBarMode = .full  // any external display connected (incl. clamshell)
        var alertStyles: [AlertState: AlertStyle] = [:]  // the user's choices; a missing state uses its default
        var groupAlwaysExpanded = false  // 2+ alerts in one block: rows open on a click (false) or are always open
        var askAboutNewEvents = false  // a pop-up for every event that is new in the calendar: alert or ignore?
        var agentDecides = false  // the user's own agent tool answers it instead, and the pop-up says what it decided
        var agentTool: AgentTool = .claude
        var agentPath = ""  // empty = look in the usual places
        var agentRules = EventAgent.defaultRules
        var historyDays = 7
        // Secrets: Keychain only, deliberately not in CodingKeys (never written to config.json).
        var ntfyToken = ""  // optional Bearer token for a protected server
        var ntfyFallbackURL = ""  // optional full topic URL published to (unauthenticated, no actions) when the primary fails

        private enum CodingKeys: String, CodingKey {
            case alertMinutesBefore, lateAlertMinutes, autoDismiss, autoDismissMinutes, escalationSeconds, escalationRepeats, awayIdleSeconds, urgentAtDesk, urgentMinutesBefore, travelLeadMinutes, headsUpMinutes,
                 agendaTime, ignoreAllDay, ignoreKeywords, ntfyServer, ntfyTopic, calendarIds, calendarColors,
                 menuBarModeBuiltIn, menuBarModeExternal, alertStyles, groupAlwaysExpanded,
                 askAboutNewEvents, agentDecides, agentTool, agentPath, agentRules, historyDays
            case leadMinutes, agendaHour  // legacy keys, migrated in init(from:) below
        }

        init() {}

        // Tolerant decode: every field falls back to its default independently, so an old or
        // partial config.json never fails the whole struct (a failed decode used to silently
        // keep ALL defaults, losing things like ntfyTopic).
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let before = try c.decodeIfPresent([Int].self, forKey: .alertMinutesBefore) {
                alertMinutesBefore = Self.normalized(before)
            } else if let legacy = try c.decodeIfPresent(Int.self, forKey: .leadMinutes) {
                alertMinutesBefore = Self.normalized([legacy])
            } else {
                alertMinutesBefore = [3, 0]
            }
            lateAlertMinutes = try c.decodeIfPresent(Int.self, forKey: .lateAlertMinutes) ?? 10
            autoDismiss = (try c.decodeIfPresent(String.self, forKey: .autoDismiss)).flatMap(AutoDismiss.init(rawValue:)) ?? .meetingEnd
            autoDismissMinutes = Self.normalizedAutoDismissMinutes(try c.decodeIfPresent(Int.self, forKey: .autoDismissMinutes) ?? 15)
            escalationSeconds = try c.decodeIfPresent(Int.self, forKey: .escalationSeconds) ?? 120
            escalationRepeats = max(1, try c.decodeIfPresent(Int.self, forKey: .escalationRepeats) ?? 3)
            awayIdleSeconds = try c.decodeIfPresent(Int.self, forKey: .awayIdleSeconds) ?? 120
            urgentAtDesk = try c.decodeIfPresent(Bool.self, forKey: .urgentAtDesk) ?? false
            urgentMinutesBefore = try c.decodeIfPresent(Int.self, forKey: .urgentMinutesBefore)
            travelLeadMinutes = try c.decodeIfPresent(Int.self, forKey: .travelLeadMinutes) ?? 30
            headsUpMinutes = try c.decodeIfPresent(Int.self, forKey: .headsUpMinutes)
            agendaTime = try c.decodeIfPresent(Int.self, forKey: .agendaTime)
                ?? (try c.decodeIfPresent(Int.self, forKey: .agendaHour)).map { $0 * 60 }  // legacy hour-only field
            ignoreAllDay = try c.decodeIfPresent(Bool.self, forKey: .ignoreAllDay) ?? true
            ignoreKeywords = try c.decodeIfPresent([String].self, forKey: .ignoreKeywords) ?? []
            ntfyServer = try c.decodeIfPresent(String.self, forKey: .ntfyServer) ?? "https://ntfy.sh"
            ntfyTopic = try c.decodeIfPresent(String.self, forKey: .ntfyTopic) ?? ""
            calendarIds = try c.decodeIfPresent([String].self, forKey: .calendarIds)
            calendarColors = try c.decodeIfPresent([String: String].self, forKey: .calendarColors) ?? [:]
            menuBarModeBuiltIn = (try c.decodeIfPresent(String.self, forKey: .menuBarModeBuiltIn)).flatMap(MenuBarMode.init(rawValue:)) ?? .full
            menuBarModeExternal = (try c.decodeIfPresent(String.self, forKey: .menuBarModeExternal)).flatMap(MenuBarMode.init(rawValue:)) ?? .full
            // String-keyed on the wire (an enum-keyed dictionary encodes as an array). Unknown states or
            // styles, or a wrong type, are dropped (that state uses its default); never throw, it resets the config.
            groupAlwaysExpanded = (try? c.decodeIfPresent(Bool.self, forKey: .groupAlwaysExpanded)) ?? false
            askAboutNewEvents = (try? c.decodeIfPresent(Bool.self, forKey: .askAboutNewEvents)) ?? false
            agentDecides = (try? c.decodeIfPresent(Bool.self, forKey: .agentDecides)) ?? false
            if c.contains(.agentTool) {
                let tool = (try? c.decode(String.self, forKey: .agentTool)).flatMap(AgentTool.init(rawValue:))
                if tool == nil { agentDecides = false }  // a typing mistake must not send events to the other company
                agentTool = tool ?? .claude
            }
            agentPath = ((try? c.decodeIfPresent(String.self, forKey: .agentPath)) ?? nil) ?? ""
            agentRules = ((try? c.decodeIfPresent(String.self, forKey: .agentRules)) ?? nil) ?? EventAgent.defaultRules
            historyDays = MeetingNotices.days((try? c.decode(Int.self, forKey: .historyDays)) ?? 7)
            let styles = (try? c.decodeIfPresent([String: String].self, forKey: .alertStyles)) ?? nil
            alertStyles = Dictionary(uniqueKeysWithValues: (styles ?? [:]).compactMap { key, value in
                AlertState(rawValue: key).flatMap { state in AlertStyle(rawValue: value).map { (state, $0) } }
            })
        }

        static func normalizedAutoDismissMinutes(_ minutes: Int) -> Int { min(1440, max(1, minutes)) }

        func alertStyle(for state: AlertState) -> AlertStyle { alertStyles[state] ?? state.defaultStyle }

        /// The alert's offset (minutes before start, from "<key>@<offset>") is at or past urgentMinutesBefore.
        func urgentNearStart(alertKey: String) -> Bool {
            guard let limit = urgentMinutesBefore, let offset = alertKey.split(separator: "@").last.flatMap({ Int($0) }) else { return false }
            return offset <= limit
        }

        func autoDismissDate(for meeting: Meeting) -> Date? {
            let requested: Date
            switch autoDismiss {
            case .meetingEnd: requested = meeting.end
            case .afterStart: requested = meeting.start.addingTimeInterval(Double(Self.normalizedAutoDismissMinutes(autoDismissMinutes)) * 60)
            case .never: return nil
            }
            // Never before the latest offset has fired and shown for 5 minutes: a zero-length event
            // (end == start) or a late offset past the deadline would otherwise never alert at all.
            let latestAlert = meeting.start.addingTimeInterval(-Double((alertMinutesBefore.min() ?? 0) * 60))
            return max(requested, latestAlert.addingTimeInterval(5 * 60))
        }

        // Not private: SettingsView commits the alert-times field through the same normalization.
        static func normalized(_ minutes: [Int]) -> [Int] {
            let deduped = Array(Set(minutes)).sorted(by: >)
            return deduped.isEmpty ? [3] : deduped
        }

        // CodingKeys has a case with no stored property (leadMinutes, decode-only), which blocks
        // synthesis of encode(to:) too — so write it by hand. Same shape as before, no leadMinutes.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(alertMinutesBefore, forKey: .alertMinutesBefore)
            try c.encode(lateAlertMinutes, forKey: .lateAlertMinutes)
            try c.encode(autoDismiss, forKey: .autoDismiss)
            try c.encode(Self.normalizedAutoDismissMinutes(autoDismissMinutes), forKey: .autoDismissMinutes)
            try c.encode(escalationSeconds, forKey: .escalationSeconds)
            try c.encode(escalationRepeats, forKey: .escalationRepeats)
            try c.encode(awayIdleSeconds, forKey: .awayIdleSeconds)
            try c.encode(urgentAtDesk, forKey: .urgentAtDesk)
            try c.encode(urgentMinutesBefore, forKey: .urgentMinutesBefore)
            try c.encode(travelLeadMinutes, forKey: .travelLeadMinutes)
            try c.encode(headsUpMinutes, forKey: .headsUpMinutes)
            try c.encode(agendaTime, forKey: .agendaTime)
            try c.encode(ignoreAllDay, forKey: .ignoreAllDay)
            try c.encode(ignoreKeywords, forKey: .ignoreKeywords)
            try c.encode(ntfyServer, forKey: .ntfyServer)
            try c.encode(ntfyTopic, forKey: .ntfyTopic)
            try c.encode(calendarIds, forKey: .calendarIds)
            try c.encode(calendarColors, forKey: .calendarColors)
            try c.encode(menuBarModeBuiltIn, forKey: .menuBarModeBuiltIn)
            try c.encode(menuBarModeExternal, forKey: .menuBarModeExternal)
            try c.encode(Dictionary(uniqueKeysWithValues: alertStyles.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: .alertStyles)
            try c.encode(groupAlwaysExpanded, forKey: .groupAlwaysExpanded)
            try c.encode(askAboutNewEvents, forKey: .askAboutNewEvents)
            try c.encode(agentDecides, forKey: .agentDecides)
            try c.encode(agentTool, forKey: .agentTool)
            try c.encode(agentPath, forKey: .agentPath)
            try c.encode(agentRules, forKey: .agentRules)
            try c.encode(MeetingNotices.days(historyDays), forKey: .historyDays)
        }
    }

    struct Persisted: Codable {
        var ignoredKeys: Set<String> = []
        var ignoredSeriesIds: Set<String> = []  // recurring series ignored whole (never pruned; tiny)
        var ignoredTitles: [String: String] = [:]  // key/seriesId → display label for the Settings list
        var alertedKeys: Set<String> = []  // "identifier|epoch@offset" — epoch used to prune >24h old
        var snoozedUntil: [String: Date] = [:]  // keyed by alertKey; survives a restart
        var lastAgendaDay: String = ""  // "yyyy-MM-dd" of the last morning-agenda push
        var installDate: Date?  // first launch with the support prompt; gates its first ask
        var meetingsCaught = 0  // meeting occurrences alerted for since installDate (counting began 1.10.0) (the prompt's {n})
        var supportPrompt = SupportPromptState()
        var feedbackPrompt = FeedbackPromptState()

        init() {}

        // Tolerant decode, same reasoning as Config: a synthesized decoder throws on ANY missing
        // key, and the caller's `try?` silently falls back to Persisted() — on upgrade, that wiped
        // every v1.0.0 user's alertedKeys/ignoredKeys the moment lastAgendaDay didn't exist yet,
        // and the very next saveState() overwrote state.json with the now-empty defaults for good.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ignoredKeys = try c.decodeIfPresent(Set<String>.self, forKey: .ignoredKeys) ?? []
            ignoredSeriesIds = try c.decodeIfPresent(Set<String>.self, forKey: .ignoredSeriesIds) ?? []
            ignoredTitles = try c.decodeIfPresent([String: String].self, forKey: .ignoredTitles) ?? [:]
            alertedKeys = try c.decodeIfPresent(Set<String>.self, forKey: .alertedKeys) ?? []
            snoozedUntil = try c.decodeIfPresent([String: Date].self, forKey: .snoozedUntil) ?? [:]
            lastAgendaDay = try c.decodeIfPresent(String.self, forKey: .lastAgendaDay) ?? ""
            installDate = try c.decodeIfPresent(Date.self, forKey: .installDate)
            meetingsCaught = try c.decodeIfPresent(Int.self, forKey: .meetingsCaught) ?? 0
            supportPrompt = try c.decodeIfPresent(SupportPromptState.self, forKey: .supportPrompt) ?? SupportPromptState()
            feedbackPrompt = try c.decodeIfPresent(FeedbackPromptState.self, forKey: .feedbackPrompt) ?? FeedbackPromptState()
        }
    }

    // Test mode gets its own directory: a test run must never read the real ntfy topic (which would
    // push [TEST] alerts to a real phone) nor overwrite the real alerted/ignored state.
    static let configDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(ProcessInfo.processInfo.environment["MEETALERT_TEST"] == "1"
                                ? ".config/meetalert-test" : ".config/meetalert")
    static let configURL = configDir.appendingPathComponent("config.json")
    static let stateURL = configDir.appendingPathComponent("state.json")

    var menuBarText = ""
    var menuBarAccessibilityLabel = "MeetAlert"  // + the full state when the visible text is trimmed
    var menuBarSymbol = "calendar"  // state the label carries as a symbol; menu-bar text can't be coloured
    var upcomingList: [Meeting] = []
    var calendarAccessDenied = false
    var calendarSelectionBroken = false  // calendarIds resolved to zero live calendars (e.g. account re-added, ids rotated)
    /// Alerts whose panel is on screen, oldest first — mirrored in the status menu so keyboard-only
    /// users can act on them (the panel itself is mouse-only until clicked).
    var showingAlerts: [(key: String, meeting: Meeting)] = []
    var presentPanelForTesting: ((String) -> Void)?  // tests record presented alertKeys instead of opening windows
    var lastPushFailed = false  // last ntfy publish attempt (with a topic configured) didn't succeed
    var supportPromptShowing = false  // mirrored in the status menu: the card never takes keyboard focus
    var feedbackCardShowing = false  // same, for the "tell me what's missing" card

    private let testMode = ProcessInfo.processInfo.environment["MEETALERT_TEST"] == "1"
    // Test mode only: invented calendars and meetings for Settings, since it never opens EventKit.
    @ObservationIgnored var sampleCalendars: [(title: String, calendars: [CalendarInfo])] = []
    @ObservationIgnored var sampleWeek: [Meeting] = []
    @ObservationIgnored private lazy var ekStore = EKEventStore()  // never touched in test mode
    var config = Config() {  // Settings GUI + config.json both write here
        didSet {
            newEvents.configChanged(from: oldValue, to: config)
            if !NewEvents.sameCalendar(oldValue, config) { historyCalendar = nil }
            saveConfig(keychain: oldValue.ntfyToken != config.ntfyToken || oldValue.ntfyFallbackURL != config.ntfyFallbackURL)
        }
    }
    private var secretsLoaded = false
    private var persisted = Persisted()
    private var testMeetings: [Meeting] = []
    private var escalationTasks: [String: Task<Void, Never>] = [:]
    var lastUrgentPush: [String: Date] = [:]  // meeting key → last urgent push that went out
    @ObservationIgnored private var lastWake = Date.distantPast  // the Ko-fi card waits 5 min after a wake
    private var timer: Timer?
    private var accessResolved = false  // true once requestFullAccessToEvents has completed (either way)
    private var agendaSending = false  // in-flight guard: a publish slower than one 30s tick must not double-send
    private var activityToken: NSObjectProtocol?  // held for the app's lifetime so App Nap doesn't stall the timer
    // shortcut: in memory only — a quit between a meeting's end and the ask skips that one chance; persist if it matters.
    private(set) var supportPromptAfter: Date?  // an alerted meeting's end + 2 min: the next chance to ask for support

    let newEvents: NewEvents
    @ObservationIgnored private lazy var newEventPanel = NewEventPanel(newEvents)
    @ObservationIgnored private var lastEventScan = Date.distantPast
    @ObservationIgnored private var scannedConfig: Config?  // the settings of the last scan
    @ObservationIgnored private var calendarChanges = 0
    @ObservationIgnored private var scanningEvents = false
    @ObservationIgnored private var calendarChange: Task<Void, Never>?

    let history: NoticeHistory
    @ObservationIgnored lazy var historyFeed = NoticeFeed(history: history)
    @ObservationIgnored private var historyTrimDay: Date?
    /// A push can be through before a display is there: its result waits here until the occurrence's first alert is drawn.
    @ObservationIgnored var waitingPhoneSteps: [String: [NoticeStep]] = [:]
    @ObservationIgnored private var lostSnoozesChecked = Date.distantPast
    // The scheduler already has these meetings before Ignore is applied. History never starts a calendar scan.
    var historyCalendar: [Meeting]?
    private let storageDirectory: URL

    // Inject initial alert state and storage so lifecycle tests need no calendar access, phone
    // notifications, or writes to the user's config. Normal launches use the existing defaults.
    init(configDir: URL? = nil, persisted: Persisted = Persisted(),
         escalationTasks: [String: Task<Void, Never>] = [:]) {
        storageDirectory = configDir ?? Self.configDir
        history = NoticeHistory(url: storageDirectory.appendingPathComponent("notices.jsonl"))
        newEvents = NewEvents(directory: storageDirectory, history: history)
        self.persisted = persisted
        self.escalationTasks = escalationTasks
        newEvents.config = { [weak self] in self?.config ?? Config() }
        newEvents.free = { [weak self] in self?.deskIsFree(now: Date()) ?? false }
        newEvents.onChoice = { [weak self] in self?.chose($0) }
    }

    /// Earliest snooze-until date across every offset of a meeting occurrence — for the menu's
    /// "Snoozed:" row, which only knows the meeting key, not which offset(s) are snoozed.
    func snoozedUntilDate(for meetingKey: String) -> Date? {
        persisted.snoozedUntil
            .filter { $0.key.hasPrefix("\(meetingKey)@") }
            .values
            .min()
    }

    func start() {
        loadConfigAndState()
        startHistory(at: Date())
        newEvents.present = { [weak self] in self?.newEventPanel.show($0) }
        newEvents.isShowing = { [weak self] in self?.newEventPanel.isShowing ?? false }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer?.tolerance = 5  // let the system coalesce/defer slightly under App Nap instead of waking exactly on time
        activityToken = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "meeting alert scheduling")
        if testMode {
            scheduleTestMeeting()
            return
        }
        Task { await requestAccessAndTick() }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.calendarChanged()  // first: nothing is decided on what the calendar said before
                self?.tick()
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }  // display plugged/unplugged → maybe another menu-bar mode
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.lastWake = Date()
                // A card left up across sleep would greet the user on wake: count it as "Ask me in 2 weeks".
                if self.supportPromptShowing { SupportPanel.respond(.snooze); SupportPanel.close() }
                if self.feedbackCardShowing { FeedbackCardPanel.answer(.notNow) }
                self.tick()
            }
        }
    }

    private func requestAccessAndTick() async {
        do {
            calendarAccessDenied = !(try await ekStore.requestFullAccessToEvents())
        } catch {
            calendarAccessDenied = true
        }
        accessResolved = true
        tick()
    }

    private func scheduleTestMeeting() {
        Task {
            try? await Task.sleep(for: .seconds(10))
            let start = Date().addingTimeInterval(180)
            testMeetings = [Meeting(key: "test|\(Int(start.timeIntervalSince1970))",
                                     title: "[TEST] MeetAlert pipeline",
                                     start: start,
                                     end: start.addingTimeInterval(30 * 60),
                                     hasPhysicalLocation: false,
                                     joinURL: URL(string: "https://zoom.us/j/0000000000"),
                                     seriesId: nil,
                                     calendarTitle: "Work",
                                     calendarColor: .systemIndigo)]
            tick()
        }
    }

    /// The only scheduler: scan, update menu text, fire due meetings, re-show due snoozes.
    func tick() {
        loadConfig()
        let now = Date()
        let list = upcoming()
        // Menu bar + upcoming list show anything still in progress or ahead —
        // the fire loop below still needs the full list to catch offsets due in the past.
        let visible = list.filter { $0.end > now }
        upcomingList = Array(visible.prefix(4))
        let noCalendarsSelected = config.calendarIds?.isEmpty == true
        let warning = calendarAccessDenied || noCalendarsSelected || calendarSelectionBroken || lastPushFailed
        let mode = Self.externalDisplayConnected() ? config.menuBarModeExternal : config.menuBarModeBuiltIn
        let fullText = Self.menuBarText(visible, now: now, mode: .full)
        // Warnings keep their text in every mode: the menu doesn't explain "no calendars selected".
        menuBarText = calendarAccessDenied ? "no calendar access"
            : noCalendarsSelected ? "no calendars selected"
            : Self.menuBarText(visible, now: now, mode: mode)
        // Full mode already shows the state as text; add it to the image label only when it's trimmed.
        menuBarAccessibilityLabel = calendarAccessDenied || noCalendarsSelected || fullText.isEmpty || menuBarText == fullText
            ? "MeetAlert" : "MeetAlert, \(fullText)"
        menuBarSymbol = warning ? "exclamationmark.triangle" : symbolFor(visible, now: now)

        dismissExpiredAlerts(meetings: list, now: now)
        for m in list { processAlerts(m, now: now) }
        sendMorningAgenda()
        maybeShowSupportPrompt(visible, now: now)
        lookForNewEvents(now: now)
        UsageData.sendIfDue(installDate: persisted.installDate, settings: usageSettings())
        recordLostSnoozes(at: now)
        trimHistoryIfDue(at: now)
    }

    // MARK: - New events

    /// A sync changes the calendar many times in a row: look once it rests.
    private func calendarChanged() {
        guard config.askAboutNewEvents else { return }
        calendarChanges += 1
        newEvents.calendarChanged()
        scheduleEventScan()
    }

    private func scheduleEventScan() {
        calendarChange?.cancel()
        calendarChange = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            lastEventScan = .distantPast
            lookForNewEvents(now: Date())
        }
    }

    /// Reads a year of the calendar off the main thread: after a change, when the setting or the calendars change, else every 10 minutes.
    private func lookForNewEvents(now: Date) {
        newEvents.saveAgain()
        guard config.askAboutNewEvents, config.calendarIds?.isEmpty != true else {  // off, or no calendar chosen: all is known when it comes back
            if scannedConfig != nil || newEvents.log.horizon != nil {
                (scannedConfig, lastEventScan) = (nil, .distantPast)
                newEvents.turnedOff()
            }
            return
        }
        let changed = scannedConfig.map { !NewEvents.sameCalendar($0, config) } ?? true
        newEvents.step(now: now)
        guard !testMode, accessResolved, !calendarAccessDenied, !scanningEvents, changed || now.timeIntervalSince(lastEventScan) > 600 else { return }
        lastEventScan = now
        scannedConfig = config
        guard let calendars = watchedCalendars() else { return newEvents.calendarChanged() }  // nothing may be decided on what is gone
        scanningEvents = true
        let horizon = now.addingTimeInterval(365 * 86400), cfg = config, ignoredKeys = persisted.ignoredKeys, ignoredSeries = persisted.ignoredSeriesIds
        let predicate = ekStore.predicateForEvents(withStart: now.addingTimeInterval(-30 * 86400), end: horizon, calendars: calendars)
        let ids = Set(calendars.map(\.calendarIdentifier)), changes = calendarChanges
        Task.detached { [ekStore] in
            let events = ekStore.events(matching: predicate).filter { $0.status != .canceled }.map { event in
                var scanned = Self.scanned(event)
                scanned.isFiltered = !Self.passesFilters(event, cfg) || ignoredKeys.contains(Self.key(event))
                    || (event.hasRecurrenceRules && ignoredSeries.contains(event.eventIdentifier ?? ""))
                return scanned.hashed()
            }
            await MainActor.run {
                self.scanningEvents = false
                guard self.config.askAboutNewEvents, changes == self.calendarChanges, NewEvents.sameCalendar(cfg, self.config) else {
                    return self.scheduleEventScan()  // read before the last change: look again
                }
                self.newEvents.scanned(events, calendars: ids, horizon: horizon, now: Date())
            }
        }
    }

    nonisolated private static func scanned(_ event: EKEvent) -> ScannedEvent {
        ScannedEvent(externalId: event.calendarItemExternalIdentifier, localId: event.eventIdentifier, title: event.title ?? "(untitled)",
                     start: event.startDate, end: event.endDate ?? event.startDate.addingTimeInterval(3600), isAllDay: event.isAllDay,
                     calendarId: event.calendar?.calendarIdentifier ?? "", calendarTitle: event.calendar?.title ?? "",
                     isRepeating: event.hasRecurrenceRules || event.isDetached, guests: event.attendees?.filter { !$0.isCurrentUser }.count ?? 0,
                     hasVideoLink: extractJoinURL(event) != nil, hasLocation: hasPhysicalLocation(event.location), availability: availability(event.availability))
    }

    nonisolated private static func availability(_ value: EKEventAvailability) -> String {
        switch value {
        case .busy: "busy"
        case .free: "free"
        case .tentative: "tentative"
        case .unavailable: "outOfOffice"
        default: "unknown"
        }
    }

    /// Someone is settled at the desk (see SupportPanel.settled) and nothing of ours is on screen or still to come.
    private func deskIsFree(now: Date) -> Bool {
        showingAlerts.isEmpty && escalationTasks.isEmpty && !WelcomeWindow.isShowing && !GuideWindow.isShowing && !supportPromptShowing && !feedbackCardShowing
            && !isAway() && now.timeIntervalSince(lastWake) > 60 && SupportPanel.settled()
    }

    /// New events got their answer. Only the user's own Ignore closes an alert that is already up: the event's, or that of a copy that still is one.
    private func chose(_ decision: EventDecision?) {
        if let d = decision, d.action == .ignore {
            let alerting = showingAlerts.map(\.meeting)
            for m in alerting where m.eventId == d.id || (d.ids.contains(m.eventId) && Self.isAlike(m, d.id, in: alerting + upcomingList)) {
                recordIgnore([m.key], series: d.isRepeating)
                stopAlerts(for: m.key)
            }
        }
        tick()
    }

    /// Settings snapshot for the daily usage report: booleans, enums and buckets only. Never the ntfy
    /// server/topic, keywords, calendar names or ids.
    func usageSettings() -> [String: String] {
        let c = config
        return [
            "alertTimes": UsageData.bucket(c.alertMinutesBefore.count),
            "lateNag": String(c.alertMinutesBefore.contains { $0 < 0 }),
            "autoDismiss": c.autoDismiss.rawValue,
            "phonePush": String(!c.ntfyTopic.isEmpty),
            "phoneSelfHosted": String(!c.ntfyTopic.isEmpty && c.ntfyServer != "https://ntfy.sh"),
            "phoneToken": String(!c.ntfyToken.isEmpty),
            "phoneFallback": String(!c.ntfyFallbackURL.isEmpty),
            "urgentAtDesk": String(c.urgentAtDesk),
            "escalationDefault": String(c.escalationSeconds == 120 && c.escalationRepeats == 3),
            "agenda": String(c.agendaTime != nil),
            "ignoreAllDay": String(c.ignoreAllDay),
            "ignoreKeywords": UsageData.bucket(c.ignoreKeywords.count),
            "ignoredSeries": UsageData.bucket(persisted.ignoredSeriesIds.count),
            "askNewEvents": String(c.askAboutNewEvents),
            "agentDecides": String(c.agentDecides),
            "agentTool": c.agentTool.rawValue,
            "allCalendars": String(c.calendarIds == nil),
            "calendarAccess": String(!calendarAccessDenied),
            "styleUpcoming": c.alertStyle(for: .upcoming).rawValue,
            "styleStarted": c.alertStyle(for: .started).rawValue,
            "styleUnanswered": c.alertStyle(for: .unanswered).rawValue,
            "groupAlwaysExpanded": String(c.groupAlwaysExpanded),
            "menuBarBuiltIn": c.menuBarModeBuiltIn.rawValue,
            "menuBarExternal": c.menuBarModeExternal.rawValue,
            "launchAtLogin": String(SMAppService.mainApp.status == .enabled),
            "alertAtStart": String(c.alertMinutesBefore.contains(0)),
            "alertEarly": String(c.alertMinutesBefore.contains { $0 > 0 }),
            "lateCatchUp": c.lateAlertMinutes == 10 ? "default" : "custom",
            "dismissMinutes": c.autoDismiss == .afterStart ? (c.autoDismissMinutes == 15 ? "default" : "custom") : "na",
            "awayIdle": c.awayIdleSeconds == 120 ? "default" : "custom",
            "urgentNear": c.urgentMinutesBefore.map(String.init) ?? "off",
            "headsUp": c.headsUpMinutes.map(String.init) ?? "off",
            "travelLead": c.travelLeadMinutes == 30 ? "default" : "custom",
            "calendarsOn": c.calendarIds.map { UsageData.bucket($0.count) } ?? "all",
            "calendarColors": UsageData.bucket(c.calendarColors.count),
        ]
    }

    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// The Ko-fi ask: 2 min after a meeting MeetAlert alerted for has ended, if SupportPromptState allows it.
    /// `visible` = meetings in progress or ahead (tick's list).
    private func maybeShowSupportPrompt(_ visible: [Meeting], now: Date) {
        guard let after = supportPromptAfter, now >= after else { return }
        // Not settled within 30 min of the meeting's end: drop this chance; the next alerted meeting brings another.
        guard now < after.addingTimeInterval(30 * 60) else { supportPromptAfter = nil; return }
        // Not now: an alert on screen or still coming (snooze, phone escalation), setup, nobody at the desk,
        // just woken, or not settled (typing, menu, mouse held, a call) — keep the chance and retry next tick.
        guard showingAlerts.isEmpty, escalationTasks.isEmpty, !persisted.snoozedUntil.values.contains(where: { $0 > now }),
              !WelcomeWindow.isShowing, !GuideWindow.isShowing, !GuideLauncher.quietForSupport(now: now), !supportPromptShowing, !newEvents.isShowing(), !isAway(),
              now.timeIntervalSince(lastWake) > 5 * 60, SupportPanel.settled() else { return }
        supportPromptAfter = nil  // one try per meeting end
        // In a meeting, or the next one's alerts start within the card's 5-min life: skip; the next alerted meeting's end tries again.
        guard !visible.contains(where: { $0.start <= now.addingTimeInterval(Double(max(15, (offsets(for: $0).max() ?? 0) + 5)) * 60) }),
              let installDate = persisted.installDate else { return }
        // Feedback card first (it asks for words, not money); the two cards stay ≥ 14 days apart.
        if persisted.feedbackPrompt.mayAsk(now: now, installDate: installDate, uses: persisted.meetingsCaught,
                                           otherCardShownAt: persisted.supportPrompt.shownAt.max()) {
            persisted.feedbackPrompt.recordShown(now)
            saveState()
            return presentFeedbackCard()
        }
        if let feedbackShown = persisted.feedbackPrompt.shownAt.max(), now < feedbackShown.addingTimeInterval(14 * 86400) { return }
        if persisted.feedbackPrompt.holdsSupportAsk(now: now, appVersion: Self.appVersion) { return }
        guard persisted.supportPrompt.mayAsk(now: now, installDate: installDate,
                                             meetingsCaught: persisted.meetingsCaught, appVersion: Self.appVersion)
        else { return }
        persisted.supportPrompt.recordShown(now)
        saveState()
        presentSupportPrompt()
    }

    /// `record: false` = the ⌥ menu preview: the real card, but the ask bookkeeping stays untouched.
    func presentFeedbackCard(record: Bool = true) {
        guard !feedbackCardShowing, !supportPromptShowing else { return }
        feedbackCardShowing = true
        FeedbackCardPanel.show(appName: "MeetAlert", accent: Theme.look.accent, onAccent: Theme.look.onAccent, hasRelay: !FeedbackWindow.app.endpoint.isEmpty,
                               giveUp: { SupportPanel.idleSeconds() > 120 || SupportPanel.micInUse() },
                               onAnswer: { [weak self] answer in self?.answerFeedbackCard(answer, record: record) },
                               onClosed: { [weak self] in self?.feedbackCardShowing = false })
    }

    func recordBugSent() {
        persisted.feedbackPrompt.recordBugSent(now: Date(), appVersion: Self.appVersion)
        saveState()
    }

    private func answerFeedbackCard(_ answer: FeedbackPromptState.Answer, record: Bool) {
        if case .report(let kind) = answer { FeedbackWindow.show(kind) }
        guard record else { return }
        let name = switch answer { case .report: "feedbackCard_report"; case .notNow: "feedbackCard_notNow"; case .never: "feedbackCard_never" }
        UsageData.count(name)
        persisted.feedbackPrompt.record(answer, now: Date())
        saveState()
    }

    /// `record: false` = the ⌥ menu preview: shows the real card but never touches the ask bookkeeping.
    func presentSupportPrompt(record: Bool = true) {
        guard !supportPromptShowing, !feedbackCardShowing else { return }
        supportPromptShowing = true
        SupportPanel.show(meetingsCaught: persisted.meetingsCaught, since: persisted.installDate,
                          onAnswer: { [weak self] answer in self?.answerSupportPrompt(answer, record: record) },
                          onClosed: { [weak self] in self?.supportPromptShowing = false })
    }

    private func answerSupportPrompt(_ answer: SupportPromptState.Answer, record: Bool) {
        if answer == .support { NSWorkspace.shared.open(AboutInfo.kofi) }
        guard record else { return }
        let name = switch answer { case .support: "supportCard_tip"; case .snooze: "supportCard_snooze"; case .never: "supportCard_never" }
        UsageData.count(name)
        persisted.supportPrompt.record(answer, now: Date(), appVersion: Self.appVersion)
        saveState()
    }

    /// Visible panels can outlive the calendar query's lookback (or calendar access itself).
    /// Prefer refreshed event dates when available, so extending a meeting also extends its alert.
    func dismissExpiredAlerts(meetings: [Meeting], now: Date) {
        var current: [String: Meeting] = [:]
        for meeting in meetings { current[meeting.key] = meeting }
        for index in showingAlerts.indices {
            if let refreshed = current[showingAlerts[index].meeting.key] {
                showingAlerts[index].meeting = refreshed
            }
        }
        for alert in showingAlerts { expireAlert(alert.meeting, now: now) }
    }

    /// Finalize an expired occurrence, including pending snoozes, without touching other meetings.
    /// The date guard also rejects catch-up alerts and restored snoozes after their deadline.
    @discardableResult
    private func expireAlert(_ meeting: Meeting, now: Date) -> Bool {
        guard let deadline = config.autoDismissDate(for: meeting), now >= deadline else { return false }
        let prefix = "\(meeting.key)@"
        let dismissed = "\(prefix)dismissed"
        let hasPending = showingAlerts.contains { $0.meeting.key == meeting.key }
            || escalationTasks.keys.contains { $0.hasPrefix(prefix) }
            || persisted.snoozedUntil.keys.contains { $0.hasPrefix(prefix) }
        let hasFired = !persisted.alertedKeys.contains(dismissed)
            && persisted.alertedKeys.contains { $0.hasPrefix(prefix) }
        // Missed meeting (closed unanswered): no Ko-fi card right after it; a later meeting's chance stays.
        if showingAlerts.contains(where: { $0.meeting.key == meeting.key }),
           let after = supportPromptAfter, after <= meeting.end.addingTimeInterval(2 * 60) { supportPromptAfter = nil }
        if hasPending || hasFired {
            if hasPending { UsageData.count("autoDismissed") }
            ack(dismissed, onMac: false, origin: hasPending ? .timeout(now) : nil)  // nothing open: nothing closed by itself
        }
        return true
    }

    /// One meeting's share of tick(): fire due offsets, then re-show due snoozes.
    func processAlerts(_ m: Meeting, now: Date) {
        guard !expireAlert(m, now: now) else { return }
        // Fire first: a newer offset due now retires a snooze ending now, instead of the snoozed
        // panel opening and being replaced in the same tick (Snooze 5m on the 3-min alert ends at start).
        fireDueOffsets(m, now: now)
        for offset in offsets(for: m) {
            let alertKey = "\(m.key)@\(offset)"
            if let due = persisted.snoozedUntil[alertKey], now >= due {
                persisted.snoozedUntil.removeValue(forKey: alertKey)
                saveState()
                showPanel(m, alertKey: alertKey, token: nil)  // re-show only, no re-arm
            }
        }
    }

    /// Once a day, at or after agendaTime, push today's remaining schedule via ntfy (default priority,
    /// no ACK/escalation — informational only). Only runs once calendar access has actually resolved
    /// (not just defaulted to "not denied yet"), and only marks the day done once something either
    /// genuinely had nothing to send or the push actually succeeded — never burns the day's slot on
    /// a failed send.
    private func sendMorningAgenda() {
        guard let agendaTime = config.agendaTime, !testMode, accessResolved, !calendarAccessDenied, !agendaSending else { return }
        let now = Date()
        let cal = Calendar.current
        let minutesNow = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        guard minutesNow >= agendaTime else { return }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let today = df.string(from: now)
        guard persisted.lastAgendaDay != today else { return }

        guard let endOfDay = cal.date(bySettingHour: 23, minute: 59, second: 59, of: now) else { return }
        let todays = applyIgnores(fetchMeetings(from: now, to: endOfDay)).sorted { $0.start < $1.start }
        guard !todays.isEmpty else {
            persisted.lastAgendaDay = today  // legitimately nothing to send today
            saveState()
            return
        }

        let fmt = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        var lines = ["\(todays.count) meetings today. First: \(fmt(todays[0].start)) \(todays[0].title)"]
        lines += todays.prefix(6).map { "\(fmt($0.start)) \($0.title)" }
        let cutoff = cal.date(bySettingHour: 19, minute: 0, second: 0, of: now) ?? endOfDay
        if let gap = largestGap(in: todays, before: cutoff) {
            lines.append("Largest free gap: \(fmt(gap.start))–\(fmt(gap.end)) (\(gap.minutes)m)")
        }
        let cfg = config
        agendaSending = true
        Task {
            let ok = await Ntfy.agenda(body: lines.joined(separator: "\n"), cfg: cfg)
            await MainActor.run {
                self.agendaSending = false
                self.lastPushFailed = !ok
                guard ok else { return }
                self.persisted.lastAgendaDay = today
                self.saveState()
            }
        }
    }

    /// Largest free gap strictly between two consecutive meetings (not before the first or after the
    /// last), capped at `cutoff`.
    private func largestGap(in meetings: [Meeting], before cutoff: Date) -> (start: Date, end: Date, minutes: Int)? {
        var best: (Date, Date)?
        for i in 0..<max(meetings.count - 1, 0) {
            let gapStart = meetings[i].end
            let gapEnd = min(meetings[i + 1].start, cutoff)
            guard gapEnd > gapStart else { continue }
            if best == nil || gapEnd.timeIntervalSince(gapStart) > best!.1.timeIntervalSince(best!.0) {
                best = (gapStart, gapEnd)
            }
        }
        guard let best else { return nil }
        return (best.0, best.1, Int(best.1.timeIntervalSince(best.0) / 60))
    }

    /// Configured offsets, plus the travel-lead offset for meetings with a physical location and the
    /// heads-up offset. Both extras are quiet (see quietUntil) unless they match a configured offset.
    func offsets(for m: Meeting) -> [Int] {
        var offsets = config.alertMinutesBefore
        for extra in [m.hasPhysicalLocation ? config.travelLeadMinutes : nil, config.headsUpMinutes].compactMap({ $0 })
        where !offsets.contains(extra) { offsets.append(extra) }
        return offsets
    }

    /// Offsets of the same meeting due-and-unfired in one tick (e.g. the event synced in late)
    /// collapse into ONE alert — the latest alertTime — with ALL their keys marked fired so the
    /// earlier ones never fire separately.
    private func fireDueOffsets(_ m: Meeting, now: Date) {
        // Dismissed/ACKed once → done with this occurrence entirely; no other offset fires.
        guard !persisted.alertedKeys.contains("\(m.key)@dismissed") else { return }
        // If a later-or-equal offset already fired (e.g. the user just added an earlier offset, or
        // a travel-lead offset, to a meeting that already alerted), don't insta-fire the earlier one
        // as "catch-up" — that already-passed alert is noise, not a missed alert.
        let latestFiredAlertTime = persisted.alertedKeys.compactMap { key -> Date? in
            guard key.hasPrefix("\(m.key)@"), let offsetStr = key.split(separator: "@").last, let offset = Int(offsetStr) else { return nil }
            return m.start.addingTimeInterval(-Double(offset * 60))
        }.max()

        let due = offsets(for: m).compactMap { offset -> (key: String, alertTime: Date)? in
            let key = "\(m.key)@\(offset)"
            guard !persisted.alertedKeys.contains(key) else { return nil }
            let alertTime = m.start.addingTimeInterval(-Double(offset * 60))
            if let latestFiredAlertTime, alertTime <= latestFiredAlertTime { return nil }
            guard now >= alertTime, now <= alertTime.addingTimeInterval(Double(config.lateAlertMinutes * 60)) else { return nil }
            return (key, alertTime)
        }
        guard let winner = due.max(by: { $0.alertTime < $1.alertTime }) else { return }
        let first = !persisted.alertedKeys.contains { $0.hasPrefix("\(m.key)@") }
        if first {
            persisted.meetingsCaught += 1
            supportPromptAfter = max(supportPromptAfter ?? .distantPast, m.end.addingTimeInterval(2 * 60))
        }
        persisted.alertedKeys.formUnion(due.map(\.key))
        saveState()
        fire(m, alertKey: winner.key, first: first)
    }

    private func upcoming() -> [Meeting] {
        let source: [Meeting]
        if testMode {
            source = testMeetings
        } else if calendarAccessDenied {
            source = []
        } else {
            let now = Date()
            // Lookback must reach the most-negative (latest, after-start) offset plus the catch-up window.
            let mostNegative = min(config.alertMinutesBefore.min() ?? 0, 0)
            let lookback = Double(abs(mostNegative) * 60 + config.lateAlertMinutes * 60)
            source = fetchMeetings(from: now.addingTimeInterval(-lookback), to: now.addingTimeInterval(12 * 3600))
        }
        historyCalendar = (accessResolved || testMode) && !calendarAccessDenied ? source : nil
        return applyIgnores(source).sorted { $0.start < $1.start }
    }

    /// The single ignore gate — occurrence keys AND whole recurring series. Used by the fire-loop
    /// scan, the morning agenda (which previously skipped ignore filtering entirely), and the
    /// Settings pre-ignore picker.
    private func applyIgnores(_ list: [Meeting]) -> [Meeting] {
        list.filter { !isIgnored($0, in: list) }
    }

    func isIgnored(_ m: Meeting, in list: [Meeting]) -> Bool {
        persisted.ignoredKeys.contains(m.key)
            || (m.seriesId.map { persisted.ignoredSeriesIds.contains($0) } ?? false)
            || newEvents.ignores(m.eventId, basis: m.basis) { Self.isAlike(m, $0, in: list) }
    }

    /// The event with this id is there and tells the same as `m` (ScannedEvent.likeness).
    private static func isAlike(_ m: Meeting, _ id: String, in list: [Meeting]) -> Bool {
        list.contains { $0.eventId == id && $0.likeness == m.likeness }
    }

    /// Every event calendar across every account/source. Used by Settings' calendar toggle (so
    /// unticking one calendar doesn't drop every other account's calendars from the selection) and
    /// as the fallback when a saved `calendarIds` no longer resolves to anything real.
    func allCalendarIds() -> [String] {
        guard !calendarAccessDenied else { return [] }
        guard !testMode else { return sampleCalendars.flatMap { $0.calendars.map(\.id) } }
        return ekStore.calendars(for: .event).map(\.calendarIdentifier)
    }

    /// The calendars whose new events count, all of them spelled out. nil: none, also when none of the chosen ones is there: alerts then fall
    /// back to all calendars (fetchMeetings), but nobody chose to have those asked about or sent.
    private func watchedCalendars() -> [EKCalendar]? {
        let all = ekStore.calendars(for: .event)
        guard let ids = config.calendarIds else { return all.isEmpty ? nil : all }
        let chosen = all.filter { ids.contains($0.calendarIdentifier) }
        return chosen.isEmpty ? nil : chosen
    }

    nonisolated private static func key(_ event: EKEvent) -> String {
        "\(event.eventIdentifier ?? event.title ?? "untitled")|\(Int(event.startDate.timeIntervalSince1970))"
    }

    /// The filters of Settings › Ignore, and meetings the user declined.
    nonisolated private static func passesFilters(_ event: EKEvent, _ config: Config) -> Bool {
        !(config.ignoreAllDay && event.isAllDay)
            && !config.ignoreKeywords.contains { (event.title ?? "").localizedCaseInsensitiveContains($0) }
            && !(event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } == true)
    }

    /// Shared EventKit fetch + filter chain, used by both the fire-loop scan and the morning agenda.
    private func fetchMeetings(from start: Date, to end: Date) -> [Meeting] {
        let calendars: [EKCalendar]?
        if let ids = config.calendarIds {
            if ids.isEmpty {
                // calendarIds == [] is a DELIBERATE "watch nothing" (every toggle unticked) — not
                // the same as a stale/rotated selection. No fallback, no broken warning.
                calendarSelectionBroken = false
                calendars = []
            } else {
                let resolved = ekStore.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) }
                if resolved.isEmpty {
                    // Non-empty selection matches nothing real anymore (e.g. account re-added,
                    // identifiers rotated) — fall back to every calendar instead of going dead.
                    calendarSelectionBroken = true
                    calendars = nil
                } else {
                    calendarSelectionBroken = false
                    calendars = resolved  // partial resolve is fine — just use what matched
                }
            }
        } else {
            calendarSelectionBroken = false
            calendars = nil
        }
        let predicate = ekStore.predicateForEvents(withStart: start, end: end, calendars: calendars)
        return ekStore.events(matching: predicate)
            .filter { $0.status != .canceled }
            .filter { Self.passesFilters($0, config) }
            .map { event in
                let scanned = Self.scanned(event)
                return Meeting(key: Self.key(event),
                               title: event.title ?? "(untitled)",
                               start: event.startDate,
                               end: scanned.end,
                               hasPhysicalLocation: Self.hasPhysicalLocation(event.location),
                               joinURL: Self.extractJoinURL(event),
                               seriesId: event.hasRecurrenceRules ? event.eventIdentifier : nil,
                               calendarTitle: event.calendar?.title ?? "",
                               calendarColor: self.colorFor(event.calendar),
                               eventId: scanned.id, likeness: scanned.likeness, basis: scanned.basis,
                               hasCalendarIdentifier: event.eventIdentifier != nil)
            }
    }

    /// Google Calendar can put a plain-text Meet placeholder in location and the join link in
    /// notes. Match the whole label, not a substring: hybrid meetings may still name a real venue.
    nonisolated static func hasPhysicalLocation(_ location: String?) -> Bool {
        let normalized = (location ?? "").split(whereSeparator: \.isWhitespace)
            .joined(separator: " ").lowercased()
        guard !normalized.isEmpty, !normalized.contains("://") else { return false }
        return normalized != "google meet" && normalized != "google meet (instructions in description)"
    }

    nonisolated private static let joinURLPattern = try! NSRegularExpression(pattern: #"https?://[^\s<>"]+"#)
    nonisolated private static let joinURLHosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com",
                                       "gotomeeting.com", "meet.jit.si", "chime.aws", "bluejeans.com", "ringcentral.com"]

    /// Scans event.url + location + notes (in that order) for the first URL whose host is a known
    /// video-call provider.
    nonisolated private static func extractJoinURL(_ event: EKEvent) -> URL? {
        extractJoinURL(url: event.url, location: event.location, notes: event.notes)
    }

    nonisolated static func extractJoinURL(url: URL?, location: String?, notes: String?) -> URL? {
        let text = [url?.absoluteString, location, notes].compactMap { $0 }.joined(separator: "\n")
        let matches = joinURLPattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches {
            guard let range = Range(match.range, in: text),
                  let url = URL(string: String(text[range])),
                  let host = url.host else { continue }
            if joinURLHosts.contains(where: { host.contains($0) }) { return url }
        }
        return nil
    }

    /// A calendar's alert colour: the Settings override if there is one, else the colour macOS
    /// already shows for that calendar in Calendar.app.
    func colorFor(_ calendar: EKCalendar?) -> NSColor? {
        guard let calendar else { return nil }
        if let hex = config.calendarColors[calendar.calendarIdentifier], let overridden = NSColor(hex: hex) {
            return overridden
        }
        return calendar.color
    }

    /// The same for a calendar as Settings lists it.
    func colorFor(_ calendar: CalendarInfo) -> NSColor? {
        config.calendarColors[calendar.id].flatMap { NSColor(hex: $0) } ?? calendar.color
    }

    /// Calendars grouped by source, for the Settings calendar checklist. Empty when access is denied.
    func calendarsBySource() -> [(title: String, calendars: [CalendarInfo])] {
        guard !calendarAccessDenied else { return [] }
        guard !testMode else { return sampleCalendars }
        let grouped = Dictionary(grouping: ekStore.calendars(for: .event), by: { $0.source.sourceIdentifier })
        return grouped.values
            .compactMap { cals in
                cals.first.map { (title: $0.source.title, calendars: cals.map { CalendarInfo(id: $0.calendarIdentifier, title: $0.title, color: $0.color) }) }
            }
            .sorted { $0.title < $1.title }
    }

    /// Nothing soon → plain calendar; in progress → filled clock; ≤3 min or already started →
    /// badged clock. Symbol, not colour: a menu-bar label image is always rendered as a template.
    private func symbolFor(_ list: [Meeting], now: Date) -> String {
        guard let current = list.first else { return "calendar" }
        if current.start <= now, now < current.end { return "clock.fill" }
        let secondsLeft = current.start.timeIntervalSince(now)
        if secondsLeft > 2 * 3600 { return "calendar" }
        return secondsLeft <= 180 ? "clock.badge.exclamationmark" : "clock"
    }

    /// Keeps one meeting from eating half the menu bar (a notched Mac drops wide items).
    private static func short(_ title: String) -> String {
        title.count <= 16 ? title : String(title.prefix(15)) + "…"
    }

    /// Any non-built-in display online (external monitor, mirrored, Sidecar, clamshell, a Mac with no
    /// built-in panel). Online list, not NSScreen.screens: a mirror set collapses to one NSScreen.
    private static func externalDisplayConnected() -> Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return false }
        return ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    /// Minimal countdown: under an hour → "55m", else whole hours, floored ("1h" for 60–119 min).
    static func compact(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h"
    }

    /// `list` = meetings in progress or ahead, soonest first. Pure, so every mode is testable.
    static func menuBarText(_ list: [Meeting], now: Date, mode: MenuBarMode) -> String {
        guard let current = list.first else { return "" }
        if current.start <= now, now < current.end {
            let minsLeft = Int(ceil(current.end.timeIntervalSince(now) / 60))
            if mode == .minimal { return compact(minsLeft) }
            if let next = list.dropFirst().first, next.start.timeIntervalSince(now) <= 2 * 3600 {
                return "\(minsLeft)m left → \(next.start.formatted(date: .omitted, time: .shortened))"
            }
            return mode == .full ? "\(minsLeft)m left · \(short(current.title))" : "\(minsLeft)m left"
        }
        guard current.start.timeIntervalSince(now) <= 2 * 3600 else { return "" }
        let secondsLeft = Int(current.start.timeIntervalSince(now))
        if secondsLeft <= 0 { return mode == .full ? "now · \(short(current.title))" : "now" }
        let mins = Int(ceil(Double(secondsLeft) / 60))
        switch mode {
        case .full: return "in \(mins)m · \(short(current.title))"
        case .timeOnly: return "in \(mins)m"
        case .minimal: return compact(mins)
        }
    }

    /// Away from the Mac (idle past awayIdleSeconds, or screen locked) → nobody's at the desk to
    /// see the desktop popup, so skip straight to urgent priority on the phone. Test mode has no
    /// real HID input at all, which would otherwise always read as "away" — force present instead
    /// so the headless pipeline keeps its deterministic today's-semantics behavior.
    private func isAway() -> Bool {
        if testMode { return false }
        if isScreenLocked() { return true }
        let idleSeconds = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
        return idleSeconds > Double(config.awayIdleSeconds)
    }

    /// Short stable hash of the alertKey — NOT the meeting's start epoch. The old epoch-based token
    /// was shared across every offset of a meeting (an ACK for one killed another's escalation) and
    /// across different meetings that happened to start the same second (cross-meeting ACK/snooze).
    /// Hashing the full alertKey (which already embeds the calendar identifier + start epoch +
    /// offset) makes each alert's token unique to it. FNV-1a, 32-bit.
    static func hashToken(_ s: String) -> String {
        var hash: UInt32 = 2166136261
        for byte in s.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16777619
        }
        return String(hash, radix: 16)
    }

    /// ntfy ack token is per-alertKey (see hashToken). The escalation loop accepts the tokens of every
    /// offset of this occurrence (see occurrenceTokens), never a different occurrence or meeting.
    private func fire(_ m: Meeting, alertKey: String, first: Bool) {
        // A support card still unanswered when the next alert fires counts as "Ask me in 2 weeks".
        if supportPromptShowing { SupportPanel.respond(.snooze); SupportPanel.close() }
        if feedbackCardShowing { FeedbackCardPanel.answer(.notNow) }
        UsageData.count("alerts")
        let token = Self.hashToken(alertKey)
        if testMode { emit("fired \(token)") }
        let away = isAway()
        if first { waitingPhoneSteps[m.key] = [] }
        showPanel(m, alertKey: alertKey, token: token)

        let tokens = occurrenceTokens(m)
        let since = Int(Date().timeIntervalSince1970)
        let cfg = config
        let testMode = testMode
        let maxUrgent = testMode ? 1 : max(1, cfg.escalationRepeats)  // repeating escalation, bounded
        let expiry = cfg.autoDismissDate(for: m) ?? .distantFuture
        let hardDeadline = min(m.start.addingTimeInterval(15 * 60), expiry)  // never escalate past auto-dismiss either
        let quietUntil = persisted.alertedKeys.contains("\(m.key)@quiet")  // heads-up answered: listen, never ring
            ? hardDeadline : self.quietUntil(m, alertKey: alertKey).map { min($0, hardDeadline) }
        escalationTasks[alertKey] = Task {
            defer { Task { @MainActor in self.escalationTasks.removeValue(forKey: alertKey) } }
            // One extra round after the last re-push: no push, just keep listening, so an ACK tapped on that
            // last push still finalizes the meeting instead of the next offset ringing anyway.
            for attempt in 0...maxUrgent {
                let deadline = quietUntil ?? (attempt == maxUrgent ? (testMode ? Date() : hardDeadline)
                    : min(Date().addingTimeInterval(Double(testMode ? 20 : cfg.escalationSeconds)), hardDeadline))
                guard deadline > Date() else { break }
                let outcome = await Ntfy.waitForAck(tokens: tokens, since: since, deadline: deadline, cfg: cfg)
                guard !Task.isCancelled else { return }
                switch outcome {
                case .acked:
                    await MainActor.run { self.ack(alertKey, onMac: false, origin: .phone) }
                    return
                case .snoozed:
                    await MainActor.run { self.snooze(m, alertKey: alertKey, minutes: 5, onMac: false, origin: .phone) }
                    return
                case .timedOut:
                    guard attempt < maxUrgent, Date() < expiry, quietUntil == nil else { return }
                    let ok = await Ntfy.urgent(m, token: token, cfg: cfg, test: testMode,
                                                attempt: attempt + 1, of: maxUrgent)
                    await MainActor.run {
                        UsageData.count(ok ? "escalations" : "pushFailed")
                        self.lastPushFailed = !ok
                        if ok, !self.persisted.alertedKeys.contains("\(m.key)@dismissed") { self.lastUrgentPush[m.key] = Date() }
                        AlertPanel.escalated(key: alertKey)  // desktop panel says "phone alerted" too
                        if attempt == 0 {
                            self.recordPhoneResult(m, success: ok, repeatPush: true, topicSet: !cfg.ntfyTopic.isEmpty, test: testMode)
                        }
                    }
                    if testMode { await MainActor.run { self.emit("escalated \(token)") } }
                }
            }
        }
        // Away → skip the grace window nobody at the desk will use; go out urgent immediately (still with the ACK action).
        Task {
            let urgent = (away || cfg.urgentAtDesk || cfg.urgentNearStart(alertKey: alertKey)) && quietUntil == nil
            let ok = await Ntfy.alert(m, token: token, cfg: cfg, test: testMode, priority: urgent ? "urgent" : "high")
            await MainActor.run {
                if !cfg.ntfyTopic.isEmpty { UsageData.count(ok ? "pushes" : "pushFailed") }
                self.lastPushFailed = !ok
                if ok, urgent, !self.persisted.alertedKeys.contains("\(m.key)@dismissed") { self.lastUrgentPush[m.key] = Date() }
                self.recordPhoneResult(m, success: ok, repeatPush: false, topicSet: !cfg.ntfyTopic.isEmpty, test: testMode)
            }
        }
    }

    /// The travel-lead and heads-up alerts never ring the phone: no urgent push, only an ACK listener until
    /// the next alert of this occurrence takes over. nil = a configured offset, or an extra alert with no
    /// later alert to take over — both may go urgent.
    func quietUntil(_ m: Meeting, alertKey: String) -> Date? {
        guard let offset = alertKey.split(separator: "@").last.flatMap({ Int($0) }),
              !config.alertMinutesBefore.contains(offset) else { return nil }
        return offsets(for: m).filter { $0 < offset }.max().map { m.start.addingTimeInterval(-Double($0 * 60)) }
    }

    /// Every offset's ACK token of this occurrence. A newer alert retires the earlier ones and their
    /// listeners, but their phone pushes keep live ACK/Snooze buttons, so its listener takes them all.
    func occurrenceTokens(_ m: Meeting) -> Set<String> {
        Set(offsets(for: m).map { Self.hashToken("\(m.key)@\($0)") })
    }

    /// token == nil means "re-show a snoozed panel" (no ntfy, no escalation).
    private func showPanel(_ m: Meeting, alertKey: String, token: String?) {
        guard preparePanel(m, alertKey: alertKey, resumingSnooze: token == nil) else { return }
        if newEvents.isShowing() { newEventPanel.hide() }  // no answer: it shows again later
        if let presentPanelForTesting { return presentPanelForTesting(alertKey) }
        AlertPanel.block.always = config.groupAlwaysExpanded
        AlertPanel.show(m, alertKey: alertKey, styles: config.alertStyles,
            onAck: { [weak self] in self?.ack(alertKey) },
            onJoin: { [weak self] in self?.ack(alertKey, joined: true, meeting: m) },
            onSnooze: { [weak self] minutes in self?.snooze(m, alertKey: alertKey, minutes: minutes) },
            onSnoozeStart: { [weak self] in self?.snoozeUntilStart(m, alertKey: alertKey) },
            onIgnore: { [weak self] in self?.ignoreForever(m) },
            onShown: { [weak self] in self?.recordMeetingShown(m, returning: token == nil) })
    }

    /// Register one visible reminder per occurrence before presenting its window.
    /// Kept separate from window creation so reminder lifecycle tests need no on-screen panels.
    func preparePanel(_ m: Meeting, alertKey: String, resumingSnooze: Bool) -> Bool {
        guard !showingAlerts.contains(where: { $0.key == alertKey }) else { return false }
        // An expired snooze must not displace a newer reminder or cancel its escalation.
        if resumingSnooze, showingAlerts.contains(where: { $0.meeting.key == m.key }) { return false }
        // A new scheduled offset supersedes earlier reminders for this occurrence only.
        // Retire their escalations and snoozes as well as their visible windows.
        stopAlerts(for: m.key)
        showingAlerts.append((alertKey, m))
        saveState()
        return true
    }

    /// Settings' "Send test push" button.
    func sendTestPush() async -> Bool {
        let ok = await Ntfy.test(cfg: config)
        lastPushFailed = !ok
        return ok
    }

    /// Cancels escalation and closes the desktop panel for one alertKey. Shared by ack (final)
    /// and snooze (alert comes back later), so it must NOT mark the occurrence dismissed itself.
    private func stopAlert(_ key: String) {
        escalationTasks[key]?.cancel()
        escalationTasks.removeValue(forKey: key)
        AlertPanel.dismiss(key: key)  // a phone ACK/snooze closes the desktop panel too, not just escalation
        showingAlerts.removeAll { $0.key == key }
        if testMode { emit("acked \(Self.hashToken(key))") }
    }

    /// Dismiss/ACK (desktop button, phone ACK, or Join) = done with this meeting occurrence:
    /// every remaining offset is suppressed and pending snoozes for it are dropped.
    /// onMac: answered at the Mac (panel, menu, Join, URL). If an urgent push went out moments ago the
    /// phone may still be ringing, so tell it too (see Ntfy.macAck). Phone ACKs and auto-dismiss pass false.
    /// joined: the user joined the call from MeetAlert, so even the heads-up alert ends the occurrence.
    func ack(_ key: String, onMac: Bool = true, joined: Bool = false,
             origin: MeetingNotices.Origin? = .mac, meeting: Meeting? = nil) {
        guard let at = key.lastIndex(of: "@") else { return stopAlert(key) }
        let meetingKey = String(key[..<at])
        let provider = joined ? (meeting ?? showingAlerts.first { $0.key == key }?.meeting)?.joinURL.flatMap(MeetingNotices.provider) : nil
        if let origin { history.step(MeetingNotices.id(meetingKey), MeetingNotices.end(origin, joined: joined, provider: provider, at: Date())) }
        if !key.hasSuffix("@dismissed") { UsageData.count(onMac ? "answeredMac" : "answeredPhone") }
        if onMac { quietPhone(meetingKey, body: "meetack \(Self.hashToken(key))") }
        lastUrgentPush[meetingKey] = nil
        stopAlerts(for: meetingKey)
        if !joined, let offset = Int(key[key.index(after: at)...]), offset == config.headsUpMinutes,
           !config.alertMinutesBefore.contains(offset), config.alertMinutesBefore.contains(where: { $0 <= 0 }) {
            // Heads-up answered: skip the other before-start alerts and never ring the phone for this
            // occurrence, but the at-start alert still comes (quietly). Marking them alerted skips them.
            let skipped = (config.alertMinutesBefore + [config.travelLeadMinutes]).filter { $0 > 0 }
            persisted.alertedKeys.formUnion(skipped.map { "\(meetingKey)@\($0)" } + ["\(meetingKey)@quiet"])
        } else {
            persisted.alertedKeys.insert("\(meetingKey)@dismissed")
        }
        saveState()
    }

    /// Join from the menu's Next Up row: ends this occurrence like a Join on its alert, also before any alert fired.
    func join(_ m: Meeting) {
        ack(showingAlerts.first { $0.meeting.key == m.key }?.key ?? "\(m.key)@dismissed", joined: true, meeting: m)
    }

    /// Answered on the Mac moments after an urgent push: the phone may still be ringing. Post the body the
    /// phone's own ACK/Snooze tap posts, so a ring automation keyed on it stops (see Ntfy.macAck).
    /// Snooze sends meetsnooze, never meetack: a later offset's listener looks back 30 s for ACKs.
    private func quietPhone(_ meetingKey: String, body: String) {
        guard let sent = lastUrgentPush.removeValue(forKey: meetingKey), Date().timeIntervalSince(sent) < 30 else { return }
        let cfg = config
        Task { await Ntfy.macAck(body: body, cfg: cfg) }
    }

    func snooze(_ m: Meeting, alertKey: String, minutes: Int, onMac: Bool = true, origin: MeetingNotices.Origin = .mac) {
        if onMac { quietPhone(m.key, body: "meetsnooze \(Self.hashToken(alertKey))") }
        UsageData.count(onMac ? "snoozedMac" : "snoozedPhone")
        stopAlert(alertKey)
        let now = Date()
        let requested = now.addingTimeInterval(Double(minutes * 60))
        let until = m.start > now ? min(requested, m.start) : requested  // never snooze past a not-yet-started meeting's start
        persisted.snoozedUntil[alertKey] = until
        saveState()
        history.step(MeetingNotices.id(m.key), MeetingNotices.snooze(origin, minutes: minutes, at: now, until: until))
    }

    func snoozeUntilStart(_ m: Meeting, alertKey: String) {
        quietPhone(m.key, body: "meetsnooze \(Self.hashToken(alertKey))")
        UsageData.count("snoozedMac")
        stopAlert(alertKey)
        let now = Date()
        guard m.start > now else {  // "until start" would be the past; stopping is enough
            history.step(MeetingNotices.id(m.key), MeetingNotices.end(.mac, joined: false, provider: nil, at: now))
            return
        }
        persisted.snoozedUntil[alertKey] = m.start
        saveState()
        history.step(MeetingNotices.id(m.key), MeetingNotices.snooze(.mac, minutes: nil, at: now, until: m.start))
    }

    /// The popup/menu "Ignore" button: a recurring meeting ignores the WHOLE series (that's what
    /// "forever" means for a weekly standup — the old per-occurrence ignore let next week's alert
    /// fire again), a one-off ignores just that occurrence.
    func ignoreForever(_ m: Meeting) {
        if m.seriesId != nil { ignoreSeries(m) } else { ignoreOccurrence(m) }
    }

    /// Ignore just this one occurrence — also what the Settings picker's "This time" does.
    func ignoreOccurrence(_ m: Meeting) {
        recordIgnore([m.key], series: false)
        stopAlerts(for: m.key)
        persisted.ignoredKeys.insert(m.key)
        persisted.ignoredTitles[m.key] = "\(m.title) — \(m.start.formatted(date: .abbreviated, time: .shortened))"
        saveState()
        calendarChanged()
        tick()
    }

    /// Ignore every occurrence of a recurring meeting, past and future.
    func ignoreSeries(_ m: Meeting) {
        guard let seriesId = m.seriesId else { return ignoreOccurrence(m) }
        func matches(_ key: String) -> Bool {
            // Alert keys are eventIdentifier|epoch@offset; recurring occurrences share the
            // event identifier. Match it exactly, including identifiers containing separators.
            guard let separator = key.lastIndex(of: "|") else { return false }
            return String(key[..<separator]) == seriesId
        }
        let keys = showingAlerts.map(\.meeting.key) + persisted.snoozedUntil.keys.compactMap(Self.occurrenceKey)
        recordIgnore(Set(keys.filter(matches)).union([m.key]), series: true)
        stopAlerts(matching: matches)
        persisted.ignoredSeriesIds.insert(seriesId)
        persisted.ignoredTitles[seriesId] = "\(m.title) — every occurrence"
        saveState()
        calendarChanged()
        tick()
    }

    /// Returns a closure that puts the entry back exactly as it was (Settings' Undo).
    @discardableResult
    func unignore(_ id: String) -> () -> Void {
        if newEvents.ignores(id) {
            newEvents.choose(id, .alert)
            return { [weak self] in self?.newEvents.choose(id, .ignore) }
        }
        let wasKey = persisted.ignoredKeys.remove(id) != nil
        let wasSeries = persisted.ignoredSeriesIds.remove(id) != nil
        let label = persisted.ignoredTitles.removeValue(forKey: id)
        saveState()
        calendarChanged()
        tick()
        return { [weak self] in
            guard let self else { return }
            if wasKey { persisted.ignoredKeys.insert(id) }
            if wasSeries { persisted.ignoredSeriesIds.insert(id) }
            if let label { persisted.ignoredTitles[id] = label }
            saveState()
            calendarChanged()
            tick()
        }
    }

    /// Everything currently ignored, labeled for the Settings list (raw id as fallback for
    /// entries that predate the label map).
    func ignoredEntries() -> [(id: String, label: String)] {
        let entries = persisted.ignoredSeriesIds.union(persisted.ignoredKeys)
            .map { ($0, persisted.ignoredTitles[$0] ?? $0) }
        let decided = newEvents.log.decisions.filter { $0.action == .ignore && $0.told }
            .map { ($0.id, "\($0.title) — \($0.isRepeating ? "every occurrence" : $0.start.formatted(date: .abbreviated, time: .shortened))") }
        return (entries + decided).sorted { $0.1 < $1.1 }
    }

    /// Next 7 days of not-yet-ignored meetings, for the Settings pre-ignore picker.
    func upcomingWeek() -> [Meeting] {
        guard !calendarAccessDenied else { return [] }
        guard !testMode else { return applyIgnores(sampleWeek) }
        let now = Date()
        return applyIgnores(fetchMeetings(from: now, to: now.addingTimeInterval(7 * 24 * 3600)))
            .sorted { $0.start < $1.start }
    }

    private func stopAlerts(for meetingKey: String) {
        stopAlerts { $0 == meetingKey || $0.hasPrefix("\(meetingKey)@") }
    }

    private func stopAlerts(matching matches: (String) -> Bool) {
        // A re-shown snooze (or a panel whose escalation finished) has no escalation task.
        // Snapshot every source before removing entries so final actions clear all reminders.
        let keys = Set(escalationTasks.keys)
            .union(showingAlerts.map(\.key))
            .union(persisted.snoozedUntil.keys)
        for alertKey in keys.filter(matches) {
            stopAlert(alertKey)
            persisted.snoozedUntil.removeValue(forKey: alertKey)
        }
    }

    // MARK: Notification history

    private nonisolated static func occurrenceKey(_ alertKey: String) -> String? {
        alertKey.lastIndex(of: "@").map { String(alertKey[..<$0]) }
    }

    func recordMeetingShown(_ meeting: Meeting, returning: Bool, at date: Date = Date()) {
        let code = MeetingNotices.shownCode(start: meeting.start, at: date, returning: returning)
        var entry = MeetingNotices.entry(meeting)
        if let steps = waitingPhoneSteps.removeValue(forKey: meeting.key), !steps.isEmpty {
            entry.steps = steps + [NoticeStep(at: date, what: .shown, who: .app, code: code)]
            history.begin(entry)
        } else {
            history.present(entry, code: code, at: date)
        }
    }

    func recordPhoneResult(_ meeting: Meeting, success: Bool, repeatPush: Bool, topicSet: Bool, test: Bool, at date: Date = Date()) {
        guard topicSet, !test else { return }
        let step = NoticeStep(at: date, what: success ? .phoneSent : .phoneFailed, who: .app, code: repeatPush ? "again" : nil)
        if waitingPhoneSteps[meeting.key]?.append(step) == nil { history.step(MeetingNotices.id(meeting.key), step) }
    }

    private func recordIgnore(_ keys: some Sequence<String>, series: Bool) {
        let step = NoticeStep(what: .dismissed, who: .you, code: series ? "ignoredSeries" : "ignored")
        for key in keys { history.step(MeetingNotices.id(key), step) }
    }

    func recordUpdateNotice(_ version: String, event: UpdateNotice.Event, at date: Date = Date()) {
        let entry = NoticeEntry(id: NoticeHistory.id(from: "update@\(version)"), kind: "update",
                                title: "Version \(version) is ready", refs: ["version": version])
        switch event {
        case .shown: history.present(entry, code: "updateShown", at: date)
        case .later(let until):
            history.step(entry.id, NoticeStep(at: date, what: .snoozed, who: .you, code: "updateLater", until: until))
        case .closed: history.step(entry.id, NoticeStep(at: date, what: .closed, who: .you, code: "updateClosed"))
        case .openedWhatsNew: history.step(entry.id, NoticeStep(at: date, what: .acted, who: .you, code: "updateOpened"))
        }
    }

    func startHistory(at date: Date) {
        let snoozed = Set(persisted.snoozedUntil.keys.compactMap(Self.occurrenceKey).map(MeetingNotices.id))
        let cutoff = date.addingTimeInterval(-Double(config.historyDays) * 86_400)
        history.interruptOpen(where: { entry in
            guard entry.kind == "video" || entry.kind == "person" || entry.kind == "meeting",
                  !snoozed.contains(entry.id), entry.steps.last?.at ?? .distantPast >= cutoff else { return false }
            let last = entry.steps.last { $0.what != .phoneSent && $0.what != .phoneFailed }
            return last?.what == .shown || last?.what == .shownAgain
        }, now: date)
        trimHistoryIfDue(at: date)
    }

    /// A snooze that came due while the Mac slept through the rest of the meeting: the calendar query does not bring
    /// it back, so nothing else ends its entry. Looked at every ten minutes, off the main thread.
    func recordLostSnoozes(at now: Date) {
        guard let calendar = historyCalendar, now.timeIntervalSince(lostSnoozesChecked) >= 600 else { return }
        let here = Set(calendar.map(\.key))
        let ids = Set(persisted.snoozedUntil.filter { $0.value < now }.keys.compactMap(Self.occurrenceKey)
            .filter { !here.contains($0) }.map(MeetingNotices.id))
        guard !ids.isEmpty else { return }
        lostSnoozesChecked = now
        let history = history, afterStart = Double(config.autoDismissMinutes * 60)  // an alert may outlive a short meeting
        history.load { loaded in
            for entry in loaded.entries where ids.contains(entry.id) && entry.outcomeStep?.what == .snoozed {
                guard let start = entry.refs["start"].flatMap(Double.init), let end = entry.refs["end"].flatMap(Double.init),
                      max(end, start + afterStart) <= now.timeIntervalSince1970 else { continue }
                history.step(entry.id, NoticeStep(at: now, what: .timedOut, who: .app, code: "over"))
            }
        }
    }

    private func trimHistoryIfDue(at date: Date) {
        let day = Calendar.current.startOfDay(for: date)
        guard historyTrimDay != day else { return }
        historyTrimDay = day
        let open = Set(showingAlerts.map(\.meeting.key) + persisted.snoozedUntil.keys.compactMap(Self.occurrenceKey))
        waitingPhoneSteps = waitingPhoneSteps.filter { open.contains($0.key) }
        let file = history, days = config.historyDays
        Task.detached(priority: .utility) { _ = try? file.trim(days: days, now: date) }
    }

    func countOlderHistory(days: Int, at date: Date = Date()) -> Int? {
        history.count(olderThanDays: days, now: date)
    }

    func setHistoryDays(_ days: Int, at date: Date = Date()) -> String? {
        let days = MeetingNotices.days(days)
        if days < config.historyDays {
            do { try history.trim(days: days, now: date) }
            catch { return error.localizedDescription }
        }
        config.historyDays = days
        return nil
    }

    var historyHasCalendarAccess: Bool {
        !calendarAccessDenied && config.calendarIds?.isEmpty != true
            && (testMode || (accessResolved && EKEventStore.authorizationStatus(for: .event) == .fullAccess))
    }

    func historySnoozeKey(for meeting: Meeting) -> String? {
        persisted.snoozedUntil.filter { Self.occurrenceKey($0.key) == meeting.key }.min { $0.value < $1.value }?.key
    }

    func hasHistoryAlertStillToCome(_ meeting: Meeting, at now: Date) -> Bool {
        guard !persisted.alertedKeys.contains("\(meeting.key)@dismissed"),
              config.autoDismissDate(for: meeting).map({ now < $0 }) ?? true else { return false }
        if showingAlerts.contains(where: { $0.meeting.key == meeting.key }) { return true }
        let lastOffset = persisted.alertedKeys.compactMap { key -> Int? in
            guard Self.occurrenceKey(key) == meeting.key, let at = key.lastIndex(of: "@") else { return nil }
            return Int(key[key.index(after: at)...])
        }.min()
        return offsets(for: meeting).contains { offset in
            guard lastOffset.map({ offset < $0 }) ?? true else { return false }
            let when = meeting.start.addingTimeInterval(-Double(offset * 60))
            return now <= when.addingTimeInterval(Double(config.lateAlertMinutes * 60))
        }
    }

    private func emit(_ line: String) {
        print(line)
        fflush(stdout)
    }

    private func loadConfigAndState() {
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: storageDirectory.appendingPathComponent("config.json").path) {
            saveConfig()
        }
        if !testMode {  // test mode never touches the real Keychain
            loadConfig(token: Keychain.get(Keychain.tokenService), fallbackURL: Keychain.get(Keychain.fallbackService))
            secretsLoaded = true  // before this, saveConfig must not overwrite the Keychain with empty defaults
        } else {
            loadConfig()
        }
        loadState()
        if persisted.installDate == nil {
            persisted.installDate = Date()
            saveState()
        }
    }

    /// Restore disk preferences together with already-read credentials. Tests supply synthetic secrets.
    func loadConfig(token: String, fallbackURL: String) {
        // Mutating config invokes saveConfig. Read preferences before either credential write,
        // otherwise the default config replaces the user's file during every normal launch.
        loadConfig()
        config.ntfyToken = token
        config.ntfyFallbackURL = fallbackURL
    }

    private func loadConfig() {
        guard let data = try? Data(contentsOf: storageDirectory.appendingPathComponent("config.json")),
              var decoded = try? JSONDecoder().decode(Config.self, from: data) else { return }
        decoded.ntfyToken = config.ntfyToken  // secrets aren't in the file; keep the Keychain values
        decoded.ntfyFallbackURL = config.ntfyFallbackURL
        guard decoded != config else { return }  // skip the identical rewrite that'd fight a hand-edit
        config = decoded
    }

    private func saveConfig(keychain: Bool = true) {
        // File first: Keychain.set waits on /usr/bin/security, which spins the run loop; a tick() in that
        // window re-reads config.json, and a stale file there reverted the change (1.12.0 menu-bar pickers).
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: storageDirectory.appendingPathComponent("config.json"), options: .atomic)
        }
        if keychain, secretsLoaded {  // only on a secret change: each call spawns /usr/bin/security
            Keychain.set(Keychain.tokenService, config.ntfyToken)
            Keychain.set(Keychain.fallbackService, config.ntfyFallbackURL)
        }
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: storageDirectory.appendingPathComponent("state.json")),
              let decoded = try? JSONDecoder().decode(Persisted.self, from: data) else { return }
        persisted = decoded
    }

    private func saveState() {
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        persisted.alertedKeys = Self.pruneOlderThan(persisted.alertedKeys, cutoff: cutoff)
        persisted.ignoredKeys = Self.pruneOlderThan(persisted.ignoredKeys, cutoff: cutoff)
        persisted.snoozedUntil = persisted.snoozedUntil.filter { $0.value >= cutoff }
        persisted.ignoredTitles = persisted.ignoredTitles.filter {  // labels live only as long as their entry
            persisted.ignoredKeys.contains($0.key) || persisted.ignoredSeriesIds.contains($0.key)
        }
        guard let data = try? JSONEncoder().encode(persisted) else { return }
        try? data.write(to: storageDirectory.appendingPathComponent("state.json"), options: .atomic)
    }

    /// Drops keys whose embedded epoch (the segment between the last "|" and an optional "@") is
    /// older than `cutoff`. Shared by alertedKeys (epoch@offset) and ignoredKeys (epoch, no
    /// suffix) — once an occurrence's specific epoch is a day old it'll never recur, so there's
    /// nothing left for either set to protect by keeping the key around forever.
    private static func pruneOlderThan(_ keys: Set<String>, cutoff: Date) -> Set<String> {
        keys.filter { key in
            guard let last = key.split(separator: "|").last,
                  let epoch = Double(last.split(separator: "@").first ?? last) else { return true }
            return epoch >= cutoff.timeIntervalSince1970
        }
    }
}
