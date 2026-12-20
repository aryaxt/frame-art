import SwiftUI

/// A 16:9 print on the wall: soft shadow, 3 pt corners, serif title, artist below.
struct PaintingCard: View {
    let painting: Painting
    let namespace: Namespace.ID
    let open: () -> Void
    @Environment(Catalog.self) private var catalog
    @Environment(TVStore.self) private var tv
    @Environment(Selection.self) private var selection

    var body: some View {
        let picked = selection.contains(painting)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                ArtImage(painting: painting, url: catalog.thumbURL(painting))
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 10)
                    .overlay(RoundedRectangle(cornerRadius: 3).inset(by: -5).strokeBorder(Palette.gold, lineWidth: picked ? 3 : 0))
                    .matchedTransitionSource(id: painting.id, in: namespace)
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topLeading) { tick(picked) }
            .overlay(alignment: .topTrailing) { badge }
            .contextMenu {
                Button { tv.showNow(painting, catalog: catalog) } label: { Label("Show on TV", systemImage: "tv") }
                    .disabled(!tv.isConnected)
                Button { selection.toggle(painting) } label: { Label(picked ? "Unselect" : "Select", systemImage: picked ? "star.slash" : "star") }
                if let url = catalog.imageURL(painting) {
                    ShareLink(item: url, subject: Text(painting.title)) { Label("Share", systemImage: "square.and.arrow.up") }
                }
            } preview: {
                ArtImage(painting: painting, url: catalog.thumbURL(painting)).frame(width: 400, height: 225)
            }

            Text(painting.title)
                .font(Typeface.serif(19, relativeTo: .headline))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .padding(.top, 10)
            Text(painting.artist)
                .font(Typeface.sans(13, relativeTo: .subheadline))
                .foregroundStyle(Palette.mute)
                .padding(.top, 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(painting.title), by \(painting.artist)")
        .accessibilityValue([picked ? "selected" : nil, tv.isShowing(painting) ? "on screen" : (tv.isOnTV(painting) ? "on your TV" : nil)].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .accessibilityAction(named: picked ? "Unselect" : "Select") { selection.toggle(painting) }
        .accessibilityAction(named: "Show on TV") { tv.showNow(painting, catalog: catalog) }
    }

    private func tick(_ picked: Bool) -> some View {
        Button { withAnimation(.snappy) { selection.toggle(painting) } } label: {
            Image(systemName: picked ? "checkmark" : "plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(picked ? Palette.onGold : .white)
                .frame(width: 36, height: 36)
                .background(picked ? Palette.brightGold : Color.black.opacity(0.4), in: Circle())
                .overlay(Circle().strokeBorder(picked ? Palette.brightGold : .white, lineWidth: 2))
                .frame(width: 48, height: 48)   // 44 pt+ tap target
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(2)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var badge: some View {
        if tv.isShowing(painting) {
            Label("On screen", systemImage: "circle.fill").labelStyle(BadgeLabel(color: Palette.connected))
        } else if tv.isOnTV(painting) {
            Label("On TV", systemImage: "checkmark").labelStyle(BadgeLabel(color: Color(red: 0.62, green: 0.88, blue: 0.62)))
        }
    }
}

struct BadgeLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 7))
            configuration.title.font(Typeface.sans(12, relativeTo: .caption, weight: .medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Color(red: 0.08, green: 0.07, blue: 0.06).opacity(0.85), in: Capsule())
        .padding(10)
    }
}
