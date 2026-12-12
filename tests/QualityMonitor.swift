import CoreImage
import Metal

@main enum QualityMonitorTests {
    static func main() throws {
        let position = 5.005
        let token = VSRChannel(0)
        let reply = VSRChannel(1)
        precondition(token >= 0 && reply >= 0)
        defer { notify_cancel(token); notify_cancel(reply) }
        if CommandLine.arguments.count == 2 {
            precondition(VSRWrite(token, VSREvent(position, VSRNow())) == 1)
            return
        }
        let event = VSREvent(position, 1234)
        precondition(VSRMatches(event, position, 1434) == 1)
        precondition(VSRMatches(event, position, 1435) == 0)
        precondition(VSRMatches(event, position - 1/60, 1234) == 0)
        precondition(VSRMatches(event, .nan, 1234) == 0)
        precondition(VSRMatches(0, 0, 1) == 0)
        let gate = PlayheadGate()
        let sender = Process()
        sender.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        sender.arguments = ["send"]
        try sender.run()
        sender.waitUntilExit()
        precondition(sender.terminationStatus == 0)
        precondition(gate.claim(at: position + 1/60) == nil)
        let matched = gate.claim(at: position)!
        precondition(gate.claim(at: position) == nil)
        gate.acknowledge(matched)
        precondition(VSRRead(reply) == matched)
        _ = VSRWrite(token, 0)
        _ = VSRWrite(reply, 0)
        let context = CIContext(mtlDevice: MTLCreateSystemDefaultDevice()!)
        let frame = CGRect(x: 0, y: 0, width: 640, height: 360)
        let panel = QualityLabel.overlay(QualityLabel.panel!, in: frame, topDown: false)
        let image = panel.composited(over: CIImage(color: .gray).cropped(to: frame))
        var pixels = [UInt8](repeating: 0, count: 640*360*4)
        context.render(image, toBitmap: &pixels, rowBytes: 640*4, bounds: frame, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let cyan = stride(from: 0, to: pixels.count, by: 4).filter { Int(pixels[$0+2])-Int(pixels[$0]) > 40 }
        precondition(cyan.count > 1000 && frame.contains(panel.extent))
        print("Passed cross-process playhead signal, reply, expiry, time matching, duplicate suppression and GPU overlay")
    }
}
