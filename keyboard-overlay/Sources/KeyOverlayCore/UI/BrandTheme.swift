import AppKit
import SwiftUI

/// Monochrome, Amical-inspired brand palette. The UI stays black/white/grey in
/// both light and dark appearances; the rainbow gradient is reserved for the
/// app icon, logo accents and overlay highlights.
public enum BrandPalette {
    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        })
    }

    private static func gray(_ value: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: value, green: value, blue: value, alpha: alpha)
    }

    public static let windowBackground = adaptive(light: gray(1.0), dark: gray(0.055))
    public static let sidebarBackground = adaptive(light: gray(0.965), dark: gray(0.082))
    public static let cardBackground = adaptive(light: gray(1.0), dark: gray(0.115))
    public static let cardBorder = adaptive(light: gray(0.89), dark: gray(0.19))
    public static let separator = adaptive(light: gray(0.89), dark: gray(0.19))
    public static let textPrimary = adaptive(light: gray(0.045), dark: gray(0.965))
    public static let textSecondary = adaptive(light: gray(0.42), dark: gray(0.65))
    public static let textTertiary = adaptive(light: gray(0.58), dark: gray(0.45))
    public static let controlBackground = adaptive(light: gray(0.955), dark: gray(0.16))
    public static let controlBorder = adaptive(light: gray(0.86), dark: gray(0.25))
    public static let selectionBackground = adaptive(light: gray(0.065), dark: gray(0.965))
    public static let selectionForeground = adaptive(light: gray(1.0), dark: gray(0.055))
    public static let primaryButtonBackground = selectionBackground
    public static let primaryButtonForeground = selectionForeground
    public static let secondaryButtonBackground = adaptive(light: gray(0.95), dark: gray(0.17))
    public static let secondaryButtonForeground = textPrimary
    public static let toggleTint = adaptive(light: gray(0.065), dark: gray(0.55))
    public static let subtleFill = adaptive(light: gray(0.045, 0.045), dark: gray(1.0, 0.07))
    public static let codeBackground = adaptive(light: gray(0.955), dark: gray(0.09))
    public static let scrim = adaptive(light: gray(0.0, 0.05), dark: gray(1.0, 0.06))

    /// Amical-like rainbow gradient stops, sampled to match the app icon.
    public static let rainbowColors: [Color] = [
        Color(red: 0.82, green: 0.50, blue: 0.64), // pink
        Color(red: 0.67, green: 0.28, blue: 0.87), // magenta
        Color(red: 0.51, green: 0.12, blue: 0.94), // violet
        Color(red: 0.31, green: 0.09, blue: 0.97), // blue
        Color(red: 0.35, green: 0.67, blue: 0.81), // cyan-blue
        Color(red: 0.58, green: 0.96, blue: 0.62), // green
        Color(red: 0.84, green: 0.90, blue: 0.42), // lime
        Color(red: 0.93, green: 0.87, blue: 0.40)  // yellow
    ]

    public static let rainbowGradient = LinearGradient(
        colors: rainbowColors,
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Tint used for pressed keycaps in the Liquid Glass overlay. Kept neutral
    /// so the overlay follows light/dark appearance without introducing a
    /// saturated brand color over user content.
    public static let overlayPressedTint = adaptive(
        light: gray(0.08, 0.36),
        dark: gray(0.98, 0.52)
    )

    /// Tint used for a held layer-source keycap. A muted violet from the brand
    /// gradient keeps it distinct from the neutral pressed key.
    public static let overlayLayerTint = Color(red: 0.45, green: 0.29, blue: 0.85).opacity(0.76)
}

public struct BrandCardModifier: ViewModifier {
    var padding: CGFloat
    var cornerRadius: CGFloat

    public init(padding: CGFloat = 16, cornerRadius: CGFloat = 14) {
        self.padding = padding
        self.cornerRadius = cornerRadius
    }

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(BrandPalette.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(BrandPalette.cardBorder, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 2)
    }
}

public extension View {
    func brandCard(padding: CGFloat = 16, cornerRadius: CGFloat = 14) -> some View {
        modifier(BrandCardModifier(padding: padding, cornerRadius: cornerRadius))
    }
}

public struct BrandPrimaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(BrandPalette.primaryButtonForeground)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(BrandPalette.primaryButtonBackground.opacity(configuration.isPressed ? 0.78 : 1))
            )
            .opacity(configuration.isPressed ? 0.9 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

public struct BrandSecondaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(BrandPalette.secondaryButtonForeground)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(BrandPalette.secondaryButtonBackground.opacity(configuration.isPressed ? 0.72 : 1))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(BrandPalette.controlBorder, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.9 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

public extension ButtonStyle where Self == BrandPrimaryButtonStyle {
    static var brandPrimary: BrandPrimaryButtonStyle { BrandPrimaryButtonStyle() }
}

public extension ButtonStyle where Self == BrandSecondaryButtonStyle {
    static var brandSecondary: BrandSecondaryButtonStyle { BrandSecondaryButtonStyle() }
}

/// Shared typography helpers for the settings window and permission guide.
public enum BrandTypography {
    public static let paneTitle = Font.system(size: 22, weight: .semibold)
    public static let paneSubtitle = Font.system(size: 13, weight: .regular)
    public static let cardTitle = Font.system(size: 14, weight: .semibold)
    public static let cardCaption = Font.system(size: 12, weight: .regular)
    public static let body = Font.system(size: 13, weight: .regular)
    public static let small = Font.system(size: 11, weight: .regular)
    public static let mono = Font.system(size: 11, weight: .regular, design: .monospaced)
}

/// Brand mark used in About/sidebar headers: the icon with a subtle rainbow
/// rule underneath for panels that need a small decorative accent.
public struct BrandMark: View {
    var size: CGFloat

    public init(size: CGFloat = 64) {
        self.size = size
    }

    public var body: some View {
        Image(nsImage: BrandAssets.appIconImage())
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .accessibilityLabel("KeyOverlay")
    }
}

/// Small rainbow accent line used sparingly (sidebar header / About hero).
public struct BrandGradientRule: View {
    var height: CGFloat

    public init(height: CGFloat = 3) {
        self.height = height
    }

    public var body: some View {
        Capsule(style: .continuous)
            .fill(BrandPalette.rainbowGradient)
            .frame(height: height)
    }
}
