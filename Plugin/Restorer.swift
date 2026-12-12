import CoreML
import CoreImage
import Metal

/// SDR prototype. Coordinates passed to Core Image have their origin at the bottom.
final class Restorer {
    enum Failure: Error { case invalidInput, modelOutput, missingTexture }
    let context: CIContext
    let model: MLModel
    let width = 640, height = 120

    init(device: MTLDevice, url: URL) throws {
        context = CIContext(mtlDevice: device, options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndGPU
        model = try MLModel(contentsOf: url, configuration: config)
    }

    func repair(_ images: [CIImage], region: CGRect) throws -> CIImage {
        try repair(images, regions: [region])
    }

    // The model consumes a full-width strip. Share one prediction for identical
    // input strips, but composite only the requested rectangles, never their gaps.
    static func strips(_ regions: [CGRect], in bounds: CGRect) -> [(strip: CGRect, masks: [CGRect])] {
        let height = min(bounds.height, max(1, floor(bounds.width * 3 / 16)))
        var jobs: [(strip: CGRect, masks: [CGRect])] = []
        for region in regions where !region.isEmpty {
            let mask = bounds.intersection(region.integral)
            guard !mask.isEmpty else { continue }
            var y = mask.minY
            while y < mask.maxY {
                let slice = CGRect(x: mask.minX, y: y, width: mask.width, height: min(height, mask.maxY-y))
                let base = max(0, min(bounds.height-height, floor(slice.midY-height/2)))
                let strip = CGRect(x: 0, y: base, width: bounds.width, height: height)
                if let index = jobs.firstIndex(where: { $0.strip == strip }) {
                    jobs[index].masks.append(slice)
                } else {
                    jobs.append((strip, [slice]))
                }
                y = slice.maxY
            }
        }
        return jobs
    }

    func repair(_ images: [CIImage], regions: [CGRect]) throws -> CIImage {
        guard images.count == 3 else { throw Failure.invalidInput }
        let bounds = images[1].extent
        var result = images[1]
        for job in Self.strips(regions, in: bounds) {
            let patch = try repairStrip(images, strip: job.strip)
            for mask in job.masks {
                result = patch.cropped(to: mask).composited(over: result)
            }
        }
        return result.cropped(to: bounds)
    }

    private func repairStrip(_ images: [CIImage], strip: CGRect) throws -> CIImage {
        let bounds = images[1].extent
        let base = strip.minY
        let n = width*height
        let x = try MLMultiArray(shape: [1,3,3,120,640], dataType: .float16)
        let size = CGRect(x: 0, y: 0, width: width, height: height)
        var bytes = [UInt8](repeating: 255, count: n*4)
        let sx = size.width / strip.width, sy = size.height / strip.height
        for (t, image) in images.enumerated() {
            guard image.extent == bounds else { throw Failure.invalidInput }
            let scaled = image.cropped(to: strip).transformed(by: .init(translationX: 0, y: -base))
                .clampedToExtent().transformed(by: .init(scaleX: sx, y: sy))
            context.render(scaled, toBitmap: &bytes, rowBytes: 4*width, bounds: size, format: .RGBA8, colorSpace: nil)
            x.withUnsafeMutableBytes { raw, strides in
                let dst = raw.bindMemory(to: Float16.self)
                for i in 0..<n {
                    for c in 0..<3 {
                        let offset = t*strides[1] + c*strides[2] + (i/width)*strides[3] + (i%width)*strides[4]
                        dst[offset] = Float16(Float(bytes[i*4+c])/127.5-1)
                    }
                }
            }
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["frames": x])
        guard let y = try model.prediction(from: features).featureValue(for: "restored")?.multiArrayValue,
              y.dataType == .float16, y.shape == [1,3,120,640] else { throw Failure.modelOutput }
        try y.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: Float16.self)
            let s = y.strides.map(\.intValue)
            for i in 0..<n {
                for c in 0..<3 {
                    // The model already selected the center frame. Its only output is at index 0.
                    let v = Float(src[c*s[1] + (i/width)*s[2] + (i%width)*s[3]])
                    guard v.isFinite else { throw Failure.modelOutput }
                    bytes[i*4+c] = UInt8(clamping: Int((v+1)*127.5))
                }
                bytes[i*4+3] = 255
            }
        }
        let patch = CIImage(bitmapData: Data(bytes), bytesPerRow: width*4, size: size.size, format: .RGBA8, colorSpace: nil)
            .clampedToExtent().transformed(by: .init(scaleX: 1/sx, y: 1/sy))
            .transformed(by: .init(translationX: 0, y: base)).cropped(to: strip)
        return patch
    }
}
