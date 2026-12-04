// Paints over the Dynamic Island that the simulator burns into iPhone screenshots, with the screenshot's own
// background. Usage: swift tools/cover-island.swift <png> [<png> ...]
// Each row of the covered area is filled with that row's own pixel just left of the area, copied byte for byte
// in the image's own colour space, so the patch cannot come out a shade lighter or darker than the page.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("skip \(path)"); continue }
    let w = image.width, h = image.height
    let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let data = ctx.data else { print("skip \(path)"); continue }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
    // the island sits centred between 1.5 % and 5.5 % of the height; the headline starts at 8.5 %
    // (memory row 0 is the top of the image)
    let x0 = w * 30 / 100, x1 = w * 70 / 100, y1 = h * 7 / 100
    let sx = w * 27 / 100   // sample column, clear of the island
    for y in 0..<y1 {
        let row = y * w * 4
        for x in x0..<x1 {
            for c in 0..<4 { px[row + x * 4 + c] = px[row + sx * 4 + c] }
        }
    }
    guard let out = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
    CGImageDestinationAddImage(dest, out, nil)
    CGImageDestinationFinalize(dest)
    print("covered \(url.lastPathComponent)")
}
