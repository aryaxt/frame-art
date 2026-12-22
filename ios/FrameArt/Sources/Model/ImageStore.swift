import SwiftUI
import UIKit

/// Thumbnails (memory + disk) and full 4K images (disk, 1 GB limit, oldest first).
actor ImageStore {
    static let shared = ImageStore()

    private let memory = NSCache<NSString, UIImage>()
    private let thumbsDir: URL
    private let fullDir: URL
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let fullLimit: Int64 = 1_000_000_000

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        thumbsDir = caches.appendingPathComponent("thumbs")
        fullDir = caches.appendingPathComponent("full")
        try? FileManager.default.createDirectory(at: thumbsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: fullDir, withIntermediateDirectories: true)
        memory.countLimit = 300
    }

    func thumbnail(id: String, url: URL?) async -> UIImage? {
        if let m = memory.object(forKey: id as NSString) { return m }
        if let t = inflight[id] { return await t.value }
        let file = thumbsDir.appendingPathComponent("\(id).jpg")
        let task = Task<UIImage?, Never> {
            if let d = try? Data(contentsOf: file), let img = UIImage(data: d) { return await img.byPreparingForDisplay() ?? img }
            guard let url else { return nil }
            for attempt in 0..<3 {
                if attempt > 0 { try? await Task.sleep(for: .seconds(Double(attempt))) }
                guard let (d, r) = try? await URLSession.shared.data(from: url),
                      (r as? HTTPURLResponse)?.statusCode == 200, let img = UIImage(data: d) else { continue }
                try? d.write(to: file, options: .atomic)
                return await img.byPreparingForDisplay() ?? img
            }
            return nil
        }
        inflight[id] = task
        let img = await task.value
        inflight[id] = nil
        if let img { memory.setObject(img, forKey: id as NSString) }
        return img
    }

    /// The full 3840×2160 JPEG, downloaded once from the first source that has it.
    func fullImage(id: String, from sources: [URL]) async throws -> Data {
        let file = fullDir.appendingPathComponent("\(id).jpg")
        if let d = try? Data(contentsOf: file) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return d
        }
        var failure: Error = URLError(.badURL)
        for url in sources {
            do {
                let d = try await Self.download4K(url)
                try? d.write(to: file, options: .atomic)
                trimFullCache()
                return d
            } catch {
                try Task.checkCancellation()
                failure = error
            }
        }
        throw failure
    }

    /// Checked to be a real JPEG of the right size.
    private static func download4K(_ url: URL) async throws -> Data {
        let (d, r) = try await URLSession.shared.data(from: url)
        guard (r as? HTTPURLResponse)?.statusCode == 200, d.starts(with: [0xFF, 0xD8]),
              let img = UIImage(data: d), img.size.width * img.scale == 3840, img.size.height * img.scale == 2160
        else { throw URLError(.cannotDecodeContentData) }
        return d
    }

    private func trimFullCache() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: fullDir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        var items = files.compactMap { u -> (URL, Int64, Date)? in
            guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (u, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
        }
        var total = items.reduce(0) { $0 + $1.1 }
        items.sort { $0.2 < $1.2 }
        for (u, size, _) in items where total > fullLimit {
            try? fm.removeItem(at: u)
            total -= size
        }
    }
}

/// A painting preview that fades in when loaded, on a "wall" placeholder.
struct ArtImage: View {
    let painting: Painting
    let url: URL?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Palette.wall
            if let image {
                Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
            }
        }
        .clipped()
        .task(id: painting.id) {
            let img = await ImageStore.shared.thumbnail(id: painting.id, url: url)
            withAnimation(.easeOut(duration: 0.25)) { image = img }
        }
        .accessibilityHidden(true)
    }
}
