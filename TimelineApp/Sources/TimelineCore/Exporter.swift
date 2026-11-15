import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// PDF and PNG output, shared by the Mac and iPad apps.
public enum Exporter {
    public enum ExportError: LocalizedError {
        case contextCreationFailed

        public var errorDescription: String? { "Could not create a graphics context." }
    }

    /// Paged, paper-style PDF — same as the Python CLI output, title
    /// repeated on every page.
    public static func pdfData(
        for config: TimelineConfig, includeGenerated: Bool = false
    ) throws -> Data {
        let renderer = TimelineRenderer(
            config: config, layout: .paged, theme: .light,
            includeGenerated: includeGenerated)
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: TimelineRenderer.pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { throw ExportError.contextCreationFailed }

        for page in 0..<renderer.pageCount {
            ctx.beginPDFPage(nil)
            renderer.drawPage(page, in: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    /// Bitmap of the continuous (title-once) layout for the live preview.
    /// Scale chosen by the caller to match the current zoom level.
    public static func continuousImage(
        for config: TimelineConfig, theme: TimelineRenderer.Theme,
        background: CGColor? = nil, scale: CGFloat = 2, showToday: Bool = false
    ) -> CGImage? {
        let renderer = TimelineRenderer(
            config: config, layout: .continuous, theme: theme, showToday: showToday)
        let size = renderer.canvasSize
        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        guard width > 0, height > 0,
              let ctx = CGContext(
                  data: nil, width: width, height: height,
                  bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        ctx.scaleBy(x: scale, y: scale)
        if let background {
            ctx.setFillColor(background)
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        ctx.setShouldAntialias(true)
        ctx.setShouldSmoothFonts(true)
        renderer.drawPage(0, in: ctx)
        return ctx.makeImage()
    }

    /// Background hex used by dark renders (preview canvas and dark PNG).
    public static let darkBackgroundHex = "#1B1B20"

    /// Rendered PNG as in-memory data — for Share and drag-and-drop, which
    /// produce the bytes lazily (only when a destination is chosen).
    public static func pngData(
        for config: TimelineConfig, scale: CGFloat = 2,
        includeGenerated: Bool = false, dark: Bool = false
    ) throws -> Data {
        let renderer = TimelineRenderer(
            config: config, layout: .continuous, theme: dark ? .dark : .light,
            includeGenerated: includeGenerated)
        let size = renderer.canvasSize
        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        guard width > 0, height > 0,
              let ctx = CGContext(
                  data: nil, width: width, height: height,
                  bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ExportError.contextCreationFailed }

        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(
            TimelineRenderer.cg(dark ? darkBackgroundHex : "#FFFFFF"))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.setShouldAntialias(true)
        ctx.setShouldSmoothFonts(true)
        renderer.drawPage(0, in: ctx)

        guard let image = ctx.makeImage() else {
            throw ExportError.contextCreationFailed
        }
        // DPI from the scale, so the PNG reports its point size correctly
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
                  data as CFMutableData, UTType.png.identifier as CFString, 1, nil)
        else { throw ExportError.contextCreationFailed }
        CGImageDestinationAddImage(
            destination, image,
            [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale]
                as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ExportError.contextCreationFailed
        }
        return data as Data
    }
}
