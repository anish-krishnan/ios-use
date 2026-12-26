// Read-only local preprocessing for a synthetic or user-approved screen.
// The same region and pixels supply the text for both experimental arms.
import Foundation
import CoreGraphics
import ImageIO
import Vision

struct Observation: Encodable {
    let text: String
    let x, y: Int
}
struct Screen: Encodable {
    let rows: [Observation]
    let png: Data
}

let args = CommandLine.arguments
guard args.count == 6, let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { exit(2) }
let bounds = args.dropFirst(2).compactMap { Double($0) }
guard bounds.count == 4, bounds.allSatisfy({ (0...1).contains($0) }),
      bounds[2] > bounds[0], bounds[3] > bounds[1] else { exit(2) }
let box = CGRect(x: bounds[0], y: bounds[1], width: bounds[2]-bounds[0], height: bounds[3]-bounds[1])
    .applying(CGAffineTransform(scaleX: CGFloat(image.width), y: CGFloat(image.height)))
guard let region = image.cropping(to: box.integral) else { exit(2) }
let scale = min(1, 1000.0 / Double(max(region.width, region.height)))
let width = Int(Double(region.width)*scale), height = Int(Double(region.height)*scale)
guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { exit(2) }
ctx.interpolationQuality = .high
ctx.draw(region, in: CGRect(x: 0, y: 0, width: width, height: height))
guard let frame = ctx.makeImage() else { exit(2) }
let data = NSMutableData()
guard let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { exit(2) }
CGImageDestinationAddImage(target, frame, nil)
guard CGImageDestinationFinalize(target) else { exit(2) }
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.usesLanguageCorrection = false
try VNImageRequestHandler(cgImage: frame).perform([request])
let rows = (request.results ?? []).compactMap { item -> Observation? in
    guard let candidate = item.topCandidates(1).first, candidate.confidence >= 0.7 else { return nil }
    return Observation(text: candidate.string, x: Int((100*item.boundingBox.midX).rounded()),
                       y: Int((100*(1-item.boundingBox.midY)).rounded()))
}
FileHandle.standardOutput.write(try JSONEncoder().encode(Screen(rows: rows, png: data as Data)))
