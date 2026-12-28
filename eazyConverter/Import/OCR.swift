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

        let body = bodyHeight(observations.compactMap { obs in
            obs.topCandidates(1).first.map { ($0.string, obs.boundingBox.height) }
        })

        var lines: [StyledLine] = []
        var previousBottom: CGFloat?
        for obs in observations {
            guard let text = obs.topCandidates(1).first?.string else { continue }
            let box = obs.boundingBox
            let gap = previousBottom.map { ($0 - box.maxY) / median } ?? 0
            lines.append(StyledLine(
                text: text,
                size: relativeSize(box.height, body: body),
                gapAbove: max(0, gap)
            ))
            previousBottom = box.minY
        }
        return lines
    }

    /// The height of a full line of ordinary text. A box is only as tall as its letters, so "as soon"
    /// measures much shorter than "happily" in the same size. Three quarters of the characters
    /// are in lines this tall or shorter.
    static func bodyHeight(_ lines: [(text: String, height: CGFloat)]) -> CGFloat {
        let total = lines.reduce(0) { $0 + $1.text.count }
        var counted = 0
        for line in lines.sorted(by: { $0.height < $1.height }) {
            counted += line.text.count
            if counted * 4 >= total * 3 { return max(line.height, 0.001) }
        }
        return 0.02
    }

    /// 12 = body text. Only a clearly bigger line counts as bigger, and in steps, or small
    /// differences in measuring would make headings of many levels.
    static func relativeSize(_ height: CGFloat, body: CGFloat) -> CGFloat {
        let ratio = height / body
        return ratio < 1.35 ? 12 : (ratio * 4).rounded() * 3
    }

    static func blocks(in image: CGImage) throws -> [Block] {
        StructureGuesser.blocks(from: try lines(in: image))
    }
}
