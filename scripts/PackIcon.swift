#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("PackIcon: \(message)\n".utf8))
    exit(1)
}

guard CommandLine.arguments.count == 3 else {
    fail("usage: swift scripts/PackIcon.swift <source.png> <output.iconset>")
}
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      CGImageSourceGetType(source) as String? == "public.png",
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    fail("无法读取 PNG \(input.path)")
}

// Measure the solid artwork independently of the soft shadow. Never crop
// even a faint shadow when enlarging an icon that has excess clear space.
func fit(_ image: CGImage) -> CGFloat {
    let w = image.width, h = image.height
    guard let mask = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                               bytesPerRow: 4 * w, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
          let pixels = mask.data?.assumingMemoryBound(to: UInt8.self) else {
        fail("无法读取图标透明度")
    }
    mask.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var left = w, right = -1, top = h, bottom = -1
    var visibleSpan = 0
    for y in 0..<h {
        let row = pixels.advanced(by: y * mask.bytesPerRow)
        for x in 0..<w {
            let a = row[4 * x + 3]
            if a == 0 { continue }
            // Twice the distance to the furthest visible pixel's outer edge.
            visibleSpan = max(visibleSpan, abs(2 * x + 1 - w) + 1, abs(2 * y + 1 - h) + 1)
            if a >= 128 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
    }
    guard visibleSpan > 0 else { fail("原图完全透明") }
    let span = right < left ? visibleSpan : max(right - left + 1, bottom - top + 1)
    let side = CGFloat(max(w, h))
    let coverage = CGFloat(span) / side
    if (0.78...0.86).contains(coverage) { return 1 }
    return min((824.0 / 1024) / coverage, side / CGFloat(visibleSpan))
}

let factor = fit(image)
let side = CGFloat(max(image.width, image.height))
let rgb = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let size = points * density
        let name = "icon_\(points)x\(points)\(density == 2 ? "@2x" : "").png"
        let file = output.appendingPathComponent(name)
        if size == image.width, size == image.height, factor == 1 {
            try Data(contentsOf: input).write(to: file, options: .atomic)
            continue
        }
        guard let canvas = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            fail("无法创建 \(size) 像素画布")
        }
        canvas.interpolationQuality = .high
        let scale = CGFloat(size) * factor / side
        let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        canvas.draw(image, in: CGRect(x: (CGFloat(size) - w) / 2, y: (CGFloat(size) - h) / 2, width: w, height: h))
        guard let result = canvas.makeImage(),
              let destination = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else {
            fail("无法创建 \(file.path)")
        }
        CGImageDestinationAddImage(destination, result, nil)
        if !CGImageDestinationFinalize(destination) { fail("无法保存 \(file.path)") }
    }
}
