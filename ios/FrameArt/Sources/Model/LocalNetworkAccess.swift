import Foundation
import Network

/// iOS has no API that reports the Local Network permission. We learn it from the network itself:
/// a Bonjour browse fails with a policy-denied error (kDNSServiceErr_PolicyDenied) when it's off.
enum LocalNetworkAccess {
    enum State: String, Sendable { case allowed, denied, unknown }

    /// Starting this the first time is also what makes iOS show its permission alert.
    static func check(timeout: TimeInterval = 2.5) async -> State {
        let browser = NWBrowser(for: .bonjour(type: "_samsungmsf._tcp", domain: nil), using: .tcp)
        let box = ResultBox()
        return await withCheckedContinuation { (cont: CheckedContinuation<State, Never>) in
            let finish: @Sendable (State) -> Void = { s in
                guard box.claim() else { return }
                browser.cancel()
                cont.resume(returning: s)
            }
            browser.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.allowed)
                case .failed(let e), .waiting(let e): if isPolicyDenied(e) { finish(.denied) }
                default: break
                }
            }
            browser.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(.unknown) }
        }
    }

    static func isPolicyDenied(_ e: NWError) -> Bool {
        if case .dns(let code) = e, code == -65570 { return true }
        return e.debugDescription.localizedCaseInsensitiveContains("PolicyDenied")
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
    }
}
