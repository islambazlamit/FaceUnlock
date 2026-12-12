import AppKit
import CoreImage

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let camera = Camera()
    private var coordinator: UnlockCoordinator!
    private var statusItem: NSStatusItem!
    private var enrollment: EnrollmentWindow?
    private var lastStatus = "Idle"

    func applicationDidFinishLaunching(_ n: Notification) {
        coordinator = UnlockCoordinator(camera: camera)
        coordinator.onStatus = { [weak self] s in self?.lastStatus = s }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "faceid", accessibilityDescription: "FaceUnlock")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        if !KeystrokeInjector.hasAccessibility { KeystrokeInjector.promptForAccessibility() }
        Camera.requestAccess { _ in }
        if FaceStore.load().isEmpty || PasswordStore.load() == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.setup() }
        }
    }

    // Rebuild the menu each time it opens so status is current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        coordinator.ensureKeyTap()
        menu.removeAllItems()
        let faces = FaceStore.load().count
        let info = [
            "Face: " + (faces > 0 ? "enrolled (\(faces) samples, ArcFace)" : "not enrolled"),
            "Password: " + (PasswordStore.load() != nil ? "saved" : "not set"),
            "Accessibility: " + (KeystrokeInjector.hasAccessibility ? "granted" : "NOT granted"),
            "Touch ID: " + (!Fingerprint.available ? "not available" : Fingerprint.unlockEnabled ? "on at lock screen" : "off at lock screen"),
            String(format: "Min similarity: %.2f", 1 - Settings.threshold),
            "Last: \(lastStatus)",
        ]
        for line in info { let i = NSMenuItem(title: line, action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i) }
        menu.addItem(.separator())
        add(menu, "Unlock with Face", #selector(toggleEnabled), state: Settings.enabled)
        if Fingerprint.available {
            add(menu, "Unlock with Touch ID", #selector(toggleTouchID), state: Fingerprint.unlockEnabled)
        }
        let live = NSMenuItem(title: "Liveness: \(Settings.liveness.title.components(separatedBy: " (").first!)", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for level in LivenessLevel.allCases {
            let i = NSMenuItem(title: level.title, action: #selector(setLiveness(_:)), keyEquivalent: "")
            i.target = self
            i.tag = level.rawValue
            i.state = level == Settings.liveness ? .on : .off
            sub.addItem(i)
        }
        live.submenu = sub
        menu.addItem(live)
        if Fingerprint.available {
            add(menu, "Require Touch ID for Changes", #selector(toggleGuard), state: Settings.guardSettings)
        }
        menu.addItem(.separator())
        add(menu, "Enroll Face…", #selector(enroll))
        add(menu, "Set Password…", #selector(setPassword))
        add(menu, "Test Recognition", #selector(testRecognition))
        add(menu, "Grant Accessibility…", #selector(grantAX))
        add(menu, "Delete All Data", #selector(deleteAll))
        menu.addItem(.separator())
        add(menu, "Quit", #selector(NSApplication.terminate(_:)), key: "q")
    }

    private func add(_ m: NSMenu, _ title: String, _ sel: Selector, state: Bool? = nil, key: String = "") {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = sel == #selector(NSApplication.terminate(_:)) ? NSApp : self
        if let state { i.state = state ? .on : .off }
        m.addItem(i)
    }

    private func setup() {
        alert("Welcome to FaceUnlock", "First, enroll your face, then save your Mac login password. " +
              "Grant Camera and Accessibility access when asked.")
        enroll()
    }

    /// Runs `action` after Touch ID (or the password) when the user has protected settings and
    /// there is something to protect. Stops someone at your unlocked Mac from enrolling their own face.
    private func guarded(_ reason: String, _ action: @escaping () -> Void) {
        let hasData = !FaceStore.load().isEmpty || PasswordStore.load() != nil
        guard Settings.guardSettings, hasData else { return action() }
        Fingerprint.confirm(reason) { ok in if ok { action() } }
    }

    @objc private func toggleEnabled() {
        if Settings.enabled { guarded("turn off face unlock") { Settings.enabled = false } }
        else { Settings.enabled = true }
    }

    @objc private func toggleTouchID() {
        let want = !Fingerprint.unlockEnabled
        guarded("change Touch ID unlock") {
            if Fingerprint.setUnlock(want) != want {
                self.alert("Could not change Touch ID unlock",
                           "Change it in System Settings › Touch ID & Password › Use Touch ID to unlock your Mac.")
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Touch-ID-Settings.extension")!)
            }
        }
    }

    @objc private func setLiveness(_ sender: NSMenuItem) {
        guard let level = LivenessLevel(rawValue: sender.tag) else { return }
        if level.rawValue < Settings.liveness.rawValue { guarded("lower liveness checks") { Settings.liveness = level } }
        else { Settings.liveness = level }
    }

    @objc private func toggleGuard() {
        if Settings.guardSettings { guarded("stop requiring Touch ID for changes") { Settings.guardSettings = false } }
        else { Settings.guardSettings = true }
    }
    @objc private func grantAX() {
        KeystrokeInjector.promptForAccessibility()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func enroll() { guarded("enroll a face") { self.startEnroll() } }

    private func startEnroll() {
        Camera.requestAccess { ok in
            guard ok else { return self.alert("Camera access needed", "Allow FaceUnlock in System Settings › Privacy & Security › Camera.") }
            let w = EnrollmentWindow(camera: self.camera)
            w.onFinish = { done in
                self.enrollment = nil
                self.coordinator.reloadFaces()
                if done {
                    self.alert("Face enrolled", "Use Test Recognition to check the match in different lighting.")
                    if PasswordStore.load() == nil { self.askPassword() }
                }
            }
            self.enrollment = w
            w.show()
        }
    }

    @objc private func setPassword() { guarded("change the saved password") { self.askPassword() } }

    private func askPassword() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Mac login password"
        a.informativeText = "Stored in your login keychain and typed into the lock screen after a face match."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        a.accessoryView = field
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let pw = field.stringValue
        guard PasswordStore.verify(pw) else { return alert("Wrong password", "That is not the password for \(NSUserName()).") }
        alert(PasswordStore.save(pw) ? "Password saved" : "Could not save password", "")
    }

    @objc private func testRecognition() {
        let enrolled = FaceStore.load()
        guard !enrolled.isEmpty else { return alert("Not enrolled", "Enroll your face first.") }
        let engine = FaceEngine()
        alert("Test Recognition", "For about 5 seconds: look at the camera, blink, and turn your head a little.")
        var best = Float.greatestFiniteMagnitude
        var frames = 0
        var maxGlare: Float = 0
        var frameHits = 0
        var live = LivenessTracker(level: .strong)
        let total = 40
        camera.onFrame = { [weak self] pb in
            guard let self, frames < total, let s = engine.analyze(pb) else { return }
            frames += 1
            best = min(best, FaceEngine.bestDistance(s.embedding, to: enrolled))
            live.feed(s.cues)
            maxGlare = max(maxGlare, s.cues.glare)
            if s.cues.deviceFrame { frameHits += 1 }
            if frames == total {
                self.camera.onFrame = nil
                self.camera.stop()
                DispatchQueue.main.async {
                    let ok = best <= Settings.threshold
                    let level = Settings.liveness
                    let passes: Bool = {
                        switch level {
                        case .off: return true
                        case .light: return !live.denied && live.blinked
                        case .strong: return live.passed
                        }
                    }()
                    self.alert(ok && passes ? "Would unlock" : "Would not unlock", String(format: """
                        Similarity %.3f (needs %.3f): %@
                        Liveness (%@): %@
                        Blink seen: %@
                        Head turn depth: %.2f (Strong needs %.2f)
                        Max glare: %.1f%% (limit %.1f%%)
                        Device frame seen in %d of %d frames
                        """, 1 - best, 1 - Settings.threshold, ok ? "match" : "no match",
                        level.title, passes ? "pass" : "fail",
                        live.blinked ? "yes" : "no", live.parallax, LivenessTracker.parallaxNeeded,
                        maxGlare * 100, LivenessTracker.glareLimit * 100, frameHits, total))
                }
            }
        }
        camera.start()
    }

    @objc private func deleteAll() {
        guarded("delete face data and the saved password") {
            FaceStore.clear()
            PasswordStore.delete()
            self.coordinator.reloadFaces()
            self.alert("Deleted", "Face data and saved password removed.")
        }
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}

// `FaceUnlock --selftest [image...]` checks that the model loads and prints what it sees in each image.
if CommandLine.arguments.dropFirst().first == "--selftest" {
    let engine = FaceEngine()
    print("ArcFace model loaded:", engine.isReady)
    var embeddings: [(String, [Float])] = []
    for path in CommandLine.arguments.dropFirst(2) {
        guard let img = CIImage(contentsOf: URL(fileURLWithPath: path)) else { print(path, "unreadable"); continue }
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(img.extent.width), Int(img.extent.height), kCVPixelFormatType_32BGRA, nil, &pb)
        guard let pb else { continue }
        CIContext().render(img.transformed(by: .init(translationX: -img.extent.minX, y: -img.extent.minY)), to: pb)
        if let s = engine.analyze(pb) { print(path, "face found, cues", s.cues); embeddings.append((path, s.embedding)) }
        else { print(path, "no face") }
    }
    for i in embeddings.indices { for j in embeddings.indices where j > i {
        print(String(format: "similarity %.3f", 1 - FaceEngine.bestDistance(embeddings[i].1, to: [embeddings[j].1])),
              embeddings[i].0, embeddings[j].0)
    } }
    exit(engine.isReady ? 0 : 1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
