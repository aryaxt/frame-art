import Foundation
import Network

public enum WSMessage: Sendable, Equatable {
    case text(String)
    case data(Data)
}

/// The WebSocket to the TV. Abstracted so tests can play the TV's part.
public protocol ArtTransport: Sendable {
    func connect(to url: URL) async throws
    func send(text: String) async throws
    func send(data: Data) async throws
    func receive() async throws -> WSMessage
    func close() async
}

/// Opens the raw socket the TV asks for and writes the image bytes into it.
public protocol D2DSender: Sendable {
    func send(_ payload: Data, to info: ConnInfo, timeout: TimeInterval) async throws
}

/// True for addresses that can only be on a home network: the only hosts whose self-signed certificate we accept.
public func isPrivateIPv4(_ host: String) -> Bool {
    let p = host.split(separator: ".").compactMap { Int($0) }
    guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
    return p[0] == 10 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168) || (p[0] == 169 && p[1] == 254)
}

// MARK: - URLSession WebSocket

/// The TV uses a self-signed certificate. Accept it only for the private address we are talking to.
final class LocalTrustDelegate: NSObject, URLSessionDelegate, Sendable {
    let host: String
    init(host: String) { self.host = host }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              challenge.protectionSpace.host == host, isPrivateIPv4(host),
              let trust = challenge.protectionSpace.serverTrust
        else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }
}

public final class URLSessionArtTransport: ArtTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?

    public init() {}

    private var current: URLSessionWebSocketTask {
        get throws {
            guard let task = lock.withLock({ task }) else { throw FrameError.connectionFailed("not connected") }
            return task
        }
    }

    public func connect(to url: URL) async throws {
        await close()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 120
        let s = URLSession(configuration: config, delegate: LocalTrustDelegate(host: url.host ?? ""), delegateQueue: nil)
        let t = s.webSocketTask(with: url)
        t.maximumMessageSize = 64 * 1024 * 1024
        lock.withLock { session = s; task = t }
        t.resume()
    }

    public func send(text: String) async throws {
        do { try await current.send(.string(text)) } catch let e as FrameError { throw e } catch { throw FrameError.connectionFailed(error.localizedDescription) }
    }

    public func send(data: Data) async throws {
        do { try await current.send(.data(data)) } catch let e as FrameError { throw e } catch { throw FrameError.connectionFailed(error.localizedDescription) }
    }

    public func receive() async throws -> WSMessage {
        do {
            switch try await current.receive() {
            case .string(let s): return .text(s)
            case .data(let d): return .data(d)
            @unknown default: throw FrameError.badResponse("unknown WebSocket message")
            }
        } catch let e as FrameError { throw e } catch {
            throw FrameError.connectionFailed(error.localizedDescription)
        }
    }

    public func close() async {
        let (t, s) = lock.withLock { () -> (URLSessionWebSocketTask?, URLSession?) in
            defer { task = nil; session = nil }
            return (task, session)
        }
        t?.cancel(with: .goingAway, reason: nil)
        s?.invalidateAndCancel()
    }
}

// MARK: - D2D socket (Network.framework)

public struct NWD2DSender: D2DSender {
    public init() {}

    public func send(_ payload: Data, to info: ConnInfo, timeout: TimeInterval) async throws {
        let params: NWParameters
        if info.secured {
            let tls = NWProtocolTLS.Options()
            let ip = info.ip
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in
                complete(isPrivateIPv4(ip))   // the TV's own self-signed certificate, on the home network only
            }, .global())
            params = NWParameters(tls: tls)
        } else {
            params = .tcp
        }
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: info.port)) else { throw FrameError.uploadFailed("bad port \(info.port)") }
        let conn = NWConnection(host: NWEndpoint.Host(info.ip), port: port, using: params)
        let once = Once()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let finish: @Sendable (Error?) -> Void = { err in
                guard once.claim() else { return }
                conn.cancel()
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    conn.send(content: payload, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { e in
                        finish(e.map { FrameError.uploadFailed($0.localizedDescription) })
                    })
                case .failed(let e): finish(FrameError.uploadFailed(e.localizedDescription))
                case .waiting(let e): finish(Self.denied(e) ? FrameError.localNetworkDenied : FrameError.uploadFailed(e.localizedDescription))
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(FrameError.timeout("image transfer")) }
        }
    }

    static func denied(_ e: NWError) -> Bool {
        if case .dns(let code) = e, code == -65570 { return true }        // kDNSServiceErr_PolicyDenied
        return e.debugDescription.localizedCaseInsensitiveContains("prohibited") || e.debugDescription.contains("PolicyDenied")
    }
}

/// Lets exactly one of several racing callbacks win.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
