import AppKit
import SwiftUI

@MainActor
final class TopRightCardPanel: PopupMovePanel {
    private var preferredScreen: NSScreen?
    private var card = PopupMove.Card(width: 0)

    func place(on screen: NSScreen, size: NSSize, insets: EdgeInsets) {
        preferredScreen = screen
        card = PopupMove.Card(width: size.width - insets.leading - insets.trailing,
                              leftInset: insets.leading, topInset: insets.top)
        position(size: size, on: screen)
        let move = PopupMove()
        popupMove = move
        move.attach(to: self) { [card] _ in card }
        NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    override func close() {
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        super.close()
    }

    @objc private func screenParametersChanged() {
        guard isVisible, let screen = NSScreen.screens.first(where: { $0 == preferredScreen }) ?? NSScreen.main else { return }
        position(size: frame.size, on: screen)
    }

    private func position(size: NSSize, on screen: NSScreen) {
        let visible = screen.visibleFrame
        let fallback = NSRect(x: visible.maxX - size.width, y: visible.maxY - size.height, width: size.width, height: size.height)
        if let popupMove {
            popupMove.setFrame(popupMove.placed(fallback, card: card), on: self)
        } else {
            setFrame(fallback, display: false)
        }
    }
}
