import AppKit
import CoreImage.CIFilterBuiltins

final class PlayheadGate {
    private let events = VSRChannel(0)
    private let matches = VSRChannel(1)
    private let lock = NSLock()
    private var consumed: UInt64 = 0

    deinit {
        if events >= 0 { notify_cancel(events) }
        if matches >= 0 { notify_cancel(matches) }
    }

    func claim(at seconds: Double) -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        let event = VSRRead(events)
        guard consumed != event, VSRMatches(event, seconds, VSRNow()) != 0 else { return nil }
        consumed = event
        return event
    }

    func acknowledge(_ event: UInt64) {
        _ = VSRWrite(matches, event)
    }
}

enum QualityLabel {
    static let panel = label("RENDER", color: NSColor(srgbRed: 0.32, green: 0.86, blue: 1, alpha: 1))

    private static func label(_ title: String, color: NSColor) -> CIImage? {
        let generator = CIFilter.attributedTextImageGenerator()
        generator.text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 300, weight: .black),
            .foregroundColor: color
        ])
        guard let text = generator.outputImage else { return nil }
        let box = text.extent.insetBy(dx: -70, dy: -15)
        let background = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.82)).cropped(to: box)
        return text.composited(over: background)
    }

    static func overlay(_ panel: CIImage, in frame: CGRect, topDown: Bool) -> CIImage {
        let upright = topDown ? panel.oriented(.downMirrored) : panel
        let scale = min(frame.width * 0.65 / upright.extent.width, frame.height * 0.42 / upright.extent.height)
        let scaled = upright.transformed(by: .init(scaleX: scale, y: scale))
        return scaled.transformed(by: .init(translationX: frame.midX - scaled.extent.midX,
                                            y: frame.midY - scaled.extent.midY))
    }
}
