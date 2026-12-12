import Foundation
import Metal
import CoreImage
import OSLog

private extension FxImageTile {
    var picture: CGRect {
        func rect(_ b: FxRect) -> CGRect {
            CGRect(x: Int(b.left), y: Int(b.bottom), width: Int(b.right-b.left), height: Int(b.top-b.bottom))
        }
        return pictureInTile(image: rect(imagePixelBounds), tile: rect(tilePixelBounds))
    }
}

@objc(VSRTemporalEffect)
final class VSRTemporalEffect: NSObject, FxTileableEffect {
    private let manager: PROAPIAccessing
    private let queue: MTLCommandQueue
    private let log = Logger(subsystem: "local.vsr.temporal", category: "frames")
    private let invalid = NSError(domain: FxPlugErrorDomain, code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Missing temporal input or incompatible Metal tiles"])

    required init?(apiManager: PROAPIAccessing) {
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else { return nil }
        self.queue = queue
        manager = apiManager
    }

    private let lock = NSLock()
    private var restorer: Restorer?
    private let controls: [(String, Double)] = [
        ("Left", 0.1), ("Right", 0.9), ("Bottom", 0.04), ("Top", 0.18)
    ]
    func addParameters() throws {
        guard let api = manager.api(for: FxParameterCreationAPI_v5.self) as? FxParameterCreationAPI_v5 else { throw invalid }
        for (i, control) in controls.enumerated() {
            guard api.addFloatSlider(withName: control.0, parameterID: UInt32(100+i), defaultValue: control.1,
                parameterMin: 0, parameterMax: 1, sliderMin: 0, sliderMax: 1, delta: 0.001,
                parameterFlags: FxParameterFlags(kFxParameterFlag_DEFAULT)) else { throw invalid }
        }
        guard api.addToggleButton(withName: "Show frames", parameterID: 104, defaultValue: false,
            parameterFlags: FxParameterFlags(kFxParameterFlag_DEFAULT)) else { throw invalid }
    }

    func properties(_ properties: AutoreleasingUnsafeMutablePointer<NSDictionary>?) throws {
        properties?.pointee = [
            kFxPropertyKey_MayRemapTime: true,
            kFxPropertyKey_DesiredProcessingColorInfo: kFxImageColorInfo_RGB_GAMMA_VIDEO,
            kFxPropertyKey_NeedsFullBuffer: true,
            kFxPropertyKey_VariesWhenParamsAreStatic: true,
            kFxPropertyKey_PixelTransformSupport: kFxPixelTransform_ScaleTranslate
        ] as NSDictionary
    }

    func pluginState(_ state: AutoreleasingUnsafeMutablePointer<NSData>?, at time: CMTime, quality: UInt) throws {
        guard let api = manager.api(for: FxParameterRetrievalAPI_v6.self) as? FxParameterRetrievalAPI_v6 else { throw invalid }
        var values = controls.map { $0.1 }
        for i in values.indices {
            guard api.getFloatValue(&values[i], fromParameter: UInt32(100+i), at: time) else { throw invalid }
        }
        var showFrames = ObjCBool(false)
        guard api.getBoolValue(&showFrames, fromParameter: 104, at: time) else { throw invalid }
        var step = CMTime.zero
        if !showFrames.boolValue {
            guard let timing = manager.api(for: FxTimingAPI_v4.self) as? FxTimingAPI_v4 else { throw invalid }
            timing.frameDuration(&step)
            guard step.isNumeric, step > .zero else { throw invalid }
        }
        values.append(showFrames.boolValue ? 1 : 0)
        var data = Data(bytes: &step, count: MemoryLayout<CMTime>.size)
        values.withUnsafeBytes { data.append(contentsOf: $0) }
        state?.pointee = data as NSData
    }

    private func framePlan(_ state: Data?) throws -> FramePlan {
        guard let state, state.count == MemoryLayout<CMTime>.size + 5*8 else { throw invalid }
        let flag = state.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: state.count-8, as: Double.self) }
        return FramePlan(showFrames: flag >= 0.5)
    }

    func scheduleInputs(_ requests: AutoreleasingUnsafeMutablePointer<NSArray?>?, withPluginState state: Data?, at time: CMTime) throws {
        guard let state else { throw invalid }
        let plan = try framePlan(state)
        let step = state.withUnsafeBytes { $0.loadUnaligned(as: CMTime.self) }
        let times = plan.requests(at: time, step: step)
        let scheduled = times.compactMap {
            FxImageTileRequest(source: kFxImageTileRequestSourceEffectClip, time: $0, includeFilters: true, parameterID: 0)
        }
        guard scheduled.count == plan.inputCount else { throw invalid }
        requests?.pointee = scheduled as NSArray
    }

    func destinationImageRect(_ rect: UnsafeMutablePointer<FxRect>, sourceImages: [FxImageTile], destinationImage: FxImageTile, pluginState: Data?, at time: CMTime) throws {
        guard let first = sourceImages.first else { throw invalid }
        rect.pointee = first.imagePixelBounds
    }

    func sourceTileRect(_ rect: UnsafeMutablePointer<FxRect>, sourceImageIndex: UInt, sourceImages: [FxImageTile], destinationTileRect: FxRect, destinationImage: FxImageTile, pluginState: Data?, at time: CMTime) throws {
        rect.pointee = destinationTileRect
    }

    func renderDestinationImage(_ destination: FxImageTile, sourceImages: [FxImageTile], pluginState: Data?, at time: CMTime) throws {
        let plan = try framePlan(pluginState)
        guard sourceImages.count == plan.inputCount, let output = destination.metalTexture(for: queue.device),
              let buffer = queue.makeCommandBuffer(), let pluginState else { throw invalid }
        if plan.showFrames {
            guard let input = sourceImages[0].metalTexture(for: queue.device),
                  FramePlan.copyCurrent(input, to: output, command: buffer) else { throw invalid }
            log.debug("Full-frame preview render=\(time.seconds) input=\(sourceImages[0].mediaTime.seconds)")
        } else {
            let v = (0..<4).map { i in pluginState.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: MemoryLayout<CMTime>.size + 8*i, as: Double.self) } }
            lock.lock()
            defer { lock.unlock() }
            if restorer == nil {
                guard let url = Bundle.main.url(forResource: "STTNAuto", withExtension: "mlmodelc") else { throw invalid }
                restorer = try Restorer(device: queue.device, url: url)
            }
            guard let engine = restorer else { throw invalid }
            let frame = destination.picture
            let images = try plan.modelInputs(sourceImages).map { tile -> CIImage in
                let picture = tile.picture
                guard let texture = tile.metalTexture(for: queue.device),
                      picture.size == frame.size,
                      let image = CIImage(mtlTexture: texture, options: [.colorSpace: NSNull()]) else { throw invalid }
                // A padded tile is larger than the picture. Keep the model in picture coordinates.
                return image.cropped(to: picture)
                    .transformed(by: .init(translationX: -picture.minX, y: -picture.minY))
            }
            let rect = Selection(v).rect(in: images[1].extent)
            let result = try engine.repair(images, region: rect)
                .transformed(by: .init(translationX: frame.minX, y: frame.minY)).clampedToExtent()
            let bounds = CGRect(x: 0, y: 0, width: output.width, height: output.height)
            engine.context.render(result, to: output, commandBuffer: buffer, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
    }
}

FxPrincipal.startServicePrincipal()
