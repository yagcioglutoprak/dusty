import SwiftUI
import AppKit
import CleanerEngine

/// Dusty's design system.
///
/// Paper, ink, and one color. Ink is what belongs to you. Dust, a warm yellow, is what
/// can go: the grains on the disk bar, the ticked boxes, and the one button that cleans.
/// Nothing else is yellow, so the eye always finds the next step. Red appears only where
/// something cannot be brought back.
///
/// Every token is tuned separately for light and dark, so contrast holds in both.
enum DustyTheme {

    // MARK: - Layout

    static let panelWidth: CGFloat = 420
    static let panelHeight: CGFloat = 640
    /// Horizontal page margin shared by every screen.
    static let gutter: CGFloat = 18
    static let cardRadius: CGFloat = 12
    static let controlRadius: CGFloat = 9
    static let sheetRadius: CGFloat = 18

    // MARK: - Motion

    /// Shared rhythm for micro-interactions, so every control moves the same way.
    static let pressSpring = Animation.spring(response: 0.26, dampingFraction: 0.72)
    static let revealSpring = Animation.spring(response: 0.38, dampingFraction: 0.86)
    /// Screen pushes and pops inside the panel.
    static let navSpring = Animation.spring(response: 0.42, dampingFraction: 0.9)
    /// How long the grains take to blow off the disk after a clean.
    static let dustDuration: TimeInterval = 1.5

    // MARK: - Adaptive color

    /// A color that resolves per appearance, from 0xRRGGBB values in sRGB.
    static func adaptive(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }

    static func hex(_ value: UInt32, alpha: Double = 1) -> Color {
        Color(nsColor: NSColor(hex: value, alpha: alpha))
    }

    // MARK: - Brand

    /// The brand yellow, always as a fill under ink.
    static let dust = hex(0xF3CF3A)
    static let dustHover = hex(0xF9DC5E)
    /// Text and glyphs on `dust`, in both appearances.
    static let onDust = hex(0x17150F)
    /// The edge that makes a yellow shape readable on white.
    static let dustEdge = adaptive(light: 0x9A7B00, dark: 0xF3CF3A, lightAlpha: 0.75, darkAlpha: 0)
    /// Yellow as text or as a thin line, dark enough on paper.
    static let accent = adaptive(light: 0x7A5C00, dark: 0xF3CF3A)
    /// Grains lying on the disk bar.
    static let grain = adaptive(light: 0xC99A00, dark: 0xF3CF3A)

    // MARK: - Surfaces

    /// Panel base. Opaque on purpose: a menu bar panel sits over anything, and a
    /// custom surface keeps the palette the same over a white web page or a dark
    /// terminal.
    static let canvas = adaptive(light: 0xF6F4EE, dark: 0x15140F)
    /// Raised card, one step above the canvas.
    static let card = adaptive(light: 0xFFFFFF, dark: 0x201E18)
    /// Sheets and popovers, one step above cards.
    static let elevated = adaptive(light: 0xFFFFFF, dark: 0x29271F)
    /// Wells, tracks, and the resting fill of quiet controls.
    static let inset = adaptive(light: 0x2A2410, dark: 0xFFF6DC, lightAlpha: 0.07, darkAlpha: 0.08)
    static let insetHover = adaptive(light: 0x2A2410, dark: 0xFFF6DC, lightAlpha: 0.12, darkAlpha: 0.13)
    /// Hairline borders and dividers.
    static let hairline = adaptive(light: 0x2A2410, dark: 0xFFF6DC, lightAlpha: 0.10, darkAlpha: 0.10)

    // MARK: - Ink

    static let ink = adaptive(light: 0x17150F, dark: 0xF5F1E4)
    static let inkSoft = adaptive(light: 0x5C574A, dark: 0xB8B2A0)
    /// Tertiary text that still passes contrast on cards.
    static let faint = adaptive(light: 0x716B5C, dark: 0x9A9483)

    // MARK: - Semantic

    static let success = adaptive(light: 0x1F7A45, dark: 0x6CCB8E)
    static let warn = adaptive(light: 0xA85400, dark: 0xF0A050)
    /// Only for what cannot be undone, and for errors.
    static let danger = adaptive(light: 0xB9271E, dark: 0xF2857D)
    static let dangerSolid = hex(0xB9271E)

    /// The part of the disk bar that is the user's own files.
    static let usedSpace = adaptive(light: 0x2B281F, dark: 0x8A8370)

    // MARK: - Memory

    /// The slices of the memory bar, from ink to nearly nothing: the darker, the less
    /// macOS can take back.
    static let memoryApps = usedSpace
    static let memorySystem = adaptive(light: 0x736D5E, dark: 0x6A6454)
    static let memoryCompressed = adaptive(light: 0xA8A292, dark: 0x504B3D)
    static let memoryCached = adaptive(light: 0xD5D0C2, dark: 0x39362B)

    // MARK: - Disk health

    enum DiskHealth {
        case healthy, gettingFull, low

        init(freeRatio: Double) {
            switch freeRatio {
            case ..<0.15: self = .low
            case ..<0.25: self = .gettingFull
            default: self = .healthy
            }
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: CGFloat(alpha)
        )
    }
}

// MARK: - Level identity

extension CleanupLevel {
    /// The engine's title and subtitle already say it in plain words.
    var name: String { title }
    var blurb: String { subtitle }
}

extension Comeback {
    /// What happens after a clean, in a few words.
    var label: String {
        switch self {
        case .byItself: return L10n.t("comeback.byItself", "Comes back by itself")
        case .download: return L10n.t("comeback.download", "Downloads again when needed")
        case .rebuild: return L10n.t("comeback.rebuild", "Builds again when needed")
        case .never: return L10n.t("comeback.never", "Does not come back")
        }
    }

    var symbol: String {
        switch self {
        case .byItself: return "arrow.triangle.2.circlepath"
        case .download: return "arrow.down.circle"
        case .rebuild: return "hammer"
        case .never: return "exclamationmark.circle"
        }
    }
}

// MARK: - Surfaces

extension View {
    /// Standard surface for a list: filled, with a hairline edge and no shadow.
    func dustyCard(radius: CGFloat = DustyTheme.cardRadius, fill: Color = DustyTheme.card) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(DustyTheme.hairline, lineWidth: 1)
            )
    }

    /// A tinted callout surface (warnings, errors).
    func dustyCallout(tint: Color, radius: CGFloat = DustyTheme.cardRadius) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(tint.opacity(0.10)))
    }
}

// MARK: - Buttons

/// The one yellow button on screen: the next step. `destructive` turns it red for
/// something that cannot be undone.
struct DustyPrimaryButtonStyle: ButtonStyle {
    var compact = false
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, compact: compact, destructive: destructive)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        let compact: Bool
        let destructive: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var fill: Color {
            guard isEnabled else { return DustyTheme.inset }
            if destructive { return DustyTheme.dangerSolid }
            return hovering ? DustyTheme.dustHover : DustyTheme.dust
        }

        private var label: Color {
            guard isEnabled else { return DustyTheme.faint }
            return destructive ? .white : DustyTheme.onDust
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: DustyTheme.controlRadius, style: .continuous)
            configuration.label
                .font(.system(size: compact ? 12.5 : 14, weight: .semibold))
                .foregroundStyle(label)
                .lineLimit(1)
                .frame(maxWidth: compact ? nil : .infinity)
                .padding(.horizontal, compact ? 14 : 16)
                .frame(height: compact ? 30 : 42)
                .background(shape.fill(fill).brightness(destructive && hovering ? 0.05 : 0))
                .overlay(shape.strokeBorder(isEnabled && !destructive ? DustyTheme.dustEdge : .clear, lineWidth: 1))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .animation(DustyTheme.pressSpring, value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
                .contentShape(shape)
        }
    }
}

/// Quiet button: an inset fill that wakes on hover. For everything next to the primary
/// action (Cancel, Undo, Quit).
struct DustySecondaryButtonStyle: ButtonStyle {
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, fullWidth: fullWidth)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        let fullWidth: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: DustyTheme.controlRadius, style: .continuous)
            configuration.label
                .font(.system(size: fullWidth ? 14 : 12.5, weight: .semibold))
                .foregroundStyle(DustyTheme.ink)
                .lineLimit(1)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .padding(.horizontal, fullWidth ? 14 : 12)
                .frame(height: fullWidth ? 42 : 28)
                .background(shape.fill(hovering && isEnabled ? DustyTheme.insetHover : DustyTheme.inset))
                .opacity(isEnabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(DustyTheme.pressSpring, value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
                .contentShape(shape)
        }
    }
}

/// Bare icon button (gear, back, close) with a hover halo.
struct DustyIconButtonStyle: ButtonStyle {
    var size: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, size: size)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        let size: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(hovering && isEnabled ? DustyTheme.ink : DustyTheme.inkSoft)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hovering && isEnabled ? DustyTheme.insetHover : .clear)
                )
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
                .animation(DustyTheme.pressSpring, value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// A whole list row as one button: a hover wash across the row, no chrome.
struct DustyRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(
                    Rectangle().fill(configuration.isPressed ? DustyTheme.insetHover
                                     : (hovering && isEnabled ? DustyTheme.inset : .clear))
                )
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// Text that acts: ink with a line under it, stronger on hover.
struct DustyLinkButtonStyle: ButtonStyle {
    var tint: Color = DustyTheme.ink

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, tint: tint)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        let tint: Color
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(tint)
                .underline(true, color: tint.opacity(hovering && isEnabled ? 0.9 : 0.35))
                .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}
