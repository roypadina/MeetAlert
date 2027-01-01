import Foundation

struct AlertButton: Identifiable {
    let id: String
    let title: String
    var symbol: String? = nil
    var tip = ""
    var prominent = false
    var short: String? = nil
    var menu: [AlertButton]? = nil
    var run: (() -> Void)? = nil
}

struct MeetingAlertButtons {
    let primary: AlertButton
    let dismiss: AlertButton
    let snooze: AlertButton
    let ignore: AlertButton
    let more: AlertButton
    let collapsedMenu: [AlertButton]

    /// The action order on a fully open alert; the compact and group layouts put some buttons in the top row.
    static func make(_ meeting: Store.Meeting, actions: RowActions, shortJoin: Bool, group: Bool,
                     now: Date = Date()) -> Self {
        let provider = meeting.joinURL.map(Ntfy.provider(for:))
        let canJoin = actions.onJoin != nil
        let dismiss = AlertButton(id: "dismiss", title: "Dismiss", symbol: group ? "xmark" : nil,
                                  tip: "Done with this meeting, no more alerts", prominent: !canJoin && !group,
                                  run: actions.onDismiss)
        let join = AlertButton(id: "join", title: shortJoin ? "Join" : provider.map { "Join \($0)" } ?? "Join",
                               symbol: "video.fill", tip: "Join the meeting", prominent: true, run: actions.onJoin)
        let snooze = AlertButton(id: "snooze5", title: "Snooze 5 Min", tip: "Snooze 5 minutes", run: actions.onSnooze5)
        let snooze1 = AlertButton(id: "snooze1", title: "Snooze 1 Minute", run: actions.onSnooze1)
        let ignore = AlertButton(id: "ignore", title: meeting.seriesId == nil ? "Ignore" : "Ignore Series",
                                 tip: "Never alert for this again", run: actions.onIgnore)
        let until = meeting.start > now ? [
            AlertButton(id: "snoozeStart", title: "Snooze Until Start (\(meeting.start.formatted(date: .omitted, time: .shortened)))",
                        run: actions.onSnoozeStart)
        ] : []
        let more = (canJoin ? [AlertButton(id: "join", title: "Join Meeting", run: actions.onJoin)] : []) + [snooze1] + until
        let collapsed = [AlertButton(id: snooze.id, title: "Snooze 5 Minutes", run: snooze.run), snooze1] + until
            + (canJoin ? [dismiss] : []) + [ignore]
        return Self(primary: canJoin ? join : dismiss, dismiss: dismiss, snooze: snooze, ignore: ignore,
                    more: AlertButton(id: "more", title: "More", tip: "More actions", menu: more), collapsedMenu: collapsed)
    }

    func expanded(group: Bool) -> [AlertButton] {
        (group ? groupTop : [primary]) + [snooze]
            + (!group && primary.id == "join" ? [dismiss] : []) + [ignore, more]
    }

    private var groupTop: [AlertButton] { primary.id == "join" ? [primary, dismiss] : [dismiss] }
}

extension NewEvents {
    static func buttons(_ item: Item, inGroup: Bool, choose: @escaping (EventDecision.Action) -> Void,
                        snooze: @escaping (Int) -> Void, close: @escaping () -> Void) -> [AlertButton] {
        func answer(_ title: String, _ action: EventDecision.Action, prominent: Bool = false, short: String? = nil) -> AlertButton {
            // A secondary group button with a symbol would draw only that symbol.
            AlertButton(id: action.rawValue, title: title, symbol: inGroup && short == nil ? nil : action == .alert ? "bell" : "bell.slash",
                        tip: (action == .alert ? "MeetAlert alerts you before it" : "MeetAlert stays silent for it")
                            + (item.event.isRepeating ? ", every time it repeats" : ""),
                        prominent: prominent, short: short, run: { choose(action) })
        }
        let answers: [AlertButton]
        switch item.kind {
        case .ask:
            answers = [answer("Alert", .alert, prominent: true), answer("Ignore", .ignore)]
        case .told(let action, _):
            answers = [action == .alert ? answer("Ignore Instead", .ignore, short: "Ignore")
                                       : answer("Alert Instead", .alert, short: "Alert")]
        }
        return answers + [
            AlertButton(id: "snooze", title: "Snooze", tip: "Show this event again later", menu: snoozeChoices.map { title, seconds in
                AlertButton(id: String(seconds), title: title, run: { snooze(seconds) })
            }),
            AlertButton(id: "close", title: "Close", tip: item.isAsk ? "Close; it alerts as usual" : "Close; the decision stays", run: close)
        ]
    }
}
