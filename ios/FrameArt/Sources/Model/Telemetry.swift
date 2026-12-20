import FirebaseCore
import FirebaseCrashlytics
import FrameKit
import Foundation

/// The only part of the app that knows about Firebase. Crash reports and known failures
/// (as non-fatal errors) go to Crashlytics, which emails the project owner about new and growing issues.
/// Never sends the TV's address, pairing tokens, photos or anything personal.
enum Telemetry {
    static let enabledKey = "telemetry.enabled"

    static func start() {
        FirebaseApp.configure()
        UserDefaults.standard.register(defaults: [enabledKey: true])
        apply()
    }

    /// Release builds only, and only while the person leaves "Send crash reports" on.
    static func apply() {
        #if DEBUG
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(false)
        #else
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(UserDefaults.standard.bool(forKey: enabledKey))
        #endif
    }

    static func setTV(model: String?, firmware: String?) {
        Crashlytics.crashlytics().setCustomValue(model ?? "none", forKey: "tv_model")
        Crashlytics.crashlytics().setCustomValue(firmware ?? "unknown", forKey: "tv_firmware")
    }

    static func setContext(_ key: String, _ value: String) {
        Crashlytics.crashlytics().setCustomValue(value, forKey: key)
    }

    /// A breadcrumb: the last calls before a problem. Keep it free of addresses and tokens.
    static func log(_ line: String) {
        Crashlytics.crashlytics().log(line)
    }

    /// Records a known failure as a non-fatal issue, grouped by `kind` (e.g. `upload_failed`).
    static func record(_ error: Error, kind: String? = nil, step: String? = nil) {
        let k = kind ?? (error as? FrameError)?.kind ?? "unexpected"
        var info: [String: Any] = [NSLocalizedDescriptionKey: String(describing: error)]
        if let step { info["step"] = step }
        let e = NSError(domain: "frameart.\(k)", code: code(for: error), userInfo: info)
        Crashlytics.crashlytics().record(error: e)
    }

    private static func code(for error: Error) -> Int {
        if case .tvError(_, let c) = error as? FrameError, let n = Int(c) { return n }
        return (error as NSError).code
    }
}
