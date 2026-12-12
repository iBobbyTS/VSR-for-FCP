import AppKit
import CoreImage.CIFilterBuiltins

enum DisabledPreview {
    static func area(for selection: CGRect, in frame: CGRect) -> CGRect {
        guard !selection.isEmpty else { return .null }
        let margin = selection.height * 0.5
        return selection.insetBy(dx: -margin, dy: -margin).integral.intersection(frame)
    }

    // Keep the original selection fully blurred. Build the ramps before clipping
    // to the picture, so a selection touching an edge never fades inside the box.
    private static func mask(for box: CGRect, in area: CGRect) throws -> CIImage {
        let margin = box.height * 0.5
        func ramp(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat) throws -> CIImage {
            let filter = CIFilter.smoothLinearGradient()
            filter.point0 = CGPoint(x: x, y: y)
            filter.point1 = CGPoint(x: x + dx, y: y + dy)
            filter.color0 = .white
            filter.color1 = .black
            guard let output = filter.outputImage else { throw CocoaError(.coderInvalidValue) }
            return output.cropped(to: area)
        }
        return try [ramp(box.maxX, 0, margin, 0), ramp(0, box.minY, 0, -margin),
                    ramp(0, box.maxY, 0, margin)].reduce(ramp(box.minX, 0, -margin, 0)) { a, b in
            a.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: b])
        }
    }

    private static let watermark: CIImage? = {
        let generator = CIFilter.attributedTextImageGenerator()
        generator.text = NSAttributedString(string: "VSR is currently disabled", attributes: [
            .font: NSFont.systemFont(ofSize: 96, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        guard let text = generator.outputImage else { return nil }
        let background = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.58))
            .cropped(to: text.extent.insetBy(dx: -30, dy: -8))
        return text.composited(over: background)
    }()

    static func apply(to image: CIImage, selection: CGRect, topDown: Bool) throws -> CIImage {
        let area = area(for: selection, in: image.extent)
        guard !area.isEmpty else { return image }
        guard let watermark else { throw CocoaError(.coderInvalidValue) }
        let label = topDown ? watermark.oriented(.downMirrored) : watermark
        let scale = min(area.width * 0.9 / label.extent.width, area.height * 0.4 / label.extent.height)
        let sized = label.transformed(by: .init(scaleX: scale, y: scale))
        let centered = sized.transformed(by: .init(translationX: area.midX - sized.extent.midX,
                                                   y: area.midY - sized.extent.midY))
        let blurred = image.clampedToExtent().applyingGaussianBlur(sigma: max(1, selection.height / 6))
            .cropped(to: area)
        let blended = blurred.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: try mask(for: selection, in: area)
        ])
        return centered.composited(over: blended).cropped(to: area).composited(over: image)
    }
}
