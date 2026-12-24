#!/usr/bin/env swift
// Sets the app surfaces shown in the README on their paintings.
//
//   Rasc.app/Contents/MacOS/Rasc --ui-gallery <surfaces dir> readme     (Debug build)
//   swift Scripts/assets/readme-images.swift <surfaces dir> <paintings dir> docs/images
//
// The paintings are the public-domain ones on rasc.app (`rasc-web`, src/page/editorial-evolution/art).
import AppKit
import ImageIO
import UniformTypeIdentifiers

struct Scene {
    let name: String
    let painting: String
    let height: CGFloat
    /// Surface width as a share of the image, and the corner radius of the real surface in points.
    let share: CGFloat
    let radius: CGFloat
}

let scenes = [
    Scene(name: "dictate", painting: "corniche", height: 720, share: 0.52, radius: 22),
    Scene(name: "meeting", painting: "calm", height: 1_040, share: 0.80, radius: 16),
    Scene(name: "scratchpad", painting: "bridge", height: 1_040, share: 0.76, radius: 14),
    Scene(name: "home", painting: "juniata", height: 1_040, share: 0.80, radius: 16),
    Scene(name: "refine", painting: "oise", height: 720, share: 0.70, radius: 14),
]

guard CommandLine.arguments.count == 4 else {
    fputs("usage: readme-images.swift <surfaces dir> <paintings dir> <output dir>\n", stderr)
    exit(2)
}
let folders = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0, isDirectory: true) }

func load(_ url: URL) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fputs("cannot read \(url.path)\n", stderr)
        exit(1)
    }
    return image
}

for scene in scenes {
    let painting = load(folders[1].appending(path: "\(scene.painting)-1600.webp"))
    let surface = load(folders[0].appending(path: "\(scene.name).png"))
    let size = CGSize(width: 1_660, height: scene.height)
    let context = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.interpolationQuality = .high
    let fill = max(size.width / CGFloat(painting.width), size.height / CGFloat(painting.height))
    let stage = CGSize(width: CGFloat(painting.width) * fill, height: CGFloat(painting.height) * fill)
    context.draw(painting, in: CGRect(x: (size.width - stage.width) / 2, y: (size.height - stage.height) / 2, width: stage.width, height: stage.height))

    let scale = size.width * scene.share / CGFloat(surface.width)
    let drawn = CGSize(width: CGFloat(surface.width) * scale, height: CGFloat(surface.height) * scale)
    let box = CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2, width: drawn.width, height: drawn.height)
    let corner = scene.radius * 2 * scale
    let outline = CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -18), blur: 60, color: CGColor(gray: 0, alpha: 0.38))
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.addPath(outline)
    context.fillPath()
    context.restoreGState()
    context.addPath(outline)
    context.clip()
    context.draw(surface, in: box)

    let output = folders[2].appending(path: "\(scene.name).jpg")
    guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { exit(1) }
    CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { exit(1) }
    print(output.path)
}
