import SwiftUI

/// Full-bleed painting on a dark wall. Swipe sideways between paintings, pinch to zoom, swipe down to close.
/// Compact width: controls under the painting. Regular width (iPad, iPhone Duo open): controls in a column beside it.
struct ViewerView: View {
    let paintings: [Painting]
    @State var currentID: String
    @Environment(Catalog.self) private var catalog
    @Environment(TVStore.self) private var tv
    @Environment(Selection.self) private var selection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.askToConnect) private var askToConnect
    @State private var matte = MatteChoice(UserDefaults.standard.string(forKey: "tv.matte") ?? "none")
    @State private var drag: CGFloat = 0
    @State private var confirmRemove = false

    init(paintings: [Painting], startID: String) {
        self.paintings = paintings
        _currentID = State(initialValue: startID)
    }

    private var current: Painting? { paintings.first { $0.id == currentID } }

    var body: some View {
        ZStack {
            Palette.night.ignoresSafeArea()
            GeometryReader { geo in
                // A side column only when there's width to spare (iPad landscape, iPhone Duo open).
                // Upright iPads keep the painting full width with controls underneath.
                if hSize == .regular && geo.size.width > geo.size.height * 1.1 {
                    HStack(spacing: 0) {
                        pager
                        controls(side: true)
                            .frame(width: 340)
                            .padding(.horizontal, 24).padding(.top, 76).padding(.bottom, 24)
                            .background(Color.white.opacity(0.03))
                    }
                } else {
                    VStack(spacing: 0) {
                        pager
                        controls(side: false)
                            .frame(maxWidth: 640, alignment: .leading)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 20).padding(.bottom, hSize == .regular ? 32 : 12)
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.nightInk)
                    .frame(width: 44, height: 44)
                    .background(Color(red: 0.08, green: 0.07, blue: 0.06).opacity(0.7), in: Circle())
                    .overlay(Circle().strokeBorder(Palette.nightLine))
            }
            .padding(16)
            .accessibilityLabel("Close")
        }
        .offset(y: max(0, drag))
        .opacity(1 - min(0.5, max(0, drag) / 600))
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .confirmationDialog("Remove this painting from your TV?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove from TV", role: .destructive) { if let p = current { Task { await tv.remove(p) } } }
        } message: { Text("It will no longer be in My Photos on the TV. You can send it again anytime.") }
    }

    private var pager: some View {
        TabView(selection: $currentID) {
            ForEach(paintings) { p in
                ZoomableArt(painting: p, matte: matte)
                    .tag(p.id)
                    .padding(.horizontal, hSize == .regular ? 32 : 0)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .simultaneousGesture(DragGesture(minimumDistance: 30).onChanged { v in
            if abs(v.translation.height) > abs(v.translation.width) { drag = v.translation.height }
        }.onEnded { v in
            if v.translation.height > 140 { dismiss() } else { withAnimation(.spring) { drag = 0 } }
        })
    }

    private func controls(side sideColumn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let p = current {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.title).font(Typeface.serif(26, relativeTo: .title2)).foregroundStyle(Palette.nightInk).lineLimit(2)
                    Text(p.artist).font(Typeface.sans(14)).foregroundStyle(Palette.nightMute)
                }
                .accessibilityElement(children: .combine)
                MatteControls(matte: $matte)
                    .onChange(of: matte) { _, m in
                        if tv.isOnTV(p) { Task { await tv.changeMatte(of: p, to: m.id) } }
                    }
                buttons(p)
                if tv.progress.running { SendProgressLine() }
            }
            if sideColumn { Spacer() }
        }
    }

    @ViewBuilder private func buttons(_ p: Painting) -> some View {
        let picked = selection.contains(p)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttonRow(p, picked: picked) }
            VStack(alignment: .leading, spacing: 10) { buttonRow(p, picked: picked) }
        }
    }

    @ViewBuilder private func buttonRow(_ p: Painting, picked: Bool) -> some View {
        Button { selection.toggle(p) } label: { Label(picked ? "Selected" : "Select", systemImage: picked ? "star.fill" : "star") }
            .buttonStyle(.darkCapsule)
            .foregroundStyle(picked ? Palette.brightGold : Palette.nightInk)
        if tv.isConnected {
            Button {
                tv.defaultMatte = matte.id
                tv.showNow(p, catalog: catalog, matte: matte.id)
            } label: { Label(tv.isShowing(p) ? "On your TV" : "Show on TV", systemImage: "tv") }
                .buttonStyle(.primaryCapsule)
                .disabled(tv.progress.running || tv.isShowing(p))
            if tv.isOnTV(p) {
                Button("Remove from TV") { confirmRemove = true }.buttonStyle(.darkCapsule)
            }
        } else {
            Button { askToConnect() } label: { Label("Connect your TV", systemImage: "tv") }.buttonStyle(.primaryCapsule)
        }
    }
}

/// One painting, pinch to zoom up to 4×, double-tap to toggle.
struct ZoomableArt: View {
    let painting: Painting
    let matte: MatteChoice
    @Environment(Catalog.self) private var catalog
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        MattedArt(matte: matte) {
            ArtImage(painting: painting, url: catalog.thumbURL(painting))
                .aspectRatio(16 / 9, contentMode: .fit)
        }
        .shadow(color: .black, radius: 30, y: 20)
        .scaleEffect(scale * pinch)
        .gesture(MagnifyGesture().updating($pinch) { v, s, _ in s = v.magnification }.onEnded { v in
            withAnimation(.spring) { scale = min(4, max(1, scale * v.magnification)) }
        })
        .onTapGesture(count: 2) { withAnimation(.spring) { scale = scale > 1 ? 1 : 2.5 } }
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("\(painting.title), by \(painting.artist)")
        .accessibilityAddTraits(.isImage)
    }
}

/// The gold progress line shown while sending.
struct SendProgressLine: View {
    @Environment(TVStore.self) private var tv
    var dark = true
    var body: some View {
        let p = tv.progress
        HStack(spacing: 12) {
            Text(p.total > 1 ? "\(p.current) · \(p.done + 1) of \(p.total)" : p.current)
                .font(Typeface.sans(13)).foregroundStyle(dark ? Palette.nightMute : Palette.mute).lineLimit(1)
            ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
                .tint(Palette.brightGold)
            Button("Stop") { tv.cancel() }.font(Typeface.sans(13, weight: .medium)).foregroundStyle(dark ? Palette.nightInk : Palette.ink)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sending \(p.done + 1) of \(p.total)")
    }
}
