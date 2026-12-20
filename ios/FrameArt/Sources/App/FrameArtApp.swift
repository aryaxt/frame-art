import SwiftUI

@main
struct FrameArtApp: App {
    @State private var catalog = Catalog()
    @State private var tv = TVStore()
    @State private var selection = Selection()
    @AppStorage("appearance") private var appearance = Appearance.system

    init() { Telemetry.start() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(catalog)
                .environment(tv)
                .environment(selection)
                .preferredColorScheme(appearance.scheme)
                .tint(Palette.gold)
        }
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var scheme: ColorScheme? { self == .light ? .light : (self == .dark ? .dark : nil) }
}

/// Paintings picked to send together. Kept on this device.
@MainActor @Observable
final class Selection {
    private(set) var ids: [String] { didSet { UserDefaults.standard.set(ids, forKey: "selection") } }
    init() { ids = UserDefaults.standard.stringArray(forKey: "selection") ?? [] }
    func contains(_ p: Painting) -> Bool { ids.contains(p.id) }
    func toggle(_ p: Painting) {
        if let i = ids.firstIndex(of: p.id) { ids.remove(at: i) } else { ids.append(p.id) }
        UISelectionFeedbackGenerator().selectionChanged()
    }
    func clear() { ids = [] }
    var count: Int { ids.count }
}
