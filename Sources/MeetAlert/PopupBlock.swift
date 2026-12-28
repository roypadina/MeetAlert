import AppKit
import PadinaDesignSystem
import SwiftUI

// The group block: two or more pop-ups as one card. Kit code: it reads the design system only and knows no app types
// (no Store, no Meeting, no PanelState), because it moves to a shared pop-up kit later. The app builds each row.

/// One row of a group block.
struct PopupRow: Identifiable, Equatable {
    let id: String
    /// Urgent (started, unanswered): always open, never folded behind a click.
    var urgent = false
    /// The row's ✕ (nil: none). "Dismiss All" runs it, unless `dismissDisabled`.
    var dismiss: (() -> Void)?
    var dismissDisabled = false
    /// What a long title needs above `row`, closed, and above `openRow`, open.
    var closedExtra: CGFloat = 0
    var openExtra: CGFloat = 0
    func extra(open: Bool) -> CGFloat { open ? openExtra : closedExtra }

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
    static let header: CGFloat = 42
    static let row: CGFloat = 58
    static let openRow: CGFloat = 120  // the closed line, then the meta line and the actions row
    static let more: CGFloat = 36
    static let gap: CGFloat = 6  // under each card, the last one too

    /// Rows shown (the rest go under "+N more"): at most `maxRows`, and only as many as fit `room`.
    static func shown(_ open: [Bool], room: CGFloat, extra: [CGFloat] = []) -> Int {
        var count = min(open.count, maxRows)
        while count > 1, height(open, shown: count, extra: extra) > room { count -= 1 }
        return count
    }

    /// The block's height with `shown` rows, and "+N more" when some are left out. `extra`: per row, on top of `row` or `openRow`.
    static func height(_ open: [Bool], shown: Int, extra: [CGFloat] = []) -> CGFloat {
        header + open.prefix(shown).enumerated().reduce(0) { $0 + gap + ($1.element ? openRow : row) + ($1.offset < extra.count ? extra[$1.offset] : 0) }
            + (shown < open.count ? gap + more : 0)
    }

    /// Top-centre, the top edge `margin` under the visible frame's top whatever the height, the height capped to it.
    static func frame(height: CGFloat, in visible: NSRect) -> NSRect {
        let h = min(height, visible.height - 2 * margin)
        return NSRect(x: visible.midX - width / 2, y: visible.maxY - margin - h, width: width, height: h)
    }
}

/// Several pop-ups as one card in the header's colours: a header (symbol and word), a card per pop-up, newest first,
/// then "+N more". Rows open in place on a click (`PopupBlockState`); the card grows and shrinks downward.
struct PopupBlockView<Row: View>: View {
    let symbol: String
    let title: String
    let role: PDRole
    /// Newest first.
    let rows: [PopupRow]
    let block: PopupBlockState
    /// The row's view: open or closed, and its toggle (nil: it cannot fold).
    @ViewBuilder let row: (PopupRow, Bool, (() -> Void)?) -> Row

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.pdTheme) private var theme
    @State private var generation = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PDRadius.island, style: .continuous)
        let open = rows.map(block.isOpen)
        let card = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let extra = zip(rows, open).map { $0.extra(open: $1) }
        let shown = PopupBlockLayout.shown(open, room: block.room, extra: extra)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PopupSourceTag()
                Label { Text(title).foregroundStyle(theme.ink) } icon: { Image(systemName: symbol).foregroundStyle(theme.tone(role).ink) }
                    .font(PDType.heading)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button("Dismiss All") { Self.dismissAll(rows) }
                    .pdButton(tip: "Dismiss every alert")
            }
                .padding(.leading, 14).padding(.trailing, 10)
                .frame(maxWidth: .infinity, minHeight: PopupBlockLayout.header, maxHeight: PopupBlockLayout.header, alignment: .leading)
            ForEach(Array(rows.prefix(shown).enumerated()), id: \.element.id) { index, item in
                row(item, open[index], block.always || item.urgent ? nil : { block.toggle(item.id) })
                    .frame(height: (open[index] ? PopupBlockLayout.openRow : PopupBlockLayout.row) + extra[index], alignment: .top)
                    .background(card.fill(theme.surface).overlay(card.strokeBorder(contrast == .increased ? theme.ink : theme.stroke)))
                    .clipShape(card)
                    .padding(.horizontal, PopupBlockLayout.gap)
                    .padding(.bottom, PopupBlockLayout.gap)
            }
            if shown < rows.count {
                Text("+\(rows.count - shown) more")
                    .font(PDType.font(13))
                    .foregroundStyle(theme.secondaryInk)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: PopupBlockLayout.more, maxHeight: PopupBlockLayout.more, alignment: .leading)
            }
        }
        .frame(width: PopupBlockLayout.width, alignment: .topLeading)
        .padding(.bottom, shown < rows.count ? PopupBlockLayout.gap : 0)
        .background(shape.fill(theme.hero))
        .overlay(shape.strokeBorder(contrast == .increased ? theme.ink : theme.stroke, lineWidth: contrast == .increased ? 2 : 1))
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
}
