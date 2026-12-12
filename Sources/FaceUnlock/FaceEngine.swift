import Vision
import CoreImage
import CoreML

/// One analyzed frame: the face's identity embedding plus liveness cues.
struct FaceSample {
    let embedding: [Float] // 512 floats, L2 normalized
    let cues: LivenessCues
}

/// Finds the largest face, aligns it to the standard ArcFace 112x112 layout using five
/// landmarks (eyes, nose tip, mouth corners), and runs the ArcFace model on it.
final class FaceEngine {
    private let ciContext = CIContext()
    private let model: MLModel?
    private let inputConstraint: MLImageConstraint?

    /// ArcFace reference points in a 112x112 crop, image (y down) coordinates.
    private static let template: [CGPoint] = [
        CGPoint(x: 38.2946, y: 51.6963), CGPoint(x: 73.5318, y: 51.5014), // eyes, image left then right
        CGPoint(x: 56.0252, y: 71.7366),                                   // nose tip
        CGPoint(x: 41.5493, y: 92.3655), CGPoint(x: 70.7299, y: 92.2041), // mouth corners
    ]

    init() {
        if let url = Bundle.main.url(forResource: "ArcFace", withExtension: "mlmodelc"),
           let m = try? MLModel(contentsOf: url) {
            model = m
            inputConstraint = m.modelDescription.inputDescriptionsByName["input_image"]?.imageConstraint
        } else {
            NSLog("FaceUnlock: ArcFace.mlmodelc missing from the app bundle")
            model = nil
            inputConstraint = nil
        }
    }

    var isReady: Bool { model != nil }

    func analyze(_ pixelBuffer: CVPixelBuffer) -> FaceSample? {
        let req = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up).perform([req])
        guard let face = req.results?.max(by: { area($0.boundingBox) < area($1.boundingBox) }),
              area(face.boundingBox) > 0.02, // ignore tiny / far away faces
              let lm = face.landmarks
        else { return nil }

        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let size = image.extent.size
        guard let src = fivePoints(lm, size: size),
              let crop = alignedCrop(image, src: src),
              let embedding = embed(crop)
        else { return nil }
        var cues = LivenessCues()
        cues.eyeOpenness = eyeOpenness(lm)
        let eyeMid = CGPoint(x: (src[0].x + src[1].x) / 2, y: (src[0].y + src[1].y) / 2)
        let eyeDist = hypot(src[1].x - src[0].x, src[1].y - src[0].y)
        cues.noseOffset = eyeDist > 0 ? Float((src[2].x - eyeMid.x) / eyeDist) : 0
        let faceRect = VNImageRectForNormalizedRect(face.boundingBox, Int(size.width), Int(size.height))
        cues.glare = glare(image, around: faceRect)
        cues.deviceFrame = deviceFrame(pixelBuffer, face: face.boundingBox)
        return FaceSample(embedding: embedding, cues: cues)
    }

    // MARK: Liveness deny cues

    /// Share of near white pixels in a region 1.6x the face box. Skin shine makes small spots;
    /// a phone or tablet screen reflecting room light makes a large one.
    private func glare(_ image: CIImage, around face: CGRect) -> Float {
        let r = face.insetBy(dx: -face.width * 0.3, dy: -face.height * 0.3).intersection(image.extent)
        guard r.width > 4, r.height > 4 else { return 0 }
        let side = 64
        let small = image.cropped(to: r)
            .transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY)
                .concatenating(CGAffineTransform(scaleX: CGFloat(side) / r.width, y: CGFloat(side) / r.height)))
        var px = [UInt8](repeating: 0, count: side * side * 4)
        ciContext.render(small, toBitmap: &px, rowBytes: side * 4,
                         bounds: CGRect(x: 0, y: 0, width: side, height: side), format: .RGBA8, colorSpace: nil)
        var hot = 0
        for i in stride(from: 0, to: px.count, by: 4) where min(px[i], px[i + 1], px[i + 2]) > 245 { hot += 1 }
        return Float(hot) / Float(side * side)
    }

    /// True if a clear rectangle (phone, tablet, monitor bezel) closely frames the face, as when
    /// someone holds a device showing a face up to the camera. Normalized Vision coordinates.
    private func deviceFrame(_ pb: CVPixelBuffer, face: CGRect) -> Bool {
        let req = VNDetectRectanglesRequest()
        req.minimumSize = 0.15
        req.maximumObservations = 6
        req.minimumConfidence = 0.7
        req.minimumAspectRatio = 0.3
        req.quadratureTolerance = 20
        try? VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up).perform([req])
        for r in req.results ?? [] {
            let box = r.boundingBox
            if box.contains(face), area(box) < area(face) * 5 { return true }
        }
        return false
    }

    /// Cosine distance (1 - cosine similarity) to the closest enrolled embedding. 0 is identical.
    static func bestDistance(_ e: [Float], to enrolled: [[Float]]) -> Float {
        var best = Float.greatestFiniteMagnitude
        for x in enrolled where x.count == e.count {
            var dot: Float = 0
            for i in 0..<e.count { dot += e[i] * x[i] }
            best = min(best, 1 - dot)
        }
        return best
    }

    // MARK: Alignment

    /// Eye centers, nose tip, mouth corners in Vision image coordinates (origin bottom left).
    private func fivePoints(_ lm: VNFaceLandmarks2D, size: CGSize) -> [CGPoint]? {
        func pts(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint]? {
            guard let r, r.pointCount > 0 else { return nil }
            return r.pointsInImage(imageSize: size)
        }
        func center(_ p: [CGPoint]) -> CGPoint {
            CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
        }
        guard let le = pts(lm.leftPupil) ?? pts(lm.leftEye),
              let re = pts(lm.rightPupil) ?? pts(lm.rightEye),
              let lips = pts(lm.outerLips)
        else { return nil }
        // Nose tip: lowest point of the nose crest, or failing that of the nose outline.
        guard let nose = (pts(lm.noseCrest) ?? pts(lm.nose))?.min(by: { $0.y < $1.y }) else { return nil }

        let eyes = [center(le), center(re)].sorted { $0.x < $1.x }
        guard let mL = lips.min(by: { $0.x < $1.x }), let mR = lips.max(by: { $0.x < $1.x }) else { return nil }
        return [eyes[0], eyes[1], nose, mL, mR]
    }

    /// Least squares similarity transform (rotation, uniform scale, shift) from `src` onto the
    /// template, then a 112x112 crop. Works in y up coordinates to match CIImage.
    private func alignedCrop(_ image: CIImage, src: [CGPoint]) -> CGImage? {
        let dst = Self.template.map { CGPoint(x: $0.x, y: 112 - $0.y) }
        let n = CGFloat(src.count)
        let sm = CGPoint(x: src.map(\.x).reduce(0, +) / n, y: src.map(\.y).reduce(0, +) / n)
        let dm = CGPoint(x: dst.map(\.x).reduce(0, +) / n, y: dst.map(\.y).reduce(0, +) / n)
        // Treat points as complex numbers: dst = a * src + b, solve for complex a.
        var num = CGPoint.zero, den: CGFloat = 0
        for (s, d) in zip(src, dst) {
            let sx = s.x - sm.x, sy = s.y - sm.y, dx = d.x - dm.x, dy = d.y - dm.y
            num.x += dx * sx + dy * sy // real part of d * conj(s)
            num.y += dy * sx - dx * sy // imaginary part
            den += sx * sx + sy * sy
        }
        guard den > 0 else { return nil }
        let a = num.x / den, b = num.y / den
        let tx = dm.x - (a * sm.x - b * sm.y)
        let ty = dm.y - (b * sm.x + a * sm.y)
        let t = CGAffineTransform(a: a, b: b, c: -b, d: a, tx: tx, ty: ty)
        let out = image.transformed(by: t).cropped(to: CGRect(x: 0, y: 0, width: 112, height: 112))
        return ciContext.createCGImage(out, from: CGRect(x: 0, y: 0, width: 112, height: 112))
    }

    // MARK: Embedding

    private func embed(_ cg: CGImage) -> [Float]? {
        guard let model, let inputConstraint,
              let input = try? MLFeatureValue(cgImage: cg, constraint: inputConstraint),
              let provider = try? MLDictionaryFeatureProvider(dictionary: ["input_image": input]),
              let out = try? model.prediction(from: provider),
              let arr = out.featureValue(for: "embedding")?.multiArrayValue
        else { return nil }
        var v = (0..<arr.count).map { arr[$0].floatValue }
        let norm = sqrt(v.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return nil }
        for i in v.indices { v[i] /= norm }
        return v
    }

    // MARK: Helpers

    private func area(_ r: CGRect) -> CGFloat { r.width * r.height }

    /// Height/width ratio of each eye outline, averaged. Drops sharply during a blink.
    private func eyeOpenness(_ lm: VNFaceLandmarks2D) -> Float {
        func ratio(_ region: VNFaceLandmarkRegion2D?) -> Float? {
            guard let pts = region?.normalizedPoints, pts.count > 2 else { return nil }
            let xs = pts.map(\.x), ys = pts.map(\.y)
            let width = (xs.max()! - xs.min()!)
            guard width > 0 else { return nil }
            return Float((ys.max()! - ys.min()!) / width)
        }
        let vals = [ratio(lm.leftEye), ratio(lm.rightEye)].compactMap { $0 }
        return vals.isEmpty ? 0 : vals.reduce(0, +) / Float(vals.count)
    }
}
