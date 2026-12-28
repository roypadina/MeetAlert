import AppKit
import PadinaDesignSystem
import SwiftUI

/// Names the app on every pop-up (the Padina apps' pop-ups look alike): its icon and name, top left.
struct PopupSourceTag: View {
    static let name = "MeetAlert"
    @Environment(\.pdTheme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            Image(nsImage: PDApp.icon ?? NSApp.applicationIconImage).resizable().interpolation(.high)
                .frame(width: 15, height: 15)
                .accessibilityHidden(true)
            Text(Self.name).font(PDType.small.weight(.semibold)).foregroundStyle(theme.secondaryInk).fixedSize()
        }
    }
}

/// The three alert looks (Settings › Alert Style, one per AlertState), on the design system's three notification surfaces: Island a small tab
/// under the menu bar in the header's colours, Capsule a round plain card, Hairline a plain card. The countdown tile, the urgency colours and the big Join are this
/// app's own: the shared notifications have no clock, and an alert must be louder than they are. Island and Capsule are one row, with Join,
/// that opens on hover, on click (key), in the last minute, after the start and when escalated, so hover is never the only way in.
extension AlertContent {
    /// Pinned-open rule for the compact styles: a click (key) keeps the panel open until focus goes.
    func isExpanded(_ remaining: TimeInterval) -> Bool {
        forceExpanded || hovering || state.isKey || state.escalated || remaining <= 60
    }

    private var openAnimation: Animation? { reduceMotion ? nil : .spring(duration: 0.3) }
    private static let bell = "bell.and.waves.left.and.right.fill"

    // MARK: Hairline

    func hairlineCard(_ urgency: Urgency, _ remaining: TimeInterval) -> some View {
        let shape = RoundedRectangle(cornerRadius: PDRadius.notice, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                sign(size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    stateLine(urgency)
                    Text(meeting.title).font(PDType.headline).foregroundStyle(theme.ink).lineLimit(Self.titleLines)
                        .fixedSize(horizontal: false, vertical: true)
                    metaRow()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CountdownTile(numbers: countdown(remaining), urgency: loud(urgency), size: .large)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(urgency, countdown(remaining)) + ", " + metaWords)
            Spacer(minLength: 8)
            actions(urgency)
        }
        .padding(16)
        .frame(width: state.style.expanded.width, height: measuring ? nil : state.style.expanded.height + extra, alignment: .topLeading)
        .background(shape.fill(theme.surface))
        .overlay(alignment: .top) { if state.escalated { sweepLine(Theme.started) } }
        .clipShape(shape)
        .modifier(CardEdge(shape: shape))
        .modifier(HoverOpen(hovering: $hovering, generation: $hoverGeneration, shape: shape))  // holds a restyle
        .onChange(of: state.escalated, initial: true) { _, escalated in pulsing = escalated && !reduceMotion }
    }

    /// Escalation on Hairline: a signal line sweeping across the top edge (static under Reduce Motion).
    private func sweepLine(_ signal: Color) -> some View {
        Rectangle().fill(signal).frame(height: 4)
            .scaleEffect(x: pulsing ? 1 : (reduceMotion ? 1 : 0), anchor: .leading)
            .opacity(pulsing ? 0.35 : 1)
            .animation(pulsing ? .easeInOut(duration: 1.4).repeatForever(autoreverses: false) : nil, value: pulsing)
    }

    // MARK: Island

    /// A small tab that hangs from the menu bar and opens downward, no wider. Closed: the meeting, the countdown and Join on one line. The
    /// countdown and Join stay where they are when it opens; the title moves to its own line, whole, and the state takes its place.
    func islandCard(_ urgency: Urgency, _ remaining: TimeInterval) -> some View {
        let expanded = isExpanded(remaining)
        let closed = state.style.collapsed!
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: PDRadius.island, bottomTrailingRadius: PDRadius.island, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            islandRow(urgency, remaining, expanded: expanded).frame(height: closed.height)
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    Text(meeting.title).font(PDType.font(15, .bold)).foregroundStyle(theme.ink).lineLimit(Self.titleLines)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)  // the row above says it
                    metaRow(phoneAlerted: state.escalated)
                    actions(urgency, skipPrimary: true).padding(.top, 5)
                }
                .padding(.top, 2).padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .padding(.leading, 14).padding(.trailing, 8)
        .frame(width: closed.width, alignment: .topLeading)
        .clipped()  // while it opens; clipped to the uneven shape, layered symbols draw white in light mode
        // Escalation on Island: a signal glow, pulsing (fixed under Reduce Motion). On the background: around the card, not its buttons.
        .background(shape.fill(theme.hero).modifier(CardEdge(shape: shape, glow: state.escalated ? Theme.started.opacity(pulsing ? 0.35 : 0.8) : nil)))
        .animation(pulsing ? .easeInOut(duration: 1).repeatForever(autoreverses: true) : nil, value: pulsing)
        .modifier(HoverOpen(hovering: $hovering, generation: $hoverGeneration, shape: shape))
        .animation(openAnimation, value: expanded)
        .onChange(of: state.escalated, initial: true) { _, escalated in pulsing = escalated && !reduceMotion }
    }

    func islandRow(_ urgency: Urgency, _ remaining: TimeInterval, expanded: Bool) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if expanded {
                    stateLine(urgency, short: true)
                } else {
                    PopupSourceTag()
                    Text(meeting.title).font(PDType.heading).foregroundStyle(theme.ink).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                CountdownTile(numbers: countdown(remaining), urgency: loud(urgency), size: .line)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(urgency, countdown(remaining)))
            primaryButton(urgency, small: true)
        }
    }

    /// The one filled action: Join, or Dismiss with nothing to join.
    @ViewBuilder private func primaryButton(_ urgency: Urgency, small: Bool = false) -> some View {
        if let onJoin {
            Button(action: onJoin) { Label("Join", systemImage: "video.fill") }
                .signalButton(loud(urgency), small: small, tip: "Join the meeting")
        } else {
            Button("Dismiss", action: onDismiss)
                .signalButton(loud(urgency), small: small, tip: "Done with this meeting, no more alerts")
        }
    }

    // MARK: Capsule

    /// One row that opens downward. Its top stays put: the countdown and the one filled action (Join, or Dismiss with nothing to join)
    /// never move under the pointer.
    func capsuleCard(_ urgency: Urgency, _ remaining: TimeInterval) -> some View {
        let expanded = isExpanded(remaining)
        let size = expanded ? state.style.expanded : state.style.collapsed!
        let shape = RoundedRectangle(cornerRadius: PDRadius.capsule, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            topRow(urgency, remaining, expanded: expanded)
            if expanded {
                VStack(alignment: .leading, spacing: 9) {
                    metaRow(phoneAlerted: state.escalated)
                    actions(urgency, skipPrimary: true)
                }
                .padding(.leading, 56).padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: size.width, height: measuring ? nil : size.height + (expanded ? extra : 0), alignment: .topLeading)
        .background(shape.fill(theme.surface))
        .clipShape(shape)
        .modifier(CardEdge(shape: shape))
        .modifier(HoverOpen(hovering: $hovering, generation: $hoverGeneration, shape: shape))
        .animation(openAnimation, value: expanded)
        .onChange(of: state.escalated, initial: true) { _, escalated in pulsing = escalated && !reduceMotion }
    }

    static let rowHeight: CGFloat = 76
    /// A title is whole wherever the alert is open; this only stops a runaway one. Closed: two lines.
    static let titleLines = 8

    func topRow(_ urgency: Urgency, _ remaining: TimeInterval, expanded: Bool) -> some View {
        // Top-aligned at the row's height each: a title of more lines grows downward and nothing beside it moves.
        HStack(alignment: .top, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                sign(size: 44)
                    .frame(height: AlertContent.rowHeight)
                    // Escalation on Capsule: the bell pulses (static under Reduce Motion).
                    .opacity(pulsing ? 0.5 : 1)
                    .animation(pulsing ? .easeInOut(duration: 1).repeatForever(autoreverses: true) : nil, value: pulsing)
                VStack(alignment: .leading, spacing: 3) {
                    stateLine(urgency, short: true)
                    Text(meeting.title).font(PDType.font(15, .bold)).foregroundStyle(theme.ink).lineLimit(expanded ? Self.titleLines : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: AlertContent.rowHeight, alignment: .leading)
                CountdownTile(numbers: countdown(remaining), urgency: loud(urgency))
                    .frame(height: AlertContent.rowHeight)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(urgency, countdown(remaining)))
            topButtons(urgency, expanded: expanded)
                .frame(height: AlertContent.rowHeight)
        }
    }

    /// The top row's buttons, closed and open: the filled one is mounted once, so the open part skips it. "…" holds every other action while
    /// collapsed and keeps its slot (hidden) when open, where the full row takes over.
    private func topButtons(_ urgency: Urgency, expanded: Bool) -> some View {
        HStack(spacing: PDSpace.gap) {
            primaryButton(urgency)
            Menu {
                Button("Snooze 5 Minutes", action: onSnooze5)
                Button("Snooze 1 Minute", action: onSnooze1)
                if meeting.start > Date() {
                    Button("Snooze Until Start (\(meeting.start.formatted(date: .omitted, time: .shortened)))", action: onSnoozeStart)
                }
                if onJoin != nil { Button("Dismiss", action: onDismiss) }
                Button(meeting.seriesId != nil ? "Ignore Series" : "Ignore", action: onIgnore)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .pdButton(tip: "More actions")
            .fixedSize()
            .accessibilityLabel("More Actions")
            .opacity(expanded ? 0 : 1)
            .disabled(expanded)
            .accessibilityHidden(expanded)
        }
        .fixedSize()
    }

    // MARK: Block row

    /// One meeting inside the group block, on its own card. Closed: its sign, title, state and time, and the one filled action
    /// (Join). Open (a click on the title or chevron, or urgent): the meta line and
    /// the other actions below. Hover changes nothing here.
    func rowCard(_ urgency: Urgency, _ remaining: TimeInterval, open: Bool, toggle: (() -> Void)?) -> some View {
        let late = Int(-remaining / 60)
        let when = remaining > 0 ? "Starting in \(countdown(remaining).big) \(countdown(remaining).unit)"
            : late < 1 ? "Started now" : "Started \(late) min ago"
        let line = state.escalated ? "Not acknowledged — phone alerted · \(when)" : when
        let summary = HStack(alignment: .top, spacing: 10) {
            sign(size: 32)
                .frame(height: PopupBlockLayout.row)
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title).font(PDType.title).foregroundStyle(theme.ink).lineLimit(open ? Self.titleLines : 2)
                    .fixedSize(horizontal: false, vertical: true)
                pill(line, urgency)
            }
            .padding(.vertical, 6)
            .frame(minHeight: PopupBlockLayout.row)
            Spacer(minLength: 0)
            if toggle != nil {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(theme.secondaryInk)
                    .rotationEffect(.degrees(open ? 180 : 0))
                    .frame(height: PopupBlockLayout.row)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(meeting.title), \(line)")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                if let toggle {
                    Button(action: toggle) { summary }
                        .buttonStyle(.plain)
                        .accessibilityValue(open ? "Expanded" : "Collapsed")
                        .pdTip(open ? "Hide the meeting's actions" : "Show the meeting's actions")
                } else {
                    summary
                }
                if let onJoin {
                    Button(action: onJoin) { Label("Join", systemImage: "video.fill") }
                        .signalButton(loud(urgency), tip: "Join the meeting")
                        .accessibilityLabel("Join \(meeting.title)")  // several rows: say which meeting
                        .frame(height: PopupBlockLayout.row)
                }
                // The ✕ is the row's Dismiss, closed or open.
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.secondaryInk)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss \(meeting.title)")
                .pdTip("Done with this meeting, no more alerts")
                .frame(height: PopupBlockLayout.row)
            }
            if open {
                VStack(alignment: .leading, spacing: 9) {
                    metaRow()
                    actions(urgency, skipPrimary: true, skipDismiss: true)
                }
                .padding(.leading, 42).padding(.bottom, 10)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Actions for \(meeting.title)")  // the row's buttons, grouped under its meeting
                .transition(.opacity)
            }
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: Shared

    /// What the meeting is (a call, in person, a plain event) in its urgency's circle; the bell once the phone was alerted.
    private func sign(size: CGFloat) -> some View {
        let what = meeting.joinURL != nil ? "video.fill" : meeting.hasPhysicalLocation ? "figure.walk" : "calendar"
        return PDCircle(role, icon: PDIcon(state.escalated ? "bell.fill" : what), size: size)
    }

    /// Unanswered is as late as started, whatever the clock says.
    private var role: PDRole { state.escalated || state.started ? .fix : state.lastMinute ? .turn : .waiting }

    /// The colour of the countdown and of Join.
    func loud(_ urgency: Urgency) -> Urgency { state.escalated ? .started : urgency }

    private func pill(_ words: String, _ urgency: Urgency) -> PDPill {
        PDPill(words, symbol: state.escalated ? Self.bell : urgency.symbol, role: role, filled: true)
    }

    /// `short`: beside the countdown and Join there is no room for the phone part; the open line below has it.
    private func stateLine(_ urgency: Urgency, short: Bool = false) -> some View {
        HStack(spacing: 7) {
            PopupSourceTag()
            pill(!state.escalated ? urgency.word : short ? "Not acknowledged" : "Not acknowledged — phone alerted", urgency).fixedSize()
        }
    }

    /// VoiceOver text for the top of the card, e.g. "MeetAlert, Design review, starting in 3 min".
    private func spoken(_ urgency: Urgency, _ numbers: (big: String, unit: String)) -> String {
        let when = urgency == .started ? "started \(numbers.big) \(numbers.unit)" : "starting in \(numbers.big) \(numbers.unit)"
        return "\(PopupSourceTag.name), \(meeting.title), \(state.escalated ? "not acknowledged, phone alerted, " : "")\(when)"
            .trimmingCharacters(in: .whitespaces)
    }
}

/// The countdown, the loudest thing on the card after Join: a solid tile in the urgency's own colour.
private struct CountdownTile: View {
    let numbers: (big: String, unit: String)
    let urgency: Urgency
    enum Size { case line, row, large }
    /// `.line`: on the Island's one line, number and unit side by side.
    var size = Size.row
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let line = size == .line, large = size == .large
        let layout = line ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 3)) : AnyLayout(VStackLayout(spacing: large ? 0 : -2))
        layout {
            Text(numbers.big).font(PDType.font(line ? 17 : large ? 36 : 26, .heavy).monospacedDigit())
                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                .animation(.snappy, value: numbers.big)
            if !numbers.unit.isEmpty { Text(numbers.unit).font(PDType.font(large ? 13 : 11, .bold)) }
        }
        .lineLimit(1).minimumScaleFactor(line ? 1 : 0.6)
        .fixedSize(horizontal: line, vertical: false)
        .foregroundStyle(urgency.onSignal)
        .padding(.horizontal, line ? 8 : 6)
        .frame(width: line ? nil : large ? 92 : 70, height: line ? 26 : large ? 76 : 52)
        .background(RoundedRectangle(cornerRadius: line ? PDRadius.chip : PDRadius.inner, style: .continuous).fill(urgency.signal))
    }
}

/// The edge and shadow the design system's notifications have: a soft line, 2 pt of ink under Increase Contrast. `glow` replaces the shadow.
private struct CardEdge<S: InsettableShape>: ViewModifier {
    let shape: S
    var glow: Color? = nil
    @Environment(\.pdTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .overlay(shape.strokeBorder(contrast == .increased ? theme.ink : theme.stroke, lineWidth: contrast == .increased ? 2 : 1))
            .shadow(color: glow ?? .clear, radius: 14, y: 4)
            .shadow(color: theme.shadow, radius: 10, y: 8)  // lower than the package's: the window ends at the menu bar
    }
}

/// Hover opens a compact single panel and holds back a restyle; it ends 0.3 s
/// after the pointer leaves, so a pass across the edge doesn't flicker it.
private struct HoverOpen<S: Shape>: ViewModifier {
    @Binding var hovering: Bool
    @Binding var generation: Int
    let shape: S

    func body(content: Content) -> some View {
        content
            .contentShape(shape)
            .onHover { inside in
                generation += 1
                if inside {
                    hovering = true
                } else {
                    let mine = generation
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        if generation == mine { hovering = false }
                    }
                }
            }
    }
}
