import Foundation
import LocalAuthentication

public enum AuthResult: Equatable {
    case approved
    case denied(String)
    case timedOut
    case unavailable(String)
}

public enum TouchID {
    /// Whether biometrics can be used right now (no prompt).
    public static func available() -> (Bool, String?) {
        let ctx = LAContext()
        var err: NSError?
        let ok = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
        return (ok, err?.localizedDescription)
    }

    /// Shows the system Touch ID prompt and waits for an answer.
    ///
    /// - Biometrics only unless `allowPassword`: the "Use Password…" button is
    ///   hidden, so a remote operator who knows the login password can't approve.
    /// - Gives up after `timeout` seconds and dismisses the prompt. This must stay
    ///   below Claude Code's hook timeout: on older versions a timed-out hook
    ///   doesn't block.
    public static func ask(reason: String, allowPassword: Bool, timeout: Int) -> AuthResult {
        let ctx = LAContext()
        let policy: LAPolicy = allowPassword
            ? .deviceOwnerAuthentication : .deviceOwnerAuthenticationWithBiometrics
        if !allowPassword { ctx.localizedFallbackTitle = "" }
        var err: NSError?
        guard ctx.canEvaluatePolicy(policy, error: &err) else {
            return .unavailable(describe(err, or: "unknown reason"))
        }
        let sem = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var result: AuthResult = .denied("no response")
        ctx.evaluatePolicy(policy, localizedReason: reason) { ok, e in
            lock.lock()
            result = ok ? .approved : .denied(describe(e, or: "authentication failed"))
            lock.unlock()
            sem.signal()
        }
        if sem.wait(timeout: .now() + .seconds(max(1, min(90, timeout)))) == .timedOut {
            ctx.invalidate()
            return .timedOut
        }
        lock.lock(); defer { lock.unlock() }
        return result
    }

    /// The system's error text without its closing period ("Authentication canceled"),
    /// so it reads cleanly inside tagup's messages and log.
    static func describe(_ error: Error?, or fallback: String) -> String {
        guard let text = error?.localizedDescription, !text.isEmpty else { return fallback }
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }
}
