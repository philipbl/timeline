import CoreGraphics
import CoreText
import Foundation

/// Port of the Python ReportLab renderer (timeline.py). Coordinates are
/// PDF-style: origin bottom-left, y grows upward — the same convention
/// ReportLab uses, so the layout math carries over unchanged.
public struct TimelineRenderer {

    /// Named palettes, all dark enough to double as label text.
    public static let palettes: [(name: String, colors: [String])] = [
        (
            "bright",
            ["#FF6B6B", "#3A86FF", "#FF9F1C", "#9B5DE5", "#00A878", "#E84A8A"]
        ),
        (
            "muted",
            ["#C0392B", "#1F618D", "#1E8449", "#B9770E", "#7D3C98", "#148F77"]
        ),
        (
            "jewel",
            ["#7B1FA2", "#C2185B", "#00838F", "#EF6C00", "#303F9F", "#558B2F"]
        ),
        (
            "ocean",
            ["#0277BD", "#00838F", "#3949AB", "#00695C", "#5E35B1", "#456990"]
        ),
        (
            "sunset",
            ["#E53935", "#FB8C00", "#C2185B", "#F4511E", "#8E24AA", "#D81B60"]
        ),
        (
            "forest",
            ["#2E7D32", "#827717", "#00695C", "#558B2F", "#37474F", "#6D4C41"]
        ),
    ]

    public static func palette(named name: String?) -> [String] {
        palettes.first { $0.name == name }?.colors ?? palettes[0].colors
    }

    /// Custom palette from the document wins over a named one.
    public static func effectivePalette(for config: TimelineConfig) -> [String] {
        if let custom = config.customPalette, !custom.isEmpty { return custom }
        return palette(named: config.paletteName)
    }

    /// Default palette, used as a fallback.
    public static var eventColors: [String] { palettes[0].colors }

    /// UI chrome colors; event colors stay the same in both themes.
    public struct Theme {
        public var bar: CGColor
        public var tick: CGColor
        public var tickMuted: CGColor
        public var date: CGColor
        public var dateMuted: CGColor
        public var weekendBand: CGColor
        public var pastX: CGColor
        public var done: CGColor
        public var title: CGColor
        public var subtitle: CGColor
        public var footer: CGColor
        public var today: CGColor
        /// Label opacity for tentative events (alpha dims muddier on dark)
        public var tentativeAlpha: CGFloat

        public static let light = Theme(
            bar: cg("#33333B"),
            tick: cg("#4C4C55"),
            tickMuted: cg("#B3B6BC"),
            date: cg("#55555E"),
            dateMuted: cg("#A8ABB2"),
            weekendBand: cg("#F1F2F5"),
            pastX: cg("#6E6E76"),
            done: cg("#9A9AA2"),
            title: cg("#26262E"),
            subtitle: cg("#8A8A93"),
            footer: cg("#B8B8C0"),
            today: cg("#C77D00"),
            tentativeAlpha: 0.6)

        public static let dark = Theme(
            bar: cg("#C8C8D0"),
            tick: cg("#9A9AA4"),
            tickMuted: cg("#55555E"),
            date: cg("#B8B8C2"),
            dateMuted: cg("#6A6A74"),
            weekendBand: cg("#2A2A31"),
            pastX: cg("#8A8A94"),
            done: cg("#6E6E78"),
            title: cg("#E8E8EE"),
            subtitle: cg("#8A8A93"),
            footer: cg("#5A5A64"),
            today: cg("#E5A93D"),
            tentativeAlpha: 0.75)
    }

    /// Paged reproduces the CLI's letter-landscape pages (PDF export).
    /// Continuous lays every row on one tall canvas with the title once
    /// (app preview and PNG export).
    public enum Layout {
        case paged
        case continuous
    }

    public static func cg(_ hex: String) -> CGColor {
        var value: UInt64 = 0
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        Scanner(string: cleaned).scanHexInt64(&value)
        // sRGB, not generic RGB — must match SwiftUI's Color(.sRGB) exactly
        // or the preview background visibly differs from the canvas fill
        return CGColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1)
    }

    // Page geometry (US letter, landscape)
    public static let pageSize = CGSize(width: 792, height: 612)
    public let leftMargin: CGFloat = 54
    public let rightMargin: CGFloat = 54
    public let baseTopMargin: CGFloat = 54
    public let bottomMargin: CGFloat = 54

    // Timeline visual constants — keep in sync with timeline.py
    public let dayWidth: CGFloat  // 30 by default; set from days_per_row
    public let tickHeight: CGFloat = 12
    public let dotRadius: CGFloat = 4.5
    public let rangeBaseOffset: CGFloat = 0  // bars sit on the timeline axis
    public let rangeStackSpacing: CGFloat = 9
    public let eventVerticalSpacing: CGFloat = 16
    public let eventBaseOffset: CGFloat = 25
    public let rowDepthBelow: CGFloat = 52
    public let labelFontSize: CGFloat = 9
    public let labelTextHeight: CGFloat = 12
    public static let noteFontSize: CGFloat = 7
    public static let noteLineHeight: CGFloat = 10
    public static let maxNoteWidth: CGFloat = 140
    /// Hard cap on canvas note lines; beyond this the note is truncated with
    /// an ellipsis. The editor still allows longer notes — this is display
    /// only so a long note can't dominate the timeline.
    public static let maxNoteLines = 4

    /// The note width budget for a marker at `markerX`. Near the edges the
    /// centered note would overflow the canvas, so clamp to twice the
    /// distance to the nearer edge (minus a little padding).
    public static func noteMaxWidth(markerX: CGFloat, canvasWidth: CGFloat) -> CGFloat {
        let edge = min(markerX, canvasWidth - markerX)
        return min(maxNoteWidth, max(40, 2 * edge - 8))
    }

    /// Trims `s` and appends an ellipsis so the result fits `maxWidth`.
    public static func truncated(_ s: String, font: CTFont, maxWidth: CGFloat) -> String {
        var t = s
        while !t.isEmpty && textWidth(t + "…", font: font) > maxWidth {
            t.removeLast()
        }
        return t + "…"
    }

    /// Greedy word-wrap of a note to lines no wider than `maxWidth`, capped
    /// at `maxLines` (the last visible line gets an ellipsis when cut).
    public static func wrappedNoteLines(
        _ text: String, font: CTFont, maxWidth: CGFloat,
        maxLines: Int = maxNoteLines
    ) -> [String] {
        let words = text.split(whereSeparator: { $0 == " " }).map(String.init)
        guard !words.isEmpty else { return [] }
        var lines: [String] = []
        var current = ""
        for word in words {
            let candidate = current.isEmpty ? word : current + " " + word
            if current.isEmpty || textWidth(candidate, font: font) <= maxWidth {
                current = candidate
            } else {
                lines.append(current)
                current = word
            }
        }
        if !current.isEmpty { lines.append(current) }

        let overLineLimit = lines.count > maxLines
        var kept = Array(lines.prefix(maxLines))
        // Past the line cap: end the last visible line with an ellipsis.
        if overLineLimit, let last = kept.last {
            kept[kept.count - 1] = Self.truncated(last, font: font, maxWidth: maxWidth)
        }
        // A single unbreakable word can still exceed the width; clamp it.
        return kept.map {
            textWidth($0, font: font) <= maxWidth
                ? $0 : Self.truncated($0, font: font, maxWidth: maxWidth)
        }
    }

    public let config: TimelineConfig
    public let layout: Layout
    public let theme: Theme
    public let includeGenerated: Bool
    public let showToday: Bool
    public let startDay: Day
    public let endDay: Day
    public let totalDays: Int
    public let maxDaysPerRow: Int
    public let topMargin: CGFloat
    /// Base top margin actually used (tighter for the on-screen continuous
    /// layout than the paged print margin); the title baseline sits here.
    private let topBaseMargin: CGFloat
    /// Bottom margin actually used (tighter for continuous than paged).
    private let bottomMarginEffective: CGFloat
    private let sortedEvents: [TimelineEvent]
    private let eventColorMap: [UUID: CGColor]
    private let usHolidays: [Day: String]

    public struct Placement {
        public var event: TimelineEvent
        public var isRange: Bool
        public var startX: CGFloat
        public var endX: CGFloat
        public var markerX: CGFloat
        public var lineYOffset: CGFloat
        public var continuesLeft: Bool
        public var continuesRight: Bool
        public var wedgeIndex: Int
        public var wedgeCount: Int
        public var labelX: CGFloat?
        public var labelY: CGFloat?
        public var textWidth: CGFloat
    }

    public struct Row {
        public var startDay: Day
        public var numDays: Int
        public var baselineY: CGFloat
        public var pageIndex: Int
    }

    public let rows: [Row]
    /// Page size for paged layout; full canvas size for continuous.
    public let canvasSize: CGSize
    public var pageCount: Int { (rows.map(\.pageIndex).max() ?? 0) + 1 }

    /// The continuous canvas width when a row is full. Canvases zoom
    /// against this rather than `canvasSize.width`, so a timeline shorter
    /// than one row shows at the same scale as a full one instead of being
    /// stretched to fill the window.
    public var fullRowWidth: CGFloat {
        max(leftMargin + CGFloat(maxDaysPerRow - 1) * dayWidth + rightMargin, 200)
    }

    /// Default palette assignment, exposed so the editor can show each
    /// event's effective color.
    public static func resolvedColorHex(for config: TimelineConfig) -> [UUID: String] {
        let palette = effectivePalette(for: config)
        // Unnamed events aren't drawn, so they don't consume a palette
        // slot — otherwise adding a blank event shifts everyone's color.
        let sorted = config.events
            .filter { !$0.name.isEmpty }
            .sorted { $0.start < $1.start }
        var result: [UUID: String] = [:]
        // Index by absolute chronological position so a per-event color
        // override keeps its slot — it doesn't reshuffle other events.
        for (index, event) in sorted.enumerated() {
            if let hex = event.colorHex, !hex.isEmpty {
                result[event.id] = hex
            } else {
                result[event.id] = palette[index % palette.count]
            }
        }
        return result
    }

    /// The palette color a not-yet-named event would get once named, based
    /// on where its `start` slots into the chronological order of named
    /// events. Lets the editor show the right color immediately instead of
    /// defaulting to the first palette slot and snapping after a name is
    /// typed.
    public static func predictedColorHex(for config: TimelineConfig, start: Day) -> String {
        let palette = effectivePalette(for: config)
        // Named events with start <= ours precede it (stable sort keeps a
        // freshly added event after same-day ones).
        let priorNamed = config.events.filter {
            !$0.name.isEmpty && $0.start <= start
        }.count
        return palette[priorNamed % palette.count]
    }

    /// `rowDays` (continuous layout): show at most that many days per row,
    /// at the default 30pt spacing, when that's fewer than the document's
    /// own. For phones, where a full row would make the text unreadable.
    public init(
        config: TimelineConfig, layout: Layout = .paged, theme: Theme = .light,
        includeGenerated: Bool = false, showToday: Bool = false, rowDays: Int? = nil
    ) {
        self.config = config
        self.layout = layout
        self.theme = theme
        self.includeGenerated = includeGenerated
        self.showToday = showToday

        // Without explicit bounds the timeline runs from the first event
        // to the last; past-only documents would otherwise collapse to a
        // single day starting today
        let start =
            config.timelineStart ?? config.events.map(\.start).min() ?? .today()
        var end = config.timelineEnd ?? start
        if config.timelineEnd == nil {
            for event in config.events {
                if event.effectiveEnd > end { end = event.effectiveEnd }
            }
        }
        if end < start { end = start }
        // Clamp pathological spans (a stray/typo year, or a crafted file):
        // an unbounded range would build tens of thousands of rows and an
        // enormous bitmap. ~12 years is far beyond any real planning timeline.
        let maxSpanDays = 366 * 12
        if start.days(until: end) + 1 > maxSpanDays {
            end = start.shifted(days: maxSpanDays - 1)
        }
        self.startDay = start
        self.endDay = end
        self.totalDays = start.days(until: end) + 1
        // The continuous (on-screen/PNG) layout uses tighter top/bottom
        // margins than the paged PDF, which keeps a proper print margin.
        // topBaseMargin is the distance to the title's baseline, so add the
        // title's cap height — otherwise the visible space above the title
        // (baseline minus the glyph height) is smaller than the bottom margin.
        let isContinuous = layout == .continuous
        let titleCap =
            config.title.isEmpty
            ? 0 : CTFontGetCapHeight(Self.font("Helvetica-Bold", 18))
        let topBase = isContinuous ? 27.0 + titleCap : baseTopMargin
        self.topBaseMargin = topBase
        self.bottomMarginEffective = isContinuous ? 27 : bottomMargin
        self.topMargin = topBase + (config.title.isEmpty ? 0 : 39.6)

        // days_per_row stretches/shrinks day spacing to fill the row;
        // without it, days get 30pt each
        let usableWidth = Self.pageSize.width - leftMargin - rightMargin
        var rowMax: Int
        var spacing: CGFloat
        if let daysPerRow = config.daysPerRow, daysPerRow >= 3 {
            rowMax = min(daysPerRow, 60)
            spacing = usableWidth / CGFloat(rowMax)
        } else {
            spacing = 30
            rowMax = max(1, Int(usableWidth / 30))
        }
        if let rowDays, layout == .continuous, rowDays < rowMax {
            rowMax = max(3, rowDays)
            spacing = 30
        }
        self.maxDaysPerRow = rowMax
        self.dayWidth = spacing

        let resolved = Self.resolvedColorHex(for: config)
        self.eventColorMap = resolved.mapValues { Self.cg($0) }
        self.sortedEvents = config.events.sorted { $0.start < $1.start }
        self.usHolidays = USHolidays.holidays(from: start, to: end)

        // Split into rows
        var rowSpans: [(Day, Int)] = []
        var current = start
        var remaining = totalDays
        while remaining > 0 {
            let days = min(maxDaysPerRow, remaining)
            rowSpans.append((current, days))
            current = current.shifted(days: days)
            remaining -= days
        }

        // Canvas width (independent of note/label height), needed up front
        // so notes can be wrapped to stay within the canvas edges.
        let dw0 = dayWidth
        let widestSpan = rowSpans.map { CGFloat($0.1 - 1) * dw0 }.max() ?? 0
        let layoutCanvasWidth =
            layout == .paged
            ? Self.pageSize.width
            : max(leftMargin + widestSpan + rightMargin, 200)

        // Per-row space needed above the baseline (driven by label stacking)
        var gapsAbove: [CGFloat] = []
        for (rowDay, days) in rowSpans {
            var labelTop: CGFloat = 0
            _ = Self.layoutEvents(
                forRow: rowDay, numDays: days, events: sortedEvents,
                leftMargin: leftMargin, dayWidth: dayWidth, canvasWidth: layoutCanvasWidth,
                rangeBaseOffset: rangeBaseOffset, rangeStackSpacing: rangeStackSpacing,
                eventBaseOffset: eventBaseOffset, eventVerticalSpacing: eventVerticalSpacing,
                labelFontSize: labelFontSize,
                labelTextHeight: labelTextHeight, maxLabelTop: &labelTop)
            labelTop = max(labelTop, eventBaseOffset + 12)
            gapsAbove.append(labelTop + 8)
        }

        var built: [Row] = []
        switch layout {
        case .paged:
            let pageTop = Self.pageSize.height - topMargin
            var currentY: CGFloat?
            var pageIndex = 0
            for (index, (rowDay, days)) in rowSpans.enumerated() {
                let gapAbove = gapsAbove[index]
                var y: CGFloat
                if let existing = currentY {
                    y = existing - rowDepthBelow - gapAbove
                } else {
                    y = pageTop - gapAbove
                }
                if y < bottomMargin + rowDepthBelow {
                    pageIndex += 1
                    y = pageTop - gapAbove
                }
                built.append(
                    Row(startDay: rowDay, numDays: days, baselineY: y, pageIndex: pageIndex))
                currentY = y
            }
            self.canvasSize = Self.pageSize

        case .continuous:
            // Accumulate offsets from the top, then flip once the total
            // height is known
            var offsets: [CGFloat] = []
            var offsetFromTop: CGFloat = topMargin
            for gapAbove in gapsAbove {
                offsetFromTop += gapAbove
                offsets.append(offsetFromTop)
                offsetFromTop += rowDepthBelow
            }
            let totalHeight = offsetFromTop + bottomMarginEffective
            for (index, (rowDay, days)) in rowSpans.enumerated() {
                built.append(
                    Row(
                        startDay: rowDay, numDays: days,
                        baselineY: totalHeight - offsets[index], pageIndex: 0))
            }
            // Width snug to the widest row so the content is centered with
            // equal margins (the fixed page width left slack on the right).
            self.canvasSize = CGSize(
                width: layoutCanvasWidth, height: totalHeight)
        }
        self.rows = built
    }

    public func color(for event: TimelineEvent) -> CGColor {
        if event.done { return theme.done }
        return eventColorMap[event.id] ?? Self.cg(Self.eventColors[0])
    }

    // MARK: - Calendar helpers

    public func isHoliday(_ day: Day) -> Bool {
        if usHolidays[day] != nil { return true }
        for holiday in config.customHolidays {
            if holiday.start <= day && day <= holiday.effectiveEnd { return true }
        }
        return false
    }

    public func isWeekendOrHoliday(_ day: Day) -> Bool {
        day.isWeekend || isHoliday(day)
    }

    /// Whether a day gets a gray band, per the shading options.
    public func shouldShade(_ day: Day) -> Bool {
        (config.shadeWeekends && day.isWeekend)
            || (config.shadeHolidays && isHoliday(day))
    }

    public func holidayName(_ day: Day) -> String? {
        if let us = usHolidays[day] { return us }
        for holiday in config.customHolidays {
            if !holiday.name.isEmpty, holiday.start <= day, day <= holiday.effectiveEnd {
                return holiday.name
            }
        }
        return nil
    }

    // MARK: - Text

    public static func font(_ name: String, _ size: CGFloat) -> CTFont {
        CTFontCreateWithName(name as CFString, size, nil)
    }

    public static func textWidth(_ text: String, font: CTFont) -> CGFloat {
        // CoreText attribute keys, not AppKit's bridged ones — the Quick
        // Look thumbnail target compiles this file without AppKit
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font
            ])
        let line = CTLineCreateWithAttributedString(attributed)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    public enum TextAlign { case left, center, right }

    public static func drawText(
        _ text: String, at point: CGPoint, font: CTFont, color: CGColor,
        align: TextAlign = .left, in ctx: CGContext
    ) {
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                    color,
            ])
        let line = CTLineCreateWithAttributedString(attributed)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        var x = point.x
        switch align {
        case .left: break
        case .center: x -= width / 2
        case .right: x -= width
        }
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: x, y: point.y)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    // MARK: - Layout (static so init can use it before self is ready)

    public static func layoutEvents(
        forRow rowStart: Day, numDays: Int, events: [TimelineEvent],
        leftMargin: CGFloat, dayWidth: CGFloat, canvasWidth: CGFloat,
        rangeBaseOffset: CGFloat, rangeStackSpacing: CGFloat,
        eventBaseOffset: CGFloat, eventVerticalSpacing: CGFloat,
        labelFontSize: CGFloat, labelTextHeight: CGFloat,
        maxLabelTop: inout CGFloat
    ) -> [Placement] {
        // Unnamed events aren't drawn (e.g. a just-added event before the
        // user types a name).
        let events = events.filter { !$0.name.isEmpty }
        let rowEnd = rowStart.shifted(days: numDays - 1)
        let startX = leftMargin
        let barEndX = startX + CGFloat(numDays - 1) * dayWidth
        let labelFont = font("Helvetica-Bold", labelFontSize)
        let noteFont = font("Helvetica", Self.noteFontSize)
        let noteLineHeight = Self.noteLineHeight

        var occupiedBoxes: [CGRect] = []
        var occupiedRanges: [(CGFloat, CGFloat, CGFloat)] = []
        var placements: [Placement] = []
        maxLabelTop = 0

        // Count point events sharing a day (wedge splitting)
        var pointCounts: [Day: Int] = [:]
        for event in events where !event.isRange {
            if rowStart <= event.start && event.start <= rowEnd {
                pointCounts[event.start, default: 0] += 1
            }
        }
        var pointSeen: [Day: Int] = [:]

        func overlapsExisting(_ rect: CGRect) -> Bool {
            let padding: CGFloat = 5
            for box in occupiedBoxes {
                if !(rect.maxX + padding < box.minX || rect.minX > box.maxX + padding
                    || rect.maxY + padding < box.minY || rect.minY > box.maxY + padding) {
                    return true
                }
            }
            return false
        }

        for event in events {
            let eventEnd = event.effectiveEnd
            if event.start > rowEnd || eventEnd < rowStart { continue }

            let visibleStart = max(event.start, rowStart)
            let visibleEnd = min(eventEnd, rowEnd)
            var startPosX = startX + CGFloat(rowStart.days(until: visibleStart)) * dayWidth
            var endPosX = startX + CGFloat(rowStart.days(until: visibleEnd)) * dayWidth

            let continuesLeft = event.start < rowStart
            let continuesRight = eventEnd > rowEnd

            let markerX = event.isRange ? (startPosX + endPosX) / 2 : startPosX
            if continuesLeft { startPosX = startX - 10 }
            if continuesRight { endPosX = barEndX + 10 }

            var lineYOffset: CGFloat = 0
            if event.isRange {
                lineYOffset = rangeBaseOffset
                for (occStart, occEnd, occOffset) in occupiedRanges {
                    if !(endPosX + 5 < occStart || startPosX > occEnd + 5) {
                        lineYOffset = max(lineYOffset, occOffset + rangeStackSpacing)
                    }
                }
                occupiedRanges.append((startPosX, endPosX, lineYOffset))
                occupiedBoxes.append(
                    CGRect(x: startPosX, y: lineYOffset - 4, width: endPosX - startPosX, height: 8))
            }

            var wedgeIndex = 0
            var wedgeCount = 1
            if !event.isRange {
                wedgeCount = pointCounts[event.start] ?? 1
                wedgeIndex = pointSeen[event.start] ?? 0
                pointSeen[event.start] = wedgeIndex + 1
            }

            placements.append(
                Placement(
                    event: event, isRange: event.isRange,
                    startX: startPosX, endX: endPosX, markerX: markerX,
                    lineYOffset: lineYOffset,
                    continuesLeft: continuesLeft, continuesRight: continuesRight,
                    wedgeIndex: wedgeIndex, wedgeCount: wedgeCount,
                    labelX: nil, labelY: nil, textWidth: 0))
        }

        // Second pass: labels avoid other labels and every range bar
        for index in placements.indices {
            let event = placements[index].event
            if event.start < rowStart { continue }

            let markerX = placements[index].markerX
            let stackExtra =
                placements[index].isRange
                ? placements[index].lineYOffset - rangeBaseOffset : 0
            let textWidth = Self.textWidth(event.name, font: labelFont)
            // The note wraps below the label (toward the marker). Reserve
            // its width and stacked-line height; the label rides higher as
            // the note grows so its bottom line stays clear of the marker.
            let noteLines = Self.wrappedNoteLines(
                event.notes, font: noteFont,
                maxWidth: Self.noteMaxWidth(markerX: markerX, canvasWidth: canvasWidth))
            let noteHeight = CGFloat(noteLines.count) * noteLineHeight
            let noteWidth = noteLines.reduce(CGFloat(0)) {
                max($0, Self.textWidth($1, font: noteFont))
            }
            let boxWidth = max(textWidth, noteWidth)
            var yOffset = eventBaseOffset + stackExtra + noteHeight

            // Stack the label upward until it clears every placed label and
            // bar. No hard height cap: clamping to one made labels on a busy
            // day pile at the same offset and overlap. The row grows to fit
            // (maxLabelTop below drives the row's reserved height).
            for _ in 0..<40 {
                let rect = CGRect(
                    x: markerX - boxWidth / 2, y: yOffset - noteHeight,
                    width: boxWidth, height: labelTextHeight + noteHeight)
                if !overlapsExisting(rect) { break }
                yOffset += eventVerticalSpacing
            }

            placements[index].labelX = markerX - textWidth / 2
            placements[index].labelY = yOffset
            placements[index].textWidth = textWidth
            occupiedBoxes.append(
                CGRect(
                    x: markerX - boxWidth / 2, y: yOffset - noteHeight,
                    width: boxWidth, height: labelTextHeight + noteHeight))
            maxLabelTop = max(maxLabelTop, yOffset + labelTextHeight)
        }

        return placements
    }

    public func layoutEvents(forRow rowStart: Day, numDays: Int) -> [Placement] {
        var unused: CGFloat = 0
        return Self.layoutEvents(
            forRow: rowStart, numDays: numDays, events: sortedEvents,
            leftMargin: leftMargin, dayWidth: dayWidth, canvasWidth: canvasSize.width,
            rangeBaseOffset: rangeBaseOffset, rangeStackSpacing: rangeStackSpacing,
            eventBaseOffset: eventBaseOffset, eventVerticalSpacing: eventVerticalSpacing,
            labelFontSize: labelFontSize,
            labelTextHeight: labelTextHeight, maxLabelTop: &unused)
    }

    // MARK: - Hit testing

    /// Which part of an event a point lands on: the whole event (move)
    /// or one end of a range bar (resize).
    public enum EventHitPart {
        case whole
        case start
        case end
    }

    /// The event at a canvas point (bottom-left origin), if any.
    /// Markers, bars, and labels are all grabbable, with a little slop;
    /// the ends of a range bar report as resize handles.
    public func eventHit(at point: CGPoint) -> (id: UUID, part: EventHitPart)? {
        for row in rows {
            let placements = layoutEvents(forRow: row.startDay, numDays: row.numDays)
            // Later placements draw on top, so search them first
            for p in placements.reversed() {
                if p.isRange {
                    let bar = CGRect(
                        x: min(p.startX, p.endX) - 4,
                        y: row.baselineY + p.lineYOffset - 7,
                        width: abs(p.endX - p.startX) + 8, height: 14)
                    if bar.contains(point) {
                        let handle = min(8, abs(p.endX - p.startX) / 3)
                        if !p.continuesLeft, abs(point.x - p.startX) <= handle {
                            return (p.event.id, .start)
                        }
                        if !p.continuesRight, abs(point.x - p.endX) <= handle {
                            return (p.event.id, .end)
                        }
                        return (p.event.id, .whole)
                    }
                } else {
                    let slop = dotRadius + 5
                    let dx = point.x - p.markerX
                    let dy = point.y - row.baselineY
                    if dx * dx + dy * dy <= slop * slop {
                        return (p.event.id, .whole)
                    }
                }
                if let labelX = p.labelX, let labelY = p.labelY {
                    let label = CGRect(
                        x: labelX - 2, y: row.baselineY + labelY - 3,
                        width: p.textWidth + 4, height: labelTextHeight + 4)
                    if label.contains(point) { return (p.event.id, .whole) }
                }
            }
        }
        return nil
    }

    /// Back-compat convenience for whole-event hits.
    public func eventID(at point: CGPoint) -> UUID? {
        eventHit(at: point)?.id
    }

    /// The day under a canvas point: nearest row by vertical distance,
    /// nearest tick by horizontal, clamped to the row. Lets drags track
    /// the pointer across rows instead of only sliding horizontally.
    public func day(at point: CGPoint) -> Day {
        guard let row = rows.min(by: {
            abs($0.baselineY - point.y) < abs($1.baselineY - point.y)
        }) else { return startDay }
        let index = Int(((point.x - leftMargin) / dayWidth).rounded())
        let clamped = max(0, min(index, row.numDays - 1))
        return row.startDay.shifted(days: clamped)
    }

    /// The day column a click lands in, for click-to-add (continuous
    /// layout): the row whose band — its label area above the axis down
    /// through its date labels below — contains the point, and that row's
    /// nearest day. nil over the title, below the last row, or more than
    /// half a day past either end of the row.
    public func dayColumn(at point: CGPoint) -> Day? {
        // Rows tile the canvas top to bottom; a row's band ends
        // rowDepthBelow under its baseline, where the next one begins.
        guard point.y <= canvasSize.height - topMargin,
              let row = rows
                .filter({ $0.baselineY - rowDepthBelow <= point.y })
                .max(by: { $0.baselineY < $1.baselineY })
        else { return nil }
        let index = Int(((point.x - leftMargin) / dayWidth).rounded())
        guard (0..<row.numDays).contains(index) else { return nil }
        return row.startDay.shifted(days: index)
    }

    /// Where an event's editor popover attaches, in canvas coordinates: a
    /// zero-width rect at the marker, from the axis up to the top of the
    /// label, so the popover clears the event's text above or below. An
    /// unnamed (just-added) event isn't laid out, so it gets its day and the
    /// lowest label slot, leaving room for the name as it's typed. nil if
    /// the event isn't on the timeline.
    public func editorAnchor(for id: UUID) -> CGRect? {
        for row in rows {
            let placements = layoutEvents(forRow: row.startDay, numDays: row.numDays)
            guard let p = placements.first(where: { $0.event.id == id }) else { continue }
            // labelY is the text baseline; the glyphs' visual top is only
            // about the cap height above it (~0.8 * font size), not the full
            // line box. Plus a few points of breathing room above the label.
            let labelTop = row.baselineY + (p.labelY ?? 0) + labelFontSize * 0.8 + 6
            return CGRect(
                x: p.markerX, y: row.baselineY,
                width: 0, height: labelTop - row.baselineY)
        }
        guard let start = config.events.first(where: { $0.id == id })?.start,
              let row = rows.last(where: { $0.startDay <= start })
        else { return nil }
        let x = leftMargin + CGFloat(row.startDay.days(until: start)) * dayWidth
        return CGRect(
            x: x, y: row.baselineY,
            width: 0, height: eventBaseOffset + labelFontSize * 0.8 + 6)
    }

    /// What to highlight while an event is held for dragging, on every row
    /// it's drawn on: the dot or bar for a move, only the grabbed end for a
    /// resize. Canvas coordinates.
    public func pickUpShapes(for id: UUID, part: EventHitPart) -> [CGRect] {
        var shapes: [CGRect] = []
        for row in rows {
            for p in layoutEvents(forRow: row.startDay, numDays: row.numDays)
            where p.event.id == id {
                let y = row.baselineY
                guard p.isRange else {
                    let r = dotRadius + 4
                    shapes.append(CGRect(x: p.markerX - r, y: y - r, width: 2 * r, height: 2 * r))
                    continue
                }
                let barY = y + p.lineYOffset
                switch part {
                case .whole:
                    let left = min(p.startX, p.endX)
                    shapes.append(CGRect(
                        x: left - 4, y: barY - 7, width: abs(p.endX - p.startX) + 8, height: 14))
                case .start where !p.continuesLeft, .end where !p.continuesRight:
                    let x = part == .start ? p.startX : p.endX
                    shapes.append(CGRect(x: x - 7, y: barY - 7, width: 14, height: 14))
                default:
                    break
                }
            }
        }
        return shapes
    }

    /// Where a drawn event sits, in canvas coordinates.
    public struct EventLayout {
        public let id: UUID
        /// The dot, or the bar's label stem, on the axis.
        public let marker: CGPoint
        /// Covers the dot or bar and the label.
        public let frame: CGRect
    }

    /// Every drawn event's position, in time order (an event spanning rows
    /// appears once, on its first row). For scroll-to and accessibility.
    public func eventLayouts() -> [EventLayout] {
        var result: [EventLayout] = []
        var seen = Set<UUID>()
        for row in rows {
            for p in layoutEvents(forRow: row.startDay, numDays: row.numDays)
            where seen.insert(p.event.id).inserted {
                let y = row.baselineY
                var frame = p.isRange
                    ? CGRect(
                        x: min(p.startX, p.endX), y: y + p.lineYOffset - 7,
                        width: abs(p.endX - p.startX), height: 14)
                    : CGRect(
                        x: p.markerX - dotRadius, y: y - dotRadius,
                        width: dotRadius * 2, height: dotRadius * 2)
                if let labelX = p.labelX, let labelY = p.labelY {
                    frame = frame.union(CGRect(
                        x: labelX, y: y + labelY - 3,
                        width: p.textWidth, height: labelTextHeight + 4))
                }
                result.append(EventLayout(
                    id: p.event.id, marker: CGPoint(x: p.markerX, y: y), frame: frame))
            }
        }
        return result.sorted { a, b in
            let ea = sortedEvents.firstIndex { $0.id == a.id } ?? 0
            let eb = sortedEvents.firstIndex { $0.id == b.id } ?? 0
            return ea < eb
        }
    }

    // MARK: - Drawing

    /// Draw one page (paged) or the whole canvas (continuous, page 0)
    /// into a PDF-coordinate (bottom-left origin) context.
    public func drawPage(_ pageIndex: Int, in ctx: CGContext) {
        // The live canvas redraws a tile at a time; skip rows outside it.
        // Rows stack contiguously: each spans from rowDepthBelow under its
        // baseline up to where the row above ends (or the page top).
        let clip = ctx.boundingBoxOfClipPath
        drawHeader(in: ctx)
        var rowTop = canvasSize.height
        for row in rows where row.pageIndex == pageIndex {
            let rowBottom = row.baselineY - rowDepthBelow
            defer { rowTop = rowBottom }
            guard rowBottom <= clip.maxY, rowTop >= clip.minY else { continue }
            drawTimelineRow(row, in: ctx)
            drawEvents(row, in: ctx)
            drawPastDayMarkers(row, in: ctx)
        }
    }

    private func drawHeader(in ctx: CGContext) {
        let width = canvasSize.width
        if !config.title.isEmpty {
            let titleY = canvasSize.height - topBaseMargin
            Self.drawText(
                config.title, at: CGPoint(x: width / 2, y: titleY),
                font: Self.font("Helvetica-Bold", 18), color: theme.title,
                align: .center, in: ctx)
            let subtitle = "\(monthDay(startDay)) – \(monthDay(endDay)), \(endDay.year)"
            Self.drawText(
                subtitle, at: CGPoint(x: width / 2, y: titleY - 16),
                font: Self.font("Helvetica", 9.5), color: theme.subtitle,
                align: .center, in: ctx)
        }

        if includeGenerated {
            let formatter = DateFormatter()
            formatter.dateFormat = "MMM d, yyyy"
            Self.drawText(
                "Generated \(formatter.string(from: Date()))",
                at: CGPoint(x: width - rightMargin, y: 28.8),
                font: Self.font("Helvetica", 7), color: theme.footer,
                align: .right, in: ctx)
        }
    }

    private func monthDay(_ day: Day) -> String {
        let months = [
            "Jan", "Feb", "Mar", "Apr", "May", "Jun",
            "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
        ]
        return "\(months[day.month - 1]) \(day.day)"
    }

    private func drawTimelineRow(_ row: Row, in ctx: CGContext) {
        let startX = leftMargin
        let y = row.baselineY
        let barEndX = startX + CGFloat(row.numDays - 1) * dayWidth
        let bandBottom = y - 40
        let bandHeight: CGFloat = 54

        // Merged bands for consecutive shaded days
        var i = 0
        while i < row.numDays {
            if shouldShade(row.startDay.shifted(days: i)) {
                var j = i
                while j + 1 < row.numDays,
                    shouldShade(row.startDay.shifted(days: j + 1)) {
                    j += 1
                }
                let bandX = startX + CGFloat(i) * dayWidth - dayWidth / 2
                let bandWidth = CGFloat(j - i + 1) * dayWidth
                ctx.setFillColor(theme.weekendBand)
                let path = CGPath(
                    roundedRect: CGRect(
                        x: bandX, y: bandBottom, width: bandWidth, height: bandHeight),
                    cornerWidth: 4, cornerHeight: 4, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
                i = j + 1
            } else {
                i += 1
            }
        }

        // Keep the axis and ticks out from under tentative markers, so
        // hollow dots read as rings (not crosshairs) and dashed bars' gaps
        // stay light
        ctx.saveGState()
        for p in layoutEvents(forRow: row.startDay, numDays: row.numDays)
        where p.event.tentative {
            let hole: CGRect
            if p.isRange {
                guard p.lineYOffset == rangeBaseOffset else { continue }  // stacked: off the axis
                hole = CGRect(x: p.startX, y: y - 2.25, width: p.endX - p.startX, height: 4.5)
            } else {
                let r = p.wedgeCount > 1 ? dotRadius + 1 : dotRadius
                hole = CGRect(x: p.markerX - r, y: y - r, width: 2 * r, height: 2 * r)
            }
            // Clips intersect, so each even-odd clip subtracts one more hole
            ctx.addRect(CGRect(origin: .zero, size: canvasSize))
            if p.isRange { ctx.addRect(hole) } else { ctx.addEllipse(in: hole) }
            ctx.clip(using: .evenOdd)
        }

        // Main timeline bar
        ctx.setStrokeColor(theme.bar)
        ctx.setLineWidth(2.5)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: startX, y: y))
        ctx.addLine(to: CGPoint(x: barEndX, y: y))
        ctx.strokePath()
        ctx.setLineCap(.butt)

        // Ticks and dates; cramped rows label every other day
        let dateInterval = dayWidth < 20 ? 2 : 1
        ctx.setLineWidth(1)
        for i in 0..<row.numDays {
            let day = row.startDay.shifted(days: i)
            let x = startX + CGFloat(i) * dayWidth
            let special = isWeekendOrHoliday(day)

            ctx.setStrokeColor(special ? theme.tickMuted : theme.tick)
            ctx.move(to: CGPoint(x: x, y: y - tickHeight / 2))
            ctx.addLine(to: CGPoint(x: x, y: y + tickHeight / 2))
            ctx.strokePath()

            if i % dateInterval == 0 {
                Self.drawText(
                    day.shortLabel, at: CGPoint(x: x, y: y - tickHeight / 2 - 12),
                    font: Self.font("Helvetica", 8),
                    color: special ? theme.dateMuted : theme.date,
                    align: .center, in: ctx)
            }
        }
        ctx.restoreGState()

        // Holiday names: centered in the band when it holds one holiday.
        // No shading, no names.
        let holidayFont = Self.font("Helvetica-Oblique", 6.5)
        var lastLabelEnd = -CGFloat.infinity
        i = 0
        while config.shadeHolidays, i < row.numDays {
            if !isWeekendOrHoliday(row.startDay.shifted(days: i)) {
                i += 1
                continue
            }
            var j = i
            while j + 1 < row.numDays,
                isWeekendOrHoliday(row.startDay.shifted(days: j + 1)) {
                j += 1
            }

            var groups: [(String, Int, Int)] = []
            var k = i
            while k <= j {
                if let name = holidayName(row.startDay.shifted(days: k)) {
                    var g = k
                    while g + 1 <= j, holidayName(row.startDay.shifted(days: g + 1)) == name {
                        g += 1
                    }
                    groups.append((name, k, g))
                    k = g + 1
                } else {
                    k += 1
                }
            }

            for (name, groupStart, groupEnd) in groups {
                let centerDay =
                    groups.count == 1
                    ? CGFloat(i + j) / 2 : CGFloat(groupStart + groupEnd) / 2
                let centerX = startX + centerDay * dayWidth
                let nameWidth = Self.textWidth(name, font: holidayFont)
                if centerX - nameWidth / 2 > lastLabelEnd + 4 {
                    Self.drawText(
                        name, at: CGPoint(x: centerX, y: y - 36),
                        font: holidayFont, color: theme.subtitle,
                        align: .center, in: ctx)
                    lastLabelEnd = centerX + nameWidth / 2
                }
            }
            i = j + 1
        }

        // Subtle vertical marker on today (preview only)
        if showToday {
            let offset = row.startDay.days(until: Day.today())
            if offset >= 0 && offset < row.numDays {
                let x = startX + CGFloat(offset) * dayWidth
                ctx.setStrokeColor(theme.today.copy(alpha: 0.85)!)
                ctx.setLineWidth(1.5)
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: x, y: y - 40))
                ctx.addLine(to: CGPoint(x: x, y: y + 16))
                ctx.strokePath()
                ctx.setLineCap(.butt)
            }
        }
    }

    /// X marks only make sense on an actively tracked timeline. A
    /// document without explicit bounds is historical/freeform — don't
    /// cross off its days.
    public var marksPastDays: Bool {
        config.timelineStart != nil || config.timelineEnd != nil
    }

    private func drawPastDayMarkers(_ row: Row, in ctx: CGContext) {
        guard marksPastDays else { return }
        let today = Day.today()
        ctx.setStrokeColor(theme.pastX)
        ctx.setLineWidth(1.3)
        for i in 0..<row.numDays {
            let day = row.startDay.shifted(days: i)
            if day < today {
                let x = leftMargin + CGFloat(i) * dayWidth
                let s: CGFloat = 3.5
                ctx.move(to: CGPoint(x: x - s, y: row.baselineY - s))
                ctx.addLine(to: CGPoint(x: x + s, y: row.baselineY + s))
                ctx.move(to: CGPoint(x: x - s, y: row.baselineY + s))
                ctx.addLine(to: CGPoint(x: x + s, y: row.baselineY - s))
                ctx.strokePath()
            }
        }
    }

    private func drawArrowhead(
        at point: CGPoint, direction: CGFloat, color: CGColor, in ctx: CGContext
    ) {
        let size: CGFloat = 5
        ctx.setFillColor(color)
        ctx.move(to: CGPoint(x: point.x, y: point.y - size * 0.8))
        ctx.addLine(to: CGPoint(x: point.x + direction * size, y: point.y))
        ctx.addLine(to: CGPoint(x: point.x, y: point.y + size * 0.8))
        ctx.closePath()
        ctx.fillPath()
    }

    private func drawEvents(_ row: Row, in ctx: CGContext) {
        let y = row.baselineY
        let labelFont = Self.font("Helvetica-Bold", labelFontSize)
        let tentativeFont = Self.font("Helvetica-BoldOblique", labelFontSize)

        for p in layoutEvents(forRow: row.startDay, numDays: row.numDays) {
            let eventColor = color(for: p.event)
            // Tentative events draw hollow dots, dashed bars, italic labels
            let tentative = p.event.tentative
            var markerTop: CGFloat

            if p.isRange {
                let lineY = y + p.lineYOffset
                ctx.setLineWidth(4.5)
                ctx.setLineCap(.round)
                if tentative {
                    // Faint solid underlay so the dash gaps are tinted, not axis
                    ctx.setStrokeColor(eventColor.copy(alpha: 0.3)!)
                    ctx.move(to: CGPoint(x: p.startX, y: lineY))
                    ctx.addLine(to: CGPoint(x: p.endX, y: lineY))
                    ctx.strokePath()
                    // Round caps lengthen each dash by the line width: 7.5 on, 3.5 off
                    ctx.setLineDash(phase: 0, lengths: [3, 8])
                }
                ctx.setStrokeColor(eventColor)
                ctx.move(to: CGPoint(x: p.startX, y: lineY))
                ctx.addLine(to: CGPoint(x: p.endX, y: lineY))
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.setLineCap(.butt)

                if p.continuesLeft {
                    drawArrowhead(
                        at: CGPoint(x: p.startX, y: lineY), direction: -1,
                        color: eventColor, in: ctx)
                }
                if p.continuesRight {
                    drawArrowhead(
                        at: CGPoint(x: p.endX, y: lineY), direction: 1,
                        color: eventColor, in: ctx)
                }
                markerTop = p.lineYOffset + 4
            } else {
                ctx.setFillColor(eventColor)
                ctx.setStrokeColor(eventColor)
                // Inset the ring by half its width so it matches a dot's size
                let ring: CGFloat = 1.6
                ctx.setLineWidth(ring)
                let mode: CGPathDrawingMode = tentative ? .stroke : .fill
                if p.wedgeCount > 1 {
                    let r = dotRadius + 1
                    let extent = 360.0 / CGFloat(p.wedgeCount)
                    let startAngle = (90 + CGFloat(p.wedgeIndex) * extent) * .pi / 180
                    let endAngle = startAngle + extent * .pi / 180
                    let center = CGPoint(x: p.markerX, y: y)
                    ctx.move(to: center)
                    ctx.addArc(
                        center: center, radius: r, startAngle: startAngle,
                        endAngle: endAngle, clockwise: false)
                    ctx.closePath()
                    ctx.drawPath(using: mode)
                    markerTop = r + 2
                } else {
                    let dot = CGRect(
                        x: p.markerX - dotRadius, y: y - dotRadius,
                        width: dotRadius * 2, height: dotRadius * 2)
                    ctx.addEllipse(in: tentative ? dot.insetBy(dx: ring / 2, dy: ring / 2) : dot)
                    ctx.drawPath(using: mode)
                    markerTop = dotRadius + 2
                }
            }

            guard let labelX = p.labelX, let labelY = p.labelY else { continue }
            let labelYAbs = y + labelY

            // Leader line connecting a raised label back to its marker
            if labelY - 3 - markerTop > 10 {
                ctx.setStrokeColor(eventColor.copy(alpha: 0.4)!)
                ctx.setLineWidth(0.8)
                ctx.move(to: CGPoint(x: p.markerX, y: y + markerTop))
                ctx.addLine(to: CGPoint(x: p.markerX, y: labelYAbs - 3))
                ctx.strokePath()
            }

            // Tentative labels are dimmed (box included) as well as italic
            let labelColor = tentative ? eventColor.copy(alpha: theme.tentativeAlpha)! : eventColor
            Self.drawText(
                p.event.name, at: CGPoint(x: labelX, y: labelYAbs),
                font: tentative ? tentativeFont : labelFont, color: labelColor,
                align: .left, in: ctx)

            // Important events get a box around the label
            if p.event.important {
                let box = CGRect(
                    x: labelX - 4, y: labelYAbs - 3.5,
                    width: p.textWidth + 8, height: labelTextHeight + 1.5)
                ctx.setStrokeColor(labelColor)
                ctx.setLineWidth(1.2)
                ctx.addPath(
                    CGPath(
                        roundedRect: box, cornerWidth: 3.5, cornerHeight: 3.5,
                        transform: nil))
                ctx.strokePath()
            }

            if p.event.done {
                ctx.setStrokeColor(theme.done)
                ctx.setLineWidth(1.2)
                let strikeY = labelYAbs + labelTextHeight / 2 - 3
                ctx.move(to: CGPoint(x: labelX, y: strikeY))
                ctx.addLine(to: CGPoint(x: labelX + p.textWidth, y: strikeY))
                ctx.strokePath()
            }

            // Note: small gray text under the label, wrapped to multiple
            // lines and centered on the marker
            if !p.event.notes.isEmpty {
                let noteFont = Self.font("Helvetica", Self.noteFontSize)
                let lines = Self.wrappedNoteLines(
                    p.event.notes, font: noteFont,
                    maxWidth: Self.noteMaxWidth(
                        markerX: p.markerX, canvasWidth: canvasSize.width))
                // Important events have an outline box below the baseline;
                // drop the notes a touch so they clear it.
                let notePad: CGFloat = p.event.important ? 4 : 0
                for (i, line) in lines.enumerated() {
                    Self.drawText(
                        line,
                        at: CGPoint(
                            x: p.markerX,
                            y: labelYAbs - notePad
                                - CGFloat(i + 1) * Self.noteLineHeight),
                        font: noteFont, color: theme.subtitle,
                        align: .center, in: ctx)
                }
            }
        }
    }
}
