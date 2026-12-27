import Foundation
import ImageIO
import UniformTypeIdentifiers

// Scale the reviewed original, with no system glyph or fallback artwork.
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let directory = URL(fileURLWithPath: CommandLine.arguments[2])
guard let image = CGImageSourceCreateWithURL(source as CFURL, nil),
      let original = CGImageSourceCreateImageAtIndex(image, 0, nil),
      original.width == original.height, original.width >= 1024 else {
    fatalError("Expected a square original PNG at least 1024 px wide")
}
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let side = size * scale
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceThumbnailMaxPixelSize: side]
        let name = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
        let url = directory.appendingPathComponent(name)
        guard let layer = CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary),
              layer.width == side, layer.height == side,
              let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { fatalError("Cannot render icon layer") }
        CGImageDestinationAddImage(out, layer, nil)
        guard CGImageDestinationFinalize(out) else { fatalError("Cannot write icon layer") }
    }
}
