import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// A careful look at what the camera shows: for handwriting and fine detail that the small
/// pictures sent along with speech can't carry.
///
/// Pencil on paper is pale and the page is unevenly lit, so the picture is cleaned up the way a
/// scanner would: the paper's own brightness is divided out, leaving the strokes, which are then
/// darkened and sharpened. The assistant's eyes are limited in size too — a picture larger than
/// about 1500 points is shrunk before it is looked at — so the page is also cut into overlapping
/// quarters, each of which arrives at full detail.
nonisolated enum CloseLook {
    /// Shared: creating a context is expensive, and one is safe to use from any thread.
    private static let context = CIContext()

    struct Result: Sendable {
        var images: [Data]
        var text: [String]
        var nativeSize: CGSize
    }

    /// - Parameters:
    ///   - region: the part to look at, as fractions of the picture (origin top-left); nil for all of it.
    ///   - enhance: clean the picture up for reading.
    @concurrent
    static func examine(_ frames: [CGImage], region: CGRect?, enhance: Bool) async -> Result {
        var image = averaged(frames)
        let native = image.extent.size

        if let region {
            // Core Image's origin is bottom-left.
            let unit = region.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if unit.width > 0.02, unit.height > 0.02 {
                let crop = CGRect(x: unit.minX * native.width, y: (1 - unit.maxY) * native.height,
                                  width: unit.width * native.width, height: unit.height * native.height)
                image = image.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            }
        }
        if enhance { image = cleanedUp(image) }
        // Everything up to here is a recipe (averaging, a wide blur, curves); rendered once now,
        // instead of once for each of the pictures and the text recognition below.
        if let rendered = context.createCGImage(image, from: image.extent) {
            image = CIImage(cgImage: rendered)
        }

        var images: [Data] = []
        let whole = image.extent
        if region == nil {
            // An overview, then the four quarters with a little overlap so no line is cut in two.
            if let overview = jpeg(fitted(image, longest: 1500)) { images.append(overview) }
            let overlap: CGFloat = 0.08
            for row in [1, 0] {      // top row first
                for column in [0, 1] {
                    let tile = CGRect(x: whole.minX + CGFloat(column) * whole.width * (0.5 - overlap),
                                      y: whole.minY + CGFloat(row) * whole.height * (0.5 - overlap),
                                      width: whole.width * (0.5 + overlap), height: whole.height * (0.5 + overlap))
                    let part = image.cropped(to: tile).transformed(by: CGAffineTransform(translationX: -tile.minX, y: -tile.minY))
                    if let data = jpeg(fitted(part, longest: 1500)) { images.append(data) }
                }
            }
        } else if let data = jpeg(fitted(image, longest: 1500)) {
            images.append(data)
        }

        return Result(images: images, text: recognisedText(in: image), nativeSize: native)
    }

    /// Several frames of the same still view, averaged: the grain of a dim webcam picture is
    /// different in every frame and cancels out, while what is written stays.
    private static func averaged(_ frames: [CGImage]) -> CIImage {
        guard let first = frames.first else { return CIImage.empty() }
        // Only frames of the same size can be added up (the camera may switch format mid-burst).
        let alike = frames.filter { $0.width == first.width && $0.height == first.height }
        let share = CGFloat(1) / CGFloat(alike.count)
        var sum: CIImage?
        for frame in alike {
            let part = CIImage(cgImage: frame).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: share, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: share, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: share, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: share),
            ])
            sum = sum.map { part.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? part
        }
        return sum ?? CIImage(cgImage: first)
    }

    /// Paper white, strokes dark: divides out the lighting, then stretches what is left.
    private static func cleanedUp(_ image: CIImage) -> CIImage {
        let grey = CIFilter.colorControls()
        grey.inputImage = image
        grey.saturation = 0
        guard let flat = grey.outputImage else { return image }

        // The page without its writing: blurred far beyond the width of a stroke.
        let radius = max(image.extent.width, image.extent.height) / 40
        let paper = flat.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: image.extent)
        let divide = CIFilter.divideBlendMode()
        divide.inputImage = paper
        divide.backgroundImage = flat
        guard let even = divide.outputImage else { return flat }

        // Strokes sit just below white now; a curve pulls them down to dark grey. Kept gentle:
        // a steep one turns soft pencil into broken black blobs that read worse than the original.
        let curve = CIFilter.toneCurve()
        curve.inputImage = even
        curve.point0 = CGPoint(x: 0, y: 0)
        curve.point1 = CGPoint(x: 0.5, y: 0.12)
        curve.point2 = CGPoint(x: 0.8, y: 0.5)
        curve.point3 = CGPoint(x: 0.94, y: 0.88)
        curve.point4 = CGPoint(x: 1, y: 1)
        let sharpen = CIFilter.unsharpMask()
        sharpen.inputImage = curve.outputImage ?? even
        sharpen.radius = 1.5
        sharpen.intensity = 0.5
        return (sharpen.outputImage ?? even).cropped(to: image.extent)
    }

    /// Scaled so its longest side is `longest`: down if larger, and up (smoothly) if much
    /// smaller, since small writing reads better enlarged.
    private static func fitted(_ image: CIImage, longest: CGFloat) -> CIImage {
        let side = max(image.extent.width, image.extent.height)
        guard side > 0 else { return image }
        let scale = min(longest / side, 2.5)
        guard abs(scale - 1) > 0.02 else { return image }
        let lanczos = CIFilter.lanczosScaleTransform()
        lanczos.inputImage = image
        lanczos.scale = Float(scale)
        return lanczos.outputImage ?? image
    }

    private static func jpeg(_ image: CIImage) -> Data? {
        context.jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9])
    }

    /// What the Mac's own text recognition makes of it — a second opinion next to the pictures.
    private static func recognisedText(in image: CIImage) -> [String] {
        let large = fitted(image, longest: 3000)
        guard let rendered = context.createCGImage(large, from: large.extent) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["de-DE", "en-US"]
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: rendered).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }
}
