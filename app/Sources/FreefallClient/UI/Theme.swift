import FreefallCore
import AppKit
import SwiftUI

/// Tellwise design tokens. Every colour, font,
/// radius, spring and timing used by the overlay and the app comes from here.
public enum Theme {
    /// Light/dark colour from two hex values (alpha optional).
    static func dynamic(_ light: UInt32, _ dark: UInt32, la: CGFloat = 1, da: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let isDark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return isDark ? NSColor(hex: dark, alpha: da) : NSColor(hex: light, alpha: la)
        })
    }

    /// macOS system colours, so Tellwise follows Light/Dark, the user's accent
    /// colour and Increase Contrast like the rest of the OS. "canopy" is the accent.
    public enum Palette {
        static func sys(_ c: NSColor) -> Color { Color(nsColor: c) }
        static func accent(_ f: @escaping (NSColor) -> NSColor) -> Color {
            Color(nsColor: NSColor(name: nil) { _ in f(NSColor.controlAccentColor) })
        }
        public static let canopy = sys(.controlAccentColor)
        public static let canopyHi = accent { $0.blended(withFraction: 0.28, of: .white) ?? $0 }
        public static let canopyDeep = accent { $0.blended(withFraction: 0.18, of: .black) ?? $0 }
        public static let canopySoft = accent { $0.withAlphaComponent(0.14) }
        public static let sky = sys(.systemBlue)
        public static let hold = sys(.systemOrange)
        public static let holdDeep = Color(nsColor: NSColor(name: nil) { _ in NSColor.systemOrange.blended(withFraction: 0.15, of: .black) ?? .systemOrange })
        public static let cutaway = sys(.systemRed)
        public static let landed = sys(.systemGreen)
        public static let ink = sys(.labelColor)
        public static let ink2 = sys(.secondaryLabelColor)
        public static let ink3 = sys(.tertiaryLabelColor)
        public static let hairline = sys(.separatorColor)
        public static let hairlineStrong = sys(.tertiaryLabelColor)
        public static let surface = sys(.controlBackgroundColor)
        public static let surfaceSunken = sys(.quaternarySystemFill)
        public static let materialTint = Color(nsColor: NSColor.windowBackgroundColor.withAlphaComponent(0.35))
        public static let stratos = Color(nsColor: NSColor(hex: 0x0E1222))
    }

    public enum Gradient {
        public static func colors(for s: BuddyState) -> [Color] {
            switch s {
            case .waiting, .paused: return [Palette.hold.opacity(0.85), Palette.hold, Palette.holdDeep]
            case .error: return [Palette.cutaway.opacity(0.85), Palette.cutaway, Palette.cutaway]
            default: return [Palette.canopyHi, Palette.canopy, Palette.canopyDeep]
            }
        }
        public static func body(for s: BuddyState) -> LinearGradient {
            LinearGradient(colors: colors(for: s), startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        /// Backdrop for onboarding art and demos: an accent-tinted wash over the
        /// window background, so it suits Light and Dark.
        public static let altitude = LinearGradient(
            colors: [Palette.canopy.opacity(0.38), Palette.canopy.opacity(0.16), Palette.sky.opacity(0.10)],
            startPoint: .top, endPoint: .bottom)
    }

    public enum Typography {
        public static let display = Font.system(size: 26, weight: .semibold)
        public static let title = Font.system(size: 15, weight: .semibold)
        public static let headline = Font.system(size: 13, weight: .semibold)
        public static let body = Font.system(size: 13)
        public static let bubble = Font.system(size: 13.5, weight: .medium)
        public static let label = Font.system(size: 12, weight: .semibold)
        public static let callout = Font.system(size: 12)
        public static let caption = Font.system(size: 11, weight: .medium)
        public static let mono = Font.system(size: 11, design: .monospaced)
        public static let monoStrong = Font.system(size: 11, weight: .semibold, design: .monospaced)
        /// Durations and counts: the UI font with even-width digits, so columns
        /// line up without the typewriter look of `mono` (kept for code).
        public static let number = Font.system(size: 11, weight: .medium).monospacedDigit()
        public static let numberStrong = Font.system(size: 12, weight: .semibold).monospacedDigit()
    }

    public enum Radius {
        public static let bubble: CGFloat = 14, popover: CGFloat = 14, window: CGFloat = 12, card: CGFloat = 10
        public static let field: CGFloat = 8, button: CGFloat = 7, segment: CGFloat = 7, keycap: CGFloat = 8
    }

    public enum Space {
        public static let s4: CGFloat = 4, s6: CGFloat = 6, s8: CGFloat = 8, s12: CGFloat = 12
        public static let s16: CGFloat = 16, s20: CGFloat = 20, s24: CGFloat = 24, s32: CGFloat = 32
        public static let popoverPadding: CGFloat = 14
    }

    public enum Motion {
        public static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        static func spring(_ r: Double, _ d: Double) -> Animation {
            reduce ? .easeOut(duration: 0.2) : .spring(response: r, dampingFraction: d)
        }
        public static var snappy: Animation { spring(0.28, 0.82) }
        public static var buddy: Animation { spring(0.42, 0.72) }
        public static var soft: Animation { spring(0.55, 0.90) }
        public static var pop: Animation { spring(0.32, 0.60) }
    }

    public enum Duration {
        public static let micro = 0.12, fast = 0.18, base = 0.24, slow = 0.40
    }

    public enum Buddy {
        public static let size: CGFloat = 28
        public static let tip = CGPoint(x: 3, y: 3)
        public static let tipToCenter = CGSize(width: 13, height: 13)
        public static let restOffset = CGSize(width: 24, height: 20)
        public static let breathPeriod: Double = 3.6
        public static func flightDuration(_ d: CGFloat) -> Double { min(max(Double(d) / 900, 0.55), 1.2) }
        public static func arcLift(_ d: CGFloat) -> CGFloat { min(d * 0.22, 110) }
        public static let trailSamples = 12
        public static let trailStep: Double = 0.022
        public static let maxTilt: Double = 40
        public static let pillGap: CGFloat = 22
    }

    public enum Accessibility {
        public static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
        public static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    }
}

/// What the companion shows. One mapping from protocol labels, in one place.
public enum BuddyState: String, CaseIterable, Sendable {
    case idle, listening, thinking, working, waiting, paused, error, done

    public init(label: String) {
        switch label {
        case "Listening": self = .listening
        case "Thinking": self = .thinking
        case "Working": self = .working
        case "Paused": self = .paused
        case "Waiting for you": self = .waiting
        default: self = .idle
        }
    }

    public var word: String {
        switch self {
        case .idle: return ""
        case .listening: return L("Listening")
        case .thinking: return L("Thinking")
        case .working: return L("Working")
        case .waiting: return L("Waiting for you")
        case .paused: return L("Paused")
        case .error: return L("Error")
        case .done: return L("Done")
        }
    }

    public var dot: Color {
        switch self {
        case .waiting, .paused: return Theme.Palette.hold
        case .error: return Theme.Palette.cutaway
        case .done: return Theme.Palette.landed
        default: return Theme.Palette.canopy
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Material that honours Reduce Transparency and Increase Contrast.
public struct FloatingSurface<S: Shape>: ViewModifier {
    let shape: S
    let material: Material
    public func body(content: Content) -> some View {
        let solid = Theme.Accessibility.reduceTransparency || Theme.Accessibility.increaseContrast
            || ProcessInfo.processInfo.environment["FREEFALL_SOLID"] == "1"
        content
            .background {
                if solid {
                    shape.fill(Theme.Palette.surface)
                } else {
                    shape.fill(material).overlay(shape.fill(Theme.Palette.materialTint))
                }
            }
            .overlay(shape.stroke(Theme.Accessibility.increaseContrast ? Theme.Palette.ink.opacity(0.35) : Theme.Palette.hairline,
                                  lineWidth: Theme.Accessibility.increaseContrast ? 1 : 0.5))
            .shadow(color: .black.opacity(0.16), radius: 9, y: 6)
            .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
    }
}

extension View {
    public func floatingSurface<S: Shape>(_ shape: S, material: Material = .ultraThinMaterial) -> some View {
        modifier(FloatingSurface(shape: shape, material: material))
    }
}
