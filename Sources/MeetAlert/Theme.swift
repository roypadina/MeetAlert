import AppKit
import PadinaDesignSystem
import SwiftUI

/// One dynamic colour from a light/dark pair (plus optional Increase Contrast variants) — same
/// mechanism the system uses for semantic colours, so every Color below flips with the appearance
/// automatically (no @Environment plumbing).
private func dyn(light: NSColor, dark: NSColor, hcLight: NSColor? = nil, hcDark: NSColor? = nil) -> Color {
    Color(nsColor: NSColor(name: nil) {
        switch $0.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
        case .darkAqua: dark
        case .accessibilityHighContrastAqua: hcLight ?? light
        case .accessibilityHighContrastDarkAqua: hcDark ?? dark
        default: light
        }
    })
}

/// What the design system (PadinaDesignSystem) has no part for: this app's accent, the alert's own loud fills and the Ko-fi red.
enum Theme {
    /// The shared look with the teal of the app's icon. Set on every root view (`meetAlertLook`, `windowLook`).
    static let look = PDTheme(accent: PDAccent(light: 0x00607A, dark: 0x6FE3FB))
    /// The last minute: the bright amber of a pill as a fill, dark words on it.
    static let imminent = look.tone(.turn).circle
    static let onImminent = look.circleInk
    /// Started or unanswered. Stronger than the design system's coral on purpose: a late alert must not look calm.
    static let started = dyn(light: NSColor(red: 0.77, green: 0.12, blue: 0.09, alpha: 1),  // #C41E17
                             dark: NSColor(red: 1.00, green: 0.35, blue: 0.31, alpha: 1),   // #FF5A4E
                             hcLight: NSColor(red: 0.62, green: 0.08, blue: 0.06, alpha: 1), // #9E1410
                             hcDark: NSColor(red: 1.00, green: 0.54, blue: 0.50, alpha: 1))  // #FF8A80
    /// Ko-fi red for the support prompt: white on #FF5E5B is only 3.0:1, so dark mode keeps the brand red with
    /// ink text (6.3:1), light mode deepens it for white (5.4:1).
    static let kofi = dyn(light: NSColor(red: 0.78, green: 0.19, blue: 0.18, alpha: 1),   // #C8302D
                          dark: NSColor(red: 1.00, green: 0.37, blue: 0.36, alpha: 1),    // #FF5E5B
                          hcLight: NSColor(red: 0.64, green: 0.14, blue: 0.13, alpha: 1), // #A32320
                          hcDark: NSColor(red: 1.00, green: 0.53, blue: 0.51, alpha: 1))  // #FF8783
    /// Words on the two reds: white on the deep light-mode fills, ink on the bright dark-mode ones.
    static let onSignal = dyn(light: .white, dark: NSColor(red: 0.05, green: 0.07, blue: 0.13, alpha: 1))
}

extension View {
    /// The root of an app window (Settings, Welcome, About): rounded type for the system's own controls, the accent, system tooltips.
    func windowLook() -> some View {
        fontDesign(.rounded).tint(Theme.look.accent).environment(\.pdTheme, Theme.look).environment(\.pdFloats, .system)
    }
}

extension NSColor {
    /// "#RRGGBB" (or "RRGGBB") → colour. Returns nil on anything else, so a hand-edited config
    /// with a bad value falls back to the calendar's own colour instead of rendering black.
    convenience init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                  green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255,
                  alpha: 1)
    }

    /// Round-trip partner of init(hex:) — what Settings writes into config.calendarColors.
    var hexString: String {
        let rgb = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X",
                      Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()),
                      Int((rgb.blueComponent * 255).rounded()))
    }
}
