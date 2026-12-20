import SwiftUI

/// Frame Art's look, shared with the gallery and the desktop app: warm paper and ink, a thin line of gold.
/// Colours live in the asset catalog (light and dark); fonts are Cormorant Garamond and Inter (SIL OFL).
enum Palette {
    static let paper = Color("Paper")
    static let wall = Color("Wall")
    static let card = Color("Card")
    static let ink = Color("Ink")
    static let mute = Color("Mute")
    static let line = Color("Line")
    static let gold = Color("Gold")
    static let connected = Color(red: 0x5F / 255, green: 0xB3 / 255, blue: 0x5F / 255)

    // The viewer is always a dark wall, in both modes.
    static let night = Color(red: 0x0B / 255, green: 0x0A / 255, blue: 0x09 / 255)
    static let nightInk = Color(red: 0xEF / 255, green: 0xE9 / 255, blue: 0xDE / 255)
    static let nightMute = Color(red: 0xA5 / 255, green: 0x9D / 255, blue: 0x8F / 255)
    static let nightLine = Color(red: 0x4A / 255, green: 0x44 / 255, blue: 0x3C / 255)
    static let brightGold = Color(red: 0xD9 / 255, green: 0xB8 / 255, blue: 0x6C / 255)
    static let onGold = Color(red: 0x14 / 255, green: 0x12 / 255, blue: 0x10 / 255)
}

enum Typeface {
    /// Serif for titles and painting names; scales with Dynamic Type.
    static func serif(_ size: CGFloat, relativeTo style: Font.TextStyle = .title, weight: SerifWeight = .medium) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }

    static func serifItalic(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("CormorantGaramond-MediumItalic", size: size, relativeTo: style)
    }

    /// Inter for everything else.
    static func sans(_ size: CGFloat, relativeTo style: Font.TextStyle = .body, weight: SansWeight = .regular) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }

    enum SerifWeight: String { case medium = "CormorantGaramond-Medium", semibold = "CormorantGaramond-SemiBold" }
    enum SansWeight: String { case regular = "Inter-Regular", medium = "Inter-Regular_Medium", semibold = "Inter-Regular_SemiBold" }
}

/// The capsule buttons of the gallery and desktop app.
struct CapsuleButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, onDark }
    var kind: Kind = .primary
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.sans(15, weight: kind == .primary ? .semibold : .medium))
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .foregroundStyle(foreground)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(border, lineWidth: 1))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .contentShape(Capsule())
    }

    private var foreground: Color {
        switch kind {
        case .primary: Palette.onGold
        case .secondary: Palette.ink
        case .onDark: Palette.nightInk
        }
    }
    private var background: Color {
        switch kind {
        case .primary: Palette.brightGold
        case .secondary: Palette.card
        case .onDark: .clear
        }
    }
    private var border: Color {
        switch kind {
        case .primary: .clear
        case .secondary: Palette.line
        case .onDark: Palette.nightLine
        }
    }
}

extension ButtonStyle where Self == CapsuleButtonStyle {
    static var primaryCapsule: CapsuleButtonStyle { CapsuleButtonStyle(kind: .primary) }
    static var secondaryCapsule: CapsuleButtonStyle { CapsuleButtonStyle(kind: .secondary) }
    static var darkCapsule: CapsuleButtonStyle { CapsuleButtonStyle(kind: .onDark) }
}

/// A filter chip (All, a category, Selected, On my TV).
struct Chip: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typeface.sans(14, weight: .medium))
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .foregroundStyle(on ? Palette.paper : Palette.ink)
                .background(on ? Palette.ink : Palette.card, in: Capsule())
                .overlay(Capsule().strokeBorder(on ? Palette.ink : Palette.line))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The section heading style of the gallery: small, spaced capitals.
struct SectionLabel: View {
    let text: String
    var detail: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(text.uppercased()).font(Typeface.sans(13, relativeTo: .footnote, weight: .semibold)).tracking(1.8).foregroundStyle(Palette.ink)
            if let detail { Text(detail).font(Typeface.sans(13, relativeTo: .footnote)).foregroundStyle(Palette.mute) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
