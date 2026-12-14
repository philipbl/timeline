import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// PDF, PNG and iCalendar output, shared by the Mac and iPad apps.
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

    /// The events as an iCalendar (.ics) file for Calendar, Google Calendar
    /// or Outlook: one all-day VEVENT each, unnamed events skipped as in
    /// renders. Done events go out as ordinary events (VEVENT has no
    /// "completed"); colors are dropped (calendars color by calendar).
    public static func icsData(for config: TimelineConfig, now: Date = Date()) -> Data {
        let stamp = ISO8601DateFormatter.string(
            from: now, timeZone: TimeZone(identifier: "UTC")!,
            formatOptions: [.withYear, .withMonth, .withDay, .withTime, .withTimeZone])
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Timeline//EN", "CALSCALE:GREGORIAN"]
        if !config.title.isEmpty { lines.append("X-WR-CALNAME:" + icsText(config.title)) }
        var nameCounts: [String: Int] = [:]
        for event in config.events where !event.name.isEmpty {
            let occurrence = nameCounts[event.name, default: 0]
            nameCounts[event.name] = occurrence + 1
            let last = max(event.end ?? event.start, event.start)
            lines += [
                "BEGIN:VEVENT",
                "UID:" + icsUID(config.title, event.name, occurrence),
                "DTSTAMP:" + stamp,
                "DTSTART;VALUE=DATE:" + icsDate(event.start),
                // All-day DTEND is exclusive: the day after the last one
                "DTEND;VALUE=DATE:" + icsDate(last.shifted(days: 1)),
                "SUMMARY:" + icsText(event.name),
            ]
            if !event.notes.isEmpty { lines.append("DESCRIPTION:" + icsText(event.notes)) }
            if event.tentative { lines.append("STATUS:TENTATIVE") }
            if event.important { lines.append("PRIORITY:1") }
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        return Data(lines.map(icsFolded).map { $0 + "\r\n" }.joined().utf8)
    }

    /// Event IDs aren't saved in the file (they're new every open), so the
    /// UID comes from the timeline title and event name (plus which repeat
    /// of that name it is): re-importing after edits updates events instead
    /// of duplicating them, in calendars that match by UID. Renaming an
    /// event or the timeline makes it a new event.
    private static func icsUID(_ title: String, _ name: String, _ occurrence: Int) -> String {
        let digest = SHA256.hash(data: Data("\(title)\n\(name)\n\(occurrence)".utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined() + "@timeline"
    }

    private static func icsDate(_ day: Day) -> String {
        String(format: "%04d%02d%02d", day.year, day.month, day.day)
    }

    /// RFC 5545 TEXT escaping.
    private static func icsText(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .joined(separator: "\\n")
    }

    /// RFC 5545 folding: lines longer than 75 bytes continue on the next
    /// line after a space, never splitting a character.
    private static func icsFolded(_ line: String) -> String {
        var folded = ""
        var bytes = 0
        for character in line {
            let size = String(character).utf8.count
            if bytes + size > 75 {
                folded += "\r\n "
                bytes = 1
            }
            folded.append(character)
            bytes += size
        }
        return folded
    }
}
