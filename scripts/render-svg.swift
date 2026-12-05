// Render an SVG to a square PNG with AppKit: render-svg <in.svg> <out.png> <size> [inset]
// inset is the fraction of the canvas left transparent on each side (macOS app
// icons use about 0.1, so the shape is ~824 px on a 1024 canvas).
import AppKit

let a = CommandLine.arguments
guard a.count >= 4, let n = Int(a[3]), let img = NSImage(contentsOfFile: a[1]) else {
    FileHandle.standardError.write("usage: render-svg <in.svg> <out.png> <size> [inset]\n".data(using: .utf8)!)
    exit(1)
}
let inset = a.count > 4 ? (Double(a[4]) ?? 0) : 0
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: n, height: n)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high
let pad = Double(n) * inset
img.draw(in: NSRect(x: pad, y: pad, width: Double(n) - 2 * pad, height: Double(n) - 2 * pad))
NSGraphicsContext.restoreGraphicsState()
do {
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
} catch {
    FileHandle.standardError.write("render-svg: \(error)\n".data(using: .utf8)!)
    exit(1)
}
