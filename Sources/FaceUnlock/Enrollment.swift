import AppKit
import AVFoundation

/// A small window with a live preview that collects face prints while the user turns their head.
final class EnrollmentWindow: NSObject, NSWindowDelegate {
    private let camera: Camera
    private let engine = FaceEngine()
    private var window: NSWindow!
    private let label = NSTextField(labelWithString: "")
    private var prints: [[Float]] = []
    private var lastCapture = Date.distantPast
    private var busy = false
    private let target = 24
    var onFinish: ((Bool) -> Void)?

    private let prompts = ["Look straight at the camera", "Turn slightly left", "Turn slightly right",
                           "Tilt up a little", "Tilt down a little", "Look straight again"]

    init(camera: Camera) { self.camera = camera }

    func show() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Enroll Face"
        window.delegate = self
        window.isReleasedWhenClosed = false

        let content = NSView(frame: window.contentRect(forFrameRect: window.frame))
        let preview = NSView(frame: NSRect(x: 20, y: 60, width: 440, height: 340))
        preview.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: camera.session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = preview.bounds
        layer.cornerRadius = 12
        layer.masksToBounds = true
        preview.layer?.addSublayer(layer)
        label.frame = NSRect(x: 20, y: 20, width: 440, height: 24)
        label.alignment = .center
        label.font = .systemFont(ofSize: 15, weight: .medium)
        content.addSubview(preview)
        content.addSubview(label)
        window.contentView = content
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        label.stringValue = prompts[0]
        camera.onFrame = { [weak self] pb in self?.handle(pb) }
        camera.start()
    }

    private func handle(_ pb: CVPixelBuffer) {
        guard !busy, prints.count < target, Date().timeIntervalSince(lastCapture) > 0.25 else { return }
        busy = true
        defer { busy = false }
        guard let s = engine.analyze(pb) else { return }
        prints.append(s.embedding)
        lastCapture = Date()
        let n = prints.count
        DispatchQueue.main.async {
            let step = min(n * self.prompts.count / self.target, self.prompts.count - 1)
            self.label.stringValue = "\(self.prompts[step])  (\(n)/\(self.target))"
            if n == self.target { self.finish() }
        }
    }

    private func finish() {
        camera.onFrame = nil
        camera.stop()
        FaceStore.save(prints)
        window.close()
        onFinish?(true)
    }

    func windowWillClose(_ notification: Notification) {
        if prints.count < target {
            camera.onFrame = nil
            camera.stop()
            onFinish?(false)
        }
    }
}
