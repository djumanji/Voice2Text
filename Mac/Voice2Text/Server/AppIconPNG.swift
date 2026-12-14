import AppKit

/// App icons rendered as small PNGs (for the watch). Cached per bundle id and size.
@MainActor
enum AppIconPNG {
    private static var cache: [String: Data] = [:]

    static func png(bundleId: String, size: Int) -> Data? {
        let key = "\(bundleId)@\(size)"
        if let cached = cache[key] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let pixels = size * 2 // crisp on the watch's Retina screen
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
        cache[key] = data
        return data
    }
}
