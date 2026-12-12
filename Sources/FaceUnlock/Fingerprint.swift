import Foundation
import LocalAuthentication

/// Touch ID support. At the lock screen macOS itself handles the fingerprint, running alongside
/// the face scan: whichever succeeds first unlocks, and the face side stops typing once unlocked.
enum Fingerprint {
    /// True if this Mac has Touch ID with at least one enrolled finger.
    static var available: Bool {
        var err: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    /// Whether "Use Touch ID to unlock your Mac" is on for this user.
    static var unlockEnabled: Bool {
        bioutil(["-r"]).range(of: #"Biometrics for unlock:\s*1"#, options: .regularExpression) != nil
    }

    /// Turns Touch ID unlock on or off for this user. Returns the state afterwards.
    @discardableResult
    static func setUnlock(_ on: Bool) -> Bool {
        _ = bioutil(["-w", "-u", on ? "1" : "0"])
        return unlockEnabled
    }

    /// Asks for Touch ID, falling back to the account password. Calls back on the main queue.
    static func confirm(_ reason: String, _ done: @escaping (Bool) -> Void) {
        let ctx = LAContext()
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { done(ok) }
        }
    }

    private static func bioutil(_ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/bioutil")
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}
