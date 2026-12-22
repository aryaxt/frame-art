import SwiftUI

/// The connected TV, default matte, slideshow, other TVs, appearance and About.
struct MyTVView: View {
    @Environment(TVStore.self) private var tv
    @Environment(\.askToConnect) private var askToConnect
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage(Telemetry.enabledKey) private var crashReports = true
    @AppStorage("slideshow.minutes") private var minutes = 0
    @AppStorage("slideshow.shuffle") private var shuffle = true
    @State private var matte = MatteChoice(UserDefaults.standard.string(forKey: "tv.matte") ?? "none")
    @State private var confirmForget = false

    var body: some View {
        Form {
            Section {
                switch tv.phase {
                case .connected(let t): TVRow(tv: t, connected: true).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                case .denied: LocalNetworkDeniedCard()
                default:
                    Button { askToConnect() } label: { Label("Connect your Frame", systemImage: "tv") }
                }
            } header: { header("Your Frame") }

            if tv.isConnected {
                Section {
                    MattedArt(matte: matte) { Palette.wall.overlay(Image(systemName: "photo.artframe").font(.largeTitle).foregroundStyle(Palette.mute)) }
                        .frame(maxHeight: 140)
                        .accessibilityHidden(true)
                    MatteControls(matte: $matte, dark: false)
                        .onChange(of: matte) { _, m in tv.defaultMatte = m.id }
                } header: { header("Matte for new pictures") }

                Section {
                    Picker("Slideshow", selection: $minutes) {
                        Text("Off").tag(0)
                        Text("Every 15 min").tag(15)
                        Text("Every hour").tag(60)
                        Text("Every 3 hours").tag(180)
                        Text("Every 12 hours").tag(720)
                        Text("Once a day").tag(1440)
                    }
                    Toggle("Shuffle", isOn: $shuffle).tint(Palette.gold)
                    Button("Apply slideshow") { Task { await tv.setSlideshow(minutes: minutes, shuffle: shuffle) } }
                } header: { header("Slideshow") } footer: {
                    Text("Slideshows rotate through the pictures in Art Mode › My Photos.")
                }

                let others = tv.knownTVs.filter { $0.ip != tv.connectedTV?.ip }
                if !others.isEmpty {
                    Section {
                        ForEach(others, id: \.ip) { t in
                            Button { Task { await tv.pair(t) } } label: { Label("Switch to \(t.name.capitalized)", systemImage: "tv") }
                        }
                    } header: { header("Other TVs") }
                }

                Section {
                    Button("Forget this TV", role: .destructive) { confirmForget = true }
                } footer: { Text("Frame Art stops talking to this TV. Nothing is deleted from the TV.") }
            }

            Section {
                Picker("Appearance", selection: $appearance) { ForEach(Appearance.allCases) { Text($0.title).tag($0) } }
                Toggle("Send crash reports", isOn: $crashReports).tint(Palette.gold)
                    .onChange(of: crashReports) { _, _ in Telemetry.apply() }
            } header: { header("Settings") } footer: {
                Text("Crash reports help fix problems. They never include your photos, your TV's address or anything personal.")
            }

            Section {
                Text("The paintings are in the public domain, from museum open-access collections and Wikimedia Commons. Pictures under AI Generated were made with AI for Frame Art.")
                Text("Frame Art isn't made by Samsung. It talks to your TV the same way the TV's own phone apps do, which Samsung doesn't document, so a TV update can sometimes change things.")
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").foregroundStyle(Palette.mute)
            } header: { header("About") }
            .font(Typeface.sans(14))
        }
        .scrollContentBackground(.hidden)
        .background(Palette.paper)
        .font(Typeface.sans(16))
        .navigationTitle("My TV")
        .confirmationDialog("Forget this TV?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { Task { await tv.forget() } }
        }
    }

    private func header(_ s: String) -> some View {
        Text(s.uppercased()).font(Typeface.sans(12, relativeTo: .footnote, weight: .semibold)).tracking(1.4).foregroundStyle(Palette.mute)
    }
}
