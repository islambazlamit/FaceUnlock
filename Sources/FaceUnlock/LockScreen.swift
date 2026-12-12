import AppKit
import ApplicationServices

/// Tracks whether the screen is locked and when the display wakes.
final class LockMonitor {
    private(set) var isLocked = false
    var onLock: (() -> Void)?
    var onUnlock: (() -> Void)?
    var onWake: (() -> Void)?

    init() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.isLocked = true; self?.onLock?()
        }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.isLocked = false; self?.onUnlock?()
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            if self?.isLocked == true { self?.onWake?() }
        }
    }
}

/// Types the password into the lock screen with synthetic key events sent only to loginwindow.
enum KeystrokeInjector {
    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func promptForAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /// `stillLocked` is checked between keys so nothing is typed into a normal app after unlock.
    static func type(password: String, stillLocked: () -> Bool) {
        guard let lw = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.loginwindow").first
        else { return }
        let pid = lw.processIdentifier
        let src = CGEventSource(stateID: .hidSystemState)

        func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
                e.flags = flags
                e.postToPid(pid)
                usleep(6_000)
            }
        }

        guard stillLocked() else { return }
        key(0x00, .maskCommand) // Cmd+A, select whatever is in the field
        key(0x33)               // Delete

        let units = Array(password.utf16)
        var i = 0
        while i < units.count {
            guard stillLocked() else { return }
            var chunk = Array(units[i..<min(i + 20, units.count)])
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { continue }
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                e.postToPid(pid)
                usleep(6_000)
            }
            i += 20
        }
        guard stillLocked() else { return }
        key(0x24) // Return
    }
}
