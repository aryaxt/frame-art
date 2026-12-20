import Foundation

/// What the TV says is on screen.
public struct CurrentArt: Sendable, Equatable {
    public var contentID: String
    public var categoryID: String?
    public var matteID: String?
}

/// One Frame TV. Calls are serialised, because the TV handles one art request at a time
/// (frameart/tv.py uses a lock for the same reason). A failed call reconnects and retries once.
public actor FrameTV {
    public nonisolated let host: String
    public nonisolated let clientName: String
    private let tokens: TokenStore
    private let makeTransport: @Sendable () -> ArtTransport
    private let d2d: D2DSender
    private let gate = AsyncGate()
    private var transport: ArtTransport?
    private var cachedAPIVersion: String?
    private var logger: (@Sendable (String) -> Void)?

    /// How long to wait for the user to press Allow on the TV.
    public var pairTimeout: TimeInterval = 90
    public var requestTimeout: TimeInterval = 30
    public var uploadTimeout: TimeInterval = 120

    public init(host: String, clientName: String = "FrameArt", tokens: TokenStore,
                transport: @escaping @Sendable () -> ArtTransport = { URLSessionArtTransport() },
                d2d: D2DSender = NWD2DSender()) {
        self.host = host
        self.clientName = clientName
        self.tokens = tokens
        self.makeTransport = transport
        self.d2d = d2d
    }

    /// Breadcrumbs for logs and Crashlytics. Never receives tokens or image bytes.
    public func setLogger(_ f: (@Sendable (String) -> Void)?) { logger = f }
    public func setTimeouts(pair: TimeInterval? = nil, request: TimeInterval? = nil, upload: TimeInterval? = nil) {
        if let pair { pairTimeout = pair }
        if let request { requestTimeout = request }
        if let upload { uploadTimeout = upload }
    }
    private func log(_ s: String) { logger?(s) }

    // MARK: Public calls

    /// Connects, which makes a new TV show its Allow prompt. Returns once the TV accepts.
    public func pair() async throws {
        try await serial { _ = try await self.connected() }
    }

    public func apiVersion() async throws -> String {
        try await serial { try await self.fetchAPIVersion() }
    }

    public func current() async throws -> CurrentArt {
        try await serial { try await self.fetchCurrent() }
    }

    /// Content ids in My Photos.
    public func myPhotos() async throws -> [String] {
        try await serial {
            let p = try await self.call("get_content_list", ["category": .string(ArtProtocol.myPhotos)])
            guard let raw = p["content_list"]?.string, let list = try JSONValue.parse(raw).array else {
                throw FrameError.badResponse("content_list")
            }
            return list.filter { $0["category_id"]?.string == ArtProtocol.myPhotos }.compactMap { $0["content_id"]?.string }
        }
    }

    public func artModeOn() async throws -> Bool {
        try await serial { try await self.call("get_artmode_status")["value"]?.string == "on" }
    }

    /// Uploads a JPEG to My Photos and returns its content id. Like tv.py: if the TV refuses the matte
    /// during upload, upload with no matte and set the matte afterwards.
    public func upload(jpeg: Data, matte: String = "none") async throws -> String {
        let m = try Matte.validate(matte)
        return try await serial {
            do {
                return try await self.sendImage(jpeg, matte: m)
            } catch {
                guard m != "none" else { throw error }
                self.log("upload with matte \(m) failed (\(error)); retrying without, then setting the matte")
                let id = try await self.sendImage(jpeg, matte: "none")
                _ = try await self.call("change_matte", ["content_id": .string(id), "matte_id": .string(m), "portrait_matte_id": .string(m)])
                return id
            }
        }
    }

    /// Turns Art Mode on if needed, shows the picture, then reads back what the TV shows.
    /// Only returns when the TV confirms; otherwise throws `showNotConfirmed`.
    @discardableResult
    public func show(_ contentID: String) async throws -> CurrentArt {
        try await serial {
            if (try? await self.call("get_artmode_status")["value"]?.string) != "on" {
                _ = try? await self.call("set_artmode_status", ["value": "on"])
            }
            let r = try await self.call("select_image", ["content_id": .string(contentID), "category_id": .string(ArtProtocol.myPhotos), "show": true])
            if let shown = r["is_shown"]?.string, shown.lowercased() == "no" {
                throw FrameError.showNotConfirmed(expected: contentID, actual: nil)
            }
            var last: CurrentArt?
            for attempt in 0..<4 {
                if attempt > 0 { try await Task.sleep(for: .milliseconds(600)) }
                last = try await self.fetchCurrent()
                if last?.contentID == contentID { return last! }
            }
            throw FrameError.showNotConfirmed(expected: contentID, actual: last?.contentID)
        }
    }

    /// Changes a picture's matte. The TV saves it but doesn't redraw, so if it's on screen, select it again.
    /// Returns true when the change is visible now.
    @discardableResult
    public func changeMatte(_ contentID: String, to matte: String) async throws -> Bool {
        let m = try Matte.validate(matte)
        return try await serial {
            _ = try await self.call("change_matte", ["content_id": .string(contentID), "matte_id": .string(m), "portrait_matte_id": .string(m)])
            guard (try? await self.fetchCurrent())?.contentID == contentID else { return false }
            _ = try await self.call("select_image", ["content_id": .string(contentID), "category_id": .string(ArtProtocol.myPhotos), "show": true])
            return true
        }
    }

    /// Slideshow through My Photos. `minutes` 0 turns it off.
    public func setSlideshow(minutes: Int, shuffle: Bool) async throws {
        try await serial {
            _ = try await self.call("set_slideshow_status", [
                "value": .string(minutes > 0 ? String(minutes) : "off"),
                "category_id": .string(ArtProtocol.myPhotos),
                "type": .string(shuffle ? "shuffleslideshow" : "slideshow"),
            ])
        }
    }

    /// Deletes pictures from the TV. Only ever call this for pictures the person asked to remove.
    public func delete(_ contentIDs: [String]) async throws {
        guard !contentIDs.isEmpty else { return }
        try await serial {
            let list = JSONValue.array(contentIDs.map { .object(["content_id": .string($0)]) })
            _ = try await self.call("delete_image_list", ["content_id_list": list])
        }
    }

    public func disconnect() async {
        await gate.lock()
        await transport?.close()
        transport = nil
        await gate.unlock()
    }

    // MARK: Plumbing

    private func serial<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        await gate.lock()
        do {
            let v = try await body()
            await gate.unlock()
            return v
        } catch {
            await gate.unlock()
            throw error
        }
    }

    private func connected() async throws -> ArtTransport {
        if let transport { return transport }
        let t = makeTransport()
        let url = ArtProtocol.url(host: host, name: clientName, token: tokens.token(for: host))
        log("connect \(host)")
        do {
            try await t.connect(to: url)
            var f = try await receive(t, timeout: pairTimeout, label: "pairing")
            while ArtProtocol.ignoredAtStartup.contains(f.event) {
                f = try await receive(t, timeout: pairTimeout, label: "pairing")
            }
            if f.event == ArtProtocol.unauthorized { throw FrameError.pairDenied }
            guard f.event == ArtProtocol.channelConnect else { throw FrameError.connectionFailed("unexpected \(f.event)") }
            if let token = f.body["data"]?["token"]?.string, !token.isEmpty {
                tokens.setToken(token, for: host)
                log("paired, token saved")
            }
            // The art channel then says it is ready.
            var r = try await receive(t, timeout: requestTimeout, label: "ready")
            while r.event != ArtProtocol.channelReady {
                guard ArtProtocol.ignoredAtStartup.contains(r.event) || r.event == "ms.channel.clientConnect" else {
                    throw FrameError.connectionFailed("expected ready, got \(r.event)")
                }
                r = try await receive(t, timeout: requestTimeout, label: "ready")
            }
        } catch FrameError.timeout("pairing") {
            await t.close()
            throw FrameError.pairTimeout
        } catch {
            await t.close()
            throw error
        }
        transport = t
        return t
    }

    /// One request and its answer, reconnecting and retrying once if the connection broke.
    private func call(_ request: String, _ params: [String: JSONValue] = [:], waitFor sub: String? = nil, timeout: TimeInterval? = nil) async throws -> JSONValue {
        do {
            return try await exchange(request, params, waitFor: sub, timeout: timeout ?? requestTimeout)
        } catch let e as FrameError {
            switch e {
            case .connectionFailed, .timeout:
                log("\(request) failed (\(e)); reconnecting")
                await transport?.close()
                transport = nil
                return try await exchange(request, params, waitFor: sub, timeout: timeout ?? requestTimeout)
            default: throw e
            }
        }
    }

    private func exchange(_ request: String, _ params: [String: JSONValue], waitFor sub: String?, timeout: TimeInterval) async throws -> JSONValue {
        let t = try await connected()
        let id = UUID().uuidString.lowercased()
        log("→ \(request)")
        try await t.send(text: ArtProtocol.request(request, id: id, params: params))
        return try await waitD2D(t, id: id, request: request, sub: sub, timeout: timeout)
    }

    /// Reads frames until the answer to `id` arrives (or, with id nil, any answer with `sub`).
    private func waitD2D(_ t: ArtTransport, id: String?, request: String, sub: String?, timeout: TimeInterval) async throws -> JSONValue {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { throw FrameError.timeout(request) }
            let f = try await receive(t, timeout: left, label: request)
            guard let p = f.d2dPayload else { continue }
            let msgID = p["request_id"]?.string ?? p["id"]?.string
            if let id, msgID != id { continue }
            let event = p["event"]?.string ?? "*"
            if event == "error" {
                let code = p["error_code"]?.string ?? "unknown"
                log("← \(request) error \(code)")
                throw FrameError.tvError(request: request, code: code)
            }
            if sub == nil || event == sub {
                log("← \(request) \(event)")
                return p
            }
        }
    }

    private func receive(_ t: ArtTransport, timeout: TimeInterval, label: String) async throws -> ArtProtocol.Frame {
        let msg: WSMessage = try await withThrowingTaskGroup(of: WSMessage?.self) { group in
            group.addTask { try await t.receive() }
            group.addTask { try await Task.sleep(for: .seconds(timeout)); return nil }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let m = first else {
                await t.close()      // unblocks the pending receive; the next call reconnects
                throw FrameError.timeout(label)
            }
            return m
        }
        switch msg {
        case .text(let s): return try ArtProtocol.decode(text: s)
        case .data(let d): return try ArtProtocol.decode(binary: d)
        }
    }

    private func fetchCurrent() async throws -> CurrentArt {
        let p = try await call("get_current_artwork")
        guard let id = p["content_id"]?.string else { throw FrameError.badResponse("no content_id in current artwork") }
        return CurrentArt(contentID: id, categoryID: p["category_id"]?.string, matteID: p["matte_id"]?.string)
    }

    private func fetchAPIVersion() async throws -> String {
        if let cachedAPIVersion { return cachedAPIVersion }
        var p: JSONValue
        do {
            p = try await call("api_version")
        } catch FrameError.tvError {
            p = try await call("get_api_version", timeout: 8)
        }
        guard let v = p["version"]?.string else { throw FrameError.badResponse("no api version") }
        cachedAPIVersion = v
        return v
    }

    private func sendImage(_ data: Data, matte: String) async throws -> String {
        let id = UUID().uuidString.lowercased()
        if (try? await fetchAPIVersion()) == "0.97" {
            // Old firmware: image bytes ride inside one binary WebSocket frame.
            let t = try await connected()
            log("→ send_image (inline, \(data.count) bytes)")
            try await t.send(data: ArtProtocol.inlineUpload(id: id, matte: matte, fileType: "JPEG", image: data))
            let done = try await waitD2D(t, id: id, request: "send_image", sub: "image_added", timeout: uploadTimeout)
            guard let cid = done["content_id"]?.string else { throw FrameError.uploadFailed("no content id") }
            return cid
        }
        let date = Self.imageDate.string(from: Date())
        let ready = try await call("send_image", [
            "file_type": "jpg", "file_size": .number(Double(data.count)), "image_date": .string(date),
            "matte_id": .string(matte), "portrait_matte_id": .string(matte),
            "conn_info": .object(["d2d_mode": "socket", "connection_id": .number(Double(UInt32.random(in: 0...UInt32.max))), "id": .string(id)]),
        ], waitFor: "ready_to_use")
        let info = try ConnInfo(ready)
        log("→ image bytes to \(info.secured ? "TLS " : "")socket (\(data.count) bytes)")
        try await d2d.send(ArtProtocol.d2dHeader(fileLength: data.count, fileType: "jpg", secKey: info.key) + data,
                           to: info, timeout: uploadTimeout)
        guard let t = transport else { throw FrameError.uploadFailed("connection lost during upload") }
        let done = try await waitD2D(t, id: nil, request: "send_image", sub: "image_added", timeout: uploadTimeout)
        guard let cid = done["content_id"]?.string else { throw FrameError.uploadFailed("no content id") }
        log("uploaded \(cid)")
        return cid
    }

    nonisolated static var imageDate: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }
}

/// A FIFO async lock, because actor methods interleave at every `await`.
actor AsyncGate {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func lock() async {
        if !locked { locked = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func unlock() {
        if waiters.isEmpty { locked = false } else { waiters.removeFirst().resume() }
    }
}
