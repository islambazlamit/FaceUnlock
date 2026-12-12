import AppKit

/// Ties it together: when the locked Mac is woken (display wake or a key press), scan for the
/// enrolled face for a few seconds; on a confident live match, type the password.
final class UnlockCoordinator {
    let lock = LockMonitor()
    private let camera: Camera
    private let engine = FaceEngine()
    private var enrolled: [[Float]] = []

    // Scan state, touched only on the camera queue.
    private var scanning = false
    private var scanDeadline = Date.distantPast
    private var matchStreak = 0
    private var liveness = LivenessTracker(level: .light)
    private var busy = false
    /// Real key presses since the scan began. Several means the user is typing the password; back off.
    private var keysThisScan = 0

    private var keyTap: CFMachPort?
    var onStatus: ((String) -> Void)?

    init(camera: Camera) {
        self.camera = camera
        reloadFaces()
        lock.onWake = { [weak self] in self?.beginScan(reason: "display woke") }
        lock.onLock = { [weak self] in self?.status("Locked; press any key or wake the display to scan") }
        lock.onUnlock = { [weak self] in self?.endScan(); self?.status("Unlocked") }
        installKeyTap()
    }

    func reloadFaces() { enrolled = FaceStore.load() }

    private func status(_ s: String) { DispatchQueue.main.async { self.onStatus?(s) } }

    func beginScan(reason: String) {
        guard Settings.enabled, lock.isLocked, !enrolled.isEmpty, PasswordStore.load() != nil,
              KeystrokeInjector.hasAccessibility else { return }
        if scanning {
            keysThisScan += 1
            if keysThisScan > 2 { endScan(); status("You are typing; face scan stopped") }
            else { scanDeadline = Date().addingTimeInterval(12) }
            return
        }
        keysThisScan = 0
        scanning = true
        scanDeadline = Date().addingTimeInterval(12)
        matchStreak = 0
        liveness = LivenessTracker(level: Settings.liveness)
        status("Scanning (\(reason))")
        camera.onFrame = { [weak self] pb in self?.handle(pb) }
        camera.start()
    }

    func endScan() {
        guard scanning else { return }
        scanning = false
        camera.onFrame = nil
        camera.stop()
    }

    private func handle(_ pb: CVPixelBuffer) {
        guard scanning, !busy else { return }
        if Date() > scanDeadline || !lock.isLocked {
            DispatchQueue.main.async { self.endScan(); self.status("Scan timed out") }
            return
        }
        busy = true
        defer { busy = false }
        guard let sample = engine.analyze(pb) else { matchStreak = 0; return }
        liveness.feed(sample.cues)
        let d = FaceEngine.bestDistance(sample.embedding, to: enrolled)
        matchStreak = d <= Settings.threshold ? matchStreak + 1 : 0

        // A spoof cue ends the scan; the user can still use Touch ID or the password.
        if liveness.denied {
            DispatchQueue.main.async { self.endScan() }
            status("Face unlock blocked: \(liveness.waitingFor)")
            return
        }
        // Need several matching frames in a row, plus whatever the liveness level asks for.
        if matchStreak >= 4 && liveness.passed {
            scanning = false
            camera.onFrame = nil
            camera.stop()
            status(String(format: "Match (%.2f); unlocking", d))
            guard let pw = PasswordStore.load() else { return }
            DispatchQueue.global(qos: .userInitiated).async { [lock] in
                KeystrokeInjector.type(password: pw, stillLocked: { lock.isLocked })
            }
        }
    }

    /// Listen only tap: any key pressed while locked starts a scan. Needs Accessibility.
    private func installKeyTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        keyTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                   eventsOfInterest: mask, callback: { _, type, event, ctx in
            if type == .keyDown, let ctx {
                let me = Unmanaged<UnlockCoordinator>.fromOpaque(ctx).takeUnretainedValue()
                // Ignore our own synthetic typing (source pid is set for posted events).
                if event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()), me.lock.isLocked {
                    DispatchQueue.main.async { me.beginScan(reason: "key press") }
                }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: me)
        if let keyTap {
            let src = CFMachPortCreateRunLoopSource(nil, keyTap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
            CGEvent.tapEnable(tap: keyTap, enable: true)
        }
    }

    /// Retry the key tap later, e.g. after the user grants Accessibility.
    func ensureKeyTap() { if keyTap == nil { installKeyTap() } }
}
