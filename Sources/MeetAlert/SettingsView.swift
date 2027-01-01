import AppKit
import PadinaDesignSystem
import SwiftUI

// MARK: - Menu Bar

struct MenuBarTab: View {
    @Bindable var store: Store

    var body: some View {
        PDPane {
            PDGroup(caption: "macOS shows the same item on every display, so MeetAlert switches by what is connected. The external setting applies whenever an external display is connected, including on the built-in screen; Macs without a built-in display always use it. Minimal shows the icon and a countdown, such as 12m or 1h.") {
                modePicker("Built-in display only", $store.config.menuBarModeBuiltIn)
                modePicker("With an external display", $store.config.menuBarModeExternal)
            }
            PDGroup("Guide") {
                PDBlock {
                    Button("MeetAlert Guide") { GuideWindow.showTour() }.buttonStyle(PDButtonStyle(small: true))
                }
            }
        }
        .onChange(of: store.config.menuBarModeBuiltIn) { store.tick() }  // show the change now, not on the next 30 s tick
        .onChange(of: store.config.menuBarModeExternal) { store.tick() }
    }

    private func modePicker(_ title: String, _ selection: Binding<Store.MenuBarMode>) -> some View {
        PDPicker(title, selection: selection) {
            Text("Time and title").tag(Store.MenuBarMode.full)
            Text("Time only").tag(Store.MenuBarMode.timeOnly)
            Text("Minimal").tag(Store.MenuBarMode.minimal)
        }
    }
}

// MARK: - Alert Style

struct AlertStyleTab: View {
    @Bindable var store: Store

    var body: some View {
        PDPane {
            PDGroup(caption: "Each style is for one alert on its own. Hairline is a flat card. Capsule is a rounded one-row card and Island is a small tab under the menu bar. Before the meeting Capsule and Island stay small until you point at or click them, and open in the last minute. After the meeting starts, or when an alert goes unanswered, every style shows the full card. Join, Snooze and Dismiss are also in the menu bar menu.") {
                ForEach(Store.AlertState.allCases, id: \.self) { state in
                    PDLine(Self.label(state)) {
                        HStack(spacing: 8) {
                            Picker(Self.label(state), selection: binding(state)) {
                                ForEach(Store.AlertStyle.allCases, id: \.self) { Text(Self.name($0)).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            Button("Preview") { AlertPanel.showPreview(state: state, styles: store.config.alertStyles) }
                                .buttonStyle(PDButtonStyle(small: true))
                        }
                    }
                }
            }
            PDGroup(caption: "Two or more alerts at once arrive as one group, newest first. Click a meeting to show its actions, or keep them all open. Meetings that started or went unanswered are always open.") {
                PDPicker("Alerts in a group", selection: $store.config.groupAlwaysExpanded) {
                    Text("Click to expand").tag(false)
                    Text("Always expanded").tag(true)
                }
            }
            HStack {
                Spacer()
                Button("Restore Defaults") { store.config.alertStyles = [:] }
                    .buttonStyle(PDButtonStyle(small: true))
                    .disabled(Store.AlertState.allCases.allSatisfy { store.config.alertStyle(for: $0) == $0.defaultStyle })
            }
        }
        // Re-show an open preview with the new choice, silently, in the state it was showing.
        .onChange(of: store.config.groupAlwaysExpanded, initial: true) { _, always in AlertPanel.block.always = always }
        .onChange(of: store.config.alertStyles) { _, styles in
            if AlertPanel.isPreviewShowing { AlertPanel.showPreview(state: AlertPanel.lastPreviewState, styles: styles, sound: false) }
        }
    }

    private func binding(_ state: Store.AlertState) -> Binding<Store.AlertStyle> {
        Binding(get: { store.config.alertStyle(for: state) }, set: { store.config.alertStyles[state] = $0 })
    }

    static func label(_ state: Store.AlertState) -> String {
        switch state {
        case .upcoming: "Before the meeting"
        case .started: "After it starts"
        case .unanswered: "When unanswered"
        }
    }

    static func name(_ style: Store.AlertStyle) -> String {
        switch style {
        case .hairline: "Hairline"
        case .capsule: "Capsule"
        case .island: "Island"
        }
    }
}

// MARK: - Alerts

struct AlertsTab: View {
    @Bindable var store: Store
    @State private var alertMinutesText = ""
    @State private var alertMinutesError: String?
    @FocusState private var alertMinutesFocused: Bool
    @State private var usageData = UsageData.enabled

    var body: some View {
        PDPane {
            PDGroup(caption: "MeetAlert can only alert you while it is running.") {
                LaunchAtLoginToggle(inSettings: true)
            }
            PDGroup("When to Alert", caption: "Comma-separated minutes before the meeting starts. 0 = at start, negative = after start (a late nag). Example: 10, 3, 0, -5.") {
                PDLine("Alert times", problem: alertMinutesError ?? "") {
                    TextField("Alert times", text: $alertMinutesText, prompt: Theme.look.example("3, 0"))
                        .labelsHidden()
                        .accessibilityLabel("Alert times")
                        .focused($alertMinutesFocused)
                        .onSubmit { commitAlertMinutes() }
                        .pdField(width: 240)
                }
            }
            PDGroup("Auto-dismiss", caption: "Closes unanswered alerts and cancels their remaining reminders, but not before the last alert has shown for 5 minutes. Never keeps them open until you act. Changes apply to open alerts on the next check.") {
                PDPicker("Close unanswered alerts", selection: $store.config.autoDismiss) {
                    Text("At meeting end").tag(Store.AutoDismiss.meetingEnd)
                    Text("After meeting starts").tag(Store.AutoDismiss.afterStart)
                    Text("Never").tag(Store.AutoDismiss.never)
                }
                if store.config.autoDismiss == .afterStart {
                    stepperRow("Minutes after start", "Snoozing doesn't restart this timeout.",
                               value: $store.config.autoDismissMinutes, in: 1...1440, step: 5, unit: " min")
                }
            }
            PDGroup("Timing") {
                stepperRow("Catch up late alerts", "Still fire a missed alert this long after its time (calendar sync lag).",
                           value: $store.config.lateAlertMinutes, in: 2...30, unit: " min")
                stepperRow("Escalate after", "No acknowledgement in time → urgent re-push to the phone.",
                           value: $store.config.escalationSeconds, in: 30...600, step: 30, unit: " s")
                stepperRow("Re-push up to", "Repeats here instead of the phone's insistent ring — an ACK stops these, the ring can't be stopped.",
                           value: $store.config.escalationRepeats, in: 1...20, unit: "×")
                stepperRow("Away after idle", "Idle or locked this long → the first push already goes out urgent.",
                           value: $store.config.awayIdleSeconds, in: 60...600, step: 30, unit: " s")
                PDToggle("Urgent even at the Mac",
                         caption: "Every regular alert you haven't answered goes out urgent right away, not only when you're away.",
                         isOn: $store.config.urgentAtDesk)
                PDPicker("Urgent near the start", caption: "Alerts from this point on go out urgent even at the Mac, until you answer.",
                         selection: $store.config.urgentMinutesBefore) {
                    Text("Off").tag(Int?.none)
                    Text("At start").tag(Int?.some(0))
                    ForEach([1, 2, 3, 5], id: \.self) { Text("\($0) min before").tag(Int?.some($0)) }
                }
                PDPicker("Heads-up alert",
                         caption: "An extra early alert for every meeting. The phone gets a normal push that never rings; dismiss it and only a quiet at-start alert follows.",
                         selection: $store.config.headsUpMinutes) {
                    Text("Off").tag(Int?.none)
                    ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0) min before").tag(Int?.some($0)) }
                }
                stepperRow("Travel lead", "Extra early alert for meetings with a physical address. It never rings the phone when a later alert follows.",
                           value: $store.config.travelLeadMinutes, in: 10...120, step: 5, unit: " min")
            }
            UpdateSettingsGroup(notice: Updates.notice)
            HistorySettingsGroup(store: store)
            if !UsageData.endpoint().isEmpty {  // builds without a relay send nothing, so no switch either
                PDGroup("Usage Data", caption: "Once a day: app version, macOS version, how the app was installed, its update settings, which features are on and counts such as alerts shown, launches and Settings opened, with a random ID that isn't tied to you or your Mac. Never meeting titles, calendars or ntfy topics. Turning this off deletes the ID.") {
                    PDToggle("Share anonymous usage data", isOn: $usageData)
                        .onChange(of: usageData) { _, on in UsageData.enabled = on }
                }
            }
        }
        .onAppear { alertMinutesText = formattedAlertMinutes; usageData = UsageData.enabled }
        .onChange(of: alertMinutesFocused) { _, focused in
            if !focused { commitAlertMinutes() }
        }
        // Another page takes this one away with the field still typed in: keep it, as leaving a tab did.
        .onDisappear { if alertMinutesText != formattedAlertMinutes { commitAlertMinutes() } }
    }

    private var formattedAlertMinutes: String {
        store.config.alertMinutesBefore.map(String.init).joined(separator: ", ")
    }

    /// Commits on Enter or on losing focus — not per keystroke, so typing "-" or "," along the way
    /// (e.g. building up "-5") never gets silently eaten mid-edit. Unparseable/empty input reverts
    /// the field to whatever's currently in config rather than clobbering it.
    private func commitAlertMinutes() {
        let parts = alertMinutesText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let mins = parts.compactMap { Int($0) }
        if !mins.isEmpty {
            store.config.alertMinutesBefore = Store.Config.normalized(mins)
        }
        let typed = alertMinutesText
        alertMinutesText = formattedAlertMinutes
        // Say what was dropped instead of silently rewriting the field (FLW-23).
        alertMinutesError = mins.count == parts.count ? nil
            : "“\(typed)” isn't a list of whole minutes, so \(alertMinutesText) was kept."
    }
}

private func stepperRow(_ title: String, _ subtitle: String, value: Binding<Int>, in range: ClosedRange<Int>,
                        step: Int = 1, unit: String) -> some View {
    PDStepper(title, "\(value.wrappedValue)\(unit)", caption: subtitle, value: value, in: range, step: step)
}

// MARK: - Ignore

struct IgnoreTab: View {
    @Bindable var store: Store
    @Environment(\.undoManager) private var undoManager
    @State private var upcoming: [Store.Meeting] = []

    var body: some View {
        PDPane {
            PDGroup("Filters", caption: "Comma-separated. Any meeting whose title contains one of these is never alerted — this is also how you pre-ignore a whole class of meetings.") {
                PDToggle("Ignore all-day events", isOn: $store.config.ignoreAllDay)
                PDField("Ignore keywords", text: keywordsBinding, prompt: "focus time, lunch")
            }

            NewEventSettings(store: store)

            PDGroup("Upcoming — Next 7 Days", caption: "Pre-ignore a specific meeting before it ever alerts. Recurring meetings can be ignored once or as a whole series.") {
                if upcoming.isEmpty {
                    PDNothing("Nothing in the next 7 days")
                }
                ForEach(upcoming) { m in
                    PDLine(m.title, caption: m.start.formatted(date: .abbreviated, time: .shortened), strong: true) {
                        if m.seriesId != nil {
                            Menu("Ignore") {
                                Button("This Time Only") { store.ignoreOccurrence(m); reload() }
                                Button("Whole Series") { store.ignoreSeries(m); reload() }
                            }
                            .fixedSize()
                        } else {
                            Button("Ignore") { store.ignoreOccurrence(m); reload() }.buttonStyle(PDButtonStyle(small: true))
                        }
                    }
                }
            }

            PDGroup("Currently Ignored", caption: "One-off entries clean themselves up a day after the meeting passes; series entries stay until removed here.") {
                let entries = store.ignoredEntries()
                if entries.isEmpty {
                    PDNothing("Nothing ignored")
                }
                ForEach(entries, id: \.id) { entry in
                    PDLine(entry.label, strong: true) {
                        Button("Stop Ignoring", systemImage: "xmark.circle.fill") {
                            let restore = store.unignore(entry.id); reload()
                            // One click removes it, so offer Undo (UND-4): Edit > Undo Stop Ignoring, ⌘Z.
                            undoManager?.registerUndo(withTarget: store) { _ in restore(); reload() }
                            undoManager?.setActionName("Stop Ignoring")
                        }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                        .frame(minWidth: 20, minHeight: 20)
                        .contentShape(Rectangle())
                        .help("Stop ignoring \(entry.label)")
                    }
                }
            }
        }
        .onAppear { reload() }
    }

    private func reload() {
        upcoming = store.upcomingWeek()
    }

    private var keywordsBinding: Binding<String> {
        Binding(
            get: { store.config.ignoreKeywords.joined(separator: ", ") },
            set: { text in
                store.config.ignoreKeywords = text.split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
        )
    }
}

/// New events: ask, or let an agent decide, and what was decided.
struct NewEventSettings: View {
    @Bindable var store: Store
    @State private var found: String?

    private var tool: AgentTool { store.config.agentTool }

    var body: some View {
        PDGroup("New Events", caption: "Only events that are new in your calendars, once for a whole series. Never for changed events, events you already had, or what the filters above skip. No answer means it alerts as usual.") {
            PDToggle("Ask about new events", caption: "A small pop-up asks whether MeetAlert should alert you before it or ignore it.", isOn: $store.config.askAboutNewEvents)
                .onChange(of: store.config.askAboutNewEvents) { store.tick() }
            if store.config.askAboutNewEvents {
                PDPicker("Agent", selection: $store.config.agentTool) {
                    ForEach(AgentTool.allCases, id: \.self) { Text($0 == .claude ? "Claude (Haiku)" : $0.name).tag($0) }
                }
                PDBlock {  // whole and before the switch: a caption would fold it
                    Text(verbatim: consent).font(.callout).foregroundStyle(Theme.look.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
                PDToggle("Let an agent decide", caption: "The pop-up then tells you what \(tool.name) decided, and one click turns it around. When it isn't sure or can't answer, you are asked.", problem: problem, isOn: $store.config.agentDecides)
                    .disabled(found == nil && !store.config.agentDecides)
                PDField("Location of \(tool.command)", text: $store.config.agentPath, prompt: found ?? "/path/to/\(tool.command)")
            }
        }
        .onAppear(perform: find)
        .onChange(of: store.config.agentTool, find)
        .onChange(of: store.config.agentPath, find)
        .task(id: "\(store.config.askAboutNewEvents) \(tool) \(found ?? "")") { await store.newEvents.checkSignIn() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await store.newEvents.checkSignIn() }  // back from Terminal, signed in
        }
        .onChange(of: store.config.agentRules) { _, rules in
            if rules.count > EventAgent.maxRules { store.config.agentRules = String(rules.prefix(EventAgent.maxRules)) }
        }

        if store.config.askAboutNewEvents, store.config.agentDecides {
            PDGroup("Your Rules", caption: "In your own words. \(tool.name) follows them and uses common sense for the rest. Up to \(EventAgent.maxRules.formatted()) characters.") {
                PDBlock {
                    VStack(alignment: .leading, spacing: 8) {
                        TextEditor(text: $store.config.agentRules)
                            .font(.body).scrollContentBackground(.hidden)
                            .accessibilityLabel("Your rules")
                            .padding(.vertical, 5)
                            .pdField(height: 84)
                        Button("Restore Default Rules") { store.config.agentRules = EventAgent.defaultRules }
                            .buttonStyle(PDButtonStyle(small: true))
                            .disabled(store.config.agentRules == EventAgent.defaultRules)
                    }
                }
            }
        }
        if !store.newEvents.recent.isEmpty {
            PDGroup("Recent Decisions", caption: store.newEvents.unsaved ? "The last change couldn't be saved to disk. MeetAlert keeps trying." : "Change one here at any time.") {
                ForEach(store.newEvents.recent) { d in
                    PDLine(d.title, caption: Self.caption(d), strong: true) {
                        Picker(d.title, selection: Binding(get: { d.action }, set: { store.newEvents.choose(d.id, $0) })) {
                            Text("Alert").tag(EventDecision.Action.alert)
                            Text("Ignore").tag(EventDecision.Action.ignore)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                }
            }
        }
    }

    private func find() { found = store.newEvents.findTool(store.config) }

    /// What is sent, and to whom: readable before the switch can be turned on.
    private var consent: String {
        "With an agent, MeetAlert runs the \(tool.command) command on this Mac, on your own \(tool == .claude ? "Claude" : "ChatGPT") plan, at most \(NewEventLog.dailyCalls) times a day. "
            + "Sent to \(tool.company) for each new event: its title, start and length, whether it is all day or repeats, the calendar's name, the number of guests, "
            + "whether it has a video link or a location, and whether you are busy, free, tentative or out of office. Your rules go with it. Never its notes, its guests, its address or its links, unless the title itself says them."
    }

    private var problem: String {
        if found == nil {
            return store.config.agentPath.isEmpty ? "The \(tool.command) command wasn't found on this Mac. Install it, or enter its location below."
                : "There is no \(tool.command) command at this location."
        }
        // Before the switch is on, too: turned on like this, it would only ask.
        let then = store.config.agentDecides ? "Until then you are asked about every new event." : "Turned on like this, it would only ask you."
        switch store.newEvents.signIn {
        case .signedOut:
            return "\(tool.name) is not signed in when MeetAlert starts it. \(then) Run \(tool.command) in Terminal and sign in. "
                + "If it already works there, enter below the location of a script that starts it the same way."
        case .apiKey: return "\(tool.name) is not signed in with a plan. Every call could cost money, so MeetAlert makes none. \(then)"
        case .some: return "\(tool.name) didn't answer when MeetAlert asked whether it is signed in. An update may help. \(then)"
        case nil: break
        }
        guard store.config.agentDecides else { return "" }
        if let until = store.newEvents.log.pausedUntil, until > Date() {
            return "Paused until \(until.formatted(date: .abbreviated, time: .shortened)): your plan's limit is used up, and more calls would cost extra. You are asked instead."
        }
        switch store.newEvents.problem {
        case nil: return ""
        case .notFound: return "The \(tool.command) command wasn't found. You were asked instead."
        case .signedOut: return "\(tool.name) isn't signed in. Run \(tool.command) in Terminal and sign in. You were asked instead."
        case .apiKey: return "\(tool.name) isn't signed in with a plan. Calls could cost money each time, so MeetAlert doesn't make them. You were asked instead."
        case .timedOut: return "\(tool.name) took too long. You were asked instead."
        case .failed, .unreadable, .overPlan: return "\(tool.name) couldn't answer. Update it if this comes back. You were asked instead."
        }
    }

    private static func caption(_ d: EventDecision) -> String {
        let when = d.start.formatted(date: .abbreviated, time: .shortened) + (d.isRepeating ? ", repeats" : "")
        let who = switch d.maker {
        case .user: "You decided"
        case .agent: d.reason.isEmpty ? "Decided by the agent" : d.reason
        case .nobody: d.reason.isEmpty ? "No answer" : d.reason
        }
        return "\(when) · \(who)" + (d.action == .ignore && !d.told ? " · Alerts until you have seen this in the pop-up" : "")
    }
}

// MARK: - Calendars

struct CalendarsTab: View {
    @Bindable var store: Store

    var body: some View {
        PDPane {
            let groups = store.calendarsBySource()
            if groups.isEmpty {
                PDGroup("Calendars") {
                    if store.calendarAccessDenied {
                        PDLine("Calendar access is off",
                               caption: "MeetAlert can't see any meetings, so it can't alert you. Allow MeetAlert under Privacy & Security > Calendars.",
                               symbol: "exclamationmark.triangle") {
                            Button("Open System Settings") { Self.openCalendarPrivacy() }.buttonStyle(PDButtonStyle(small: true))
                        }
                    } else {
                        PDNothing("No calendars yet. Add an account in System Settings > Internet Accounts.")
                    }
                }
            } else {
                ForEach(groups, id: \.title) { group in
                    PDGroup(group.title) {
                        ForEach(group.calendars) { cal in
                            PDLine(cal.title) {
                                HStack(spacing: 8) {
                                    Toggle(cal.title, isOn: Binding(
                                        get: { isEnabled(cal) },
                                        set: { _ in toggle(cal) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.mini)
                                    // Alert-panel dot colour for this calendar; starts at the colour
                                    // macOS already uses for it in Calendar.app.
                                    ColorPicker("Color of \(cal.title)", selection: colorBinding(cal)).labelsHidden()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    static func openCalendarPrivacy() {
        let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!
        if !NSWorkspace.shared.open(pane) {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
        }
    }

    private func colorBinding(_ cal: Store.CalendarInfo) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: store.colorFor(cal) ?? .systemGray) },
            set: { store.config.calendarColors[cal.id] = NSColor($0).hexString }
        )
    }

    private func isEnabled(_ cal: Store.CalendarInfo) -> Bool {
        guard let ids = store.config.calendarIds else { return true }
        return ids.contains(cal.id)
    }

    private func toggle(_ cal: Store.CalendarInfo) {
        let allIds = store.allCalendarIds()
        var ids = Set(store.config.calendarIds ?? allIds)
        if ids.contains(cal.id) {
            ids.remove(cal.id)
        } else {
            ids.insert(cal.id)
        }
        store.config.calendarIds = (ids == Set(allIds)) ? nil : Array(ids)
    }
}

// MARK: - Phone

struct PhoneTab: View {
    @Bindable var store: Store
    @State private var testPushResult: Bool?

    var body: some View {
        PDPane {
            PDGroup("ntfy", caption: "Pushes go to this topic with tappable ACK / Join / Snooze actions. Keep the topic private — anyone who knows it can read it. The access token (for a password-protected server) and the fallback topic URL (used, without actions, when the main server can't be reached) are kept in the macOS Keychain, not in config.json.") {
                PDField("Server", text: $store.config.ntfyServer)
                PDField("Topic", text: $store.config.ntfyTopic, prompt: "empty = phone push off")
                PDField("Access token (optional)", text: $store.config.ntfyToken, secret: true)
                PDField("Fallback topic URL (optional)", text: $store.config.ntfyFallbackURL, prompt: "https://ntfy.sh/…", secret: true)
                PDBlock {
                    HStack(spacing: 8) {
                        Button("Send Test Push") {
                            Task { testPushResult = await store.sendTestPush() }
                        }
                        .buttonStyle(PDButtonStyle(small: true))
                        if let ok = testPushResult {
                            Label {
                                Text(ok ? "Sent. Check your phone." : "Couldn't send. Check the server, topic and token, then try again.")
                                    .fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: ok ? "checkmark.circle" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(ok ? Color.secondary : Color.red)
                            }
                            .font(.callout)
                        }
                    }
                }
            }

            PDGroup("Morning Agenda", caption: "One push per day at this time: today's meeting count, the first one, up to 6 upcoming, and your largest free gap.") {
                PDToggle("Send morning agenda", isOn: agendaEnabledBinding)
                if store.config.agendaTime != nil {
                    PDLine("Send at") {
                        DatePicker("Send at", selection: agendaDateBinding, displayedComponents: .hourAndMinute).labelsHidden()
                    }
                }
            }
        }
    }

    private var agendaEnabledBinding: Binding<Bool> {
        Binding(
            get: { store.config.agendaTime != nil },
            set: { on in store.config.agendaTime = on ? (store.config.agendaTime ?? 7 * 60) : nil }
        )
    }

    /// DatePicker wants a Date; config stores minutes-since-midnight. Only the time-of-day
    /// components round-trip, the calendar day is irrelevant.
    private var agendaDateBinding: Binding<Date> {
        Binding(
            get: {
                let minutes = store.config.agendaTime ?? 7 * 60
                return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                store.config.agendaTime = (c.hour ?? 7) * 60 + (c.minute ?? 0)
            }
        )
    }
}
