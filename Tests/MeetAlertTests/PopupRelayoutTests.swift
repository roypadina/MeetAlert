import AppKit
import PadinaDesignSystem
import XCTest
@testable import MeetAlert

final class PopupRelayoutTests: XCTestCase {
    @MainActor
    func testDragKeepsCardInPlaceWhenTheLayoutChanges() async throws {
        _ = NSApplication.shared
        let visible = NSRect(x: -12_000, y: -12_000, width: 1_400, height: 1_000)
        let move = PopupMove(displays: { [PopupMove.Display(id: 1, frame: visible, visibleFrame: visible)] })
        let style = Store.AlertStyle.island
        let card = AlertPanel.card(for: style)
        let size = style.panelSize
        let initial = NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height, width: size.width, height: size.height)
        let panel = PopupMovePanel(contentRect: initial, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = NSView(frame: NSRect(origin: .zero, size: initial.size))
        panel.popupMove = move
        move.attach(to: panel) { _ in card }
        defer { move.detach(); panel.close() }
        func send(_ type: NSEvent.EventType, at point: NSPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point),
                                                        modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            panel.sendEvent(event)
        }
        let press = NSPoint(x: initial.midX, y: initial.maxY - 35)
        let dropped = NSPoint(x: press.x - 110, y: press.y - 125)
        try send(.leftMouseDown, at: press)
        try send(.leftMouseDragged, at: dropped)
        try send(.leftMouseUp, at: dropped)
        XCTAssertTrue(move.hasPlacement)
        let moved = panel.frame
        XCTAssertEqual(moved.minX, initial.minX - 110)
        XCTAssertEqual(moved.maxY, initial.maxY - 125)

        let newStyle = Store.AlertStyle.hairline
        let restyledSize = newStyle.panelSize
        let restyled = AlertPanel.placed(NSRect(origin: initial.origin, size: restyledSize), style: newStyle, move: move)
        XCTAssertEqual(restyled.minX + AlertPanel.card(for: newStyle).leftInset, moved.minX + card.leftInset)
        XCTAssertEqual(restyled.maxY - AlertPanel.card(for: newStyle).topInset, moved.maxY - card.topInset)

        move.detach()
        let group = AlertPanel.placed(PopupBlockLayout.frame(height: 370, in: visible), style: nil, move: move)
        XCTAssertEqual(group.minX, moved.minX + card.leftInset)
        XCTAssertEqual(group.maxY, moved.maxY - card.topInset)
        XCTAssertEqual(group.height, 370)
    }
}
