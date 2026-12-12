import AppKit
import Metal
import OSLog

@objc(VSRSelectionControl)
final class VSRSelectionControl: NSObject, FxOnScreenControl_v4 {
    private struct Drag {
        let start: CGPoint
        let selection: Selection
        let target: Selection.Target
    }

    private let manager: PROAPIAccessing
    private let queue: MTLCommandQueue
    private let library: MTLLibrary
    private let lock = NSLock()
    private var pipelines: [MTLPixelFormat: MTLRenderPipelineState] = [:]
    private var hover = Selection.Target.none
    private var drag: Drag?
    private let log = Logger(subsystem: "local.vsr.temporal", category: "selection")

    required init?(apiManager: PROAPIAccessing) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let url = Bundle.main.url(forResource: "Selection", withExtension: "metallib"),
              let library = try? device.makeLibrary(URL: url) else { return nil }
        self.queue = queue
        self.library = library
        manager = apiManager
        super.init()
        log.info("Loaded rectangular subtitle selection")
    }

    func drawingCoordinates() -> FxDrawingCoordinates { FxDrawingCoordinates(kFxDrawingCoordinates_CANVAS) }

    private var osc: FxOnScreenControlAPI_v4? {
        manager.api(for: FxOnScreenControlAPI_v4.self) as? FxOnScreenControlAPI_v4
    }

    private func convert(_ point: CGPoint, toCanvas: Bool) -> CGPoint? {
        guard let osc else { return nil }
        let object = FxDrawingCoordinates(kFxDrawingCoordinates_OBJECT)
        let canvas = drawingCoordinates()
        var x = Double.nan, y = Double.nan
        osc.convertPoint(fromSpace: toCanvas ? object : canvas, fromX: point.x, fromY: point.y,
                         toSpace: toCanvas ? canvas : object, toX: &x, toY: &y)
        return x.isFinite && y.isFinite ? CGPoint(x:x,y:y) : nil
    }

    private func geometry(_ time: CMTime) -> (selections: [Selection], boxes: [[CGPoint]])? {
        guard let selections = Selection.read(manager, at: time) else { return nil }
        let boxes = selections.map { selection in
            selection.corners.compactMap { convert($0, toCanvas: true) }
        }
        return boxes.allSatisfy { $0.count == 4 } ? (selections, boxes) : nil
    }

    private func pipeline(_ format: MTLPixelFormat) throws -> MTLRenderPipelineState {
        try lock.withLock {
            if let existing = pipelines[format] { return existing }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "canvasTriangle")
            descriptor.fragmentFunction = library.makeFunction(name: "selectionOverlay")
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = format
            color.isBlendingEnabled = true
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            let pipeline = try queue.device.makeRenderPipelineState(descriptor: descriptor)
            pipelines[format] = pipeline
            return pipeline
        }
    }

    func drawOSC(withWidth width: Int, height: Int, activePart: Int, destinationImage: FxImageTile, at time: CMTime) {
        guard let output = destinationImage.metalTexture(for: queue.device),
              let command = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer {
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
        }
        guard let (_, boxes) = geometry(time) else { return }
        do { encoder.setRenderPipelineState(try pipeline(output.pixelFormat)) }
        catch { log.error("Overlay pipeline failed: \(error)"); return }
        let target = lock.withLock { drag?.target ?? hover }
        for (slot, corners) in boxes.enumerated() {
            let points = corners.map { SIMD2<Float>(Float($0.x),Float($0.y)) }
            var active = slot == target.slot ? Int32(target.part.rawValue) : 0
            points.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0) }
            encoder.setFragmentBytes(&active, length: 4, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
    }

    private func hit(_ point: CGPoint, _ time: CMTime) -> Selection.Target {
        guard let geometry = geometry(time) else { return .none }
        return Selection.target(point, boxes: geometry.boxes)
    }

    func hitTestOSC(atMousePositionX x: Double, mousePositionY y: Double, activePart: UnsafeMutablePointer<Int>?, at time: CMTime) {
        activePart?.pointee = hit(CGPoint(x:x,y:y), time).id
    }

    func mouseDown(atPositionX x: Double, positionY y: Double, activePart: Int, modifiers: FxModifierKeys, forceUpdate: UnsafeMutablePointer<ObjCBool>?, at time: CMTime) {
        let p = CGPoint(x:x,y:y)
        lock.withLock { drag = nil }
        guard let geometry = geometry(time), let start = convert(p, toCanvas: false) else { return }
        let target = Selection.target(p, boxes: geometry.boxes)
        guard target != .none else { return }
        lock.withLock { drag = Drag(start: start, selection: geometry.selections[target.slot], target: target) }
        forceUpdate?.pointee = true
    }

    func mouseDragged(atPositionX x: Double, positionY y: Double, activePart: Int, modifiers: FxModifierKeys, forceUpdate: UnsafeMutablePointer<ObjCBool>?, at time: CMTime) {
        guard let state = lock.withLock({ drag }),
              let end = convert(CGPoint(x:x,y:y), toCanvas: false),
              let api = manager.api(for: FxParameterSettingAPI_v5.self) as? FxParameterSettingAPI_v5,
              let boxes = Selection.read(manager, at: time), boxes.indices.contains(state.target.slot) else { return }
        let current = boxes[state.target.slot]
        let selection = state.selection.moved(state.target.part, from: state.start, to: end)
        for i in selection.values.indices where selection.values[i] != current.values[i] {
            api.setFloatValue(selection.values[i], toParameter: Selection.parameter(state.target.slot, i), at: time)
        }
        forceUpdate?.pointee = true
    }

    func mouseUp(atPositionX x: Double, positionY y: Double, activePart: Int, modifiers: FxModifierKeys, forceUpdate: UnsafeMutablePointer<ObjCBool>?, at time: CMTime) {
        lock.withLock { drag = nil; hover = .none }
        forceUpdate?.pointee = true
    }

    func mouseMoved(atPositionX x: Double, positionY y: Double, activePart: Int, modifiers: FxModifierKeys, forceUpdate: UnsafeMutablePointer<ObjCBool>?, at time: CMTime) {
        let target = hit(CGPoint(x:x,y:y),time)
        let changed = lock.withLock { let old = hover; hover = target; return old != target }
        forceUpdate?.pointee = ObjCBool(changed)
        switch target.part {
        case .none: osc?.setCursor(.arrow)
        case .body: osc?.setCursor(.openHand)
        case .left, .right: osc?.setCursor(.resizeLeftRight)
        case .top, .bottom: osc?.setCursor(.resizeUpDown)
        default: osc?.setCursor(.crosshair)
        }
    }

    func mouseEntered(atPositionX x: Double, positionY y: Double, modifiers: FxModifierKeys, forceUpdate: UnsafeMutablePointer<ObjCBool>?, at time: CMTime) {
        mouseMoved(atPositionX: x, positionY: y, activePart: 0, modifiers: modifiers, forceUpdate: forceUpdate, at: time)
    }

    func mouseExited(atPositionX x: Double, positionY y: Double, modifiers: FxModifierKeys, forceUpdate: UnsafeMutablePointer<ObjCBool>?, at time: CMTime) {
        lock.withLock { hover = .none }
        forceUpdate?.pointee = true
    }
    @objc(keyDownAtPositionX:positionY:keyPressed:modifiers:forceUpdate:didHandle:atTime:)
    func keyDown(atPositionX mousePositionX: Double, positionY mousePositionY: Double, keyPressed: UInt16, modifiers: FxModifierKeys, forceUpdate: UnsafeMutablePointer<ObjCBool>?, didHandle: UnsafeMutablePointer<ObjCBool>?, at time: CMTime) {
        forceUpdate?.pointee = false
        didHandle?.pointee = false
    }

    @objc(keyUpAtPositionX:positionY:keyPressed:modifiers:forceUpdate:didHandle:atTime:)
    func keyUp(atPositionX mousePositionX: Double, positionY mousePositionY: Double, keyPressed: UInt16, modifiers: FxModifierKeys, forceUpdate: UnsafeMutablePointer<ObjCBool>?, didHandle: UnsafeMutablePointer<ObjCBool>?, at time: CMTime) {
        forceUpdate?.pointee = false
        didHandle?.pointee = false
    }
}
