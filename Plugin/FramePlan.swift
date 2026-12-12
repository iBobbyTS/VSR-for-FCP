import CoreMedia
import Metal

/// FxPlug uses the first requested image for the effect's bounds. STTN uses chronological order.
struct FramePlan {
    let showFrames: Bool
    var inputCount: Int { showFrames ? 1 : 3 }

    func requests(at time: CMTime, step: CMTime) -> [CMTime] {
        showFrames ? [time] : [time, time - step, time + step]
    }

    func modelInputs<T>(_ inputs: [T]) -> [T] {
        precondition(!showFrames && inputs.count == inputCount)
        return [inputs[1], inputs[0], inputs[2]]
    }

    /// sourceTileRect requests the same tile as the output, including host padding.
    static func copyCurrent(_ input: MTLTexture, to output: MTLTexture, command: MTLCommandBuffer) -> Bool {
        guard input.width == output.width, input.height == output.height,
              input.pixelFormat == output.pixelFormat,
              let blit = command.makeBlitCommandEncoder() else { return false }
        blit.copy(from: input, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: output.width, height: output.height, depth: 1),
                  to: output, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        blit.endEncoding()
        return true
    }
}
