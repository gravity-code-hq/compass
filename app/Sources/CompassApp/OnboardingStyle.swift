import AppKit
import CompassClient
import SwiftUI

/// Onboarding look: big type, few colours, every text pair at least WCAG AA
/// (4.5:1) in light and dark. The colours are hex pairs so the contrast test
/// can check the exact values drawn.
enum OB {
    struct Pair: Equatable { let light: UInt32, dark: UInt32 }

    // Text and surfaces
    static let inkHex = Pair(light: 0x15171C, dark: 0xF3F4F7)
    static let ink2Hex = Pair(light: 0x50555F, dark: 0xB4B9C4)
    static let surfaceHex = Pair(light: 0xFFFFFF, dark: 0x17191F)
    static let cardHex = Pair(light: 0xF6F7F9, dark: 0x22252D)
    /// Buttons and the selected border. White text on it passes AA in both modes.
    static let actionHex = Pair(light: 0xC93C12, dark: 0xC93C12)
    static let actionTextHex = Pair(light: 0xFFFFFF, dark: 0xFFFFFF)
    /// Accent text (links, "Selected"): on surface and card.
    static let accentTextHex = Pair(light: 0xB33A10, dark: 0xFF9A78)
    /// Granted.
    static let okHex = Pair(light: 0x137A50, dark: 0x4FD39A)
    static let lineHex = Pair(light: 0xD5D8DE, dark: 0x3A3E48)

    static func color(_ p: Pair) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let dark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return NSColor(hex: dark ? p.dark : p.light)
        })
    }

    static let ink = color(inkHex)
    static let ink2 = color(ink2Hex)
    static let surface = color(surfaceHex)
    static let card = color(cardHex)
    static let action = color(actionHex)
    static let actionText = color(actionTextHex)
    static let accentText = color(accentTextHex)
    static let ok = color(okHex)
    static let line = color(lineHex)

    /// Text drawn on a background; the contrast test walks this list.
    static let textPairs: [(name: String, text: Pair, on: Pair)] = [
        ("ink on surface", inkHex, surfaceHex), ("ink2 on surface", ink2Hex, surfaceHex),
        ("ink on card", inkHex, cardHex), ("ink2 on card", ink2Hex, cardHex),
        ("accent on surface", accentTextHex, surfaceHex), ("accent on card", accentTextHex, cardHex),
        ("ok on card", okHex, cardHex), ("ok on surface", okHex, surfaceHex),
        ("button text", actionTextHex, actionHex),
    ]

    // MARK: - WCAG

    static func luminance(_ hex: UInt32) -> Double {
        func ch(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * ch((hex >> 16) & 0xFF) + 0.7152 * ch((hex >> 8) & 0xFF) + 0.0722 * ch(hex & 0xFF)
    }

    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

// MARK: - VoiceOver

/// What the onboarding views gave VoiceOver while rendering. Tests turn it on,
/// render each screen and check that every control has a label and a hint.
@MainActor
enum OBAccessibilityLog {
    struct Entry: Equatable { let label: String; let hint: String?; let control: Bool }
    static var recording = false
    static var entries: [Entry] = []
}

extension View {
    /// A control: label and hint for VoiceOver (and the onboarding accessibility test).
    @MainActor
    func obControl(_ label: String, hint: String, value: String? = nil) -> some View {
        if OBAccessibilityLog.recording { OBAccessibilityLog.entries.append(.init(label: label, hint: hint, control: true)) }
        return accessibilityLabel(label).accessibilityHint(hint).accessibilityValue(value ?? "")
    }

    /// Something VoiceOver reads that is not a control (a heading, a status).
    @MainActor
    func obLabel(_ label: String) -> some View {
        if OBAccessibilityLog.recording { OBAccessibilityLog.entries.append(.init(label: label, hint: nil, control: false)) }
        return accessibilityLabel(label)
    }
}

// MARK: - Buttons

struct OBPrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .bold))
            .foregroundStyle(OB.actionText)
            .padding(.horizontal, 20)
            .frame(minHeight: 38)
            .background(RoundedRectangle(cornerRadius: 10).fill(OB.action))
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
            .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct OBSecondaryButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .semibold))
            .foregroundStyle(OB.ink)
            .padding(.horizontal, 13)
            .frame(minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 8).fill(OB.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(OB.line, lineWidth: 1))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// Quiet text button for navigation and links.
struct OBTextButton: ButtonStyle {
    var accent = false
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .medium))
            .foregroundStyle(accent ? OB.accentText : OB.ink2)
            .padding(.vertical, 6).padding(.horizontal, 4)
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

extension View {
    func obGroup() -> some View {
        background(RoundedRectangle(cornerRadius: 14).fill(OB.card))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(OB.line).allowsHitTesting(false))
    }
}

struct OBSeparator: View {
    var body: some View {
        Rectangle().fill(OB.line).frame(height: 1).padding(.leading, 60).accessibilityHidden(true)
    }
}

struct OBRow<Mark: View, Accessory: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var mark: () -> Mark
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 14) {
            mark().frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(.title3, weight: .semibold)).foregroundStyle(OB.ink)
                Text(detail).font(.body).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            accessory().fixedSize()
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .frame(minHeight: 68)
        .contentShape(Rectangle())
    }
}
