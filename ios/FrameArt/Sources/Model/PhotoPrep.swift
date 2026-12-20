import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Turns one of the person's photos into an exact 3840×2160 JPEG for the TV, on the device.
enum PhotoPrep {
    enum Fit: String, CaseIterable, Identifiable {
        case fill, whole
        var id: String { rawValue }
        var title: String { self == .fill ? "Fill the screen" : "Whole photo" }
        var detail: String { self == .fill ? "Crops the edges" : "Soft blurred sides" }
    }

    static let size = CGSize(width: 3840, height: 2160)
    private static let context = CIContext()

    static func prepare(_ data: Data, fit: Fit) -> Data? {
        guard var image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        image = image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY))
        let target = CGRect(origin: .zero, size: size)
        let filled = scaled(image, toCover: target)
        let output: CIImage
        switch fit {
        case .fill:
            output = filled
        case .whole:
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = filled.clampedToExtent()
            blur.radius = 60
            let dim = CIFilter.colorControls()
            dim.inputImage = blur.outputImage?.cropped(to: target)
            dim.brightness = -0.08
            dim.saturation = 0.9
            let back = dim.outputImage ?? filled
            let s = min(size.width / image.extent.width, size.height / image.extent.height)
            let front = image.transformed(by: .init(scaleX: s, y: s))
            let moved = front.transformed(by: .init(translationX: (size.width - front.extent.width) / 2, y: (size.height - front.extent.height) / 2))
            output = moved.composited(over: back)
        }
        guard let cg = context.createCGImage(output.cropped(to: target), from: target) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.92)
    }

    private static func scaled(_ image: CIImage, toCover rect: CGRect) -> CIImage {
        let s = max(rect.width / image.extent.width, rect.height / image.extent.height)
        let scaled = image.transformed(by: .init(scaleX: s, y: s))
        let dx = (scaled.extent.width - rect.width) / 2, dy = (scaled.extent.height - rect.height) / 2
        return scaled.transformed(by: .init(translationX: -dx, y: -dy)).cropped(to: rect)
    }
}
