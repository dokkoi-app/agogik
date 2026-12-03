// Paints over the Dynamic Island that the simulator burns into iPhone screenshots, with the screenshot's own
// background colour. Usage: swift tools/cover-island.swift <png> [<png> ...]
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("skip \(path)"); continue }
    let w = image.width, h = image.height
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let data = ctx.data else { continue }
    let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
    // background: a pixel near the top-left corner, clear of the island and the headline (memory row 0 = top)
    let s = (h / 40) * w * 4 + (w / 20) * 4
    let bg = CGColor(red: CGFloat(px[s]) / 255, green: CGFloat(px[s + 1]) / 255, blue: CGFloat(px[s + 2]) / 255, alpha: 1)
    ctx.setFillColor(bg)
    // the island sits centred between 1.5 % and 5.5 % of the height; the headline starts at 8.5 %
    // (CoreGraphics origin is bottom-left)
    let rect = CGRect(x: Double(w) * 0.30, y: Double(h) * 0.93, width: Double(w) * 0.40, height: Double(h) * 0.07)
    ctx.fill(rect)
    guard let out = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
    CGImageDestinationAddImage(dest, out, nil)
    CGImageDestinationFinalize(dest)
    print("covered \(url.lastPathComponent)")
}
