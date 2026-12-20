import SwiftUI

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case gallery, photos, tv
    var id: String { rawValue }
    var title: String { switch self { case .gallery: "Gallery"; case .photos: "Your Photos"; case .tv: "My TV" } }
    var icon: String { switch self { case .gallery: "photo.artframe"; case .photos: "photo.on.rectangle"; case .tv: "tv" } }
}

/// One adaptive layout: a tab bar in compact width (iPhone, iPhone Duo closed),
/// a sidebar in regular width (iPad, iPhone Duo open). TabView's sidebarAdaptable style does both,
/// and keeps the selected section, scroll position and any send in progress when the width changes.
struct RootView: View {
    @Environment(Catalog.self) private var catalog
    @Environment(TVStore.self) private var tv
    @Environment(\.scenePhase) private var scenePhase
    @SceneStorage("section") private var section: AppSection = .gallery
    @AppStorage("tv.askedPermission") private var askedPermission = false
    @State private var showSoftPrompt = false

    var body: some View {
        TabView(selection: $section) {
            ForEach(AppSection.allCases) { s in
                Tab(s.title, systemImage: s.icon, value: s) {
                    content(for: s)
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .overlay(alignment: .bottom) { ToastView() }
        .sheet(isPresented: $showSoftPrompt) {
            LocalNetworkPrompt {
                showSoftPrompt = false
                Task { await tv.start() }
            } notNow: {
                showSoftPrompt = false
            }
            .presentationDetents([.medium, .large])
        }
        .task { await catalog.refresh() }
        .task {
            if askedPermission { await tv.start() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings (or the background): try again on our own.
            if phase == .active, askedPermission, !tv.isConnected, !tv.progress.running {
                Task { await tv.start() }
            }
        }
        .environment(\.askToConnect, AskToConnect { if askedPermission { Task { await tv.start() } } else { showSoftPrompt = true } })
    }

    @ViewBuilder private func content(for s: AppSection) -> some View {
        switch s {
        case .gallery: NavigationStack { GalleryView() }
        case .photos: NavigationStack { YourPhotosView() }
        case .tv: NavigationStack { MyTVView() }
        }
    }
}

/// Anywhere in the app can ask to connect; the root decides whether to show the soft prompt first.
struct AskToConnect: Sendable {
    let action: @MainActor @Sendable () -> Void
    @MainActor func callAsFunction() { action() }
}

private struct AskToConnectKey: EnvironmentKey {
    static let defaultValue = AskToConnect {}
}

extension EnvironmentValues {
    var askToConnect: AskToConnect {
        get { self[AskToConnectKey.self] }
        set { self[AskToConnectKey.self] = newValue }
    }
}

struct ToastView: View {
    @Environment(TVStore.self) private var tv
    var body: some View {
        ZStack {
            if let t = tv.toast {
                Text(t.text)
                    .font(Typeface.sans(14, weight: .medium))
                    .foregroundStyle(t.isError ? Palette.nightInk : Palette.onGold)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(t.isError ? Color(red: 0.36, green: 0.16, blue: 0.14) : Palette.nightInk, in: Capsule())
                    .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
                    .padding(.bottom, 110)
                    .padding(.horizontal, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(t.id)
                    .task(id: t.id) {
                        try? await Task.sleep(for: .seconds(t.isError ? 4.5 : 2.5))
                        withAnimation { if tv.toast?.id == t.id { tv.toast = nil } }
                    }
                    .accessibilityAddTraits(.updatesFrequently)
                    .onAppear { UIAccessibility.post(notification: .announcement, argument: t.text) }
            }
        }
        .animation(.spring(duration: 0.35), value: tv.toast)
        .allowsHitTesting(false)
    }
}
