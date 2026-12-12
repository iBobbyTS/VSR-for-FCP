import CoreImage
import Metal

// Run against the installed shader and compiled model, with different source and destination padding.
@main enum SelectionAlignment {
    static func main() throws {
        let resources = URL(fileURLWithPath: CommandLine.arguments[1])
        let device = MTLCreateSystemDefaultDevice()!
        let queue = device.makeCommandQueue()!
        let restorer = try Restorer(device: device, url: resources.appendingPathComponent("STTNAuto.mlmodelc"))
        func texture(_ w: Int, _ h: Int) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
            d.storageMode = .shared
            d.usage = [.shaderRead,.shaderWrite,.renderTarget]
            return device.makeTexture(descriptor: d)!
        }
        let src = texture(648,368), dst = texture(646,366)
        let image = CGRect(x: -110, y: -70, width: 640, height: 360)
        let a = pictureInTile(image: image, tile: CGRect(x:-113,y:-76,width:648,height:368))
        let b = pictureInTile(image: image, tile: CGRect(x:-111,y:-72,width:646,height:366))
        precondition(a.origin == CGPoint(x:3,y:2) && b.origin == CGPoint(x:1,y:4))
        var input = [UInt8](repeating:255,count:648*368*4)
        for i in 0..<(648*368) {
            input[4*i] = UInt8(truncatingIfNeeded: i*19)
            input[4*i+1] = UInt8(truncatingIfNeeded: (i/648)*47)
        }
        src.replace(region: MTLRegionMake2D(0,0,648,368), mipmapLevel:0, withBytes:input, bytesPerRow:648*4)
        let clean = CIImage(mtlTexture:src, options:[.colorSpace:NSNull()])!.cropped(to:a)
            .transformed(by:.init(translationX:-a.minX,y:-a.minY))
        let selection = Selection([0.125,0.75,0.125,0.25])
        let repaired = try restorer.repair([clean,clean,clean],region:selection.rect(in:clean.extent))
            .transformed(by:.init(translationX:b.minX,y:b.minY)).clampedToExtent()
        let cmd = queue.makeCommandBuffer()!
        restorer.context.render(repaired,to:dst,commandBuffer:cmd,bounds:CGRect(x:0,y:0,width:646,height:366),colorSpace:CGColorSpaceCreateDeviceRGB())
        cmd.commit()
        cmd.waitUntilCompleted()
        if let error = cmd.error { throw error }
        var bytes = [UInt8](repeating:0,count:646*366*4)
        dst.getBytes(&bytes, bytesPerRow:646*4, from:MTLRegionMake2D(0,0,646,366),mipmapLevel:0)
        var changed = CGRect.null
        var outside = 0
        for y in 0..<360 {
            for x in 0..<640 {
                let i = ((y+2)*648+x+3)*4, j = ((y+4)*646+x+1)*4
                if input[i..<(i+4)] != bytes[j..<(j+4)] {
                    changed = changed.union(CGRect(x:x,y:y,width:1,height:1))
                    if !(80..<480).contains(x) || !(45..<90).contains(y) { outside += 1 }
                }
            }
        }
        print("Changed bounds",changed,"unexpected pixels",outside)
        precondition(outside == 0 && changed == CGRect(x:80,y:45,width:400,height:45))
        let lib = try device.makeLibrary(URL:resources.appendingPathComponent("Selection.metallib"))
        let desc = MTLRenderPipelineDescriptor()
        desc.colorAttachments[0].pixelFormat = dst.pixelFormat
        desc.vertexFunction = lib.makeFunction(name:"canvasTriangle")
        desc.fragmentFunction = lib.makeFunction(name:"selectionOverlay")
        let pipeline = try device.makeRenderPipelineState(descriptor:desc)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = dst
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let overlay = queue.makeCommandBuffer()!
        let enc = overlay.makeRenderCommandEncoder(descriptor:pass)!
        enc.setRenderPipelineState(pipeline)
        let points = selection.corners.map { SIMD2<Float>(Float($0.x*640+1),Float($0.y*360+4)) }
        points.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!,length:$0.count,index:0) }
        var part: Int32 = 0
        enc.setFragmentBytes(&part,length:4,index:1)
        enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        enc.endEncoding()
        overlay.commit()
        overlay.waitUntilCompleted()
        if let error = overlay.error { throw error }
        dst.getBytes(&bytes,bytesPerRow:646*4,from:MTLRegionMake2D(0,0,646,366),mipmapLevel:0)
        func alpha(_ x:Int,_ y:Int) -> UInt8 { bytes[((y+4)*646+x+1)*4+3] }
        precondition(alpha(200,45)>200 && alpha(200,90)>200 && alpha(80,60)>200 && alpha(480,60)>200)
        precondition(alpha(200,270)==0 && alpha(200,70)==0)
        print("Metal OSC edges match the repaired pixels")
    }
}
