// UpdateKit 1.0.0 — vendored from finalize-app-release/references/update-kit.
import PadinaDesignSystem
import SwiftUI

@MainActor
func makeUpdateCard(name: String, icon: PDIcon?, version: String, count: Int,
                    showWhatsNew: @escaping () -> Void, snooze: @escaping (TimeInterval) -> Void) -> PDNotice {
    let symbol = "arrow.down.circle"
    var notice = PDNotice(String(localized: "Update ready"), role: .news, symbol: symbol)
    if let icon { notice.kind = PDKind("", icon: icon) }
    notice.headline = String(localized: "\(name) \(version) is ready")
    if count > 1 { notice.title = String(localized: "\(count) versions newer than yours") }
    notice.behavior = .alwaysOpen
    let whatsNew = String(localized: "What's New…")
    notice.primary = PDNoticeAction(whatsNew, display: .title, prominent: true,
                                   tip: String(localized: "Read the changes and install the update"), run: showWhatsNew)
    notice.actions = [PDNoticeAction(String(localized: "Later"), display: .title,
                                     tip: String(localized: "Remind me later"), menu: [
        PDMenuItem(String(localized: "Tomorrow")) { snooze(UpdateChoice.day) },
        PDMenuItem(String(localized: "In a week")) { snooze(UpdateChoice.week) }
    ])]
    notice.close = PDNoticeAction(String(localized: "Close"), tip: String(localized: "Close the pop-up for this version"))
    return notice
}

@MainActor
final class UpdateNoticePanel: PopupMovePanel {
    private let floats: PDFloatPanels
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(content: PDNotice, theme: PDTheme, visibleFrame: NSRect,
         dismiss: @escaping () -> Void) {
        let style = PDNoticeStyle.island
        let size = style.windowSize
        let frame = NSRect(x: visibleFrame.maxX - size.width, y: visibleFrame.maxY - size.height - 8,
                           width: size.width, height: size.height)
        let floats = PDFloatPanels(theme: theme)
        self.floats = floats
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        let host = PDFirstMouseHostingView(
            rootView: PDNoticeView(content, style: style, onDismiss: dismiss)
                .environment(\.pdTheme, theme)
                .environment(\.pdFloats, floats.floats)
        )
        host.sizingOptions = []
        contentView = host
        floats.attach(self)
        let move = PopupMove()
        popupMove = move
        move.attach(to: self, card: { _ in PopupMove.Card(width: PDNoticeStyle.width, leftInset: style.inset) })
    }

    func hide() {
        popupMove?.detach()
        floats.detach(self)
        orderOut(nil)
    }
}
