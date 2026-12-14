import AppKit
import SwiftUI

/// Names the app on every pop-up (the Padina apps' pop-ups look alike): its icon and name, top left.
struct PopupSourceTag: View {
    static var iconOverride: NSImage?  // render tests: the repo's AppIcon.icns (a test runner has no app icon)
    static let name = "MeetAlert"

    var body: some View {
        HStack(spacing: 5) {
            Image(nsImage: Self.iconOverride ?? NSApp.applicationIconImage).resizable().interpolation(.high)
                .frame(width: 15, height: 15)
                .accessibilityHidden(true)
            // Fixed colour: `.secondary` would turn into a dim tint inside a signal-coloured row.
            Text(Self.name).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .fixedSize()
        }
    }

    /// The "·" between the tag and the row's first item.
    static func dot(_ size: CGFloat) -> some View {
        Text("·").font(.system(size: size, weight: .semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}

/// The three alert looks (Settings › Alert Style, one per AlertState). Same Theme colours and actions
/// in each; only the shape and type change. Capsule and Island collapse to a compact form and open
/// on hover, on click (key), in the last minute, after the start and when escalated, so hover is never the only way in.
extension AlertContent {
    /// Pinned-open rule for the compact styles: a click (key) keeps the panel open until focus goes.
    func isExpanded(_ remaining: TimeInterval) -> Bool {
        forceExpanded || hovering || state.isKey || state.escalated || remaining <= 60
    }

    private var opaque: Bool { contrast == .increased || reduceTransparency }
    private var openAnimation: Animation? { reduceMotion ? nil : .spring(duration: 0.3) }

    // MARK: Hairline

    func hairlineCard(_ urgency: Urgency, _ remaining: TimeInterval) -> some View {
        let numbers = countdown(remaining)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        PopupSourceTag()
                        PopupSourceTag.dot(12)
                        if state.escalated {
                            Image(systemName: "bell.and.waves.left.and.right.fill").font(.system(size: 11, weight: .semibold))
                        } else {
                            Circle().fill(urgency.signal).frame(width: 8, height: 8)
                        }
                        Text(state.escalated ? "Not acknowledged — phone alerted" : urgency.word)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(urgency.signal)
                    Text(meeting.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
                        .padding(.top, 7).padding(.bottom, 4)
                    metaRow
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(numbers.big)
                        .font(.system(size: 40, weight: opaque ? .regular : .thin, design: .rounded).monospacedDigit())
                        .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                        .animation(.snappy, value: numbers.big)
                    Text(numbers.unit.uppercased()).font(.system(size: 11, weight: .medium)).tracking(0.9)
                        .foregroundStyle(urgency.signal)
                }
                .frame(minWidth: 80, alignment: .trailing)
            }
            Spacer(minLength: 8)
            actions(urgency, plain: true).padding(.leading, -8)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
        .frame(width: state.style.expanded.width, height: state.style.expanded.height, alignment: .topLeading)
        .background(surface(shape, edge: Color.secondary.opacity(0.35)))
        .overlay(alignment: .top) { if state.escalated { sweepLine(urgency.signal) } }
        .clipShape(shape)
        .modifier(HoverOpen(state: state, hovering: $hovering, generation: $hoverGeneration, shape: shape))  // holds a restyle
        .onChange(of: state.escalated, initial: true) { _, escalated in pulsing = escalated && !reduceMotion }
    }

    /// Escalation on Hairline: a 2 pt signal line sweeping across the top edge (static under Reduce Motion).
    private func sweepLine(_ signal: Color) -> some View {
        Rectangle().fill(signal).frame(height: 2)
            .scaleEffect(x: pulsing ? 1 : (reduceMotion ? 1 : 0), anchor: .leading)
            .opacity(pulsing ? 0.35 : 1)
            .animation(pulsing ? .easeInOut(duration: 1.4).repeatForever(autoreverses: false) : nil, value: pulsing)
    }

    // MARK: Capsule

    func capsuleCard(_ urgency: Urgency, _ remaining: TimeInterval) -> some View {
        let expanded = isExpanded(remaining)
        let size = expanded ? state.style.expanded : state.style.collapsed!
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let numbers = countdown(remaining)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                PopupSourceTag()
                Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1, height: 22).accessibilityHidden(true)
                HStack(spacing: 10) {
                    Image(systemName: state.escalated ? "bell.and.waves.left.and.right.fill" : urgency.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        // Escalation on Capsule lives in the content: the bell pulses (static under Reduce Motion).
                        .opacity(pulsing ? 0.5 : 1)
                        .animation(pulsing ? .easeInOut(duration: 1).repeatForever(autoreverses: true) : nil, value: pulsing)
                    Text(remaining > 0 ? "IN" : "STARTED").font(.system(size: 11, weight: .semibold, design: .rounded)).tracking(0.9)
                        .fixedSize()  // the source tag takes room: the title truncates, never this word
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(numbers.big).font(.system(size: 21, weight: .semibold, design: .rounded).monospacedDigit())
                        Text(numbers.unit).font(.system(size: 11, weight: .medium, design: .rounded))
                    }
                    .fixedSize()
                }
                .foregroundStyle(urgency.signal)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken(urgency, numbers))
                Text(meeting.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                topButtons(urgency, expanded: expanded)
            }
            .frame(height: 56)
            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        stateRow(urgency)
                        metaRow
                    }
                    .lineLimit(1)
                    actions(urgency, skipPrimary: true)
                }
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .padding(.leading, 16).padding(.trailing, 10)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(surface(shape, edge: Color.primary.opacity(0.12)))  // neutral hairline, never the signal hue
        .clipShape(shape)
        .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
        .modifier(HoverOpen(state: state, hovering: $hovering, generation: $hoverGeneration, shape: shape))
        .animation(openAnimation, value: expanded)
        .onChange(of: state.escalated, initial: true) { _, escalated in pulsing = escalated && !reduceMotion }
    }

    /// Capsule top row, both states: the one filled action (Join, or Dismiss with nothing to join) stays
    /// put when the pill opens, so the pointer never loses it; the open row skips it, so it is mounted once. "…" holds every other action while collapsed and
    /// keeps its slot (hidden) when open, where the full row takes over.
    private func topButtons(_ urgency: Urgency, expanded: Bool) -> some View {
        HStack(spacing: 6) {
            if let onJoin {
                Button(action: onJoin) { Label("Join", systemImage: "video.fill") }
                    .buttonStyle(SignalButtonStyle(signal: urgency.signal, prominent: true))
                    .help("Join the meeting")
            } else {
                Button("Dismiss", action: onDismiss)
                    .buttonStyle(SignalButtonStyle(signal: urgency.signal, prominent: true))
                    .help("Done with this meeting, no more alerts")
            }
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
            .buttonStyle(SignalButtonStyle(signal: urgency.signal))
            .fixedSize()
            .accessibilityLabel("More Actions")
            .help("More actions")
            .opacity(expanded ? 0 : 1)
            .disabled(expanded)
            .accessibilityHidden(expanded)
        }
        .fixedSize()
    }

    // MARK: Island

    func islandCard(_ urgency: Urgency, _ remaining: TimeInterval) -> some View {
        let expanded = isExpanded(remaining)
        let size = expanded ? state.style.expanded : state.style.collapsed!
        let radius: CGFloat = expanded ? 22 : 20
        let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius,
                                           bottomTrailingRadius: radius, topTrailingRadius: 0, style: .continuous)
        let numbers = countdown(remaining)
        // SF Symbols tint with the window's appearance, not the view's dark override: resolve the hue as dark.
        var dark = environment
        dark.colorScheme = .dark
        let signal = Color(urgency.signal.resolve(in: dark))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PopupSourceTag()
                PopupSourceTag.dot(13)
                // Inside Text: a bare Image tints with the window's appearance, not the dark override (white in light mode).
                Text(Image(systemName: state.escalated ? "bell.and.waves.left.and.right.fill" : urgency.symbol))
                    .font(.system(size: 14, weight: .semibold))
                Text(state.escalated ? "Not acknowledged — phone alerted" : urgency.word)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize()
                if !expanded {  // open, the title has its own line below
                    Text(meeting.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(.white)
                }
                Spacer(minLength: 8)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(numbers.big).font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                    Text(numbers.unit).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
                }
                .fixedSize()
            }
            .foregroundStyle(signal)
            .frame(minHeight: 22)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(PopupSourceTag.name), " + spoken(urgency, numbers))  // the tag sits inside this element
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    Text(meeting.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).padding(.bottom, 3)
                    metaRow.padding(.bottom, 10)
                    actions(urgency, short: true)  // provider is in the meta row; the full label overflows
                }
                .padding(.top, 6)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, expanded ? 22 : 18)
        .padding(.top, expanded ? 12 : 9)
        .padding(.bottom, expanded ? 16 : 9)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(shape.fill(Color.black))
        .clipShape(shape)
        .overlay {
            if contrast == .increased { shape.strokeBorder(Color.white, lineWidth: 2) }
        }
        // Escalation on Island: a signal glow, pulsing (fixed under Reduce Motion).
        .shadow(color: state.escalated ? signal.opacity(pulsing ? 0.35 : 0.7) : .clear, radius: 17, y: 4)
        .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
        .animation(pulsing ? .easeInOut(duration: 1).repeatForever(autoreverses: true) : nil, value: pulsing)
        // Always dark, set in the view (not panel.appearance) so offscreen renders match too.
        .environment(\.colorScheme, .dark)
        .modifier(HoverOpen(state: state, hovering: $hovering, generation: $hoverGeneration, shape: shape))
        .animation(openAnimation, value: expanded)
        .onChange(of: state.escalated, initial: true) { _, escalated in pulsing = escalated && !reduceMotion }
    }

    // MARK: Block row

    /// One meeting inside the group block. Closed: state symbol, title, state word and time, and the one filled action
    /// (Join, or Dismiss with nothing to join). Open (a click on the title or chevron, or urgent): the meta line and
    /// the other actions below. Hover changes nothing here.
    func rowCard(_ urgency: Urgency, _ remaining: TimeInterval, open: Bool, toggle: (() -> Void)?) -> some View {
        let late = Int(-remaining / 60)
        let when = remaining > 0 ? "Starting in \(countdown(remaining).big) \(countdown(remaining).unit)"
            : late < 1 ? "Started now" : "Started \(late) min ago"
        let line = state.escalated ? "Not acknowledged — phone alerted · \(when)" : when
        let summary = HStack(spacing: 10) {
            Image(systemName: state.escalated ? "bell.and.waves.left.and.right.fill" : urgency.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(urgency.signal)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(meeting.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(line).font(.system(size: 11, weight: .medium)).foregroundStyle(urgency.signal).lineLimit(1)
            }
            Spacer(minLength: 0)
            if toggle != nil {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(meeting.title), \(line)")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if let toggle {
                    Button(action: toggle) { summary }
                        .buttonStyle(.plain)
                        .accessibilityValue(open ? "Expanded" : "Collapsed")
                        .accessibilityHint(open ? "Hides the meeting's actions" : "Shows the meeting's actions")
                        .help(open ? "Hide actions" : "Show actions")
                } else {
                    summary
                }
                if let onJoin {
                    Button(action: onJoin) { Label("Join", systemImage: "video.fill") }
                        .buttonStyle(SignalButtonStyle(signal: urgency.signal, prominent: true, plain: true))
                        .accessibilityLabel("Join \(meeting.title)")  // several rows: say which meeting
                        .help("Join the meeting")
                }
                // The ✕ is the row's Dismiss, closed or open (with nothing to join it replaces the filled "Dismiss").
                Button(action: onDismiss) { Label("Dismiss \(meeting.title)", systemImage: "xmark") }
                    .labelStyle(.iconOnly)
                    .buttonStyle(SignalButtonStyle(signal: urgency.signal, plain: true))
                    .help("Done with this meeting, no more alerts")
            }
            .frame(height: PopupBlockLayout.row)
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    metaRow.lineLimit(1).padding(.leading, 28)
                    actions(urgency, plain: true, skipPrimary: true, skipDismiss: true).padding(.leading, 20)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Actions for \(meeting.title)")  // the row's buttons, grouped under its meeting
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: Shared

    /// Glass surface (Theme.ink over material); opaque with a 2 pt edge under Increase Contrast
    /// or Reduce Transparency.
    private func surface<S: InsettableShape>(_ shape: S, edge: Color) -> some View {
        ZStack {
            if opaque {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            } else {
                shape.fill(.regularMaterial)
                shape.fill(Theme.ink)
            }
        }
        .overlay(shape.strokeBorder(opaque ? AnyShapeStyle(.primary) : AnyShapeStyle(edge),
                                    lineWidth: opaque ? 2 : Theme.strokeWidth))
    }

    /// VoiceOver text for the compact row, e.g. "Design review, starting in 3 min".
    private func spoken(_ urgency: Urgency, _ numbers: (big: String, unit: String)) -> String {
        let when = urgency == .started ? "started \(numbers.big) \(numbers.unit)" : "starting in \(numbers.big) \(numbers.unit)"
        return "\(meeting.title), \(state.escalated ? "not acknowledged, phone alerted, " : "")\(when)"
            .trimmingCharacters(in: .whitespaces)
    }
}

/// Hover opens a compact single panel and holds back a restyle; it ends 0.3 s
/// after the pointer leaves, so a pass across the edge doesn't flicker it.
private struct HoverOpen<S: Shape>: ViewModifier {
    let state: PanelState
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
