import AppKit
import PadinaDesignSystem
import SwiftUI

/// The app's side of the guide kit (GuideState.swift + GuideWindow.swift are vendored and identical everywhere): the
/// adapter, the pages and their pictures. A change users can see updates this file in the same change: a `news` page
/// stamped NEXT (or, for a feature that has one, an updated stamp of NEXT plus a changed line), every `tour` page
/// that describes it, and the CHANGELOG.
@MainActor
enum GuideApp {
    static let name = "MeetAlert"
    /// The shared look with the app's accent: the guide window's colours.
    static let theme = Theme.look
    /// The app's site page, else its GitHub releases.
    static let releaseNotes = URL(string: "https://apps.roypadina.synology.me/apps/meetalert/")!
    /// Marketing version (CFBundleShortVersionString).
    static var version: String { Store.appVersion }
    /// Other windows the guide waits for: Welcome, the Ko-fi card, a sheet or alert. Alert panels don't count:
    /// an unanswered one can stay up for an hour and would hold the guide back.
    static var isBusy: Bool {
        WelcomeWindow.isShowing || (SettingsWindow.shared.store?.supportPromptShowing ?? false)
            || NSApp.windows.contains { $0.attachedSheet != nil }
    }
    /// Like every other MeetAlert window: Dock icon while open, brought to the front.
    static func present(_ window: NSWindow) {
        AccessoryWindows.shared.show(window)
    }

    /// A release with Added/Changed entries that deliberately gets no What's New page: set to that version.
    static let reviewedFor = "1.22.2"
    /// A release whose fixes nobody can notice in the app: set to that version.
    static let fixesReviewedFor = "1.22.1"

    static let tour: [GuidePage] = [
        GuidePage(tour: "alerts", introduced: "1.15.0", updated: "1.16.0", changed: "Several alerts at once now arrive as one group; click a meeting to open it",
                  title: "Alerts that wait for you",
                  text: "Before each meeting an alert appears at the top of the screen until you answer it. Drag to move it or click to open it, then Join, Snooze 5 Min or Dismiss. Several alerts at once arrive as one group.",
                  picture: "An open alert for Design review starting in 3 minutes, with Join, Snooze 5 Min and Dismiss.", art: .alert),
        GuidePage(tour: "alert-style", introduced: "1.15.0",
                  title: "Choose how alerts look",
                  text: "Before the meeting an alert is a small Island that opens when you point at it. Once it starts it opens fully as a Capsule, and as a Hairline if unanswered. Settings › Alert Style changes each, with Preview and Restore Defaults.",
                  picture: "The default ladder, each drawn open: an Island before the meeting, a Capsule after it starts, a Hairline when unanswered.", art: .ladder),
        GuidePage(tour: "phone", introduced: "1.15.0", updated: "1.19.0", changed: "Settings › Alerts › Urgent near the start rings your phone near the start, even at the Mac",
                  title: "Your phone rings when you're away",
                  text: "Set an ntfy topic in Settings › Phone and alerts also reach your phone, with ACK, Snooze 5m and Join buttons. Leave one unanswered and it comes back urgent; answering on either side quiets the other.",
                  picture: "A phone notification for Design review starting in 3 minutes, with ACK, Join Google Meet and Snooze 5m.", art: .phone),
        GuidePage(tour: "menu-bar", introduced: "1.15.0", updated: "1.21.0", changed: "Joining a call from the menu or a Mac alert now ends that meeting's alerts",
                  title: "Your next meeting in the menu bar",
                  text: "The menu bar shows your next meeting and how long until it starts. Its menu joins upcoming calls (which ends their alerts), acts on the current alert and opens Settings, where Menu Bar picks how much it shows.",
                  picture: "The menu bar reading in 3m · Standup, with its menu open.", art: .menuBar),
        GuidePage(tour: "calendars", introduced: "1.15.0",
                  title: "Pick your calendars and ignores",
                  text: "Settings › Calendars picks which calendars can alert you. Settings › Ignore skips all-day events and titles with your keywords, and lists the meetings and series you ignored.",
                  picture: "Calendars with Work, Personal and Team events on and Birthdays off, plus ignore keywords.", art: .calendars),
        GuidePage(tour: "new-events", introduced: "1.23.0",
                  title: "Decide when a new event arrives",
                  text: "Turn on Ask about new events in Settings › Ignore. Choose Alert, Ignore, or Snooze when a new event comes in. Your own Claude or Codex can decide by rules you write.",
                  picture: "A pop-up asks about the new event Design review, with Alert and Ignore; another says that Focus time is ignored and why, with Alert Instead.", art: .newEvents),
        GuidePage(tour: "notification-history", introduced: "NEXT",
                  title: "See what happened to an alert",
                  text: "Open Notification History from the menu bar (⌘Y). Open a row to see when it appeared, what happened next, and the actions that are still available. Change how long it stays in Settings › Alerts.",
                  picture: "The history timeline for Design review, above a missed alert.", art: .history),
    ]

    /// What's New pages, one per feature worth showing after an update. The adoption release starts with the
    /// standard page that points existing users at the tour.
    static let news: [GuidePage] = [
        GuidePage(news: "guide", introduced: "1.15.0",
                  title: "New: the MeetAlert Guide",
                  text: "A short guide walks through what MeetAlert does. Open it any time from MeetAlert Guide in the menu bar menu.",
                  picture: "The first page of the MeetAlert Guide.", art: .alert, guide: "alerts"),
        GuidePage(news: "alert-styles", introduced: "1.15.0",
                  title: "Three new alert styles",
                  text: "Alerts now come in three styles. Island is a small tab under the menu bar, Capsule a rounded one-row card and Hairline a flat card. Island and Capsule open when you point at them.",
                  picture: "The same alert as an Island, a Capsule and a Hairline, side by side.", art: .styles,
                  guide: "alert-style"),
        GuidePage(news: "alert-style-per-case", introduced: "1.15.0",
                  title: "A style for each case",
                  text: "By default an alert is an Island before the meeting, a Capsule once it starts and a Hairline if unanswered. Settings › Alert Style changes each one, Preview shows it, and Restore Defaults brings these back.",
                  picture: "The default ladder of three alerts next to Settings › Alert Style, with a style and a Preview button for each case.",
                  art: .ladderSettings, guide: "alert-style"),
        GuidePage(news: "alert-group", introduced: "1.16.0",
                  title: "Several alerts arrive as one group",
                  text: "Two or more alerts at once arrive as one group, a row per meeting, newest first, and nothing moves. Click a meeting to open its actions. Settings › Alert Style › Alerts in a group can keep every row open.",
                  picture: "One group of three meetings, newest first; Design review is open with Join and Snooze 5 Min; every row has a dismiss ✕ and the header has Dismiss All.",
                  art: .group, guide: "alerts"),
        GuidePage(news: "heads-up", introduced: "1.20.0",
                  title: "A heads-up before every meeting",
                  text: "Settings › Alerts › Heads-up alert adds an early alert 5 to 30 minutes before every meeting: on the Mac, and on the phone as a push that never rings. Dismiss it and the phone won't ring for that meeting.",
                  picture: "An alert for Design review, as it first appears and opened, with Join, Snooze 5 Min and Dismiss.",
                  art: .alert, guide: "alerts"),
        GuidePage(news: "new-look", introduced: "1.22.0",
                  title: "A new look for alerts",
                  text: "The countdown is bigger and has its own colour: teal, amber in the last minute, red once the meeting starts or goes unanswered. Long titles take two lines, and the small Island has Join without opening it.",
                  picture: "The same alert as an Island, a Capsule and a Hairline, side by side.", art: .styles,
                  guide: "alerts"),
        GuidePage(news: "new-events", introduced: "1.23.0",
                  title: "Alert or ignore? Asked once",
                  text: "Turn on Settings › Ignore › Ask about new events and a small pop-up asks about each new event. Or let your own Claude or Codex decide by your rules: it tells you what it chose, and one click turns it around.",
                  picture: "A pop-up asks about the new event Design review, with Alert and Ignore; another says that Focus time is ignored and why, with Alert Instead.",
                  art: .newEvents, guide: "new-events"),
        GuidePage(news: "update-choice", introduced: "1.23.0",
                  title: "Choose when to hear about updates",
                  text: "In Settings › Alerts › Updates, choose when a pop-up tells you about a new version: when it is out, once a week or never. Settings and the menu always show it. You can still check any time with Check for Updates.",
                  picture: "The Updates settings with Once a week selected and a new version ready.", art: .updates),
        GuidePage(news: "move-and-snooze", introduced: "1.23.0",
                  title: "Move and snooze alerts",
                  text: "Drag a meeting or new-event pop-up to move it. In a new-event pop-up, choose Snooze to see it again in 15 minutes, 1 hour, or 4 hours if it still needs your attention.",
                  picture: "A new event with Alert, Ignore and Snooze.", art: .newEvents, guide: "new-events"),
        GuidePage(news: "notification-history", introduced: "NEXT",
                  title: "Notification History",
                  text: "See meeting alerts, new-event questions and update notices in one place. You can still act from an entry while its meeting or event is current. The history stays on this Mac.",
                  picture: "The history timeline for Design review, above a missed alert.", art: .history, guide: "notification-history"),
        GuidePage(news: "fixes", introduced: "1.20.0", updated: "1.22.2", changed: "Lists the fixes in this update",
                  title: "Fixes in this update",
                  text: "A report or a request you typed but did not send is back when you open its window again, also after a quit, an update or a crash.",
                  picture: "One group of three meetings, newest first; Design review is open with Join and Snooze 5 Min; every row has a dismiss ✕ and the header has Dismiss All.",
                  art: .group),
    ]
}

/// One picture per page; a What's New page adds its case here and its view in `GuidePicture`.
enum GuideArt: CaseIterable { case updates, alert, ladder, phone, menuBar, calendars, styles, ladderSettings, group, newEvents, history }

/// One page's picture: the app's own views with made-up, fixed data (stable renders), inert, fits 512 × 250.
struct GuidePicture: View {
    let art: GuideArt

    var body: some View {
        Group {
            switch art {
            case .updates:
                UpdateSettingsRows(checks: .constant(true), choice: .constant(.weekly), automaticInstall: false,
                                   version: "2.7.0", canCheck: true, showWhatsNew: {}, openReleaseNotes: {}, check: {})
                    .frame(width: 440)
            case .alert:  // the default Island: as it first appears, then open
                VStack(spacing: 14) { Self.alert(.upcoming, scale: 0.86, open: false); Self.alert(.upcoming, scale: 0.86) }
            case .ladder: ladder
            case .phone: phone
            case .menuBar: menuBar
            case .calendars: calendars
            case .styles: styles
            case .ladderSettings: ladderSettings
            case .group: Self.group(scale: 0.8)
            case .newEvents: newEvents
            case .history: HistoryGuidePicture()
            }
        }
        .allowsHitTesting(false)
    }

    /// A real alert panel in `alertState` with the default ladder, drawn open, transparent inset cropped, scaled down.
    /// Stopped clock (fixed times) and disabled: no countdown, no style change, no clicks.
    static func alert(_ alertState: Store.AlertState, scale: CGFloat, open: Bool = true, style: Store.AlertStyle? = nil) -> some View {
        let state = PanelState()
        if let style { state.styles = [alertState: style] }  // a style other than the ladder's
        state.started = alertState == .started
        state.escalated = alertState == .unanswered
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 13, hour: 10))!
        let now = start.addingTimeInterval(alertState == .started ? 30 : -160)
        let meeting = Store.Meeting(key: "guide", title: "Design review", start: start, end: start.addingTimeInterval(1800),
                                    hasPhysicalLocation: false, joinURL: URL(string: "https://meet.google.com/abc-defg-hij"),
                                    seriesId: nil, calendarTitle: "Work", calendarColor: .systemBlue)
        let size = open ? state.style.expanded : CGSize(width: state.style.expanded.width, height: state.style.collapsed?.height ?? 0)
        return AlertContent(meeting: meeting, state: state, forceExpanded: open, fixedNow: now,
                            onJoin: {}, onSnooze1: {}, onSnooze5: {}, onSnoozeStart: {}, onIgnore: {}, onDismiss: {})
            .disabled(true)
            .padding(.top, -state.style.topInset)
            .frame(width: size.width, height: size.height, alignment: .top)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: size.width * scale, height: size.height * scale, alignment: .topLeading)
    }

    /// A real group block of three upcoming meetings, newest first, the middle one opened by a click. Stopped clock.
    static func group(scale: CGFloat, always: Bool = false, started: Bool = false) -> some View {
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 13, hour: 10))!
        let now = start.addingTimeInterval(started ? 90 : -160)
        func item(_ key: String, _ title: String, minutes: Double, provider: String?) -> (key: String, meeting: Store.Meeting, state: PanelState, actions: RowActions) {
            let at = start.addingTimeInterval(minutes * 60)
            let state = PanelState()
            state.started = at <= now
            let meeting = Store.Meeting(key: key, title: title, start: at, end: at.addingTimeInterval(1800), hasPhysicalLocation: provider == nil,
                                        joinURL: provider.flatMap(URL.init(string:)), seriesId: nil, calendarTitle: "Work", calendarColor: .systemBlue)
            return (key, meeting, state, RowActions(onJoin: provider == nil ? nil : {}, onSnooze1: {}, onSnooze5: {}, onSnoozeStart: {}, onIgnore: {}, onDismiss: {}))
        }
        let items = [item("c", "Budget sync", minutes: 2, provider: nil),
                     item("b", "Design review", minutes: 0, provider: "https://meet.google.com/abc-defg-hij"),
                     item("a", "Standup", minutes: started ? -2 : 1, provider: "https://zoom.us/j/123456789")]
        let block = PopupBlockState()
        block.expanded = "b"
        block.always = always
        let open = items.map { block.isOpen(PopupRow(id: $0.key, urgent: $0.state.started)) }
        let size = CGSize(width: PopupBlockLayout.width, height: PopupBlockLayout.height(open, shown: open.count))
        return MeetingBlock(items: items, rows: items.map { PopupRow(id: $0.key, urgent: $0.state.started) }, block: block, fixedNow: now)  // not .disabled: it dims the row toggles
            .frame(width: size.width, height: size.height, alignment: .top)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: size.width * scale, height: size.height * scale, alignment: .topLeading)
    }

    /// The two pop-ups about new events: the question, and what an agent decided.
    private var newEvents: some View {
        let events = NewEvents(directory: URL(fileURLWithPath: "/dev/null"))
        func card(_ title: String, day: Int, _ kind: NewEvents.Item.Kind, height: CGFloat) -> some View {
            let start = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: day, hour: 10))!
            let event = NewEvent(id: title, ids: [title], title: title, start: start, end: start.addingTimeInterval(1800), isAllDay: false, calendarId: "", calendarTitle: "Work",
                                 isRepeating: false, guests: 0, hasVideoLink: false, hasLocation: false, availability: "busy")
            return NewEventPanel.view([NewEvents.Item(event: event, kind: kind)], events, block: PDNoticeBlock(compact: true))
                .scaleEffect(0.85, anchor: .top).frame(width: 468 * 0.85, height: height * 0.85, alignment: .top)
        }
        return VStack(spacing: 10) {
            card("Design review", day: 12, .ask(note: ""), height: 116)
            card("Focus time", day: 13, .told(.ignore, reason: "Nobody else is in it."), height: 150)
        }
    }

    private var ladder: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
            ForEach(Store.AlertState.allCases, id: \.self) { alertState in
                GridRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AlertStyleTab.label(alertState)).font(.callout.weight(.semibold))
                        Text(AlertStyleTab.name(alertState.defaultStyle)).font(.callout).foregroundStyle(.secondary)
                    }
                    Self.alert(alertState, scale: 0.46)
                }
            }
        }
    }

    /// What's New hero: one alert in each style, open, with its name and one short line.
    private var styles: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach([(Store.AlertStyle.island, "A small tab under the menu bar"),
                     (.capsule, "A rounded one-row card that opens up"),
                     (.hairline, "A flat card, always open")], id: \.0) { style, line in
                VStack(spacing: 6) {
                    Self.alert(.upcoming, scale: 0.27, style: style)
                        .frame(height: 46)  // same row height for every style, so the names line up
                    Text(AlertStyleTab.name(style)).font(.callout.weight(.semibold))
                    Text(line).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(width: 162)
            }
        }
    }

    /// The default ladder (small, labelled) beside the Alert Style tab's rows.
    private var ladderSettings: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Store.AlertState.allCases, id: \.self) { alertState in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(AlertStyleTab.label(alertState)) · \(AlertStyleTab.name(alertState.defaultStyle))")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Self.alert(alertState, scale: 0.3)
                    }
                }
            }
            styleSettings
                .scaleEffect(0.62, anchor: .topLeading)
                .frame(width: 440 * 0.62, height: 250 * 0.62, alignment: .topLeading)
        }
        .frame(maxWidth: 512)
    }

    private var phone: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "bell.badge.fill").foregroundStyle(.white)
                    .frame(width: 22, height: 22).background(Color.teal, in: RoundedRectangle(cornerRadius: 5))
                Text("NTFY").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("now").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Design review · 10:00").font(.headline)
                Text("Starts in 3 min (10:00–10:30)\nGoogle Meet — tap Join").font(.callout)
            }
            HStack(spacing: 8) {
                ForEach(["ACK", "Join Google Meet", "Snooze 5m"], id: \.self) { label in
                    Text(label).font(.callout.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(14)
        .frame(width: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.1)))
    }

    private var menuBar: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 14) {
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                    Text("in 3m · Standup")
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                Text("Tue 9:27")
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(width: 440, height: 24, alignment: .trailing)
            .background(Color.primary.opacity(0.06))
            VStack(alignment: .leading, spacing: 0) {
                menuHeader("Current Alert")
                menuRow("Join Google Meet")
                menuRow("Snooze 5 Minutes")
                menuRow("Dismiss Standup")
                Divider().padding(.vertical, 4)
                menuHeader("Next Up")
                menuRow("09:30  Standup  — Join Google Meet", symbol: "video")
                menuRow("11:00  Design review", symbol: "calendar")
                Divider().padding(.vertical, 4)
                menuRow("Settings…")
            }
            .padding(6)
            .frame(width: 300, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.1)))
            .padding(.trailing, 40)
        }
    }

    private func menuHeader(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 2)
    }

    private func menuRow(_ text: String, symbol: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).frame(width: 14) }
            Text(text)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8).padding(.vertical, 2)
    }

    private var calendars: some View {
        Form {
            Section("Calendars") {
                calendarRow("Work", .systemBlue, on: true)
                calendarRow("Personal", .systemGreen, on: true)
                calendarRow("Team events", .systemOrange, on: true)
                calendarRow("Birthdays", .systemPurple, on: false)
            }
            Section {
                LabeledContent("Ignore keywords", value: "focus time, lunch")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)  // sit on the picture's own background
        .scrollDisabled(true)
        .frame(width: 440, height: 250)
    }

    private func calendarRow(_ name: String, _ color: NSColor, on: Bool) -> some View {
        Toggle(isOn: .constant(on)) {
            HStack(spacing: 6) {
                Circle().fill(Color(nsColor: color)).frame(width: 9, height: 9)
                Text(name)
            }
        }
    }

    /// The Alert Style tab's rows with fixed values (the real tab reads the user's config).
    private var styleSettings: some View {
        Form {
            Section {
                ForEach(Store.AlertState.allCases, id: \.self) { alertState in
                    LabeledContent(AlertStyleTab.label(alertState)) {
                        HStack(spacing: 8) {
                            Picker(AlertStyleTab.label(alertState), selection: .constant(alertState.defaultStyle)) {
                                ForEach(Store.AlertStyle.allCases, id: \.self) { Text(AlertStyleTab.name($0)).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            Button("Preview") {}
                        }
                    }
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button("Restore Defaults") {}.disabled(true)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)  // sit on the picture's own background
        .scrollDisabled(true)
        .frame(width: 440, height: 250)
    }
}
