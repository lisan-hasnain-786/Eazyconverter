import Vision; import AppKit
for p in CommandLine.arguments.dropFirst() {
  guard let i = NSImage(contentsOfFile: p)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
  let r = VNRecognizeTextRequest(); try? VNImageRequestHandler(cgImage: i).perform([r])
  print("OCR \(p): " + (r.results ?? []).sorted { $0.boundingBox.minY < $1.boundingBox.minY }.prefix(12).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " / "))
}
