import SwiftUI

extension Color {
    /// Color from a hex value like 0x2B3A85.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Colors taken from the app icon (navy background, mint and teal tiles), plus a bright accent per screen.
enum Theme {
    static let navy = Color(hex: 0x2B3A85)
    static let navyDeep = Color(hex: 0x141A42)
    static let mint = Color(hex: 0x7FF2E0)
    static let teal = Color(hex: 0x22C3AD)
    static let tealDeep = Color(hex: 0x0F9A89)

    static let brand = LinearGradient(colors: [mint, teal], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let night = LinearGradient(colors: [navy, navyDeep], startPoint: .top, endPoint: .bottom)

    /// Bright colors for treemap tiles and charts.
    static let palette: [(Color, Color)] = [
        (Color(hex: 0x7FF2E0), Color(hex: 0x22C3AD)), // mint
        (Color(hex: 0x6FB7FF), Color(hex: 0x3A7BF2)), // sky
        (Color(hex: 0xB59CFF), Color(hex: 0x7A5AF0)), // violet
        (Color(hex: 0xFF8FC7), Color(hex: 0xE8509A)), // pink
        (Color(hex: 0xFFB36B), Color(hex: 0xF27A2E)), // orange
        (Color(hex: 0xFFE27A), Color(hex: 0xF2B62E)), // sun
        (Color(hex: 0x9BE88A), Color(hex: 0x4CBF5A)), // green
        (Color(hex: 0x8FA4FF), Color(hex: 0x4E62D8)), // indigo
    ]

    static func tileGradient(_ index: Int) -> LinearGradient {
        let pair = palette[index % palette.count]
        return LinearGradient(colors: [pair.0, pair.1], startPoint: .top, endPoint: .bottom)
    }
}

extension SidebarSection {
    var colors: [Color] {
        switch self {
        case .overview: return [Color(hex: 0x6FB7FF), Color(hex: 0x3A7BF2)]
        case .explorer: return [Color(hex: 0x7FF2E0), Color(hex: 0x1CB7A3)]
        case .large: return [Color(hex: 0xFFB36B), Color(hex: 0xF2602E)]
        case .duplicates: return [Color(hex: 0xB59CFF), Color(hex: 0x6E4DE8)]
        case .photos: return [Color(hex: 0xFFE27A), Color(hex: 0xF2A22E)]
        case .junk: return [Color(hex: 0xFF8FC7), Color(hex: 0xE0408A)]
        case .uninstaller: return [Color(hex: 0x8FB8FF), Color(hex: 0x3A62E8)]
        case .startup: return [Color(hex: 0x7FE0F2), Color(hex: 0x1C8FB7)]
        case .basket: return [Color(hex: 0xFFB36B), Color(hex: 0xE5383B)]
        case .history: return [Color(hex: 0x9BE88A), Color(hex: 0x2FA84F)]
        }
    }

    var color: Color { colors[1] }

    var gradient: LinearGradient {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var subtitle: String {
        switch self {
        case .overview: return "What fills your disk, including System Data and purgeable space."
        case .explorer: return "See what fills your disk, folder by folder."
        case .large: return "Big files you haven't touched in a while."
        case .duplicates: return "Identical copies of the same file."
        case .photos: return "Look-alike photos and screenshots, beyond exact copies."
        case .junk: return "Caches, logs and build leftovers that apps recreate."
        case .uninstaller: return "Remove apps together with their leftovers."
        case .startup: return "Background programs that start with your Mac."
        case .basket: return "Items you collected from every screen, to review and trash together."
        case .history: return "Everything Hoardless removed, with one-click restore."
        }
    }
}

/// Colored rounded-square icon, like in System Settings.
struct SectionIcon: View {
    let section: SidebarSection
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(section.gradient)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: section.icon)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
            )
            .shadow(color: section.color.opacity(0.35), radius: 2, y: 1)
    }
}

/// Colorful banner at the top of each screen.
struct ScreenHeader<Trailing: View>: View {
    let section: SidebarSection
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            SectionIcon(section: section, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(section.rawValue)).font(.title2.weight(.bold))
                Text(LocalizedStringKey(section.subtitle)).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            LinearGradient(colors: [section.colors[0].opacity(0.28), section.colors[1].opacity(0.06)],
                           startPoint: .leading, endPoint: .trailing)
        )
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(section: SidebarSection) {
        self.init(section: section) { EmptyView() }
    }
}

/// Friendly empty state with a big glowing icon.
struct EmptyState<Actions: View>: View {
    let section: SidebarSection
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(section.gradient)
                    .frame(width: 120, height: 120)
                    .blur(radius: 28)
                    .opacity(0.55)
                Circle()
                    .fill(section.gradient)
                    .frame(width: 96, height: 96)
                    .shadow(color: section.color.opacity(0.45), radius: 14, y: 6)
                Image(systemName: section.icon)
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text(title).font(.title.weight(.bold))
            Text(message)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            HStack(spacing: 12) { actions() }
                .padding(.top, 4)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Big pill-shaped button filled with a gradient.
struct GradientButtonStyle: ButtonStyle {
    let gradient: LinearGradient
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        GradientButtonBody(configuration: configuration, gradient: gradient, compact: compact)
    }

    private struct GradientButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let gradient: LinearGradient
        let compact: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(compact ? .body.weight(.semibold) : .headline)
                .foregroundStyle(.white)
                .padding(.horizontal, compact ? 14 : 22)
                .padding(.vertical, compact ? 6 : 10)
                .background(Capsule().fill(gradient))
                .shadow(color: .black.opacity(isEnabled ? 0.18 : 0), radius: 4, y: 2)
                .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == GradientButtonStyle {
    static func gradient(_ section: SidebarSection, compact: Bool = false) -> GradientButtonStyle {
        GradientButtonStyle(gradient: section.gradient, compact: compact)
    }

    static var trash: GradientButtonStyle {
        GradientButtonStyle(gradient: LinearGradient(colors: [Color(hex: 0xFF7A7A), Color(hex: 0xE5383B)],
                                                     startPoint: .top, endPoint: .bottom),
                            compact: true)
    }
}

/// Rounded bar showing a share of a total.
struct SizeBar: View {
    let fraction: Double
    var colors: [Color] = [Theme.mint, Theme.teal]

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(geo.size.width * min(max(fraction, 0), 1), fraction > 0 ? 4 : 0))
            }
        }
        .frame(height: 8)
    }
}

/// Small colored capsule with text, e.g. a size.
struct Pill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.callout.weight(.semibold))
            .monospacedDigit()
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }
}
