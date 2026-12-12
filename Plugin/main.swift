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

#if QUALITY_MONITOR
@objc(VSRQualityMonitor)
#else
@objc(VSRTemporalEffect)
#endif
final class VSRTemporalEffect: NSObject, FxTileableEffect {
    private var global: GlobalBypass!
    private let live = OSAllocatedUnfairLock(initialState: false)
    private let previewContext: CIContext
    private let manager: PROAPIAccessing
    private let queue: MTLCommandQueue
    private let log = Logger(subsystem: "local.vsr.temporal", category: "frames")
    private let invalid = NSError(domain: FxPlugErrorDomain, code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Missing temporal input or incompatible Metal tiles"])

    required init?(apiManager: PROAPIAccessing) {
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else { return nil }
        self.queue = queue
        manager = apiManager
        previewContext = CIContext(mtlCommandQueue: queue, options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
        super.init()
        // Keep diagnostic commands isolated from real exports.
        let channel = "user.uid.\(getuid()).\(Bundle.main.bundleIdentifier ?? "local.vsr.debug").bypass"
        global = GlobalBypass(name: channel) { [weak self] in self?.refresh() }
    }

    func pluginInstanceAddedToDocument() { live.withLock { $0 = true } }

    @objc private func toggleGlobalBypass() {
        if !global.toggle() { log.error("Global bypass command failed") }
    }

    // Ask each live document instance to invalidate its own result. Host acceptance
    // of a parameter write alone cannot prove that existing renders were discarded.
    private func refresh() {
        guard live.withLock({ $0 }) else { return }
        guard let action = manager.api(for: FxCustomParameterActionAPI_v4.self) as? FxCustomParameterActionAPI_v4
        else { log.notice("No action API"); return }
        action.startAction(self)
        defer { action.endAction(self) }
        guard let get = manager.api(for: FxParameterRetrievalAPI_v6.self) as? FxParameterRetrievalAPI_v6,
              let set = manager.api(for: FxParameterSettingAPI_v5.self) as? FxParameterSettingAPI_v5
        else { log.notice("No document refresh API"); return }
        var old = ObjCBool(false)
        let time = action.currentTime()
        let ok = time.isNumeric && get.getBoolValue(&old, fromParameter: 107, at: time) &&
            set.setBoolValue(!old.boolValue, toParameter: 107, at: time)
        log.notice("Global bypass=\(self.global.enabled) refresh=\(ok)")
    }

    private let lock = NSLock()
    private var restorer: Restorer?
    func addParameters() throws {
        guard let api = manager.api(for: FxParameterCreationAPI_v5.self) as? FxParameterCreationAPI_v5 else { throw invalid }
        func addMask(_ slot: Int) throws {
            let flags = FxParameterFlags(slot == 0 ? kFxParameterFlag_DEFAULT : kFxParameterFlag_HIDDEN)
            for (edge, name) in ["Left", "Right", "Bottom", "Top"].enumerated() {
                let label = slot == 0 ? name : "Mask \(slot+1) \(name)"
                guard api.addFloatSlider(withName: label, parameterID: Selection.parameter(slot, edge),
                    defaultValue: Selection.defaults(slot)[edge], parameterMin: 0, parameterMax: 1,
                    sliderMin: 0, sliderMax: 1, delta: 0.001, parameterFlags: flags) else { throw invalid }
            }
        }
        try addMask(0)
        #if QUALITY_MONITOR
        let showFramesByDefault = false // Keep the diagnostic label visible.
        #else
        let showFramesByDefault = true
        #endif
        guard api.addPushButton(withName: "Toggle Global Bypass", parameterID: 105,
                    selector: #selector(toggleGlobalBypass), parameterFlags: FxParameterFlags(kFxParameterFlag_DEFAULT)),
              api.addToggleButton(withName: "Refresh", parameterID: 107, defaultValue: false,
                    parameterFlags: FxParameterFlags(kFxParameterFlag_HIDDEN | kFxParameterFlag_NOT_ANIMATABLE | kFxParameterFlag_DONT_SAVE)),
              api.addToggleButton(withName: "Show frames", parameterID: 104, defaultValue: showFramesByDefault,
                    parameterFlags: FxParameterFlags(kFxParameterFlag_DEFAULT)) else { throw invalid }
        #if !QUALITY_MONITOR
        let limit = Int32(Selection.limit)
        guard api.addIntSlider(withName: "Mask Count", parameterID: Selection.countID, defaultValue: 1,
            parameterMin: 1, parameterMax: limit, sliderMin: 1, sliderMax: limit, delta: 1,
            parameterFlags: FxParameterFlags(kFxParameterFlag_NOT_ANIMATABLE)) else { throw invalid }
        for slot in 1..<Selection.limit { try addMask(slot) }
        #endif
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
        guard let selections = Selection.read(manager, at: time) else { throw invalid }
        var values = selections.flatMap { $0.values }
        var showFrames = ObjCBool(false)
        guard api.getBoolValue(&showFrames, fromParameter: 104, at: time) else { throw invalid }
        live.withLock { $0 = true }
        let mode = FramePlan.Mode(global: global.enabled, local: showFrames.boolValue)
        var step = CMTime.zero
        #if !QUALITY_MONITOR
        if mode == .render {
            guard let timing = manager.api(for: FxTimingAPI_v4.self) as? FxTimingAPI_v4 else { throw invalid }
            timing.frameDuration(&step)
            guard step.isNumeric, step > .zero else { throw invalid }
        }
        #endif
        values.append(Double(mode.rawValue))
        var data = Data(bytes: &step, count: MemoryLayout<CMTime>.size)
        values.withUnsafeBytes { data.append(contentsOf: $0) }
        state?.pointee = data as NSData
    }

    private func framePlan(_ state: Data?) throws -> FramePlan {
        guard let state else { throw invalid }
        // Preserve the single-mask layout: CMTime, four doubles per mask, mode.
        let bytes = state.count - MemoryLayout<CMTime>.size - 8
        guard bytes.isMultiple(of: 32), (1...Selection.limit).contains(bytes/32) else { throw invalid }
        let flag = state.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: state.count-8, as: Double.self) }
        guard let raw = UInt8(exactly: flag), let mode = FramePlan.Mode(rawValue: raw) else { throw invalid }
        return FramePlan(mode: mode)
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
        let selections = pluginState.withUnsafeBytes { bytes in
            stride(from: MemoryLayout<CMTime>.size, to: bytes.count-8, by: 32).map { offset in
                Selection((0..<4).map { bytes.loadUnaligned(fromByteOffset: offset + 8*$0, as: Double.self) })
            }
        }
        if plan.mode == .globalBypass || plan.diagnostic {
            let source = sourceImages[0]
            let frame = destination.picture
            guard let texture = source.metalTexture(for: queue.device), source.picture.size == frame.size,
                  let image = CIImage(mtlTexture: texture, options: [.colorSpace: NSNull()]) else { throw invalid }
            let aligned = image.cropped(to: source.picture).transformed(by:
                .init(translationX: frame.minX-source.picture.minX, y: frame.minY-source.picture.minY))
            let topDown = destination.imageOrigin == UInt(kFxImageOrigin_TOP_LEFT)
            let result: CIImage
            if plan.mode == .globalBypass {
                result = try selections.reduce(aligned) { image, selection in
                    try DisabledPreview.apply(to: image, selection: selection.rect(in: frame), topDown: topDown)
                }
            } else {
                #if QUALITY_MONITOR
                guard let panel = QualityLabel.panel else { throw invalid }
                result = QualityLabel.overlay(panel, in: frame, topDown: topDown).composited(over: aligned)
                #else
                throw invalid
                #endif
            }
            let bounds = CGRect(x: 0, y: 0, width: output.width, height: output.height)
            previewContext.render(result.clampedToExtent(), to: output, commandBuffer: buffer,
                                  bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        } else if plan.showFrames {
            guard let input = sourceImages[0].metalTexture(for: queue.device),
                  FramePlan.copyCurrent(input, to: output, command: buffer) else { throw invalid }
            log.debug("Full-frame preview render=\(time.seconds) input=\(sourceImages[0].mediaTime.seconds)")
        } else {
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
            let regions = selections.map { $0.rect(in: images[1].extent) }
            let result = try engine.repair(images, regions: regions)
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
