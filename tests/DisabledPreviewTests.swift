import CoreImage
import Metal

@main enum DisabledPreviewTests {
    static func main() throws {
        let frame = CGRect(x: 3, y: 2, width: 640, height: 360)
        let selection = Selection([0.125,0.75,0.125,0.25]).rect(in: frame)
        let area = DisabledPreview.area(for: selection, in: frame)
        precondition(area == CGRect(x: 60, y: 24, width: 446, height: 91))
        let edge = CGRect(x: 3, y: 322, width: 80, height: 40)
        precondition(DisabledPreview.area(for: edge, in: frame) == CGRect(x: 3, y: 302, width: 100, height: 60))
        precondition(DisabledPreview.area(for: .zero, in: frame).isEmpty)
        let device = MTLCreateSystemDefaultDevice()!
        let queue = device.makeCommandQueue()!
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 640, height: 360, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = .shared
        let texture = device.makeTexture(descriptor: desc)!
        let context = CIContext(mtlDevice: device, options: [.workingColorSpace: NSNull()])
        var bytes = [UInt8](repeating: 255, count: 640*360*4)
        for i in 0..<(640*360) {
            let v: UInt8 = i.isMultiple(of: 2) ? 0 : 255
            for c in 0..<3 { bytes[4*i+c] = v }
        }
        let image = CIImage(bitmapData: Data(bytes), bytesPerRow: 640*4, size: frame.size, format: .RGBA8, colorSpace: nil)
            .transformed(by: .init(translationX: 3,y: 2))
        for topDown in [false, true] {
            let result = try DisabledPreview.apply(to: image, selection: selection, topDown: topDown)
            var out = [UInt8](repeating: 0, count: bytes.count)
            let command = queue.makeCommandBuffer()!
            context.render(result, to: texture, commandBuffer: command, bounds: frame, colorSpace: CGColorSpaceCreateDeviceRGB())
            command.commit()
            command.waitUntilCompleted()
            if let error = command.error { throw error }
            texture.getBytes(&out, bytesPerRow: 640*4, from: MTLRegionMake2D(0,0,640,360), mipmapLevel: 0)
            var white = 0, dark = 0
            for i in 0..<(640*360) {
                let p = CGPoint(x: i%640+3, y: i/640+2)
                if !area.contains(p) {
                    precondition(out[4*i...4*i+3] == bytes[4*i...4*i+3])
                } else if p.x == 86 && p.y >= 47 && p.y < 92 {
                    precondition((110...145).contains(out[4*i]))
                } else {
                    if out[4*i] > 210 { white += 1 }
                    if out[4*i] < 85 { dark += 1 }
                }
            }
            // Sample black stripes at the outer edge, halfway and inside the selection.
            func pixel(_ x: Int, _ y: Int) -> UInt8 { out[((y-2)*640+x-3)*4] }
            precondition(pixel(85,24) < 5 && (50...80).contains(pixel(85,35)) && pixel(85,47) > 110)
            precondition(pixel(61,48) < 5 && (45...80).contains(pixel(71,48)) && pixel(83,48) > 110)
            precondition(pixel(71,35) < pixel(85,35) && pixel(71,35) > 10)
            precondition(pixel(85,114) < 5 && pixel(505,48) < 5)
            precondition(white > 100 && dark > 100)
            if !topDown, CommandLine.arguments.count == 2 {
                try context.writePNGRepresentation(of: result, to: URL(fileURLWithPath: CommandLine.arguments[1]),
                    format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            }
        }
        print("Passed GPU blur, watermark, clipped padding and unchanged outside pixels")
    }
}
