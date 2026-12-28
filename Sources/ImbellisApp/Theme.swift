import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    fileprivate static func adaptive(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light }
    }
}

extension Color {
    /// Fixed sRGB colour from a 0xRRGGBB value.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(uiColor: UIColor(hex: hex, alpha: CGFloat(opacity)))
    }
}

extension Font {
    /// Shared type scale used across every screen.
    static let appScreenTitle = Font.system(size: 34, weight: .bold)
    static let appSectionHeader = Font.footnote.weight(.semibold)
    static let appCardTitle = Font.headline
}

/// Imbellis uses the standard iOS system palette so the app matches Settings in
/// both light and dark appearance.
enum Theme {
    static let blue = Color(uiColor: .systemBlue)
    static let blueBright = Color(uiColor: .systemBlue)
    static let cyan = Color(uiColor: .systemTeal)
    static let deepBlue = Color(uiColor: .systemBlue)

    static let accent = Color(uiColor: .systemBlue)
    static let onAccent = Color.white

    static let lime = Color(uiColor: .systemBlue)
    static let onLime = Color.white

    static let background = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let surfaceHigh = Color(uiColor: .tertiarySystemGroupedBackground)
    static let surfaceElevated = Color(uiColor: .secondarySystemGroupedBackground)

    static let textPrimary = Color(uiColor: .label)
    static let textSecondary = Color(uiColor: .secondaryLabel)
    static let outline = Color(uiColor: .separator)

    static let chipSelected = Color(uiColor: UIColor.adaptive(
        light: UIColor.systemBlue.withAlphaComponent(0.12),
        dark: UIColor.systemBlue.withAlphaComponent(0.24)
    ))
    static let chipSelectedText = Color(uiColor: .systemBlue)

    static let error = Color(uiColor: .systemRed)
    static let errorContainer = Color(uiColor: UIColor.adaptive(
        light: UIColor.systemRed.withAlphaComponent(0.10),
        dark: UIColor.systemRed.withAlphaComponent(0.22)
    ))
    static let success = Color(uiColor: .systemGreen)
    static let successContainer = Color(uiColor: UIColor.adaptive(
        light: UIColor.systemGreen.withAlphaComponent(0.10),
        dark: UIColor.systemGreen.withAlphaComponent(0.22)
    ))
    static let warning = Color(uiColor: .systemOrange)
    static let warningContainer = Color(uiColor: UIColor.adaptive(
        light: UIColor.systemOrange.withAlphaComponent(0.12),
        dark: UIColor.systemOrange.withAlphaComponent(0.24)
    ))
    static let infoContainer = Color(uiColor: UIColor.adaptive(
        light: UIColor.systemBlue.withAlphaComponent(0.08),
        dark: UIColor.systemBlue.withAlphaComponent(0.18)
    ))

    static let glassTint = Color(uiColor: .secondarySystemFill)
    static let glassStroke = LinearGradient(
        colors: [Theme.outline.opacity(0.9), Theme.outline.opacity(0.4)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Background

/// Standard iOS grouped background, matching the Settings app.
struct ImbellisBackground: View {
    var body: some View {
        Theme.background
            .ignoresSafeArea()
    }
}

// MARK: - Cards and surfaces

struct ImbellisCardModifier: ViewModifier {
    var padding: CGFloat = 14
    var radius: CGFloat = 22
    var tint: Color = Theme.glassTint

    @ViewBuilder
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                Theme.surface,
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.outline.opacity(0.45), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 2)
    }
}

extension View {
    func imbellisCard(padding: CGFloat = 14, radius: CGFloat = 22) -> some View {
        modifier(ImbellisCardModifier(padding: padding, radius: radius))
    }

    func imbellisCard(padding: CGFloat = 14, radius: CGFloat = 22, tint: Color) -> some View {
        modifier(ImbellisCardModifier(padding: padding, radius: radius, tint: tint))
    }

    func imbellisScreenBackground() -> some View {
        background(ImbellisBackground())
    }

    /// Inset grouped surface with an optional tint (used for the link field).
    func imbellisGlass<S: InsettableShape>(
        _ shape: S,
        tint: Color = Color.clear,
        stroke: Bool = true
    ) -> some View {
        self
            .background(Theme.surface, in: shape)
            .background(tint, in: shape)
            .overlay(
                shape.strokeBorder(
                    stroke ? Theme.outline.opacity(0.7) : Color.clear,
                    lineWidth: 1
                )
            )
    }
}

// MARK: - Brand mark

/// The Imbellis app icon rendered inside the UI. The bundled icon is a white
/// betta fish on a pure black field.
struct ImbellisLogoView: View {
    var size: CGFloat = 44
    var cornerRadius: CGFloat? = nil

    private static let logoImage: UIImage? = {
        if let named = UIImage(named: "icon") { return named }
        if let path = Bundle.main.path(forResource: "icon", ofType: "png") {
            return UIImage(contentsOfFile: path)
        }
        return nil
    }()

    var body: some View {
        Group {
            if let image = Self.logoImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color.black
                    Image(systemName: "fish.fill")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius ?? size * 0.235, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius ?? size * 0.235, style: .continuous)
                .strokeBorder(Theme.outline.opacity(0.6), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 5, x: 0, y: 2)
    }
}

// MARK: - Buttons

struct ImbellisPrimaryButtonStyle: ButtonStyle {
    var fill: Color = Theme.blue
    var height: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .frame(minHeight: height)
            .background(fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct ImbellisSecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 20)
            .frame(minHeight: height)
            .background(
                Color(uiColor: .secondarySystemFill),
                in: Capsule()
            )
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct PressableScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Chips and badges

struct ChipButton: View {
    let title: String
    var systemImage: String? = nil
    var isSelected: Bool = false
    var action: () -> Void

    private var label: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage).font(.caption.weight(.semibold))
            }
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                .lineLimit(1)
        }
        .foregroundStyle(isSelected ? Color.white : Theme.textPrimary)
        .padding(.horizontal, 14)
        .frame(height: 36)
    }

    var body: some View {
        Button(action: action) {
            label
                .background(
                    isSelected ? Theme.accent : Theme.surfaceHigh,
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }
}

struct TagBadge: View {
    let text: String
    var tint: Color = Theme.accent
    var background: Color = Theme.chipSelected

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(background, in: Capsule())
            .lineLimit(1)
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String? = nil

    init(_ title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.appSectionHeader)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

struct FABButton: View {
    let systemImage: String
    let accessibilityLabel: String
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(Theme.accent, in: Circle())
                .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(PressableScaleStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - Remote thumbnail

struct RemoteThumbnail: View {
    let url: URL?
    var width: CGFloat? = nil
    var height: CGFloat = 84
    var cornerRadius: CGFloat = 14

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.2))) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            case .failure:
                placeholder(systemImage: "photo")
            case .empty:
                ZStack {
                    Theme.surfaceHigh
                    ProgressView().controlSize(.small).tint(Theme.accent)
                }
            @unknown default:
                placeholder(systemImage: "photo")
            }
        }
        .frame(width: width, height: height)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Theme.outline.opacity(0.5), lineWidth: 0.5)
        )
    }

    private func placeholder(systemImage: String) -> some View {
        ZStack {
            Theme.surfaceHigh
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(Theme.textSecondary)
        }
    }
}

// MARK: - Wrapping chip layout

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            widest = max(widest, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = bounds.minX
        var y: CGFloat = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.minX + maxWidth {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
