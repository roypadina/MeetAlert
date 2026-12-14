import AppKit
import SwiftUI

// The group block: two or more pop-ups as one card. Kit code: it reads Theme tokens only and knows no app types
// (no Store, no Meeting, no PanelState), because it moves to a shared pop-up kit later. The app builds each row.

/// One row of a group block.
struct PopupRow: Identifiable, Equatable {
    let id: String
    /// Urgent (started, unanswered): always open, never folded behind a click.
    var urgent = false
    /// The row's ✕ (nil: none). "Dismiss All" runs it, unless `dismissDisabled`.
    var dismiss: (() -> Void)?
    var dismissDisabled = false

    /// The ✕'s closure is no part of a row's identity (held rows are compared with live ones).
    static func == (a: PopupRow, b: PopupRow) -> Bool {
        a.id == b.id && a.urgent == b.urgent && a.dismissDisabled == b.dismissDisabled
    }
}

/// A group block's rows: one opened by a click at a time (an accordion), or all open (`always`).
@MainActor @Observable final class PopupBlockState {
    var expanded: String? { didSet { if expanded != oldValue { onChange() } } }
    var always = false { didSet { if always != oldValue { onChange() } } }
    /// Pointer over the block (0.3 s after it leaves): holds a change between the block and a single pop-up.
    /// Hover never opens, moves or resizes anything in the block.
    var pointerInside = false { didSet { if pointerInside != oldValue { onChange() } } }
    /// The height the screen leaves for the block; rows that may not fit fold into "+N more".
    var room: CGFloat = .greatestFiniteMagnitude
    /// The block's height may have changed, or the pointer left.
    @ObservationIgnored var onChange: () -> Void = {}

    func isOpen(_ row: PopupRow) -> Bool { always || row.urgent || expanded == row.id }

    /// A click on a row's title or chevron: it opens and the open one closes; a click on the open one closes it.
    func toggle(_ id: String) { expanded = expanded == id ? nil : id }
}

/// The group block's geometry, pure: one card top-centre under the menu bar, its top edge fixed; only its height changes.
/// Row heights are fixed, so the window's height is computed, never measured.
enum PopupBlockLayout {
    static let margin: CGFloat = 12
    static let maxRows = 5
    static let width: CGFloat = 560
    static let header: CGFloat = 40
    static let row: CGFloat = 52
    static let openRow: CGFloat = 112  // the closed line, then the meta line and the actions row
    static let more: CGFloat = 36
    static let divider: CGFloat = 1

    /// Rows shown (the rest go under "+N more"): at most `maxRows`, and only as many as fit `room`.
    static func shown(_ open: [Bool], room: CGFloat) -> Int {
        var count = min(open.count, maxRows)
        while count > 1, height(open, shown: count) > room { count -= 1 }
        return count
    }

    /// The block's height with `shown` rows, and "+N more" when some are left out.
    static func height(_ open: [Bool], shown: Int) -> CGFloat {
        header + open.prefix(shown).reduce(0) { $0 + divider + ($1 ? openRow : row) } + (shown < open.count ? divider + more : 0)
    }

    /// Top-centre, the top edge `margin` under the visible frame's top whatever the height, the height capped to it.
    static func frame(height: CGFloat, in visible: NSRect) -> NSRect {
        let h = min(height, visible.height - 2 * margin)
        return NSRect(x: visible.midX - width / 2, y: visible.maxY - margin - h, width: width, height: h)
    }
}

/// Several pop-ups as one flat card: a header (symbol and word), a row per pop-up divided by hairlines, newest first,
/// then "+N more". Rows open in place on a click (`PopupBlockState`); the card grows and shrinks downward.
struct PopupBlockView<Row: View>: View {
    let symbol: String
    let title: String
    let signal: Color
    /// Newest first.
    let rows: [PopupRow]
    let block: PopupBlockState
    /// The row's view: open or closed, and its toggle (nil: it cannot fold).
    @ViewBuilder let row: (PopupRow, Bool, (() -> Void)?) -> Row

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var generation = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let open = rows.map(block.isOpen)
        let shown = PopupBlockLayout.shown(open, room: block.room)
        let opaque = contrast == .increased || reduceTransparency
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PopupSourceTag()
                PopupSourceTag.dot(13)
                Label { Text(title) } icon: { Image(systemName: symbol) }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(signal)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button("Dismiss All") { Self.dismissAll(rows) }
                    .buttonStyle(SignalButtonStyle(signal: signal, plain: true))
                    .help("Dismiss every notice")
            }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: PopupBlockLayout.header, maxHeight: PopupBlockLayout.header, alignment: .leading)
            ForEach(Array(rows.prefix(shown).enumerated()), id: \.element.id) { index, item in
                hairline
                row(item, open[index], block.always || item.urgent ? nil : { block.toggle(item.id) })
                    .frame(height: open[index] ? PopupBlockLayout.openRow : PopupBlockLayout.row, alignment: .top)
                    .clipped()
            }
            if shown < rows.count {
                hairline
                Text("+\(rows.count - shown) more")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: PopupBlockLayout.more, maxHeight: PopupBlockLayout.more, alignment: .leading)
            }
        }
        .frame(width: PopupBlockLayout.width, alignment: .topLeading)
        .background {
            ZStack {
                if opaque {
                    shape.fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    shape.fill(.regularMaterial)
                    shape.fill(Theme.ink)
                }
            }
            // Neutral hairline, never the signal hue; 2 pt under Increase Contrast or Reduce Transparency.
            .overlay(shape.strokeBorder(opaque ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.secondary.opacity(0.35)),
                                        lineWidth: opaque ? 2 : Theme.strokeWidth))
        }
        .clipShape(shape)
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(shape)
        .onHover { inside in
            generation += 1
            if inside {
                block.pointerInside = true
            } else {
                let mine = generation
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    if generation == mine { block.pointerInside = false }
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: open)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    /// "Dismiss All": every row's ✕, rows behind "+N more" too, the rows that can't be dismissed right now (disabled) left alone.
    static func dismissAll(_ rows: [PopupRow]) {
        for row in rows where !row.dismissDisabled { row.dismiss?() }
    }

    private var hairline: some View {
        Rectangle().fill(Color.secondary.opacity(0.35)).frame(height: PopupBlockLayout.divider).accessibilityHidden(true)
    }
}
