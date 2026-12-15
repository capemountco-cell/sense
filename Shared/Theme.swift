import SwiftUI
import SenseKit

/// Colours from the reference design's "glass" system: near-black ground, dark glass cards
/// lit by a soft coloured glow, thin oversized numerals and white pill buttons.
enum Palette {
    static let background = Color(hex: 0x040506)
    static let card = Color(hex: 0x111315)
    static let raised = Color(hex: 0x191B1D)
    static let foreground = Color(hex: 0xF2F2F0)
    static let secondary = Color(hex: 0x999FA4)
    static let tertiary = Color(hex: 0x6E7378)
    static let hairline = Color.white.opacity(0.08)
    static let blue = Color(hex: 0x69C1FC)
    static let green = Color(hex: 0x69D6AA)
    static let amber = Color(hex: 0xE5D67F)
    static let orange = Color(hex: 0xF3A86B)
    static let rose = Color(hex: 0xFA90A1)
    static let violet = Color(hex: 0xC1A0FB)

    static func level(_ l: AlertLevel) -> Color {
        switch l {
        case .high2: return rose
        case .high1: return orange
        case .none: return green
        case .low1: return blue
        case .low2: return violet
        }
    }

    static func state(_ s: BodyState) -> Color {
        switch s {
        case .settled: return green
        case .rising: return amber
        case .elevated: return orange
        case .low: return blue
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Figtree, as in the reference. Sizes scale with Dynamic Type.
enum SenseFont {
    static func light(_ size: CGFloat, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        .custom("Figtree-Light", size: size, relativeTo: style)
    }
    static func regular(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("Figtree-Regular", size: size, relativeTo: style)
    }
    static func medium(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("Figtree-Medium", size: size, relativeTo: style)
    }
    static func semibold(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("Figtree-SemiBold", size: size, relativeTo: style)
    }
}

/// A dark glass card lit from its top-right corner.
struct GlassBackground: ViewModifier {
    var glow: Color = Palette.blue
    var radius: CGFloat = 24
    var intensity: Double = 0.26

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Palette.card
                    GeometryReader { geo in
                        RadialGradient(colors: [glow.opacity(intensity), .clear],
                                       center: UnitPoint(x: 0.9, y: 0),
                                       startRadius: 0,
                                       endRadius: max(geo.size.width, geo.size.height) * 0.85)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
            }
    }
}

extension View {
    func glass(_ glow: Color = Palette.blue, radius: CGFloat = 24, intensity: Double = 0.26) -> some View {
        modifier(GlassBackground(glow: glow, radius: radius, intensity: intensity))
    }

    /// Small spaced capitals, often in a status colour ("ELEVATED").
    func eyebrow(_ color: Color = Palette.secondary) -> some View {
        self.font(SenseFont.semibold(11, relativeTo: .caption))
            .tracking(1.5)
            .textCase(.uppercase)
            .foregroundStyle(color)
    }
}

/// The spaced, light wordmark.
struct Wordmark: View {
    var size: CGFloat = 19
    var body: some View {
        Text("SENSE")
            .font(SenseFont.light(size, relativeTo: .headline))
            .tracking(size * 0.42)
            .foregroundStyle(Palette.foreground)
            .accessibilityLabel("Sense")
    }
}

/// The S mark in a dark disc.
struct MarkDisc: View {
    var size: CGFloat = 52
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(hex: 0x24272B), Color(hex: 0x101215)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            Image("Mark")
                .resizable()
                .renderingMode(.template)
                .foregroundStyle(Palette.foreground)
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
                .opacity(0.9)
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .accessibilityHidden(true)
    }
}
