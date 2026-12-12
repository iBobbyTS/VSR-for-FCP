import CoreImage
import Metal
import OSLog

@objc(VSRQualityMonitor)
final class VSRQualityMonitor: NSObject, FxTileableEffect {
    private let queue: MTLCommandQueue
    private let context: CIContext
    private let log = Logger(subsystem: "local.vsr.quality", category: "render")
    private let gate = PlayheadGate()
    private let manager: PROAPIAccessing

    private let invalid = NSError(domain: FxPlugErrorDomain, code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Cannot render quality label"])

    required init?(apiManager: PROAPIAccessing) {
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else { return nil }
        manager = apiManager
        self.queue = queue
        context = CIContext(mtlCommandQueue: queue, options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    }

    func addParameters() throws {}

    func properties(_ properties: AutoreleasingUnsafeMutablePointer<NSDictionary>?) throws {
        properties?.pointee = [
            kFxPropertyKey_DesiredProcessingColorInfo: kFxImageColorInfo_RGB_GAMMA_VIDEO,
            kFxPropertyKey_NeedsFullBuffer: true,
            kFxPropertyKey_VariesWhenParamsAreStatic: true,
            kFxPropertyKey_PixelTransformSupport: kFxPixelTransform_ScaleTranslate
        ] as NSDictionary
    }

    func pluginState(_ state: AutoreleasingUnsafeMutablePointer<NSData>?, at time: CMTime, quality: UInt) throws {
        // Observer time belongs to the project, while the effect gets input time.
        var timeline = CMTime.invalid
        if let timing = manager.api(for: FxTimingAPI_v4.self) as? FxTimingAPI_v4 {
            timing.timelineTime(&timeline, fromInputTime: time)
        }
        var seconds = timeline.seconds
        state?.pointee = NSData(bytes: &seconds, length: MemoryLayout<Double>.size)
    }

    func destinationImageRect(_ rect: UnsafeMutablePointer<FxRect>, sourceImages: [FxImageTile], destinationImage: FxImageTile, pluginState: Data?, at time: CMTime) throws {
        guard let first = sourceImages.first else { throw invalid }
        rect.pointee = first.imagePixelBounds
    }

    func sourceTileRect(_ rect: UnsafeMutablePointer<FxRect>, sourceImageIndex: UInt, sourceImages: [FxImageTile], destinationTileRect: FxRect, destinationImage: FxImageTile, pluginState: Data?, at time: CMTime) throws {
        rect.pointee = destinationTileRect
    }

    func renderDestinationImage(_ destination: FxImageTile, sourceImages: [FxImageTile], pluginState: Data?, at time: CMTime) throws {
        guard let pluginState, pluginState.count == MemoryLayout<Double>.size,
              let source = sourceImages.first, let input = source.metalTexture(for: queue.device),
              let output = destination.metalTexture(for: queue.device),
              let buffer = queue.makeCommandBuffer() else { throw invalid }
        let seconds = pluginState.withUnsafeBytes { $0.loadUnaligned(as: Double.self) }
        // Only the diagnostic effect observes external events. Never drop a host request.
        let event = gate.claim(at: seconds)
        if event == nil || !FramePlan.copyCurrent(input, to: output, command: buffer) {
            guard let image = CIImage(mtlTexture: input, options: [.colorSpace: NSNull()]),
                  let panel = QualityLabel.panel else { throw invalid }
            let bounds = CGRect(x: 0, y: 0, width: output.width, height: output.height)
            let topDown = destination.imageOrigin == UInt(kFxImageOrigin_TOP_LEFT)
            let result = event == nil ? QualityLabel.overlay(panel, in: bounds, topDown: topDown).composited(over: image) : image
            context.render(result, to: output, commandBuffer: buffer, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
        if let event { gate.acknowledge(event) }
        log.debug("input=\(time.seconds) timeline=\(seconds) bypass=\(event != nil)")
    }
}

FxPrincipal.startServicePrincipal()
