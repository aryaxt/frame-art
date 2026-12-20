import Foundation
@testable import FrameKit

/// Plays the TV's side of the art channel, in memory. Each request gets the answer `respond` gives.
final class FakeTV: ArtTransport, D2DSender, @unchecked Sendable {
    struct Sent: Equatable { var request: String; var params: JSONValue }

    private let lock = NSLock()
    private var inbox: [WSMessage] = []
    private var waiter: CheckedContinuation<WSMessage, Error>?
    private(set) var sent: [Sent] = []
    private(set) var connectURLs: [URL] = []
    private(set) var d2dPayloads: [(ConnInfo, Data)] = []
    var onConnect: [WSMessage]
    var respond: (FakeTV, String, JSONValue) -> [WSMessage]
    var onD2D: ((FakeTV) -> [WSMessage])?
    var silentConnect = false

    init(onConnect: [WSMessage] = [FakeTV.connectFrame(token: "tok-1"), FakeTV.event("ms.channel.ready")],
         respond: @escaping (FakeTV, String, JSONValue) -> [WSMessage]) {
        self.onConnect = onConnect
        self.respond = respond
    }

    static func event(_ name: String, data: JSONValue = .null) -> WSMessage {
        .text(JSONValue.object(["event": .string(name), "data": data]).serialized())
    }

    static func connectFrame(token: String?) -> WSMessage {
        var d: [String: JSONValue] = ["clients": .array([])]
        if let token { d["token"] = .string(token) }
        return event("ms.channel.connect", data: .object(d))
    }

    /// A d2d_service_message answering request `id`.
    static func d2d(id: String?, event: String, _ fields: [String: JSONValue] = [:]) -> WSMessage {
        var p = fields
        p["event"] = .string(event)
        if let id { p["request_id"] = .string(id); p["id"] = .string(id) }
        return FakeTV.event("d2d_service_message", data: .string(JSONValue.object(p).serialized()))
    }

    func push(_ messages: [WSMessage]) {
        let wake: (CheckedContinuation<WSMessage, Error>, WSMessage)? = lock.withLock {
            inbox.append(contentsOf: messages)
            guard let w = waiter, !inbox.isEmpty else { return nil }
            waiter = nil
            return (w, inbox.removeFirst())
        }
        if let (w, m) = wake { w.resume(returning: m) }
    }

    // ArtTransport
    func connect(to url: URL) async throws {
        lock.withLock { connectURLs.append(url) }
        if !silentConnect { push(onConnect) }
    }

    func send(text: String) async throws {
        let outer = try JSONValue.parse(text)
        let data = try JSONValue.parse(outer["params"]!["data"]!.string!)
        let req = data["request"]!.string!
        lock.withLock { sent.append(Sent(request: req, params: data)) }
        push(respond(self, req, data))
    }

    func send(data: Data) async throws {
        lock.withLock { sent.append(Sent(request: "binary", params: .number(Double(data.count)))) }
    }

    func receive() async throws -> WSMessage {
        try await withCheckedThrowingContinuation { cont in
            let ready: WSMessage? = lock.withLock {
                if !inbox.isEmpty { return inbox.removeFirst() }
                waiter = cont
                return nil
            }
            if let ready { cont.resume(returning: ready) }
        }
    }

    func close() async {
        let w = lock.withLock { () -> CheckedContinuation<WSMessage, Error>? in defer { waiter = nil }; return waiter }
        w?.resume(throwing: FrameError.connectionFailed("closed"))
    }

    // D2DSender
    func send(_ payload: Data, to info: ConnInfo, timeout: TimeInterval) async throws {
        lock.withLock { d2dPayloads.append((info, payload)) }
        if let onD2D { push(onD2D(self)) }
    }

    var requests: [String] { lock.withLock { sent.map(\.request) } }
}
