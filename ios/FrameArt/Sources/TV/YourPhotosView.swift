import PhotosUI
import SwiftUI

/// Send the person's own photos. Uses the system picker, so no photo-library permission is needed.
struct YourPhotosView: View {
    @Environment(TVStore.self) private var tv
    @Environment(\.askToConnect) private var askToConnect
    @State private var items: [PhotosPickerItem] = []
    @State private var fit: PhotoPrep.Fit = .fill
    @State private var preparing = false
    @State private var confirm: OwnPhoto?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Your photos").font(Typeface.serif(36, relativeTo: .largeTitle)).foregroundStyle(Palette.ink)
                Text("Put your own pictures on the Frame. They're resized to 4K on this device first.")
                    .font(Typeface.sans(16)).foregroundStyle(Palette.mute)

                HStack(spacing: 10) {
                    ForEach(PhotoPrep.Fit.allCases) { f in
                        Button { fit = f } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.title).font(Typeface.sans(15, weight: .semibold)).foregroundStyle(Palette.ink)
                                Text(f.detail).font(Typeface.sans(12)).foregroundStyle(Palette.mute)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(fit == f ? Palette.gold.opacity(0.12) : Palette.card, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(fit == f ? Palette.gold : Palette.line))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(fit == f ? .isSelected : [])
                    }
                }

                if tv.isConnected {
                    PhotosPicker(selection: $items, maxSelectionCount: 20, matching: .images) {
                        Label(preparing ? "Preparing…" : "Choose photos", systemImage: "photo.badge.plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.primaryCapsule)
                    .disabled(preparing || tv.progress.running)
                } else {
                    Button { askToConnect() } label: { Label("Connect your TV first", systemImage: "tv").frame(maxWidth: .infinity) }
                        .buttonStyle(.primaryCapsule)
                }
                if tv.progress.running { SendProgressLine(dark: false) }

                if !tv.ownPhotos.isEmpty {
                    SectionLabel(text: "On your TV", detail: "\(tv.ownPhotos.count)").padding(.top, 10)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 16) {
                        ForEach(tv.ownPhotos) { photo in
                            VStack(spacing: 8) {
                                AsyncImage(url: OwnThumbs.url(photo.contentID)) { img in img.resizable().scaledToFill() } placeholder: { Palette.wall }
                                    .aspectRatio(16 / 9, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .accessibilityLabel("Your photo, added \(photo.added.formatted(date: .abbreviated, time: .omitted))")
                                HStack(spacing: 6) {
                                    Button("Show") { Task { await tv.showOwn(photo) } }.buttonStyle(.primaryCapsule)
                                    Button("Remove") { confirm = photo }.buttonStyle(.secondaryCapsule)
                                }
                                .font(Typeface.sans(13))
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.paper)
        .navigationTitle("Your Photos")
        .toolbarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { TVPill() } }
        .onChange(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            Task { await send(picked) }
        }
        .confirmationDialog("Remove this photo from your TV?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button("Remove from TV", role: .destructive) { if let c = confirm { Task { await tv.removeOwn(c) } } }
        }
    }

    private func send(_ picked: [PhotosPickerItem]) async {
        preparing = true
        var jpegs: [Data] = []
        for item in picked {
            if let raw = try? await item.loadTransferable(type: Data.self) {
                let f = fit
                if let out = await Task.detached(priority: .userInitiated, operation: { PhotoPrep.prepare(raw, fit: f) }).value {
                    jpegs.append(out)
                }
            }
        }
        preparing = false
        items = []
        if jpegs.isEmpty { tv.show("Those photos couldn't be read.", error: true); return }
        await tv.sendOwn(jpegs, show: true)
    }
}
