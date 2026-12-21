import CoreGraphics
import Foundation
import ImageIO

let isTestIcon = CommandLine.arguments.dropFirst().first == "--test"
let outputArguments = Array(CommandLine.arguments.dropFirst(isTestIcon ? 2 : 1))
guard outputArguments.count == 2 else {
    fputs("Usage: make_icon [--test] output.png output.icns\n", stderr)
    exit(2)
}

let pngURL = URL(fileURLWithPath: outputArguments[0])
let icnsURL = URL(fileURLWithPath: outputArguments[1])
let masterSize = 1024

func appendUInt32(_ value: UInt32, to data: inout Data) {
    var bigEndian = value.bigEndian
    withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
}

enum IconError: Error {
    case invalidSource(URL)
    case bitmap
    case encoding
}

func bitmap(size: Int) throws -> CGContext {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 4 * size,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw IconError.bitmap }
    return context
}

// The checked-in Icon Composer exports already include the mask and internal
// lighting. Add the macOS margin and the outside shadow exactly once.
func render(_ file: String) throws -> CGContext {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/IconLayers").appendingPathComponent(file)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
        image.width == masterSize, image.height == masterSize
    else { throw IconError.invalidSource(url) }

    let context = try bitmap(size: masterSize)
    let side = CGFloat(masterSize)
    context.interpolationQuality = .high
    context.setShadow(
        offset: CGSize(width: 0, height: -side * 0.009), blur: side * 0.026,
        color: CGColor(gray: 0.02, alpha: 0.23))
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: 100, dy: 100))
    return context
}

// One cut through both the screen and the background, in top-down pixel
// coordinates. Preserve the production alpha, including the exterior shadow.
func applyTestHalf(to canvas: CGContext, from purple: CGContext) throws {
    guard let base = canvas.data?.assumingMemoryBound(to: UInt8.self),
        let tint = purple.data?.assumingMemoryBound(to: UInt8.self)
    else { throw IconError.bitmap }
    for y in 0..<masterSize {
        let seam = masterSize - 1 - y
        for x in seam..<masterSize {
            let offset = (y * masterSize + x) * 4
            let alpha = base[offset + 3]
            for channel in offset..<(offset + 3) {
                let value = x == seam ? UInt8((Int(tint[channel]) + Int(base[channel]) + 1) / 2) : tint[channel]
                base[channel] = min(alpha, value)
            }
        }
    }
}

// All ICNS sizes divide 1024 exactly. Average premultiplied RGBA with the same
// area weights for both variants, directly from the master at every resolution.
func scaled(_ master: CGContext, to side: Int) throws -> CGContext {
    let target = try bitmap(size: side)
    guard let source = master.data?.assumingMemoryBound(to: UInt8.self),
        let pixels = target.data?.assumingMemoryBound(to: UInt8.self)
    else { throw IconError.bitmap }
    let factor = master.width / side
    let area = factor * factor
    for row in 0..<side {
        for column in 0..<side {
            var r = 0
            var g = 0
            var b = 0
            var a = 0
            for y in (row * factor)..<((row + 1) * factor) {
                var offset = (y * master.width + column * factor) * 4
                for _ in 0..<factor {
                    r += Int(source[offset])
                    g += Int(source[offset + 1])
                    b += Int(source[offset + 2])
                    a += Int(source[offset + 3])
                    offset += 4
                }
            }
            let offset = (row * side + column) * 4
            pixels[offset] = UInt8((r + area / 2) / area)
            pixels[offset + 1] = UInt8((g + area / 2) / area)
            pixels[offset + 2] = UInt8((b + area / 2) / area)
            pixels[offset + 3] = UInt8((a + area / 2) / area)
        }
    }
    return target
}

func png(_ canvas: CGContext) throws -> Data {
    let data = NSMutableData()
    guard let image = canvas.makeImage(),
        let output = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
    else { throw IconError.encoding }
    CGImageDestinationAddImage(
        output, image, [kCGImagePropertyDPIWidth: 72, kCGImagePropertyDPIHeight: 72] as CFDictionary)
    guard CGImageDestinationFinalize(output) else { throw IconError.encoding }
    return data as Data
}

do {
    let canvas = try render("Yellow.png")
    if isTestIcon {
        try applyTestHalf(to: canvas, from: render("Purple.png"))
    }
    let master = try png(canvas)
    var images = [masterSize: master]
    let representations: [(String, Int)] = [
        ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
        ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512),
    ]
    var elements = Data()
    for (type, pixels) in representations {
        let image = try images[pixels] ?? png(scaled(canvas, to: pixels))
        images[pixels] = image
        elements.append(contentsOf: type.utf8)
        appendUInt32(UInt32(image.count + 8), to: &elements)
        elements.append(image)
    }

    var icns = Data("icns".utf8)
    appendUInt32(UInt32(elements.count + 8), to: &icns)
    icns.append(elements)
    try master.write(to: pngURL, options: .atomic)
    try icns.write(to: icnsURL, options: .atomic)
} catch {
    fputs("No se pudo generar el icono: \(error)\n", stderr)
    exit(1)
}
