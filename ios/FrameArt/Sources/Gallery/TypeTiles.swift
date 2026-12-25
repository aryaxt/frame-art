import SwiftUI

/// Picture tiles for switching between types of art. They come from the catalog, so a new category needs no app update.
struct TypeTiles: View {
    let filter: Filter
    let choose: (Filter) -> Void
    @Environment(Catalog.self) private var catalog
    @Environment(TVStore.self) private var tv
    @Environment(Selection.self) private var selection
    /// Room for the longest word in a name ("Masterpieces"), so larger text gets fewer, wider tiles instead of broken words.
    @ScaledMetric(relativeTo: .footnote) private var wordWidth: CGFloat = 88

    var body: some View {
        let types = catalog.types
        let width = max(100, wordWidth)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: max(200, width)), spacing: 12, alignment: .top)], alignment: .leading, spacing: 16) {
            tile("All", catalog.paintings.count, .all) { mosaic(types.prefix(4).map(\.cover)) }
            if let new = catalog.paintings.first(where: { catalog.newIDs.contains($0.id) }) {
                tile("New", catalog.newIDs.count, .new) { picture(new) }
            }
            ForEach(types) { t in
                tile(t.name, t.count, .category(t.index)) { picture(t.cover) }
            }
            tile("Selected", selection.count, .selected) { symbol("star") }
            if tv.isConnected {
                tile("On my TV", catalog.paintings.filter { tv.isOnTV($0) }.count, .onTV) { symbol("tv") }
            }
        }
    }

    private func tile(_ name: String, _ count: Int, _ value: Filter, @ViewBuilder picture: () -> some View) -> some View {
        let on = filter == value
        return Button { choose(value) } label: {
            VStack(alignment: .leading, spacing: 9) {
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { picture() }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 7).inset(by: -5).strokeBorder(Palette.gold, lineWidth: on ? 3 : 0))
                (Text(name).font(Typeface.sans(13, relativeTo: .footnote, weight: on ? .semibold : .medium)).foregroundStyle(Palette.ink)
                    + Text(count > 0 ? " \(count)" : "").font(Typeface.sans(13, relativeTo: .footnote)).foregroundStyle(Palette.mute))
                    .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(count > 0 ? "\(count) pictures" : "")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose(value) }
    }

    private func picture(_ p: Painting) -> some View {
        ArtImage(painting: p, url: catalog.thumbURL(p))
    }

    private func mosaic(_ covers: [Painting]) -> some View {
        Grid(horizontalSpacing: 2, verticalSpacing: 2) {
            ForEach(0..<2, id: \.self) { row in
                GridRow {
                    ForEach(0..<2, id: \.self) { col in
                        let i = row * 2 + col
                        Color.clear.overlay { if covers.indices.contains(i) { picture(covers[i]) } }.clipped()
                    }
                }
            }
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 22))
            .foregroundStyle(Palette.gold)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.card)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.line))
    }
}

/// The same tiles in a sheet, opened from the button that stays on screen while scrolling.
struct TypeSheet: View {
    let filter: Filter
    let choose: (Filter) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Browse by type").font(Typeface.serif(28)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                TypeTiles(filter: filter, choose: choose)
            }
            .padding(20)
            .padding(.top, 8)
        }
        .background(Palette.paper)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
