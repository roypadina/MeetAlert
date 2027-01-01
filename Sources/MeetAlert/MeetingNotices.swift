import Foundation

enum MeetingNotices {
    enum Origin { case mac, link, phone, timeout(Date) }

    /// A first push can finish before a display is available. It travels with that alert
    /// until the panel draws, so its result can be kept without creating a phone-only entry.
    @MainActor final class FirstDelivery {
        private var waiting: [NoticeStep]? = []

        func keepUntilShown(_ step: NoticeStep) -> Bool {
            guard waiting != nil else { return false }
            waiting?.append(step)
            return true
        }

        func shown() -> [NoticeStep] {
            let steps = waiting ?? []
            waiting = nil
            return steps
        }
    }

    static func id(_ key: String) -> UUID { NoticeHistory.id(from: "meeting|" + key) }
    static func eventID(_ id: String) -> UUID { NoticeHistory.id(from: "event|" + id) }

    static func seconds(_ date: Date) -> String { String(Int(date.timeIntervalSince1970)) }
    static func times(_ start: Date, _ end: Date) -> [String: String] {
        ["start": seconds(start), "end": seconds(end)]
    }

    static func provider(_ url: URL) -> String? {
        let name = Ntfy.provider(for: url)
        return name == "Video call" ? nil : name
    }

    static func entry(_ meeting: Store.Meeting) -> NoticeEntry {
        let place = meeting.joinURL.flatMap(provider) ?? (meeting.hasPhysicalLocation ? "In person" : nil)
        let range = "\(NoticeWords.time(meeting.start)) – \(NoticeWords.time(meeting.end))"
        return NoticeEntry(id: id(meeting.key), kind: meeting.joinURL != nil ? "video" : meeting.hasPhysicalLocation ? "person" : "meeting",
                           title: meeting.title, place: [range, place].compactMap { $0 }.joined(separator: " · "),
                           refs: times(meeting.start, meeting.end))
    }

    /// As an entry keeps it (the kit cuts long titles).
    static func eventTitle(_ title: String) -> String { NoticeEntry(kind: "newEvent", title: "New event: \(title)").title }

    @MainActor static func entry(_ event: NewEvent) -> NoticeEntry {
        NoticeEntry(id: eventID(event.id), kind: "newEvent", title: eventTitle(event.title),
                    place: NewEventPanel.when(event), refs: times(event.start, event.end))
    }

    static func shownCode(start: Date, at date: Date, returning: Bool) -> String {
        if returning { return "back" }
        let left = start.timeIntervalSince(date)
        if left > 0 { return "in\(Int(ceil(left / 60)))" }
        return left > -60 ? "now" : "started"
    }

    static func end(_ origin: Origin, joined: Bool, provider: String?, at now: Date) -> NoticeStep {
        if case .timeout(let at) = origin { return NoticeStep(at: at, what: .timedOut, who: .app) }
        if joined { return NoticeStep(at: now, what: .acted, who: .you, code: "joined", name: provider) }
        return NoticeStep(at: now, what: .dismissed, who: who(origin))
    }

    static func snooze(_ origin: Origin, minutes: Int?, at now: Date, until: Date) -> NoticeStep {
        NoticeStep(at: now, what: .snoozed, who: who(origin), code: minutes.map { "minutes\($0)" }, until: until)
    }

    private static func who(_ origin: Origin) -> NoticeStep.Who {
        switch origin {
        case .mac: .you
        case .link: .elsewhere
        case .phone: .phone
        case .timeout: .app
        }
    }

    static func words(_ step: NoticeStep) -> String? {
        switch (step.what, step.code) {
        case (.shownAgain, "back"), (.shownAgain, "asked"), (.shownAgain, "willAlert"), (.shownAgain, "willIgnore"): return "Shown again"
        case (.shown, "asked"): return "Shown: asked whether to alert"
        case (.shown, "willAlert"): return "Shown: will alert"
        case (.shown, "willIgnore"): return "Shown: will ignore"
        case (.shown, "now"), (.shownAgain, "now"): return "Shown: starts now"
        case (.shown, "started"), (.shownAgain, "started"): return "Shown: started"
        case (.shown, _), (.shownAgain, _):
            if step.code == "updateShown" { return "Shown: the update was ready" }
            guard let code = step.code, code.hasPrefix("in"), let minutes = Int(code.dropFirst(2)) else { return nil }
            return "Shown: starts in \(minutes) \(minutes == 1 ? "minute" : "minutes")"
        case (.acted, "joined"): return step.name.map { "You joined on \($0)" } ?? "You joined"
        case (.acted, "alert"): return "You chose Alert"
        case (.acted, "ignore"): return "You chose Ignore"
        case (.acted, "updateOpened"): return "You opened What’s New"
        case (.closed, "updateClosed"): return "You closed the update notice"
        case (.snoozed, "updateLater"):
            return step.until.map { "You chose Later, until \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "You chose Later"
        case (.dismissed, "ignored"): return "You ignored it"
        case (.dismissed, "ignoredSeries"): return "You ignored every one of this series"
        case (.dismissed, _) where step.who == .phone: return "Dismissed on your phone"
        case (.dismissed, _) where step.who == .elsewhere: return "Dismissed from a link"
        case (.snoozed, _) where step.who == .phone || step.who == .elsewhere || step.code == "minutes1" || step.code == "minutes5":
            let lead = step.who == .phone ? "Snoozed on your phone" : step.who == .elsewhere ? "Snoozed from a link" : "You snoozed it"
            if let until = step.until, let code = step.code, code.hasPrefix("minutes"),
               let minutes = Int(code.dropFirst(7)), until.timeIntervalSince(step.at) >= Double(minutes) * 60 - 0.001 {
                return "\(lead) for \(minutes) \(minutes == 1 ? "minute" : "minutes")"
            }
            return step.until.map { "\(lead) until \(NoticeWords.time($0))" } ?? lead
        case (.agentMark, "alert"), (.agentMark, "ignore"):
            return "\(step.name ?? "The agent") chose \(step.code == "alert" ? "Alert" : "Ignore")"
        case (.phoneSent, "again"): return "Sent to your phone again"
        case (.phoneFailed, "again"): return "Could not send to your phone again"
        case (.timedOut, "over"): return "Over before it came back"
        case (.resolved, "filtered"): return "Your settings ignore it now"
        case (.resolved, "gone"): return "It is no longer in your calendar"
        default: return nil
        }
    }

    static func days(_ value: Int) -> Int { min(365, max(1, value)) }
}
