import Foundation

/// Everything that can go wrong talking to a Frame. `kind` is the short name sent to Crashlytics.
public enum FrameError: Error, Equatable, Sendable, CustomStringConvertible {
    case noFrameFound
    case localNetworkDenied
    case pairDenied
    case pairTimeout
    case connectionFailed(String)
    case timeout(String)
    case tvError(request: String, code: String)
    case uploadFailed(String)
    case showNotConfirmed(expected: String, actual: String?)
    case badResponse(String)
    case invalidMatte(String)

    public var kind: String {
        switch self {
        case .noFrameFound: "discovery_none_found"
        case .localNetworkDenied: "local_network_denied"
        case .pairDenied: "pair_denied"
        case .pairTimeout: "pair_timeout"
        case .connectionFailed: "connection_failed"
        case .timeout: "request_timeout"
        case .tvError: "tv_error"
        case .uploadFailed: "upload_failed"
        case .showNotConfirmed: "show_not_confirmed"
        case .badResponse: "bad_response"
        case .invalidMatte: "invalid_matte"
        }
    }

    public var description: String {
        switch self {
        case .noFrameFound: "No Frame TV found on this Wi-Fi"
        case .localNetworkDenied: "Local Network access is off for this app"
        case .pairDenied: "The TV said no to this app (Allow wasn't pressed, or the app was blocked)"
        case .pairTimeout: "Nobody pressed Allow on the TV in time"
        case .connectionFailed(let s): "Couldn't connect to the TV: \(s)"
        case .timeout(let r): "The TV didn't answer `\(r)` in time"
        case .tvError(let r, let c): "The TV refused `\(r)` (error \(c))"
        case .uploadFailed(let s): "Upload failed: \(s)"
        case .showNotConfirmed(let e, let a): "The TV didn't switch to \(e) (showing \(a ?? "nothing"))"
        case .badResponse(let s): "Unexpected answer from the TV: \(s)"
        case .invalidMatte(let m): "Unknown matte \(m)"
        }
    }
}
