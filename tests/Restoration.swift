import CoreML
import CoreImage
import Metal

@main struct Test {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let model = URL(fileURLWithPath: CommandLine.arguments[2])
        let engine = try Restorer(device: MTLCreateSystemDefaultDevice()!, url: model)
        let description = engine.model.modelDescription
        let inputSpec = description.inputDescriptionsByName["frames"]?.multiArrayConstraint
        let outputSpec = description.outputDescriptionsByName["restored"]?.multiArrayConstraint
        precondition(inputSpec?.shape == [1,3,3,120,640] && inputSpec?.dataType == .float16)
        precondition(outputSpec?.shape == [1,3,120,640] && outputSpec?.dataType == .float16)
        let w = 640, h = 360, n = w*h*4
        let bytes = try Data(contentsOf: folder.appendingPathComponent("frames.rgba"))
        let images = (0..<3).map {
            CIImage(bitmapData: bytes.subdata(in: $0*n..<($0+1)*n), bytesPerRow: w*4,
                    size: CGSize(width: w, height: h), format: .RGBA8, colorSpace: nil)
        }
        let region = CGRect(x: 40, y: 0, width: 560, height: 120)
        let hostOrder = [images[1], images[0], images[2]]
        let ordered = FramePlan(showFrames: false).modelInputs(hostOrder)
        let output = try engine.repair(ordered, region: region)
        var result = [UInt8](repeating: 0, count: n)
        engine.context.render(output, toBitmap: &result, rowBytes: w*4, bounds: images[1].extent, format: .RGBA8, colorSpace: nil)
        var changes = 0
        for i in 0..<n where result[i] != bytes[n+i] {
            let pixel = i/4
            precondition(pixel/w >= 240 && (40..<600).contains(pixel%w) && i%4 != 3, "Unexpected change at \(pixel)")
            changes += 1
        }
        precondition(changes > 0)
        // Same strip, separated masks and a third on a different strip.
        let masks = [CGRect(x:40,y:0,width:140,height:120), CGRect(x:360,y:0,width:240,height:120),
                     CGRect(x:100,y:260,width:400,height:80)]
        let jobs = Restorer.strips(masks, in: images[1].extent)
        precondition(jobs.count == 2 && jobs[0].masks.count == 2)
        let multiple = try engine.repair(images, regions: masks)
        var multi = [UInt8](repeating: 0, count: n)
        engine.context.render(multiple, toBitmap: &multi, rowBytes: w*4, bounds: images[1].extent, format: .RGBA8, colorSpace: nil)
        var touched = Set<Int>()
        for i in 0..<n where multi[i] != bytes[n+i] {
            let point = CGPoint(x:i/4%w, y:h-1-i/4/w)
            guard let slot = masks.firstIndex(where: { $0.contains(point) }) else { fatalError("Outside masks") }
            if slot < 2 { precondition(multi[i] == result[i]) }
            touched.insert(slot)
        }
        precondition(touched == [0,1,2])
        // Cross the model strip boundary and ensure both ends of a tall selection render.
        let tall = try engine.repair(images, region: CGRect(x: 120, y: 40, width: 300, height: 180))
        var extended = [UInt8](repeating: 0, count: n)
        engine.context.render(tall, toBitmap: &extended, rowBytes: w*4, bounds: images[1].extent, format: .RGBA8, colorSpace: nil)
        var upper = false, lower = false
        for i in 0..<n where extended[i] != bytes[n+i] {
            let pixel = i/4, y = h-1-pixel/w
            precondition((40..<220).contains(y) && (120..<420).contains(pixel%w))
            if y >= 160 { upper = true } else { lower = true }
        }
        precondition(upper && lower)
        print("Changed channel values:", changes)
        try Data(result).write(to: folder.appendingPathComponent("repaired.rgba"))
    }
}
