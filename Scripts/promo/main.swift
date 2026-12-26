import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
precondition(
    args.count >= 2 && ["wide", "portrait"].contains(args[1]),
    "Expected wide or portrait, then optional timestamps or cover")
let art = Art()
let tall = args[1] == "portrait"
let width = tall ? 1080 : 1920
let height = tall ? 1920 : 1080

func draw(_ t: Double, cover: Bool = false) -> CGContext {
    let c = bitmap(width, height)
    let shot = Shot(art: art, c: c, tall: tall, t: t)
    if cover { shot.cover() } else { shot.render() }
    return c
}
if args.count > 2 {
    for stamp in args.dropFirst(2) {
        let cover = stamp == "cover"
        guard let time = cover ? 4.25 : Double(stamp), 0..<20 ~= time else {
            fatalError("Expected a timestamp in seconds in [0, 20) or cover")
        }
        let url = URL(fileURLWithPath: ".work/promo/\(args[1])-\(stamp).jpg") as CFURL
        let dest = CGImageDestinationCreateWithURL(url, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(
            dest, draw(time, cover: cover).makeImage()!,
            [kCGImageDestinationLossyCompressionQuality: 0.96] as CFDictionary)
        precondition(CGImageDestinationFinalize(dest))
    }
} else {
    let fps = 60
    let output = FileHandle.standardOutput
    let workers = 6
    // Write each batch in timestamp order without accumulating an uncompressed movie on disk.
    for start in stride(from: 0, to: fps * 20, by: workers) {
        let batch = UnsafeMutableBufferPointer<CGContext?>.allocate(capacity: workers)
        batch.initialize(repeating: nil)
        DispatchQueue.concurrentPerform(iterations: workers) { slot in
            batch[slot] = autoreleasepool { draw(Double(start + slot) / Double(fps)) }
        }
        for case let frame? in batch {
            try output.write(contentsOf: Data(bytesNoCopy: frame.data!, count: width * height * 4, deallocator: .none))
        }
        batch.deinitialize()
        batch.deallocate()
    }
}
