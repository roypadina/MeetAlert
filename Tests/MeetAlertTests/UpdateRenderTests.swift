import AppKit
import PadinaDesignSystem
import SwiftUI
import XCTest
@testable import MeetAlert

@MainActor
final class UpdateRenderTests: XCTestCase {
    func testAboutAndMenuObserveUpdateAvailability() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let menu = MenuContent(store: Store(configDir: directory))
        for view in [Mirror(reflecting: AboutView()), Mirror(reflecting: menu)] {
            let observer = try XCTUnwrap(view.children.compactMap { $0.value as? ObservedObject<UpdateNotice> }.first)
            XCTAssertTrue(observer.wrappedValue === Updates.notice)
        }
    }

    func testOffscreenRenders() throws {
        guard let folder = ProcessInfo.processInfo.environment["RENDER_KIT"] else { return }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let originalName = PDApp.name
        let originalIcon = PDApp.icon
        PDApp.name = GuideApp.name
        PDApp.icon = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AppIcon.icns"))
        defer { PDApp.name = originalName; PDApp.icon = originalIcon }
        for (look, appearance, scheme) in [("light", NSAppearance.Name.aqua, ColorScheme.light),
                                           ("dark", .darkAqua, .dark)] {
            for count in [1, 7] {
                let card = makeUpdateCard(name: GuideApp.name, icon: nil, version: "2.7.0", count: count, automaticInstall: false,
                                          showWhatsNew: {}, openReleaseNotes: {}, snooze: { _ in })
                let view = PDNoticeView(card, style: .island, onDismiss: {})
                try capture(view, width: PDNoticeStyle.island.windowSize.width, height: 156,
                            appearance: appearance, scheme: scheme,
                            to: directory.appendingPathComponent("popup-\(count)-\(look).png"))
            }

            let choices: [(String, UpdateChoice, Bool, String?)] = [
                ("right-away", .rightAway, false, nil), ("weekly", .weekly, true, nil),
                ("never", .never, false, nil),
                ("version-ready", .weekly, false, "2.7.0")
            ]
            for (label, choice, automatic, version) in choices {
                let view = UpdateSettingsRows(checks: .constant(true), choice: .constant(choice),
                                              automaticInstall: automatic, version: version, canCheck: true,
                                              showWhatsNew: {}, openReleaseNotes: {}, check: {}).padding(20)
                try capture(view, width: 520, height: nil, appearance: appearance, scheme: scheme,
                            to: directory.appendingPathComponent("settings-\(label)-\(look).png"))
            }
        }
    }

    private func capture(_ view: some View, width: CGFloat, height: CGFloat?, appearance: NSAppearance.Name,
                         scheme: ColorScheme, to url: URL) throws {
        let theme = GuideApp.theme
        let host = NSHostingView(rootView: view.frame(width: width, height: height, alignment: .top)
            .environment(\.pdTheme, theme).environment(\.colorScheme, scheme).environment(\.controlActiveState, .key).background(theme.window))
        let window = NSWindow(contentRect: NSRect(x: -16_000, y: -16_000, width: width, height: height ?? 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.setContentSize(NSSize(width: width, height: height ?? ceil(host.fittingSize.height)))
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
        window.close()
    }
}
