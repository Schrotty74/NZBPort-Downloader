import AppKit

let iconAssets = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    .appendingPathComponent("NZBPortDownloader.icon/Assets")
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let layers = try ["Queue.svg", "Port.svg"].map { name in
    let url = iconAssets.appendingPathComponent(name)
    guard let layer = NSImage(contentsOf: url) else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url])
    }
    return layer
}

let size = 512
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0
)!
let crop = NSRect(x: 180, y: 170, width: 640, height: 640)
let destination = NSRect(x: 0, y: 0, width: size, height: size)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
for layer in layers {
    layer.draw(in: destination, from: crop, operation: .sourceOver, fraction: 1)
}
NSGraphicsContext.restoreGraphicsState()

try bitmap.representation(using: .png, properties: [:])!.write(to: output)
