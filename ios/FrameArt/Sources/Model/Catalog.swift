import Foundation
import Observation

/// One painting in the collection.
struct Painting: Identifiable, Hashable, Codable, Sendable {
    let id: String       // "0001", never reused
    let a: String        // artist
    let t: String        // title
    let c: Int           // category index
    var artist: String { a }
    var title: String { t }
}

/// The catalog file published by tools/publish_catalog.py to Firebase Storage.
struct CatalogFile: Codable, Sendable {
    var version: Int
    var updated: String?
    var count: Int
    var base: String
    var paths: Paths
    var categories: [String]
    var covers: [String?]?   // the picture on each category's tile
    var art: [Painting]

    struct Paths: Codable, Sendable { var image: String; var thumb: String }

    func url(_ template: String, id: String) -> URL? {
        let path = template.replacingOccurrences(of: "{id}", with: id)
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) else { return nil }
        return URL(string: base + encoded + "?alt=media")
    }
}

struct ArtType: Identifiable {
    let index: Int
    let name: String
    let count: Int
    let cover: Painting
    var id: Int { index }
}

/// Loads the collection from the internet at launch (so new paintings appear without an app update),
/// keeps the last good copy on disk, and falls back to the copy inside the app when offline.
@MainActor @Observable
final class Catalog {
    static let remote = URL(string: "https://firebasestorage.googleapis.com/v0/b/frame-art-app.firebasestorage.app/o/catalog%2Fcatalog.json?alt=media")!

    private(set) var file: CatalogFile?
    private(set) var paintings: [Painting] = []
    private(set) var loading = false
    private(set) var lastError: String?
    /// Ids added since the version this device saw before; shown under "New" for 14 days.
    private(set) var newIDs: Set<String> = []

    var categories: [String] { file?.categories ?? [] }

    /// The categories that have works, for the type tiles. The picture is the catalog's cover, or the first work.
    var types: [ArtType] {
        let groups = Dictionary(grouping: paintings, by: \.c)
        return categories.enumerated().compactMap { i, name in
            guard let items = groups[i], let first = items.first else { return nil }
            let id = file?.covers.flatMap { $0.indices.contains(i) ? $0[i] : nil }
            return ArtType(index: i, name: name, count: items.count, cover: items.first { $0.id == id } ?? first)
        }
    }

    private let cacheURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("catalog.json")

    init() {
        if let f = Self.read(cacheURL) ?? Self.read(Bundle.main.url(forResource: "catalog", withExtension: "json")) {
            apply(f, persist: false)
        }
    }

    func refresh() async {
        loading = true
        defer { loading = false }
        do {
            var req = URLRequest(url: Self.remote, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 20)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let f = try JSONDecoder().decode(CatalogFile.self, from: data)
            if f.version != file?.version || paintings.isEmpty {
                apply(f, persist: true)
                try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: cacheURL, options: .atomic)
            }
            lastError = nil
        } catch {
            lastError = "Couldn't refresh the collection. Showing the saved copy."
            Telemetry.record(error, kind: "catalog_fetch_failed")
        }
    }

    func painting(_ id: String) -> Painting? { paintings.first { $0.id == id } }
    /// Full 4K images come from the GitHub release, which costs nothing per download.
    static let fullImages = URL(string: "https://github.com/aryaxt/frame-art/releases/download/images-v1/")!
    func imageURL(_ p: Painting) -> URL? { Self.fullImages.appendingPathComponent("\(p.id).jpg") }
    /// Where to get the full image, in order: GitHub, then the copy on Firebase if GitHub doesn't have it.
    func imageSources(_ p: Painting) -> [URL] {
        [imageURL(p), file?.url(file?.paths.image ?? "images/{id}.jpg", id: p.id)].compactMap { $0 }
    }
    func thumbURL(_ p: Painting) -> URL? { file?.url(file?.paths.thumb ?? "thumbs/{id}.jpg", id: p.id) }

    private func apply(_ f: CatalogFile, persist: Bool) {
        let defaults = UserDefaults.standard
        let seen = Set(defaults.stringArray(forKey: "catalog.seenIDs") ?? [])
        let now = Set(f.art.map(\.id))
        if persist, !seen.isEmpty {
            let added = now.subtracting(seen)
            if !added.isEmpty {
                defaults.set(Array(added), forKey: "catalog.newIDs")
                defaults.set(Date().timeIntervalSince1970, forKey: "catalog.newSince")
            }
        }
        if persist || seen.isEmpty { defaults.set(Array(now), forKey: "catalog.seenIDs") }
        let since = defaults.double(forKey: "catalog.newSince")
        if since > 0, Date().timeIntervalSince1970 - since < 14 * 86400 {
            newIDs = Set(defaults.stringArray(forKey: "catalog.newIDs") ?? []).intersection(now)
        } else {
            newIDs = []
        }
        file = f
        paintings = f.art
    }

    private static func read(_ url: URL?) -> CatalogFile? {
        guard let url, let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CatalogFile.self, from: d)
    }
}
