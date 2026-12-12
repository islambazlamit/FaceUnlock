import Foundation

/// Per frame signals used to tell a live face from a photo or a screen.
struct LivenessCues {
    /// Share of very bright, colorless pixels around the face. Phone and tablet screens reflect light this way.
    var glare: Float = 0
    /// A rectangle (phone, tablet or monitor bezel) tightly framing the face.
    var deviceFrame = false
    /// Nose tip offset from the eye midpoint, in units of eye distance. Changes as a real head turns;
    /// stays nearly constant when a flat picture is turned, because a flat picture has no depth.
    var noseOffset: Float = 0
    /// Eye opening ratio, for blink detection.
    var eyeOpenness: Float = 0
}

enum LivenessLevel: Int, CaseIterable {
    case off = 0, light, strong
    var title: String {
        switch self {
        case .off: return "Off"
        case .light: return "Light (no screens or glare, needs a blink)"
        case .strong: return "Strong (also needs a slight head turn)"
        }
    }
}

/// Collects cues over one scan and decides whether the face in front of the camera is live.
/// Deny cues (glare, device frame) block the whole scan once seen in two frames.
/// Confirm cues: a blink (Light and Strong) and 3D nose parallax from a small head turn (Strong).
struct LivenessTracker {
    static let glareLimit: Float = 0.04
    static let parallaxNeeded: Float = 0.10

    let level: LivenessLevel
    private(set) var denyFrames = 0
    private(set) var denyReason: String?
    private var blink = BlinkDetector()
    private var minNose = Float.greatestFiniteMagnitude
    private var maxNose = -Float.greatestFiniteMagnitude

    init(level: LivenessLevel) { self.level = level }

    var parallax: Float { maxNose >= minNose ? maxNose - minNose : 0 }
    var blinked: Bool { blink.blinked }
    var denied: Bool { denyFrames >= 2 }

    mutating func feed(_ c: LivenessCues) {
        guard level != .off else { return }
        if c.glare > Self.glareLimit { denyFrames += 1; denyReason = "screen glare" }
        else if c.deviceFrame { denyFrames += 1; denyReason = "device frame around face" }
        blink.feed(c.eyeOpenness)
        minNose = min(minNose, c.noseOffset)
        maxNose = max(maxNose, c.noseOffset)
    }

    var passed: Bool {
        switch level {
        case .off: return true
        case .light: return !denied && blinked
        case .strong: return !denied && blinked && parallax >= Self.parallaxNeeded
        }
    }

    /// What is still missing, for status text.
    var waitingFor: String {
        if denied { return "blocked: \(denyReason ?? "spoof suspected")" }
        var need: [String] = []
        if level != .off && !blinked { need.append("blink") }
        if level == .strong && parallax < Self.parallaxNeeded { need.append("turn head slightly") }
        return need.isEmpty ? "ok" : need.joined(separator: ", ")
    }
}

/// Detects one blink: eyes clearly closed after being open, then open again.
struct BlinkDetector {
    private var openBaseline: Float = 0
    private var sawClosed = false
    private(set) var blinked = false

    mutating func feed(_ openness: Float) {
        guard openness > 0 else { return }
        openBaseline = max(openBaseline * 0.98, openness) // slow decay so head turns do not lock it high
        if openness < openBaseline * 0.55 { sawClosed = true }
        else if sawClosed && openness > openBaseline * 0.8 { blinked = true }
    }
}
