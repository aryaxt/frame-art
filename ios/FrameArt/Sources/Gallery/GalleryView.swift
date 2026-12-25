import SwiftUI

enum Filter: Hashable {
    case all, category(Int), new, selected, onTV
}

struct GalleryView: View {
    @Environment(Catalog.self) private var catalog
    @Environment(TVStore.self) private var tv
    @Environment(Selection.self) private var selection
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var viewer: ViewerContext?
    @State private var choosingType = false
    @Namespace private var zoom

    private var visible: [Painting] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return catalog.paintings.filter { p in
            switch filter {
            case .all: true
            case .category(let c): p.c == c
            case .new: catalog.newIDs.contains(p.id)
            case .selected: selection.contains(p)
            case .onTV: tv.isOnTV(p)
            }
        }.filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
    }

    /// Sections by category when showing everything; one flat grid otherwise.
    private var sections: [(title: String, items: [Painting])] {
        let v = visible
        if filter == .all, query.isEmpty {
            return catalog.categories.enumerated().compactMap { i, name in
                let items = v.filter { $0.c == i }
                return items.isEmpty ? nil : (name, items)
            }
        }
        return [(title(for: filter), v)]
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Hero(painting: heroPainting)
                    TypeTiles(filter: filter) { filter = $0 }
                        .padding(.horizontal, 20)
                        .padding(.top, 18)
                        .padding(.bottom, 8)
                    // Only the results are lazy: a scroll target inside the lazy stack is gone once it's off screen.
                    Color.clear.frame(height: 0).id(Self.resultsID)
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        Section { results } header: { currentType }
                    }
                }
            }
            .sheet(isPresented: $choosingType) {
                TypeSheet(filter: filter) {
                    filter = $0
                    choosingType = false
                    // Start at the top of the new list, not halfway down it.
                    scroll.scrollTo(Self.resultsID, anchor: .top)
                }
            }
        }
        .background(Palette.paper)
        .scrollDismissesKeyboard(.immediately)
        .searchable(text: $query, prompt: "Search artist or title")
        .navigationTitle("Frame Art")
        .toolbarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { TVPill() } }
        .refreshable { await catalog.refresh(); await tv.refreshShowing() }
        .safeAreaInset(edge: .bottom) { SelectionTray() }
        .fullScreenCover(item: $viewer) { ctx in
            ViewerView(paintings: ctx.list, startID: ctx.start)
                .navigationTransition(.zoom(sourceID: ctx.start, in: zoom))
        }
    }

    private var heroPainting: Painting? {
        catalog.paintings.first { $0.id == "0010" } ?? catalog.paintings.first
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: hSize == .compact ? 300 : 260), spacing: 22, alignment: .top)]
    }

    private static let resultsID = "results"

    @ViewBuilder private var results: some View {
        if let err = catalog.lastError, catalog.paintings.isEmpty {
            Text(err).font(Typeface.sans(15)).foregroundStyle(Palette.mute).padding(24)
        }
        ForEach(sections, id: \.title) { section in
            SectionLabel(text: section.title, detail: "\(section.items.count)")
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 12)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 26) {
                ForEach(section.items) { p in
                    PaintingCard(painting: p, namespace: zoom) {
                        viewer = ViewerContext(list: section.items, start: p.id)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
        if visible.isEmpty, !catalog.paintings.isEmpty {
            ContentUnavailableView(emptyTitle, systemImage: "photo.artframe", description: Text(emptyDetail))
                .padding(.top, 40)
        }
        Color.clear.frame(height: selection.count > 0 || tv.progress.running ? 110 : 30)
    }

    /// Stays at the top while scrolling: says which type is showing and opens the tiles to switch.
    private var currentType: some View {
        let count = Text("\(visible.count) shown").font(Typeface.sans(14)).foregroundStyle(Palette.mute)
        // With large text the count moves under the button, so the type's name isn't cut short.
        return ViewThatFits(in: .horizontal) {
            HStack { typeButton; Spacer(); count }
            VStack(alignment: .leading, spacing: 6) { typeButton; count }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Palette.paper)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
    }

    private var typeButton: some View {
        Button { choosingType = true } label: {
            HStack(spacing: 9) {
                Image(systemName: "square.grid.2x2")
                Text(filter == .all ? "All" : title(for: filter)).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
            }
            .font(Typeface.sans(15, weight: .semibold))
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .foregroundStyle(Palette.paper)
            .background(Palette.ink, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Choose a type of art")
    }

    private func title(for f: Filter) -> String {
        switch f {
        case .all: query.isEmpty ? "All" : "Results"
        case .category(let c): catalog.categories.indices.contains(c) ? catalog.categories[c] : ""
        case .new: "New"
        case .selected: "Selected"
        case .onTV: "On my TV"
        }
    }

    private var emptyTitle: String { filter == .selected ? "Nothing selected yet" : (filter == .onTV ? "Nothing on your TV yet" : "No matches") }
    private var emptyDetail: String {
        filter == .selected ? "Press + on pictures you like, then send them all at once." : (filter == .onTV ? "Pictures you send show up here." : "Try another artist or title.")
    }
}

struct ViewerContext: Identifiable {
    let list: [Painting]
    let start: String
    var id: String { start }
}

/// The painting at the top, with its caption in italic serif, like the gallery's hero.
struct Hero: View {
    let painting: Painting?
    @Environment(Catalog.self) private var catalog
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        Color.clear
            .aspectRatio(hSize == .compact ? 4 / 3 : 21 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                if let painting {
                    ArtImage(painting: painting, url: catalog.thumbURL(painting))
                } else {
                    Palette.wall
                }
            }
            .overlay { LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Frame Art")
                        .font(Typeface.serif(hSize == .compact ? 44 : 64, relativeTo: .largeTitle))
                        .foregroundStyle(Palette.nightInk)
                    Text("Public-domain masterpieces and original AI art in 4K for your Samsung Frame.")
                        .font(Typeface.sans(16))
                        .foregroundStyle(Color(red: 0.89, green: 0.85, blue: 0.80))
                        .fixedSize(horizontal: false, vertical: true)
                    if let painting {
                        Text("\(painting.title), \(painting.artist)")
                            .font(Typeface.serifItalic(15))
                            .foregroundStyle(Palette.nightMute)
                            .lineLimit(1)
                            .padding(.top, 4)
                    }
                }
                .padding(20)
            }
            .clipped()
        .accessibilityElement(children: .combine)
    }
}
