import CoreMedia
import Metal

@main enum FramePreviewTests {
    static func main() throws {
        let preview = FramePlan(showFrames: true)
        let repair = FramePlan(showFrames: false)
        for step in [CMTime(value:1,timescale:60), CMTime(value:1001,timescale:24000)] {
            for number: Int32 in [0,8484,71,1,8484] {
                let current = CMTimeMultiply(step,multiplier:number)
                let single = preview.requests(at: current,step: .zero)
                let group = repair.requests(at: current,step: step)
                precondition(single.count == preview.inputCount && single == [current])
                precondition(group.count == repair.inputCount && group.first == current)
                precondition(repair.modelInputs(group) == [current-step,current,current+step])
            }
        }
        let device = MTLCreateSystemDefaultDevice()!
        let queue = device.makeCommandQueue()!
        for format: MTLPixelFormat in [.bgra8Unorm,.rgba16Float] {
            let w = 641, h = 37, rowBytes = w * (format == .bgra8Unorm ? 4 : 8)
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            desc.storageMode = .shared
            let input = device.makeTexture(descriptor:desc)!
            let output = device.makeTexture(descriptor:desc)!
            let region = MTLRegionMake2D(0,0,w,h)
            for frame in [12,13,11] {
                let pixels = (0..<(h*rowBytes)).map { UInt8(truncatingIfNeeded: $0*53 + frame) }
                input.replace(region: region,mipmapLevel:0,withBytes:pixels,bytesPerRow:rowBytes)
                let cmd = queue.makeCommandBuffer()!
                precondition(FramePlan.copyCurrent(input,to:output,command:cmd))
                cmd.commit()
                cmd.waitUntilCompleted()
                if let error = cmd.error { throw error }
                var result = [UInt8](repeating:0,count:pixels.count)
                output.getBytes(&result,bytesPerRow:rowBytes,from:region,mipmapLevel:0)
                precondition(result == pixels)
            }
        }
        print("Passed current-only preview, temporal order, seeking, and full-frame Metal byte comparisons")
    }
}
