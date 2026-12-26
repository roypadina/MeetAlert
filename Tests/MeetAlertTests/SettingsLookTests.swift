import AppKit
import PadinaDesignSystem
import ServiceManagement
import SwiftUI
import XCTest
@testable import MeetAlert

/// Settings and the small windows, offscreen: nothing is shown, and nothing is read from this Mac (invented calendars,
/// meetings and ntfy values; a throwaway config folder; no Keychain, no network).
/// `RENDER_SETTINGS=<dir> MEETALERT_TEST=1 swift test --filter testRenderSettingsLook` draws every page as a whole window.
/// `DUMP_SETTINGS=<file> MEETALERT_TEST=1 swift test --filter testDumpSettings` uses every control once and writes what
/// each one stored. The same file from two versions = every setting still saves the same.
@MainActor
final class SettingsLookTests: XCTestCase {
    private var configDir: URL!

    /// Every window of this test process draws as the front window of the front app: tinted switches, the accent on the default
    /// button. The methods are replaced, not the window's class, which would break the observers SwiftUI already has on it.
    private static let drawAsFront: Void = {
        let yes: @convention(block) (NSWindow) -> Bool = { _ in true }
        let two: @convention(block) (NSWindow) -> CGFloat = { _ in 2 }
        for name in ["isKeyWindow", "isMainWindow", "_hasActiveAppearance", "_hasKeyAppearance", "_hasMainAppearance", "hasKeyAppearance", "hasMainAppearance"] {
            class_replaceMethod(NSWindow.self, NSSelectorFromString(name), imp_implementationWithBlock(yes), "B@:")
        }
        class_replaceMethod(NSWindow.self, NSSelectorFromString("backingScaleFactor"), imp_implementationWithBlock(two), "d@:")
    }()

    private func prepare() throws {
        _ = Self.drawAsFront
        configDir = FileManager.default.temporaryDirectory.appendingPathComponent("meetalert-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        for key in ["settingsTab", "usageDataEnabled", "NSWindow Frame SettingsWindow"] { UserDefaults.standard.removeObject(forKey: key) }
        UsageData.endpoint = { "http://127.0.0.1:8787" }  // shows the Usage Data switch; blocked under XCTest, so nothing is sent
        LaunchAtLoginToggle.readStatus = { .notRegistered }
    }

    private func cleanUp() {
        LaunchAtLoginToggle.readStatus = { SMAppService.mainApp.status }
        for key in ["settingsTab", "usageDataEnabled", "NSWindow Frame SettingsWindow"] { UserDefaults.standard.removeObject(forKey: key) }
        try? FileManager.default.removeItem(at: configDir)
    }

    // MARK: - Invented data

    private func meeting(_ title: String, inHours hours: Double, series: String? = nil) -> Store.Meeting {
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 3600).rounded(.up) * 3600 + hours * 3600)
        return Store.Meeting(key: "\(series ?? title)|\(Int(start.timeIntervalSince1970))", title: title, start: start,
                             end: start.addingTimeInterval(1800), hasPhysicalLocation: false, joinURL: nil,
                             seriesId: series, calendarTitle: "Work", calendarColor: .systemBlue)
    }

    private func store(empty: Bool = false) throws -> Store {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MEETALERT_TEST"] == "1", "needs MEETALERT_TEST=1: never the real calendars")
        let store = Store(configDir: configDir)
        if !empty {
            store.sampleCalendars = [
                ("Example Work", [Store.CalendarInfo(id: "work", title: "Work", color: .systemBlue),
                                  Store.CalendarInfo(id: "team", title: "Team holidays", color: .systemGreen)]),
                ("iCloud", [Store.CalendarInfo(id: "home", title: "Home", color: .systemOrange),
                            Store.CalendarInfo(id: "bdays", title: "Birthdays", color: .systemPurple)]),
            ]
            store.sampleWeek = [meeting("Design review", inHours: 3), meeting("Weekly planning", inHours: 27, series: "series-planning"),
                                meeting("1:1 with Alex", inHours: 50, series: "series-alex")]
            store.ignoreOccurrence(meeting("Lunch and learn", inHours: 5))
            store.ignoreSeries(meeting("Focus time", inHours: 8, series: "series-focus"))
            store.config.ntfyTopic = "example-topic"
            store.config.agendaTime = 8 * 60
            store.config.autoDismiss = .afterStart
            store.config.ignoreKeywords = ["focus time", "lunch"]
        }
        return store
    }

    // MARK: - Pictures

    private static let pages = ["Alerts", "Alert Style", "Ignore", "Calendars", "Phone", "Menu Bar"]

    func testRenderSettingsLook() throws {
        let target = ProcessInfo.processInfo.environment["RENDER_SETTINGS"] ?? ""
        try XCTSkipIf(target.isEmpty, "dev-only")
        try prepare()
        defer { cleanUp() }
        let dir = URL(fileURLWithPath: target, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        if PDApp.icon == nil {
            PDApp.icon = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AppIcon.icns"))
            NSApp.applicationIconImage = PDApp.icon
        }
        let full = try store()
        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for page in Self.pages {
                let name = page.lowercased().replacingOccurrences(of: " ", with: "-")
                try settings(page, full, "\(name)-\(mode)", dir)
                try settings(page, full, "\(name)-whole-\(mode)", dir, height: 1400)
            }
            let empty = try store(empty: true)
            try settings("Calendars", empty, "calendars-empty-\(mode)", dir)
            try settings("Ignore", empty, "ignore-empty-\(mode)", dir)
            empty.calendarAccessDenied = true
            try settings("Calendars", empty, "calendars-denied-\(mode)", dir)
            for (status, state) in [(SMAppService.Status.requiresApproval, "approval"), (.notFound, "notfound")] {
                LaunchAtLoginToggle.readStatus = { status }
                try settings("Alerts", full, "alerts-login-\(state)-\(mode)", dir)
            }
            LaunchAtLoginToggle.readStatus = { .notRegistered }
            try settings("Alerts", full, "alerts-error-\(mode)", dir) { window in
                if let field = self.fields(window.contentView!).first { self.type("ten, five", into: field, in: window); window.makeFirstResponder(nil) }
            }
            try view(WelcomeView(onOpenSettings: {}, onDone: {}), "Welcome", "welcome-\(mode)", dir)
            try view(AboutView(), "About MeetAlert", "about-\(mode)", dir)
            try view(SupportPromptView(meetingsCaught: 42, settled: true), "", "support-card-\(mode)", dir)
        }
        NSApp.appearance = nil
    }

    private func settings(_ page: String, _ store: Store, _ name: String, _ dir: URL, height: CGFloat? = nil,
                          _ prepare: ((NSWindow) -> Void)? = nil) throws {
        say("picture \(name)")
        UserDefaults.standard.set(page, forKey: "settingsTab")
        let window = SettingsWindow.shared.makeWindow(store)
        window.setFrameAutosaveName("")  // the picture's size never becomes the kept one
        if let height {
            window.styleMask.insert(.resizable)
            window.contentMaxSize = NSSize(width: 10_000, height: 10_000)
            window.setContentSize(NSSize(width: window.contentLayoutRect.width, height: height))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        prepare?(window)
        try save(window, name, dir)
        window.contentViewController = nil
        window.contentView = nil
    }

    private func view(_ view: some View, _ title: String, _ name: String, _ dir: URL) throws {
        say("picture \(name)")
        let host = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: host)
        window.styleMask = title.isEmpty ? [.borderless] : [.titled, .closable]
        window.title = title
        window.setContentSize(host.view.fittingSize)
        try save(window, name, dir)
        window.contentViewController = nil
    }

    private func save(_ window: NSWindow, _ name: String, _ dir: URL) throws {
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let frame = window.contentView!.superview!
        frame.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(frame.bounds.width) * 2, pixelsHigh: Int(frame.bounds.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = frame.bounds.size
        frame.cacheDisplay(in: frame.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("\(name).png"))
    }

    /// Printed before each step, so a run that stops says where.
    private func say(_ line: String) {
        print(line)
        fflush(stdout)
    }

    /// The sidebar takes a page away when another is opened: alert times still being typed are kept.
    func testAlertTimesAreKeptWhenThePageIsLeft() throws {
        try prepare()
        defer { cleanUp() }
        _ = NSApplication.shared
        let store = try store(empty: true)
        UserDefaults.standard.set("Alerts", forKey: SettingsRoot.pageKey)
        let window = SettingsWindow.shared.makeWindow(store)
        window.setFrameAutosaveName("")
        defer { window.contentView = nil }
        wait(0.5)
        let field = try XCTUnwrap(fields(window.contentView!).first)
        type("12, 4", into: field, in: window)
        XCTAssertEqual(store.config.alertMinutesBefore, [3, 0], "not saved while typing")
        UserDefaults.standard.set("Menu Bar", forKey: SettingsRoot.pageKey)
        wait(0.5)
        XCTAssertEqual(store.config.alertMinutesBefore, [12, 4])
    }

    /// The README's two Settings pictures: `RENDER_SCREENSHOTS=1 MEETALERT_TEST=1 swift test --filter testRenderReadmeSettings`.
    func testRenderReadmeSettings() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RENDER_SCREENSHOTS"] == "1", "dev-only")
        try prepare()
        defer { cleanUp() }
        _ = NSApplication.shared
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/screenshots")
        let store = try store()
        NSApp.appearance = NSAppearance(named: .aqua)
        defer { NSApp.appearance = nil }
        try settings("Alerts", store, "settings-alerts", dir)
        try settings("Phone", store, "settings-phone", dir)
    }

    /// The window is a new one: Edit > Undo must still bring an ignored meeting back.
    func testStopIgnoringCanBeUndone() throws {
        try prepare()
        defer { cleanUp() }
        _ = NSApplication.shared
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let store = try store(empty: true)
        store.ignoreSeries(meeting("Focus time", inHours: 8, series: "series-focus"))
        UserDefaults.standard.set("Ignore", forKey: SettingsRoot.pageKey)
        let window = SettingsWindow.shared.makeWindow(store)
        window.setFrameAutosaveName("")
        defer { window.contentView = nil }
        wait(0.6)
        XCTAssertTrue(press("Stop Ignoring", in: window.contentView!))
        wait(0.3)
        XCTAssertEqual(store.ignoredEntries().count, 0)
        XCTAssertEqual(window.undoManager?.undoActionName, "Stop Ignoring")
        window.undoManager?.undo()
        XCTAssertEqual(store.ignoredEntries().map(\.id), ["series-focus"])
    }

    /// The field saves at every key: a comma or a space typed on the way must not be taken back.
    func testKeywordsKeepTheirCommasAsTheyAreTyped() throws {
        try prepare()
        defer { cleanUp() }
        _ = NSApplication.shared
        let store = try store(empty: true)
        let host = NSHostingView(rootView: IgnoreTab(store: store).frame(width: 580, height: 900))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 580, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil }
        wait(0.5)
        let field = try XCTUnwrap(fields(host).first)
        window.makeFirstResponder(field)
        for character in "focus, lunch" {
            (field.currentEditor() as? NSTextView)?.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
            wait(0.05)
        }
        say("field shows: \(field.stringValue) | stored: \(store.config.ignoreKeywords)")
        XCTAssertEqual(store.config.ignoreKeywords, ["focus", "lunch"])
    }

    // MARK: - Stored values

    private func all(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + all($0) } }

    private func fields(_ view: NSView) -> [NSTextField] {
        all(view).compactMap { $0 as? NSTextField }.filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor && !isInDatePicker($0) }
    }

    private func isInDatePicker(_ view: NSView) -> Bool { sequence(first: view.superview, next: { $0?.superview }).contains { $0 is NSDatePicker } }

    private func type(_ text: String, into field: NSTextField, in window: NSWindow) {
        window.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.selectAll(nil)
        (field.currentEditor() as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        wait()
    }

    private func wait(_ seconds: Double = 0.08) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Everything stored, as path → value. The two secrets live in the Keychain, so they are read from the store.
    private func stored(_ store: Store) -> [String: String] {
        var out: [String: String] = [:]
        func flat(_ value: Any, _ path: String) {
            if let d = value as? [String: Any] {
                if d.isEmpty { out[path] = "{}" }
                for (k, v) in d { flat(v, path + "." + k) } }
            else if let a = value as? [Any] {
                if a.isEmpty { out[path] = "[]" }
                for (i, v) in a.enumerated() { flat(v, path + "[\(i)]") }
            }
            else { out[path] = "\(value)" }
        }
        for file in ["config", "state"] {
            if let data = try? Data(contentsOf: configDir.appendingPathComponent("\(file).json")), var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                json["installDate"] = nil
                // Sets are written in any order.
                for key in ["ignoredKeys", "ignoredSeriesIds", "alertedKeys", "ignoreKeywords", "calendarIds"] where key != "ignoreKeywords" {
                    if let list = json[key] as? [String] { json[key] = list.sorted() }
                }
                flat(json, file)
            }
        }
        out["keychain.token"] = store.config.ntfyToken
        out["keychain.fallback"] = store.config.ntfyFallbackURL
        out["defaults.usageDataEnabled"] = UserDefaults.standard.object(forKey: "usageDataEnabled").map { "\($0)" } ?? "-"
        // Meeting keys carry today's date: the same key must read the same in both versions.
        let week = Dictionary(uniqueKeysWithValues: (store.sampleWeek).map { ($0.key, "<\($0.title)>") })
        return Dictionary(uniqueKeysWithValues: out.map { key, value in
            var (key, value) = (key, value)
            for (real, name) in week { key = key.replacingOccurrences(of: real, with: name); value = value.replacingOccurrences(of: real, with: name) }
            return (key.replacingOccurrences(of: #"\|\d{9,}"#, with: "", options: .regularExpression),
                    value.replacingOccurrences(of: #"\|\d{9,}| — [^—]*\d{4}[^"]*"#, with: "", options: .regularExpression))
        })
    }

    func testDumpSettings() throws {
        let target = ProcessInfo.processInfo.environment["DUMP_SETTINGS"] ?? ""
        try XCTSkipIf(target.isEmpty, "dev-only")
        try prepare()
        defer { cleanUp() }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        // SwiftUI builds its accessibility elements only when an assistant asks: ask, so plain buttons can be pressed.
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        var lines: [String] = []
        let pages: [(String, (Store) -> AnyView)] = [
            ("Alerts", { AnyView(AlertsTab(store: $0)) }), ("Alert Style", { AnyView(AlertStyleTab(store: $0)) }),
            ("Ignore", { AnyView(IgnoreTab(store: $0)) }), ("Calendars", { AnyView(CalendarsTab(store: $0)) }),
            ("Phone", { AnyView(PhoneTab(store: $0)) }), ("Menu Bar", { AnyView(MenuBarTab(store: $0)) }),
        ]
        for (name, page) in pages {
            try? FileManager.default.removeItem(at: configDir.appendingPathComponent("config.json"))
            try? FileManager.default.removeItem(at: configDir.appendingPathComponent("state.json"))
            UserDefaults.standard.removeObject(forKey: "usageDataEnabled")
            let store = try store()
            if name == "Alert Style" { store.config.alertStyles = [.upcoming: .hairline] }  // so Restore Defaults has work
            lines.append("== \(name)")
            lines += stored(store).map { "  start \($0) = \($1)" }.sorted()
            let size = CGSize(width: 580, height: 2400)
            let host = NSHostingView(rootView: page(store).frame(width: size.width, height: size.height))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
            window.contentView = host
            wait(0.6)
            func changed(_ what: String, _ use: () -> Void) {
                let before = stored(store)
                use(); wait()
                let after = stored(store)
                let keys = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
                lines.append("  \(what): " + (keys.isEmpty ? "nothing" : keys.map { "\($0) \(before[$0] ?? "-") > \(after[$0] ?? "-")" }.joined(separator: ", ")))
            }
            func controls() -> [NSControl] {
                let useful = all(host).compactMap { $0 as? NSControl }.filter {
                    ($0 is NSSwitch || $0 is NSPopUpButton || $0 is NSStepper || $0 is NSColorWell || $0 is NSDatePicker
                        || (($0 as? NSTextField)?.isEditable == true && !isInDatePicker($0))
                        || [.checkBox, .radioButton].contains(($0 as? NSButton)?.cell?.accessibilityRole())) && !$0.isHiddenOrHasHiddenAncestor
                }
                return useful.sorted { a, b in
                    let p = a.convert(a.bounds, to: nil), q = b.convert(b.bounds, to: nil)
                    return abs(p.midY - q.midY) > 8 ? p.midY > q.midY : p.minX < q.minX
                }
            }
            var index = 0
            while index < controls().count {
                let control = controls()[index]
                index += 1
                say("\(name) #\(index): \(Swift.type(of: control)) \((control as? NSButton)?.title ?? (control as? NSTextField)?.stringValue ?? "")")
                switch control {
                case _ where !control.isEnabled: lines.append("  disabled")
                case let menu as NSPopUpButton where menu.pullsDown && !NSStringFromClass(Swift.type(of: menu)).contains("PickerCurrentValueLabel"):
                    lines.append("  a menu of actions")  // never used here
                case let menu as NSPopUpButton:
                    // SwiftUI fills the menu when it is about to open; it is not opened here.
                    let fill = NSSelectorFromString("popUpButtonCell:willShowMenu:")
                    if let delegate = menu.menu?.delegate as? NSObject, delegate.responds(to: fill) { _ = delegate.perform(fill, with: menu.cell, with: menu.menu) }
                    let first = menu.indexOfSelectedItem
                    lines.append("  menu of \(menu.itemArray.filter { !$0.isSeparatorItem }.map(\.title)), chosen \(first >= 0 ? menu.itemTitle(at: first) : "-")")
                    for item in menu.itemArray.indices where item != first && !menu.itemArray[item].isSeparatorItem {
                        changed("menu \(menu.itemTitle(at: item))") { menu.menu?.performActionForItem(at: item) }
                    }
                    if first >= 0 { menu.menu?.performActionForItem(at: first); wait() }
                case is NSSwitch:
                    changed("switch") { control.performClick(nil) }
                    changed("switch back") { control.performClick(nil) }
                case let well as NSColorWell:
                    let old = well.color
                    func pick(_ color: NSColor) { well.color = color; well.sendAction(well.action, to: well.target) }
                    changed("colour") { pick(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)) }
                    changed("colour back") { pick(old) }
                case let date as NSDatePicker:
                    let old = date.dateValue
                    func pick(_ value: Date) { date.dateValue = value; date.sendAction(date.action, to: date.target) }
                    changed("time +75 min") { pick(old.addingTimeInterval(75 * 60)) }
                    changed("time back") { pick(old) }
                case let button as NSButton:
                    changed("box") { button.performClick(nil) }
                    changed("box back") { button.performClick(nil) }
                case let stepper as NSStepper:
                    changed("up") { stepper.doubleValue += stepper.increment; stepper.sendAction(stepper.action, to: stepper.target) }
                    changed("down") { stepper.doubleValue -= stepper.increment; stepper.sendAction(stepper.action, to: stepper.target) }
                case let field as NSTextField:
                    let old = field.stringValue
                    let secret = field is NSSecureTextField
                    for text in field.placeholderString == "3, 0" || old == "3, 0" ? ["10, 3, 0, -5", "ten"] : secret ? ["invented-secret"] : ["typed, words"] {
                        changed("field \(secret ? "(secret)" : old) typed \(text)") { type(text, into: field, in: window); window.makeFirstResponder(nil) }
                    }
                    changed("field back") { type(old, into: field, in: window); window.makeFirstResponder(nil) }
                default: lines.append("  unknown \(Swift.type(of: control))")
                }
            }
            // Plain buttons that only change stored values. Never one that shows an alert, sends a push or opens something.
            for title in name == "Alert Style" ? ["Restore Defaults"] : name == "Ignore" ? ["Ignore", "Stop Ignoring"] : [] {
                say("\(name) button: \(title)")
                changed("button \(title)") { if !press(title, in: host) { lines.append("  no button \(title)") } }
            }
            lines += stored(store).map { "  end \($0) = \($1)" }.sorted()
            window.contentView = nil
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: target, atomically: true, encoding: .utf8)
    }

    /// Presses the first enabled button of that name through accessibility: no pointer moves.
    private func press(_ title: String, in root: NSView) -> Bool {
        var seen = 0
        func walk(_ element: Any) -> Bool {
            seen += 1
            guard seen < 4000, let object = element as? NSObject else { return false }
            if object is NSPopUpButton { return false }  // a menu of actions: opening it would put a menu on the screen
            if let button = object as? NSButton, button.title == title || button.accessibilityLabel() == title, button.isEnabled {
                button.performClick(nil)
                return true
            }
            let item = object as AnyObject
            if !(object is NSView), item.accessibilityRole?() == .button, item.accessibilityLabel?() == title || item.accessibilityTitle?() == title,
               !(object is NSPopUpButtonCell), item.isAccessibilityEnabled?() != false {
                return item.accessibilityPerformPress?() ?? false
            }
            for child in item.accessibilityChildren?() ?? [] where walk(child) { return true }
            if let view = object as? NSView { for child in view.subviews where walk(child) { return true } }
            return false
        }
        return walk(root)
    }
}

