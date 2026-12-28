import Foundation
import Vision
import ImageIO

/// Reads text from pictures with Apple's Vision framework.
/// Recognition runs entirely on the device; nothing is uploaded.
enum OCR {
    enum OCRError: Error, LocalizedError {
        case unreadableImage
        var errorDescription: String? { "The app couldn't open this picture." }
    }

    static func cgImage(from data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw OCRError.unreadableImage }

        // Phone photos are usually stored sideways with a note saying how to turn them.
        // Turn them upright, or text recognition reads them rotated.
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (info?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let longestSide = [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight]
            .compactMap { (info?[$0] as? NSNumber)?.intValue }.max() ?? 0
        if orientation != 1, longestSide > 0,
           let upright = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceShouldCacheImmediately: true,
               kCGImageSourceThumbnailMaxPixelSize: longestSide
           ] as CFDictionary) {
            return upright
        }

        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [
                  kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary)
        else { throw OCRError.unreadableImage }
        return image
    }

    /// Returns visual lines, top to bottom, with relative sizes and gaps
    /// so StructureGuesser can rebuild headings and paragraphs.
    static func lines(in image: CGImage) throws -> [StyledLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        let observations = (request.results ?? [])
            .sorted {
                // Vision uses a bottom-left origin: higher Y is nearer the top.
                abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.01
                    ? $0.boundingBox.midY > $1.boundingBox.midY
                    : $0.boundingBox.minX < $1.boundingBox.minX
            }

        let heights = observations.map(\.boundingBox.height).sorted()
        let median = heights.isEmpty ? 0.02 : max(heights[heights.count / 2], 0.001)

        var lines: [StyledLine] = []
        var previousBottom: CGFloat?
        for obs in observations {
            guard let text = obs.topCandidates(1).first?.string else { continue }
            let box = obs.boundingBox
            let gap = previousBottom.map { ($0 - box.maxY) / median } ?? 0
            // Relative size; 12 = body text. A line's box is taller or shorter depending on its
            // letters, so only a clearly bigger line counts as bigger, in steps, or ordinary
            // lines would turn into headings of many levels.
            let ratio = box.height / median
            lines.append(StyledLine(
                text: text,
                size: ratio < 1.35 ? 12 : (ratio * 4).rounded() * 3,
                gapAbove: max(0, gap)
            ))
            previousBottom = box.minY
        }
        return lines
    }

    static func blocks(in image: CGImage) throws -> [Block] {
        StructureGuesser.blocks(from: try lines(in: image))
    }
}
