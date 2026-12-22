import FrameKit
import Foundation
import Observation
import UIKit

/// A photo of the person's own that the app put on a TV.
struct OwnPhoto: Codable, Hashable, Identifiable, Sendable {
    var contentID: String
    var added: Date
    var id: String { contentID }
}

/// The TV connection, the send queue and everything remembered per TV.
@MainActor @Observable
final class TVStore {
    enum Phase: Equatable {
        case notSetUp              // never asked for Local Network
        case searching
        case choose([FoundTV])     // more than one Frame found
        case notFound
        case pairing(FoundTV)      // waiting for Allow on the TV
        case connected(FoundTV)
        case unreachable(FoundTV)  // saved TV isn't answering (off, or another Wi-Fi)
        case denied                // Local Network is off for the app
    }

    struct Progress: Equatable {
        var total = 0
        var done = 0
        var current = ""
        var failed: [String] = []
        var running = false
    }

    private(set) var phase: Phase = .notSetUp
    private(set) var progress = Progress()
    private(set) var pairingDeadline: Date?
    var toast: Toast?

    /// Default matte for new pictures: `style_colour` or `none`.
    var defaultMatte: String { didSet { defaults.set(defaultMatte, forKey: "tv.matte") } }

    private let defaults = UserDefaults.standard
    private let tokens = KeychainTokenStore()
    private var frame: FrameTV?
    private var cancelRequested = false
    private var queueTask: Task<Void, Never>?

    struct Toast: Equatable, Identifiable {
        let id = UUID()
        var text: String
        var isError = false
    }

    init() {
        defaultMatte = defaults.string(forKey: "tv.matte") ?? "none"
        if let tv = savedTV {
            phase = .unreachable(tv)
            frame = makeFrame(tv)
        } else if defaults.bool(forKey: "tv.askedPermission") {
            phase = .notFound
        }
    }

    // MARK: Remembered state

    var savedTV: FoundTV? {
        get { defaults.data(forKey: "tv.saved").flatMap { try? JSONDecoder().decode(FoundTV.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "tv.saved") }
    }

    var knownTVs: [FoundTV] {
        get { defaults.data(forKey: "tv.known").flatMap { try? JSONDecoder().decode([FoundTV].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "tv.known") }
    }

    var connectedTV: FoundTV? { if case .connected(let tv) = phase { tv } else { nil } }
    var isConnected: Bool { connectedTV != nil }

    /// art id -> content id on the current TV.
    private(set) var uploaded: [String: String] = [:]
    private(set) var ownPhotos: [OwnPhoto] = []
    private(set) var showingContentID: String?

    private func loadPerTV(_ ip: String) {
        uploaded = (defaults.dictionary(forKey: "tv.uploaded.\(ip)") as? [String: String]) ?? [:]
        ownPhotos = defaults.data(forKey: "tv.own.\(ip)").flatMap { try? JSONDecoder().decode([OwnPhoto].self, from: $0) } ?? []
    }

    private func savePerTV(_ ip: String) {
        defaults.set(uploaded, forKey: "tv.uploaded.\(ip)")
        defaults.set(try? JSONEncoder().encode(ownPhotos), forKey: "tv.own.\(ip)")
    }

    func isOnTV(_ p: Painting) -> Bool { uploaded[p.id] != nil }
    func isShowing(_ p: Painting) -> Bool { uploaded[p.id] != nil && uploaded[p.id] == showingContentID }

    // MARK: Finding and pairing

    /// Called after the soft prompt's Continue (the first time) and whenever the app comes back.
    func start() async {
        defaults.set(true, forKey: "tv.askedPermission")
        if let tv = savedTV {
            await reconnect(tv)
        } else {
            await search()
        }
    }

    func search() async {
        phase = .searching
        let access = await LocalNetworkAccess.check()
        if access == .denied {
            phase = .denied
            Telemetry.record(FrameError.localNetworkDenied)
            return
        }
        let found = await Discovery.discover(known: knownTVs.map(\.ip))
        if found.isEmpty {
            // A failed search right after a denial looks the same; check again before blaming the Wi-Fi.
            if await LocalNetworkAccess.check(timeout: 1.5) == .denied { phase = .denied; return }
            phase = .notFound
            Telemetry.record(FrameError.noFrameFound)
        } else if found.count == 1 {
            await pair(found[0])
        } else {
            phase = .choose(found)
        }
    }

    func connect(toAddress ip: String) async {
        let trimmed = ip.trimmingCharacters(in: .whitespaces)
        phase = .searching
        guard let tv = await Discovery.deviceInfo(trimmed) else {
            phase = .notFound
            show("No Frame answered at \(trimmed). Check the address and that the TV is on.", error: true)
            return
        }
        await pair(tv)
    }

    func pair(_ tv: FoundTV) async {
        phase = .pairing(tv)
        pairingDeadline = Date().addingTimeInterval(90)
        let f = makeFrame(tv)
        do {
            try await f.pair()
            frame = f
            savedTV = tv
            knownTVs = ([tv] + knownTVs.filter { $0.ip != tv.ip }).prefix(6).map { $0 }
            loadPerTV(tv.ip)
            phase = .connected(tv)
            Telemetry.setTV(model: tv.model, firmware: tv.firmware)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            await refreshShowing()
        } catch {
            pairingDeadline = nil
            Telemetry.record(error, step: "pair")
            phase = .notFound
            switch error as? FrameError {
            case .pairDenied?: show("The TV said no. Try again, and press Allow on the TV when it asks.", error: true)
            case .pairTimeout?: show("Nobody pressed Allow on the TV in time. Try again.", error: true)
            default: show("Couldn't connect to \(tv.name). Is it on and on this Wi‑Fi?", error: true)
            }
        }
        pairingDeadline = nil
    }

    private func reconnect(_ tv: FoundTV) async {
        if case .connected = phase { await refreshShowing(); return }
        let f = frame ?? makeFrame(tv)
        loadPerTV(tv.ip)
        if (try? await f.current()) != nil {
            frame = f
            phase = .connected(tv)
            Telemetry.setTV(model: tv.model, firmware: tv.firmware)
            await refreshShowing()
            return
        }
        if await LocalNetworkAccess.check(timeout: 1.5) == .denied { phase = .denied; return }
        // The TV may have a new address: look for one with the same name.
        let found = await Discovery.discover(known: knownTVs.map(\.ip))
        if let same = found.first(where: { $0.name == tv.name && $0.model == tv.model }) {
            await pair(same)
        } else {
            phase = .unreachable(tv)
        }
    }

    func forget() async {
        await frame?.disconnect()
        frame = nil
        savedTV = nil
        uploaded = [:]
        ownPhotos = []
        showingContentID = nil
        phase = .notFound
    }

    func refreshShowing() async {
        guard let frame else { return }
        showingContentID = try? await frame.current().contentID
    }

    private func makeFrame(_ tv: FoundTV) -> FrameTV {
        let f = FrameTV(host: tv.ip, clientName: "FrameArt", tokens: tokens)
        Task { await f.setLogger { Telemetry.log($0) } }
        return f
    }

    // MARK: Sending

    /// Shows one painting now, uploading it first if this TV doesn't have it yet.
    func showNow(_ p: Painting, catalog: Catalog, matte: String? = nil) {
        enqueue([p], catalog: catalog, matte: matte, showLast: true)
    }

    /// Adds paintings to the TV's My Photos without switching what's on screen.
    func add(_ ps: [Painting], catalog: Catalog) {
        enqueue(ps, catalog: catalog, matte: nil, showLast: false)
    }

    func cancel() { cancelRequested = true }

    private func enqueue(_ ps: [Painting], catalog: Catalog, matte: String?, showLast: Bool) {
        guard let frame, let tv = connectedTV else {
            show("Connect your Frame first.", error: true)
            return
        }
        guard !progress.running else { show("Still sending. Wait a moment, or press Stop.", error: true); return }
        cancelRequested = false
        progress = Progress(total: ps.count, done: 0, current: ps.first?.title ?? "", failed: [], running: true)
        Telemetry.setContext("queue_length", String(ps.count))
        let m = matte ?? defaultMatte
        queueTask = Task {
            let bg = UIApplication.shared.beginBackgroundTask(withName: "Send to TV")
            defer { UIApplication.shared.endBackgroundTask(bg) }
            var lastID: String?
            for p in ps {
                if cancelRequested { break }
                progress.current = p.title
                do {
                    lastID = try await ensureOnTV(p, frame: frame, catalog: catalog, matte: m)
                } catch {
                    progress.failed.append(p.title)
                    Telemetry.record(error, kind: (error as? FrameError)?.kind ?? "image_download_failed", step: "send")
                }
                progress.done += 1
            }
            savePerTV(tv.ip)
            if showLast, let lastID, !cancelRequested {
                progress.current = "Showing on your TV"
                do {
                    let now = try await frame.show(lastID)
                    showingContentID = now.contentID
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    show("On your TV now")
                } catch {
                    // The picture may have been deleted on the TV: upload it again once.
                    if let p = ps.last, let fresh = try? await reupload(p, frame: frame, catalog: catalog, matte: m),
                       let now = try? await frame.show(fresh) {
                        showingContentID = now.contentID
                        show("On your TV now")
                    } else {
                        Telemetry.record(error, step: "show")
                        UINotificationFeedbackGenerator().notificationOccurred(.error)
                        show("The TV didn't switch pictures. Is it in Art Mode?", error: true)
                    }
                }
            } else if !showLast {
                let ok = progress.done - progress.failed.count
                show(cancelRequested ? "Stopped. \(ok) added." : (progress.failed.isEmpty ? "\(ok) added to your TV" : "\(ok) added, \(progress.failed.count) didn't make it"),
                     error: !progress.failed.isEmpty)
            }
            savePerTV(tv.ip)
            progress.running = false
        }
    }

    private func ensureOnTV(_ p: Painting, frame: FrameTV, catalog: Catalog, matte: String) async throws -> String {
        if let id = uploaded[p.id] { return id }
        return try await reupload(p, frame: frame, catalog: catalog, matte: matte)
    }

    private func reupload(_ p: Painting, frame: FrameTV, catalog: Catalog, matte: String) async throws -> String {
        let data = try await ImageStore.shared.fullImage(id: p.id, from: catalog.imageSources(p))
        let id = try await frame.upload(jpeg: data, matte: matte)
        uploaded[p.id] = id
        return id
    }

    func changeMatte(of p: Painting, to matte: String) async {
        guard let frame, let id = uploaded[p.id] else { return }
        do {
            let visible = try await frame.changeMatte(id, to: matte)
            show(visible ? "Matte changed on your TV" : "Matte saved")
        } catch {
            Telemetry.record(error, kind: "matte_failed")
            show("Couldn't change the matte.", error: true)
        }
    }

    func setSlideshow(minutes: Int, shuffle: Bool) async {
        guard let frame else { return }
        do {
            try await frame.setSlideshow(minutes: minutes, shuffle: shuffle)
            show(minutes == 0 ? "Slideshow off" : "Slideshow on")
        } catch {
            Telemetry.record(error, step: "slideshow")
            show("The TV didn't accept the slideshow setting.", error: true)
        }
    }

    /// Removes pictures from the TV. Only for pictures this app put there, and only after the person confirms.
    func remove(_ p: Painting) async {
        guard let frame, let id = uploaded[p.id], let tv = connectedTV else { return }
        do {
            try await frame.delete([id])
            uploaded[p.id] = nil
            savePerTV(tv.ip)
            show("Removed from your TV")
        } catch {
            Telemetry.record(error, step: "remove")
            show("Couldn't remove it.", error: true)
        }
    }

    // MARK: Own photos

    func sendOwn(_ jpegs: [Data], show showLast: Bool) async {
        guard let frame, let tv = connectedTV else { show("Connect your Frame first.", error: true); return }
        progress = Progress(total: jpegs.count, done: 0, current: "Your photo", failed: [], running: true)
        var last: String?
        for d in jpegs {
            do {
                let id = try await frame.upload(jpeg: d, matte: defaultMatte)
                ownPhotos.insert(OwnPhoto(contentID: id, added: Date()), at: 0)
                OwnThumbs.save(d, for: id)
                last = id
            } catch {
                progress.failed.append("Photo")
                Telemetry.record(error, step: "own_upload")
            }
            progress.done += 1
        }
        savePerTV(tv.ip)
        if showLast, let last, let now = try? await frame.show(last) { showingContentID = now.contentID }
        progress.running = false
        show(progress.failed.isEmpty ? (showLast ? "On your TV now" : "Added to your TV") : "Some photos didn't make it", error: !progress.failed.isEmpty)
    }

    func showOwn(_ photo: OwnPhoto) async {
        guard let frame else { return }
        do { showingContentID = try await frame.show(photo.contentID).contentID; show("On your TV now") } catch {
            Telemetry.record(error, step: "own_show")
            show("The TV didn't switch pictures.", error: true)
        }
    }

    func removeOwn(_ photo: OwnPhoto) async {
        guard let frame, let tv = connectedTV else { return }
        do {
            try await frame.delete([photo.contentID])
            ownPhotos.removeAll { $0.contentID == photo.contentID }
            OwnThumbs.remove(photo.contentID)
            savePerTV(tv.ip)
            show("Removed from your TV")
        } catch {
            Telemetry.record(error, step: "own_remove")
            show("Couldn't remove it.", error: true)
        }
    }

    func show(_ text: String, error: Bool = false) { toast = Toast(text: text, isError: error) }
}

/// Small previews of the person's own photos, so the grid can show what's on the TV.
enum OwnThumbs {
    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("own")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func url(_ id: String) -> URL { dir.appendingPathComponent("\(id).jpg") }
    static func save(_ jpeg: Data, for id: String) {
        guard let img = UIImage(data: jpeg) else { return }
        let size = CGSize(width: 480, height: 270)
        let thumb = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.8) { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        try? thumb.write(to: url(id))
    }
    static func remove(_ id: String) { try? FileManager.default.removeItem(at: url(id)) }
}
