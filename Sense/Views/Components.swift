import SwiftUI
import SenseKit

// MARK: Buttons

struct PillStyle: ButtonStyle {
    enum Kind { case primary, ghost, ink, danger }
    var kind: Kind = .primary
    var fullWidth = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SenseFont.medium(16, relativeTo: .headline))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 22)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 52)
            .foregroundStyle(foreground)
            .tint(foreground)
            .background(background, in: Capsule())
            .overlay {
                if kind == .ghost || kind == .danger {
                    Capsule().strokeBorder(kind == .danger ? Palette.rose.opacity(0.6) : Color.white.opacity(0.18), lineWidth: 1)
                }
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(enabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return Palette.background
        case .danger: return Palette.rose
        default: return Palette.foreground
        }
    }

    private var background: Color {
        switch kind {
        case .primary: return Palette.foreground
        case .ink: return Color.white.opacity(0.08)
        default: return Color.clear
        }
    }
}

extension ButtonStyle where Self == PillStyle {
    static var pill: PillStyle { PillStyle() }
    static func pill(_ kind: PillStyle.Kind, fullWidth: Bool = true) -> PillStyle { PillStyle(kind: kind, fullWidth: fullWidth) }
}

/// A round 44 pt icon button.
struct IconButton: View {
    var systemName: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Palette.foreground)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: Layout pieces

/// The top bar: a button either side of the wordmark.
struct ScreenHeader<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ZStack {
            Wordmark()
            HStack {
                leading.frame(minWidth: 44, alignment: .leading)
                Spacer()
                trailing.frame(minWidth: 44, alignment: .trailing)
            }
        }
        .frame(height: 52)
        .padding(.horizontal, 20)
    }
}

struct SectionTitle: View {
    var title: String
    var meta: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(SenseFont.regular(14, relativeTo: .subheadline)).foregroundStyle(Palette.secondary)
            Spacer()
            if let meta { Text(meta).font(SenseFont.regular(13, relativeTo: .footnote)).foregroundStyle(Palette.secondary) }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 2)
    }
}

/// A small icon in a round chip, as at the top-left of cards.
struct IconChip: View {
    var systemName: String
    var tint: Color = Palette.foreground
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .regular))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(Color.white.opacity(0.08), in: Circle())
            .accessibilityHidden(true)
    }
}

/// Card heading: an icon, a title, and a coloured status label under it.
struct CardHead<Trailing: View>: View {
    var icon: String?
    var title: String
    var status: String?
    var color: Color = Palette.secondary
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let icon { IconChip(systemName: icon) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(SenseFont.regular(17, relativeTo: .headline)).foregroundStyle(Palette.foreground)
                if let status { Text(status).eyebrow(color) }
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

/// A sentence with its number highlighted, as on the weekly summary: "You completed [3] sessions".
struct StatRow: View {
    var head: String
    var value: String
    var tail: String
    var note: String
    var tint: Color = Palette.orange
    var last = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(head).font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
                Text(value)
                    .font(SenseFont.semibold(15)).monospacedDigit()
                    .foregroundStyle(tint)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.15)))
                    .contentTransition(.numericText())
                Text(tail).font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            Text(note).font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Palette.hairline).frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }
}

/// "Need support now?" link to the breathing exercise.
struct BreatheCard: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                IconChip(systemName: "wind", tint: Palette.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Need support now?").font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
                    Text("Start a guided breathing exercise").font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.secondary)
            }
            .padding(16)
            .frame(minHeight: 68)
            .glass(Palette.blue, radius: 22, intensity: 0.12)
        }
        .buttonStyle(.plain)
    }
}

extension CardHead where Trailing == EmptyView {
    init(icon: String? = nil, title: String, status: String? = nil, color: Color = Palette.secondary) {
        self.init(icon: icon, title: title, status: status, color: color) { EmptyView() }
    }
}

/// A big thin number with a small unit, as in the reference's live readouts.
struct BigNumber: View {
    var value: String
    var unit: String?
    var size: CGFloat = 56
    var color: Color = Palette.foreground

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(SenseFont.light(size, relativeTo: .largeTitle))
                .monospacedDigit()
                .foregroundStyle(color)
                .contentTransition(.numericText())
            if let unit {
                Text(unit).font(SenseFont.regular(14, relativeTo: .footnote)).foregroundStyle(Palette.secondary)
            }
        }
    }
}

/// The coloured disc showing a session's or event's peak, with its rise underneath.
struct PeakBadge: View {
    var peak: Double
    var delta: Double?
    var level: AlertLevel
    var size: CGFloat = 56

    var body: some View {
        let c = Palette.level(level)
        VStack(spacing: 0) {
            Text(Format.bpm(peak))
                .font(SenseFont.semibold(size * 0.36, relativeTo: .headline))
                .monospacedDigit()
            if let delta {
                Text(Format.bpm(abs(delta)))
                    .font(SenseFont.medium(size * 0.2, relativeTo: .caption2))
                    .monospacedDigit()
                    .opacity(0.8)
            }
        }
        .foregroundStyle(Palette.background)
        .frame(width: size, height: size)
        .background(Circle().fill(c))
        .shadow(color: c.opacity(0.35), radius: 10, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Peak \(Format.bpm(peak)) beats per minute\(delta.map { ", up \(Format.bpm(abs($0)))" } ?? "")")
    }
}

/// A selectable tag, at least 44 pt tall.
struct ChoiceChip: View {
    var title: String
    var selected: Bool
    var tint: Color = Palette.orange
    var detail: String?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if let detail {
                    Text(detail).font(SenseFont.medium(12, relativeTo: .caption)).opacity(0.75)
                }
            }
            .font(SenseFont.regular(15, relativeTo: .subheadline))
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .foregroundStyle(selected ? Palette.background : Palette.foreground)
            .background(Capsule().fill(selected ? tint : Color.white.opacity(0.07)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0 : 0.1), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Wraps children onto as many rows as needed.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width {
                y += rowH + spacing
                x = 0
                rowH = 0
            }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX {
                y += rowH + spacing
                x = bounds.minX
                rowH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// A label / value row inside a card.
struct InfoRow: View {
    var label: String
    var value: String
    var valueColor: Color = Palette.foreground

    var body: some View {
        HStack {
            Text(label).foregroundStyle(Palette.secondary)
            Spacer()
            Text(value).foregroundStyle(valueColor).multilineTextAlignment(.trailing)
        }
        .font(SenseFont.regular(15, relativeTo: .body))
        .frame(minHeight: 32)
    }
}

/// Status dot with a label ("Watch app · Session running").
struct StatusDot: View {
    var on: Bool
    var label: String
    var color: Color = Palette.green

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(on ? color : Palette.tertiary).frame(width: 8, height: 8)
            Text(label).font(SenseFont.regular(14, relativeTo: .subheadline)).foregroundStyle(on ? Palette.foreground : Palette.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// The screen's dark ground, with a faint glow at the top like the reference.
struct ScreenBackground: View {
    var body: some View {
        ZStack(alignment: .top) {
            Palette.background
            RadialGradient(colors: [Palette.blue.opacity(0.10), .clear], center: .top, startRadius: 0, endRadius: 420)
                .frame(height: 420)
        }
        .ignoresSafeArea()
    }
}

/// Shows a UIKit share sheet for files or text.
struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ShareItem: Identifiable {
    let id = UUID()
    var items: [Any]
}

extension Date {
    var timeString: String { formatted(date: .omitted, time: .standard) }
    var shortTime: String { formatted(date: .omitted, time: .shortened) }
}
