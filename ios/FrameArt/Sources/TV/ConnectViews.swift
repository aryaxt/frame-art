import FrameKit
import SwiftUI

/// The status pill: green dot when connected, otherwise a gold Connect button.
struct TVPill: View {
    @Environment(TVStore.self) private var tv
    @State private var showSheet = false

    var body: some View {
        Button { showSheet = true } label: {
            HStack(spacing: 8) {
                Circle().fill(tv.isConnected ? Palette.connected : Palette.mute).frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Palette.connected.opacity(tv.isConnected ? 0.3 : 0), lineWidth: 4))
                Text(label).font(Typeface.sans(14, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .foregroundStyle(tv.isConnected ? Palette.ink : Palette.onGold)
            .background(tv.isConnected ? Palette.card : Palette.brightGold, in: Capsule())
            .overlay(Capsule().strokeBorder(tv.isConnected ? Palette.line : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tv.isConnected ? "Connected to \(tv.connectedTV?.name ?? "your TV")" : "Connect your TV")
        .sheet(isPresented: $showSheet) { ConnectSheet().presentationDetents([.medium, .large]) }
    }

    private var label: String {
        switch tv.phase {
        case .connected(let t): t.name
        case .searching: "Looking…"
        case .pairing: "Press Allow on TV"
        default: "Connect"
        }
    }
}

/// Everything about getting connected, one state at a time.
struct ConnectSheet: View {
    @Environment(TVStore.self) private var tv
    @Environment(\.dismiss) private var dismiss
    @Environment(\.askToConnect) private var askToConnect
    @AppStorage("tv.askedPermission") private var askedPermission = false
    @State private var address = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    content
                }
                .padding(24)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Palette.card)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
        }
        .onChange(of: tv.isConnected) { _, on in if on { Task { try? await Task.sleep(for: .seconds(1)); dismiss() } } }
    }

    @ViewBuilder private var content: some View {
        switch tv.phase {
        case .notSetUp:
            title("Connect your Frame")
            body("Frame Art finds your Samsung Frame on this Wi‑Fi and sends paintings straight to it.")
            Button("Find my TV") { askToConnect(); dismiss() }.buttonStyle(.primaryCapsule)
        case .searching:
            title("Looking for your Frame…")
            ProgressView().tint(Palette.gold)
            body("Make sure the TV is on (Art Mode is fine) and on the same Wi‑Fi as this \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone").")
        case .choose(let tvs):
            title("Which Frame?")
            ForEach(tvs, id: \.ip) { t in
                Button { Task { await tv.pair(t) } } label: { TVRow(tv: t) }.buttonStyle(.plain)
            }
        case .pairing(let t):
            title("Press Allow on your TV")
            AllowCountdown(deadline: tv.pairingDeadline)
            body("A message about “FrameArt” is on \(t.name) now. Use the TV remote to choose Allow.")
        case .connected(let t):
            title("Connected")
            TVRow(tv: t, connected: true)
            body("Pick a painting and press Show on TV.")
        case .unreachable(let t):
            title("\(t.name) isn't answering")
            body("Turn the TV on, or check that this device is on the same Wi‑Fi. A TV that's fully off can't be reached; Art Mode is fine.")
            Button("Try again") { Task { await tv.start() } }.buttonStyle(.primaryCapsule)
            manualEntry
        case .notFound:
            title("No Frame found")
            body("Make sure the TV is on and on this Wi‑Fi, then try again.")
            Button("Search again") { Task { await tv.search() } }.buttonStyle(.primaryCapsule)
            manualEntry
        case .denied:
            LocalNetworkDeniedCard()
        }
    }

    private var manualEntry: some View {
        DisclosureGroup("Enter the TV's address yourself") {
            VStack(alignment: .leading, spacing: 10) {
                Text("On the TV: Settings › General › Network › Network Status.").font(Typeface.sans(13)).foregroundStyle(Palette.mute)
                HStack {
                    TextField("192.168.1.50", text: $address)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                    Button("Connect") { Task { await tv.connect(toAddress: address) } }
                        .buttonStyle(.secondaryCapsule)
                        .disabled(!isPrivateIPv4(address.trimmingCharacters(in: .whitespaces)))
                }
            }
            .padding(.top, 8)
        }
        .font(Typeface.sans(15))
        .tint(Palette.ink)
    }

    private func title(_ s: String) -> some View {
        Text(s).font(Typeface.serif(30, relativeTo: .title)).foregroundStyle(Palette.ink)
    }
    private func body(_ s: String) -> some View {
        Text(s).font(Typeface.sans(16)).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
    }
}

struct TVRow: View {
    let tv: FoundTV
    var connected = false
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "tv").font(.title2).foregroundStyle(Palette.gold).frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(tv.name.capitalized).font(Typeface.sans(16, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(tv.model).font(Typeface.sans(13)).foregroundStyle(Palette.mute)
            }
            Spacer()
            if connected { Circle().fill(Palette.connected).frame(width: 10, height: 10) } else { Image(systemName: "chevron.right").foregroundStyle(Palette.mute) }
        }
        .padding(14)
        .background(Palette.paper, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
        .contentShape(Rectangle())
    }
}

/// A ring that counts down the 90 seconds the TV waits for Allow.
struct AllowCountdown: View {
    let deadline: Date?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = max(0, (deadline ?? ctx.date).timeIntervalSince(ctx.date))
            ZStack {
                Circle().stroke(Palette.line, lineWidth: 6)
                Circle().trim(from: 0, to: left / 90).stroke(Palette.gold, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: left)
                Image(systemName: "av.remote").font(.system(size: 30)).foregroundStyle(Palette.ink)
            }
            .frame(width: 96, height: 96)
            .accessibilityLabel("\(Int(left)) seconds left to press Allow")
        }
        .frame(maxWidth: .infinity)
    }
}

/// Our own sheet before iOS's one-time permission alert, so the person knows why.
struct LocalNetworkPrompt: View {
    let proceed: () -> Void
    let notNow: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 18) {
                Image(systemName: "iphone").font(.system(size: 44))
                Image(systemName: "wifi").font(.system(size: 26)).foregroundStyle(Palette.gold)
                Image(systemName: "tv").font(.system(size: 52))
            }
            .foregroundStyle(Palette.ink)
            .padding(.top, 30)
            .accessibilityHidden(true)
            Text("Find your Frame").font(Typeface.serif(32, relativeTo: .title)).foregroundStyle(Palette.ink)
            Text("Frame Art needs to find your TV on this Wi‑Fi. Nothing leaves your home network.\n\nNext, iOS will ask to allow Local Network access. Choose Allow.")
                .font(Typeface.sans(16)).foregroundStyle(Palette.mute).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                Button(action: proceed) { Text("Continue").frame(maxWidth: .infinity) }.buttonStyle(.primaryCapsule)
                Button("Not now", action: notNow).font(Typeface.sans(15, weight: .medium)).foregroundStyle(Palette.mute).frame(minHeight: 44)
            }
        }
        .padding(28)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.card)
    }
}

/// Shown when Local Network is off: what to do, and a button straight to the app's Settings page.
struct LocalNetworkDeniedCard: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Frame Art can't see your TV yet").font(Typeface.serif(28, relativeTo: .title)).foregroundStyle(Palette.ink)
            Text("Turn on Local Network for Frame Art in Settings. It only lets the app talk to your TV at home.")
                .font(Typeface.sans(16)).foregroundStyle(Palette.mute).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                step("Settings"); chevron; step("Frame Art"); chevron; step("Local Network")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Settings, then Frame Art, then turn on Local Network")
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: { Label("Open Settings", systemImage: "gear") }
                .buttonStyle(.primaryCapsule)
            Text("Come back here afterwards. Frame Art will look for your TV again on its own.")
                .font(Typeface.sans(13)).foregroundStyle(Palette.mute)
        }
    }
    private func step(_ s: String) -> some View {
        Text(s).font(Typeface.sans(13, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 6)
            .background(Palette.paper, in: Capsule()).overlay(Capsule().strokeBorder(Palette.line)).foregroundStyle(Palette.ink)
    }
    private var chevron: some View { Image(systemName: "chevron.right").font(.caption).foregroundStyle(Palette.mute) }
}

/// Floating capsule over the tab bar: "4 selected · Add to TV", or the send progress.
struct SelectionTray: View {
    @Environment(TVStore.self) private var tv
    @Environment(Selection.self) private var selection
    @Environment(Catalog.self) private var catalog
    @Environment(\.askToConnect) private var askToConnect

    var body: some View {
        if tv.progress.running || selection.count > 0 {
            HStack(spacing: 10) {
                if tv.progress.running {
                    SendProgressLine()
                } else {
                    Text("\(selection.count) selected").font(Typeface.serif(22, relativeTo: .title3)).foregroundStyle(Palette.nightInk)
                    Spacer(minLength: 8)
                    Button("Clear") { withAnimation { selection.clear() } }.buttonStyle(.darkCapsule)
                    if tv.isConnected {
                        Button("Add to TV") {
                            tv.add(selection.ids.compactMap { catalog.painting($0) }, catalog: catalog)
                        }.buttonStyle(.primaryCapsule)
                    } else {
                        Button("Connect") { askToConnect() }.buttonStyle(.primaryCapsule)
                    }
                }
            }
            .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 8)
            .background(Color(red: 0.08, green: 0.07, blue: 0.06).opacity(0.95), in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.nightLine))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
            .frame(maxWidth: 620)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .environment(\.colorScheme, .dark)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
