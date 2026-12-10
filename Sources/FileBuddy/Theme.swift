import SwiftUI

/// File Buddy's colours.
enum Palette {
    static let navy = Color(hex: 0x002D62)
    static let blue = Color(hex: 0x0047AB)
    static let slate = Color(hex: 0x6C757D)
    static let mist = Color(hex: 0xE9ECEF)
    static let white = Color.white
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

extension View {
    /// Liquid Glass on macOS 26+, a tinted material on older systems.
    ///
    /// macOS greys out glass whenever the app isn't frontmost — which for a desktop widget is
    /// nearly always, including mid-drag from Finder. So the palette colour is laid *over* the
    /// glass, semi-transparent: it holds its colour either way and the glass still shows through.
    @ViewBuilder
    func liquidGlass<S: Shape>(tint: Color, in shape: S, strength: Double = 0.72, interactive: Bool = false) -> some View {
        let wash = shape.fill(tint.opacity(strength))
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.18), .clear, Palette.navy.opacity(0.25)],
                                               startPoint: .top, endPoint: .bottom)))
            .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1))
        if #available(macOS 26.0, *) {
            self.background(wash)
                .glassEffect(Glass.regular.interactive(interactive), in: shape)
        } else {
            self.background(wash)
                .background(shape.fill(.ultraThinMaterial))
        }
    }
}

/// Groups glass shapes so they blend and morph into each other (macOS 26+).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 24
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}
