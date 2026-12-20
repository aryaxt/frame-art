import FrameKit
import SwiftUI

/// The TV's matte styles and its 16 colours, with their true colours for preview.
enum MatteStyle: String, CaseIterable, Identifiable {
    case none, modernthin, modern, modernwide, flexible, shadowbox
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "No matte"
        case .modernthin: "Thin"
        case .modern: "Modern"
        case .modernwide: "Wide"
        case .flexible: "Flexible"
        case .shadowbox: "Shadow box"
        }
    }
    /// Border as a share of the picture's width, for the on-phone preview.
    var inset: CGFloat {
        switch self {
        case .none: 0
        case .modernthin: 0.035
        case .modern, .flexible: 0.065
        case .modernwide: 0.10
        case .shadowbox: 0.08
        }
    }
}

enum MatteColor {
    static let hex: [String: UInt32] = [
        "black": 0x222221, "neutral": 0x898886, "antique": 0xE0DBD2, "warm": 0xE7E7DF, "polar": 0xE8E6E7, "sand": 0xA49171,
        "seafoam": 0x5A6865, "sage": 0xAAB08D, "burgandy": 0x62272E, "navy": 0x27354A, "apricot": 0xEFBC60, "byzantine": 0x885689,
        "lavender": 0xB6ABB1, "redorange": 0xDB6742, "skyblue": 0x69C0D3, "turquoise": 0x2E968D,
    ]
    static func color(_ name: String) -> Color {
        let v = hex[name] ?? 0xE7E7DF
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
    static func title(_ name: String) -> String {
        ["burgandy": "Burgundy", "redorange": "Red orange", "skyblue": "Sky blue"][name] ?? name.capitalized
    }
}

/// A matte id split into its parts (`modern_warm` -> modern + warm).
struct MatteChoice: Equatable {
    var style: MatteStyle
    var color: String

    init(_ id: String) {
        let p = id.split(separator: "_", maxSplits: 1).map(String.init)
        style = MatteStyle(rawValue: p.first ?? "none") ?? .none
        color = p.count > 1 ? p[1] : "warm"
    }

    var id: String { style == .none ? "none" : "\(style.rawValue)_\(color)" }
}

/// A painting inside its matte, the way the TV will show it.
struct MattedArt<Content: View>: View {
    let matte: MatteChoice
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { g in
            let pad = g.size.width * matte.style.inset
            ZStack {
                if matte.style != .none { MatteColor.color(matte.color) }
                content
                    .padding(pad)
                    .shadow(color: .black.opacity(matte.style == .shadowbox ? 0.45 : (matte.style == .none ? 0 : 0.2)),
                            radius: matte.style == .shadowbox ? 10 : 2, x: matte.style == .shadowbox ? 4 : 0, y: matte.style == .shadowbox ? 6 : 1)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .animation(.easeInOut(duration: 0.2), value: matte)
    }
}

/// Style menu plus a row of colour swatches.
struct MatteControls: View {
    @Binding var matte: MatteChoice
    var dark = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Matte style", selection: $matte.style) {
                ForEach(MatteStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .tint(dark ? Palette.nightInk : Palette.ink)
            .font(Typeface.sans(15))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Matte.colors, id: \.self) { c in
                        Button { matte.color = c } label: {
                            Circle().fill(MatteColor.color(c))
                                .frame(width: 30, height: 30)
                                .overlay(Circle().strokeBorder(dark ? Palette.nightLine : Palette.line, lineWidth: 2))
                                .overlay(Circle().inset(by: -4).strokeBorder(Palette.brightGold, lineWidth: matte.color == c && matte.style != .none ? 2 : 0))
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .disabled(matte.style == .none)
                        .opacity(matte.style == .none ? 0.3 : 1)
                        .accessibilityLabel(MatteColor.title(c))
                        .accessibilityAddTraits(matte.color == c ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }
}
