// In-binary test suite, run with `TimelineApp --self-test` (debug builds
// only). The command line tools don't ship XCTest or swift-testing, so
// tests live in the executable where they also get internal access.

#if DEBUG

import Foundation
import ImageIO
import TimelineCore
import TimelineUI

private var currentTest = ""
private var failureCount = 0
private var testCount = 0

private func expect(
    _ condition: Bool, _ message: String = "", line: UInt = #line
) {
    if !condition {
        failureCount += 1
        print("  FAIL line \(line) in \(currentTest) \(message)")
    }
}

private func test(_ name: String, _ body: () throws -> Void) {
    currentTest = name
    testCount += 1
    do {
        try body()
    } catch {
        failureCount += 1
        print("  FAIL \(name): \(error)")
    }
}

// MARK: - Helpers

private func day(_ string: String) -> Day {
    Day(string: string)!
}

private func point(_ name: String, _ start: String) -> TimelineEvent {
    TimelineEvent(name: name, start: day(start))
}

private func span(_ name: String, _ start: String, _ end: String) -> TimelineEvent {
    TimelineEvent(name: name, start: day(start), end: day(end))
}

private func makeConfig(
    start: String = "2026-06-08", end: String? = nil,
    events: [TimelineEvent] = []
) -> TimelineConfig {
    var config = TimelineConfig()
    config.timelineStart = day(start)
    config.timelineEnd = end.map { day($0) }
    config.events = events
    return config
}

private func placement(
    _ placements: [TimelineRenderer.Placement], _ name: String
) -> TimelineRenderer.Placement {
    placements.first { $0.event.name == name }!
}

// MARK: - Suite

enum SelfTests {
    static func run() -> Int32 {
        // Day
        test("dayArithmetic") {
            let d = day("2026-06-08")
            expect(d.shifted(days: 1) == day("2026-06-09"))
            expect(d.shifted(days: 30) == day("2026-07-08"))
            expect(d.days(until: day("2026-06-18")) == 10)
        }
        test("dayWeekend") {
            expect(day("2026-06-13").isWeekend)  // Saturday
            expect(day("2026-06-14").isWeekend)  // Sunday
            expect(!day("2026-06-10").isWeekend)  // Wednesday
        }
        test("dayParsing") {
            expect(Day(string: "2026-06-08") == Day(year: 2026, month: 6, day: 8))
            expect(Day(string: "2026-7-1") == Day(year: 2026, month: 7, day: 1))
            expect(Day(string: "not a date") == nil)
        }

        // US holidays
        test("usHolidayNames") {
            let holidays = USHolidays.holidays(forYear: 2026)
            expect(holidays[day("2026-11-26")] == "Thanksgiving Day")
            expect(holidays[day("2026-12-25")] == "Christmas Day")
            expect(holidays[day("2026-06-19")] == "Juneteenth National Independence Day")
        }
        test("observedHolidayGetsSameName") {
            // July 4, 2026 is a Saturday; July 3 is the observed day
            let holidays = USHolidays.holidays(forYear: 2026)
            expect(holidays[day("2026-07-03")] == "Independence Day")
            expect(holidays[day("2026-07-04")] == "Independence Day")
        }

        // YAML round trip
        test("yamlRoundTrip") {
            var config = makeConfig(
                start: "2026-06-08", end: "2026-07-20",
                events: [
                    point("Dot", "2026-06-18"),
                    span("Range", "2026-07-01", "2026-07-07"),
                ])
            config.title = "Round \"Trip\""
            config.daysPerRow = 14
            config.shadeWeekends = false
            config.shadeHolidays = false
            config.events[0].done = true
            config.events[0].important = true
            config.events[1].tentative = true
            config.events[0].notes = "bring the slides"
            config.events[1].colorHex = "#123456"
            config.customHolidays = [
                CustomHoliday(
                    name: "Retreat", start: day("2026-06-15"), end: day("2026-06-16"))
            ]
            config.customPalette = ["#D62828", "#003049"]

            let parsed = try ConfigYAML.parse(ConfigYAML.serialize(config))

            expect(parsed.title == config.title)
            expect(parsed.timelineStart == config.timelineStart)
            expect(parsed.timelineEnd == config.timelineEnd)
            expect(parsed.daysPerRow == 14)
            expect(parsed.shadeWeekends == false)
            expect(parsed.shadeHolidays == false)
            expect(parsed.customPalette == ["#D62828", "#003049"])
            expect(parsed.events.map(\.name) == ["Dot", "Range"])
            expect(parsed.events[0].done && parsed.events[0].important)
            expect(!parsed.events[0].tentative && parsed.events[1].tentative)
            expect(parsed.events[0].notes == "bring the slides")
            expect(parsed.events[1].colorHex == "#123456")
            expect(parsed.customHolidays.first?.name == "Retreat")
            expect(parsed.customHolidays.first?.end == day("2026-06-16"))
        }
        test("yamlNamedPaletteRoundTrip") {
            var config = makeConfig(events: [point("A", "2026-06-10")])
            config.paletteName = "jewel"
            let parsed = try ConfigYAML.parse(ConfigYAML.serialize(config))
            expect(parsed.paletteName == "jewel")
            expect(parsed.customPalette == nil)
        }

        // Renderer geometry
        test("defaultRowLength") {
            let renderer = TimelineRenderer(
                config: makeConfig(events: [point("A", "2026-06-10")]))
            expect(renderer.dayWidth == 30)
            expect(renderer.maxDaysPerRow == 22)
        }
        test("daysPerRowOverride") {
            var config = makeConfig(events: [point("A", "2026-06-10")])
            config.daysPerRow = 10
            let renderer = TimelineRenderer(config: config)
            expect(renderer.maxDaysPerRow == 10)
            expect(renderer.dayWidth == (792 - 108) / 10)
        }
        test("longTimelinePaginates") {
            let config = makeConfig(end: "2026-12-31", events: [point("A", "2026-06-10")])
            expect(TimelineRenderer(config: config, layout: .paged).pageCount > 1)
            let continuous = TimelineRenderer(config: config, layout: .continuous)
            expect(continuous.pageCount == 1)
            expect(continuous.canvasSize.height > TimelineRenderer.pageSize.height)
        }
        test("startDateInferredFromEarliestEvent") {
            var config = makeConfig(
                events: [point("B", "2025-12-01"), point("A", "2025-11-20")])
            config.timelineStart = nil
            let renderer = TimelineRenderer(config: config)
            expect(renderer.startDay == day("2025-11-20"))
            expect(renderer.endDay == day("2025-12-01"))
        }
        test("pastDayMarksOnlyWithExplicitBounds") {
            var config = makeConfig(events: [point("A", "2025-11-20")])
            expect(TimelineRenderer(config: config).marksPastDays)  // has start
            config.timelineStart = nil
            expect(!TimelineRenderer(config: config).marksPastDays)
            config.timelineEnd = day("2025-12-31")
            expect(TimelineRenderer(config: config).marksPastDays)
        }
        test("endDateInferredFromLatestEvent") {
            let config = makeConfig(
                events: [point("A", "2026-06-10"), span("B", "2026-06-12", "2026-07-02")])
            expect(TimelineRenderer(config: config).endDay == day("2026-07-02"))
        }

        // Row layout
        test("eventsOutsideRowExcluded") {
            let config = makeConfig(
                end: "2026-08-15",
                events: [point("In", "2026-06-10"), point("Out", "2026-08-10")])
            let renderer = TimelineRenderer(config: config)
            let placements = renderer.layoutEvents(forRow: day("2026-06-08"), numDays: 10)
            expect(placements.map(\.event.name) == ["In"])
        }
        test("wrappedEventLabelOnlyOnStartingRow") {
            let config = makeConfig(
                end: "2026-06-30", events: [span("Wrap", "2026-06-12", "2026-06-25")])
            let renderer = TimelineRenderer(config: config)
            let row1 = renderer.layoutEvents(forRow: day("2026-06-08"), numDays: 10)
            let row2 = renderer.layoutEvents(forRow: day("2026-06-18"), numDays: 10)
            expect(placement(row1, "Wrap").labelY != nil)
            expect(placement(row2, "Wrap").labelY == nil)
        }
        test("wrappedEventContinuationFlags") {
            let config = makeConfig(
                end: "2026-06-30", events: [span("Wrap", "2026-06-12", "2026-06-25")])
            let renderer = TimelineRenderer(config: config)
            let p1 = placement(
                renderer.layoutEvents(forRow: day("2026-06-08"), numDays: 10), "Wrap")
            let p2 = placement(
                renderer.layoutEvents(forRow: day("2026-06-18"), numDays: 10), "Wrap")
            expect(!p1.continuesLeft && p1.continuesRight)
            expect(p2.continuesLeft && !p2.continuesRight)
        }
        test("overlappingRangesStack") {
            let config = makeConfig(events: [
                span("A", "2026-06-09", "2026-06-12"),
                span("B", "2026-06-11", "2026-06-14"),
            ])
            let renderer = TimelineRenderer(config: config)
            let placements = renderer.layoutEvents(forRow: day("2026-06-08"), numDays: 10)
            expect(
                placement(placements, "B").lineYOffset
                    > placement(placements, "A").lineYOffset)
        }
        test("labelsAvoidRangeBars") {
            let config = makeConfig(events: [
                span("Low", "2026-06-09", "2026-06-16"),
                span("High", "2026-06-10", "2026-06-15"),
            ])
            let renderer = TimelineRenderer(config: config)
            let placements = renderer.layoutEvents(forRow: day("2026-06-08"), numDays: 10)
            let topBar = placements.map(\.lineYOffset).max()!
            for p in placements {
                expect(p.labelY! > topBar)
            }
        }
        test("labelsDoNotOverlapEachOther") {
            let config = makeConfig(events: [
                point("Event Alpha", "2026-06-10"),
                point("Event Bravo", "2026-06-11"),
                point("Event Charlie", "2026-06-12"),
            ])
            let renderer = TimelineRenderer(config: config)
            let placements = renderer.layoutEvents(forRow: day("2026-06-08"), numDays: 10)
            let boxes = placements.map {
                (x: $0.labelX!, y: $0.labelY!, w: $0.textWidth, h: renderer.labelTextHeight)
            }
            for (i, a) in boxes.enumerated() {
                for b in boxes[(i + 1)...] {
                    let overlaps = !(a.x + a.w < b.x || a.x > b.x + b.w
                        || a.y + a.h < b.y || a.y > b.y + b.h)
                    expect(!overlaps)
                }
            }
        }

        // Same-day wedges
        test("sameDayPointsSplitIntoHalfCircles") {
            let config = makeConfig(
                events: [point("A", "2026-06-10"), point("B", "2026-06-10")])
            let renderer = TimelineRenderer(config: config)
            let placements = renderer.layoutEvents(forRow: day("2026-06-08"), numDays: 10)
            expect(placements.allSatisfy { $0.wedgeCount == 2 })
            expect(Set(placements.map(\.wedgeIndex)) == [0, 1])
        }
        test("lonePointKeepsFullCircle") {
            let config = makeConfig(events: [point("A", "2026-06-10")])
            let renderer = TimelineRenderer(config: config)
            expect(
                renderer.layoutEvents(forRow: day("2026-06-08"), numDays: 10)[0]
                    .wedgeCount == 1)
        }
        test("sameDayPointAndRangeDoNotSplit") {
            let config = makeConfig(events: [
                point("Dot", "2026-06-10"), span("Bar", "2026-06-10", "2026-06-12"),
            ])
            let renderer = TimelineRenderer(config: config)
            let placements = renderer.layoutEvents(forRow: day("2026-06-08"), numDays: 10)
            expect(placement(placements, "Dot").wedgeCount == 1)
        }

        // Colors
        test("colorsAssignedInDateOrder") {
            let late = point("Late", "2026-06-20")
            let early = point("Early", "2026-06-09")
            let config = makeConfig(events: [late, early])
            let resolved = TimelineRenderer.resolvedColorHex(for: config)
            expect(resolved[early.id] == TimelineRenderer.palettes[0].colors[0])
            expect(resolved[late.id] == TimelineRenderer.palettes[0].colors[1])
        }
        test("adjacentEventsNeverShareColor") {
            let events = (0..<10).map { point("E\($0)", "2026-06-\(9 + $0)") }
            let config = makeConfig(events: events)
            let resolved = TimelineRenderer.resolvedColorHex(for: config)
            let sorted = config.events.sorted { $0.start < $1.start }
            for (a, b) in zip(sorted, sorted.dropFirst()) {
                expect(resolved[a.id] != resolved[b.id])
            }
        }
        test("explicitColorDoesNotShiftOthers") {
            let palette = TimelineRenderer.palettes[0].colors
            // Three events; the middle one gets a custom color. The other
            // two keep their absolute-position palette colors.
            let a = point("A", "2026-06-10")
            var b = point("B", "2026-06-11")
            let c = point("C", "2026-06-12")
            let withOverride = makeConfig(events: [a, b, c])  // b uncolored
            b.colorHex = "#123456"
            let after = makeConfig(events: [a, b, c])  // b colored

            let plain = TimelineRenderer.resolvedColorHex(for: withOverride)
            let overridden = TimelineRenderer.resolvedColorHex(for: after)
            expect(overridden[b.id] == "#123456")
            // A and C unchanged by B's override (positions 0 and 2)
            expect(plain[a.id] == palette[0] && overridden[a.id] == palette[0])
            expect(plain[c.id] == palette[2] && overridden[c.id] == palette[2])
        }
        test("customPaletteOverridesNamed") {
            var config = makeConfig(events: [point("A", "2026-06-10")])
            config.paletteName = "jewel"
            config.customPalette = ["#111111", "#222222"]
            expect(
                TimelineRenderer.effectivePalette(for: config) == ["#111111", "#222222"])
            config.customPalette = nil
            expect(
                TimelineRenderer.effectivePalette(for: config)
                    == TimelineRenderer.palette(named: "jewel"))
        }

        // Shading
        test("shadingChecksRespectOptions") {
            var config = makeConfig(events: [point("A", "2026-06-10")])
            config.shadeWeekends = false
            config.shadeHolidays = true
            let renderer = TimelineRenderer(config: config)
            expect(!renderer.shouldShade(day("2026-06-13")))  // Saturday
            expect(renderer.shouldShade(day("2026-06-19")))  // Juneteenth

            config.shadeWeekends = true
            config.shadeHolidays = false
            let renderer2 = TimelineRenderer(config: config)
            expect(renderer2.shouldShade(day("2026-06-13")))
            expect(!renderer2.shouldShade(day("2026-06-19")))
        }
        test("customHolidayDetected") {
            var config = makeConfig(events: [point("A", "2026-06-10")])
            config.customHolidays = [
                CustomHoliday(
                    name: "Retreat", start: day("2026-06-15"), end: day("2026-06-17"))
            ]
            let renderer = TimelineRenderer(config: config)
            expect(renderer.isHoliday(day("2026-06-16")))
            expect(renderer.holidayName(day("2026-06-16")) == "Retreat")
            expect(!renderer.isHoliday(day("2026-06-18")))
        }

        // Hit testing
        test("hitTestFindsDotBarAndLabel") {
            let dot = point("Dot", "2026-06-10")
            let bar = span("Bar", "2026-06-13", "2026-06-16")
            let config = makeConfig(end: "2026-06-22", events: [dot, bar])
            let renderer = TimelineRenderer(config: config, layout: .continuous)
            let row = renderer.rows[0]

            // Dot marker: 2 days from row start
            let dotX = renderer.leftMargin + 2 * renderer.dayWidth
            expect(renderer.eventID(at: CGPoint(x: dotX, y: row.baselineY)) == dot.id)

            // Bar: above the baseline at its stack offset, mid-span
            let barX = renderer.leftMargin + 6.5 * renderer.dayWidth
            expect(
                renderer.eventID(
                    at: CGPoint(x: barX, y: row.baselineY + renderer.rangeBaseOffset))
                    == bar.id)

            // Label of the dot
            let placements = renderer.layoutEvents(
                forRow: row.startDay, numDays: row.numDays)
            let dotPlacement = placements.first { $0.event.id == dot.id }!
            expect(
                renderer.eventID(
                    at: CGPoint(
                        x: dotPlacement.labelX! + 2,
                        y: row.baselineY + dotPlacement.labelY! + 2)) == dot.id)

            // Empty space misses
            expect(
                renderer.eventID(
                    at: CGPoint(x: renderer.leftMargin + 11 * renderer.dayWidth,
                                y: row.baselineY)) == nil)
        }

        // Event shifting (canvas drag)
        test("shiftEventMovesPreservingDuration") {
            let bar = span("Bar", "2026-06-10", "2026-06-12")
            let config = makeConfig(end: "2026-06-22", events: [bar])
            let moved = config.shiftingEvent(id: bar.id, part: .whole, by: 3)
            expect(moved.events[0].start == day("2026-06-13"))
            expect(moved.events[0].end == day("2026-06-15"))
        }
        test("shiftEventResizesEnds") {
            let bar = span("Bar", "2026-06-10", "2026-06-12")
            let config = makeConfig(end: "2026-06-22", events: [bar])

            let longer = config.shiftingEvent(id: bar.id, part: .end, by: 4)
            expect(longer.events[0].start == day("2026-06-10"))
            expect(longer.events[0].end == day("2026-06-16"))

            let trimmed = config.shiftingEvent(id: bar.id, part: .start, by: 1)
            expect(trimmed.events[0].start == day("2026-06-11"))
            expect(trimmed.events[0].end == day("2026-06-12"))

            // End can't cross start; start can't cross end
            let collapsed = config.shiftingEvent(id: bar.id, part: .end, by: -10)
            expect(collapsed.events[0].end == day("2026-06-10"))
            let pinched = config.shiftingEvent(id: bar.id, part: .start, by: 10)
            expect(pinched.events[0].start == day("2026-06-12"))
        }
        test("shiftEventClampsToBounds") {
            let dot = point("Dot", "2026-06-10")
            let config = makeConfig(end: "2026-06-22", events: [dot])
            let early = config.shiftingEvent(id: dot.id, part: .whole, by: -10)
            expect(early.events[0].start == day("2026-06-08"))
            let late = config.shiftingEvent(id: dot.id, part: .whole, by: 30)
            expect(late.events[0].start == day("2026-06-22"))
        }
        test("dayAtPointMapsAcrossRows") {
            // 30 days -> two rows of 22 and 8
            let config = makeConfig(end: "2026-07-07", events: [point("A", "2026-06-10")])
            let renderer = TimelineRenderer(config: config, layout: .continuous)
            expect(renderer.rows.count == 2)
            let row1 = renderer.rows[0]
            let row2 = renderer.rows[1]

            // Third tick of row 1
            expect(
                renderer.day(
                    at: CGPoint(
                        x: renderer.leftMargin + 2 * renderer.dayWidth,
                        y: row1.baselineY + 5)) == day("2026-06-10"))
            // Second tick of row 2 (vertically nearest to row 2)
            expect(
                renderer.day(
                    at: CGPoint(
                        x: renderer.leftMargin + renderer.dayWidth,
                        y: row2.baselineY - 5)) == day("2026-07-01"))
            // Clamps beyond the short row's end
            expect(
                renderer.day(
                    at: CGPoint(x: 5000, y: row2.baselineY)) == day("2026-07-07"))
        }
        test("dayColumnForClickToAdd") {
            // 30 days -> two rows of 22 and 8
            let config = makeConfig(end: "2026-07-07", events: [point("A", "2026-06-10")])
            let renderer = TimelineRenderer(config: config, layout: .continuous)
            let row1 = renderer.rows[0]
            let row2 = renderer.rows[1]
            let x2 = renderer.leftMargin + 2 * renderer.dayWidth
            // Date labels below row 1's axis and its label area above
            expect(renderer.dayColumn(at: CGPoint(x: x2, y: row1.baselineY - 20))
                == day("2026-06-10"))
            expect(renderer.dayColumn(at: CGPoint(x: x2, y: row1.baselineY + 30))
                == day("2026-06-10"))
            // Just under row 1's band is row 2's label area
            expect(
                renderer.dayColumn(
                    at: CGPoint(x: x2, y: row1.baselineY - renderer.rowDepthBelow - 1))
                    == day("2026-07-02"))
            // Past the short row's end, the title, and the bottom margin
            expect(renderer.dayColumn(at: CGPoint(x: 5000, y: row2.baselineY)) == nil)
            expect(renderer.dayColumn(at: CGPoint(x: x2, y: renderer.canvasSize.height)) == nil)
            expect(renderer.dayColumn(at: CGPoint(x: x2, y: 1)) == nil)
        }
        test("fullRowWidthMatchesAFullTimeline") {
            // 10 days fit one row: narrow canvas, full-row width for zoom
            let short = TimelineRenderer(
                config: makeConfig(end: "2026-06-17", events: []), layout: .continuous)
            let full = TimelineRenderer(
                config: makeConfig(end: "2026-07-07", events: []), layout: .continuous)
            expect(short.canvasSize.width < full.canvasSize.width)
            expect(short.fullRowWidth == full.canvasSize.width)
            expect(full.fullRowWidth == full.canvasSize.width)
            // Same with an explicit days_per_row
            var config = makeConfig(end: "2026-06-10", events: [])
            config.daysPerRow = 7
            let week = TimelineRenderer(config: config, layout: .continuous)
            config.timelineEnd = Day(string: "2026-07-07")
            expect(week.fullRowWidth
                == TimelineRenderer(config: config, layout: .continuous).canvasSize.width)
        }
        test("eventSearchMatchesNameAndNotes") {
            var a = point("Dentist", "2026-06-10")
            a.notes = "bring forms"
            let b = point("Lunch", "2026-06-11")
            expect(TimelineEvent.matching("dent", in: [a, b]).map(\.name) == ["Dentist"])
            expect(TimelineEvent.matching("FORMS", in: [a, b]).map(\.name) == ["Dentist"])
            expect(TimelineEvent.matching("  ", in: [a, b]).isEmpty)
        }
        test("newTimelineIsThreeWeeksFromTodayInOneRow") {
            let starter = TimelineConfig.starter()
            expect(starter.timelineStart == .today())
            expect(starter.timelineStart.map { $0.days(until: starter.timelineEnd!) } == 20)
            let rows = TimelineRenderer(config: starter, layout: .continuous).rows
            expect(rows.count == 1 && rows[0].numDays == 21)
        }
        test("rowDaysNarrowsRowsOnlyWhenFewer") {
            let config = makeConfig(end: "2026-07-07", events: [point("Dentist", "2026-06-10")])
            let normal = TimelineRenderer(config: config, layout: .continuous)
            let phone = TimelineRenderer(config: config, layout: .continuous, rowDays: 9)
            expect(phone.rows.allSatisfy { $0.numDays <= 9 } && phone.rows.count > normal.rows.count)
            expect(phone.dayWidth == 30 && phone.fullRowWidth == 54 + 8 * 30 + 54)
            let wide = TimelineRenderer(config: config, layout: .continuous, rowDays: 99)
            expect(wide.rows.count == normal.rows.count && wide.dayWidth == normal.dayWidth)
        }
        test("spokenDetailsListDatesFlagsAndNotes") {
            var trip = span("Trip", "2026-06-25", "2026-07-03")
            trip.important = true
            trip.notes = "pack light"
            let parts = trip.spokenDetails.components(separatedBy: ", ")
            expect(parts.count == 3 && parts[0].contains(" to "))
            expect(parts.dropFirst() == ["important", "pack light"])
            expect(!point("Dentist", "2026-06-10").spokenDetails.contains(","))
        }
        test("pickUpShapesCoverTheGrabbedPart") {
            let bar = span("Trip", "2026-06-25", "2026-07-03")  // spans two rows
            let dot = point("Dentist", "2026-06-10")
            let config = makeConfig(end: "2026-07-07", events: [bar, dot])
            let r = TimelineRenderer(config: config, layout: .continuous)
            let dotShapes = r.pickUpShapes(for: dot.id, part: .whole)
            let marker = r.eventLayouts().first { $0.id == dot.id }!.marker
            expect(dotShapes.count == 1 && dotShapes[0].contains(marker))
            expect(r.pickUpShapes(for: bar.id, part: .whole).count == 2)  // a segment per row
            let start = r.pickUpShapes(for: bar.id, part: .start)
            let end = r.pickUpShapes(for: bar.id, part: .end)
            expect(start.count == 1 && end.count == 1)
            expect(start[0].minY > end[0].minY)  // first row is higher (bottom-left origin)
            expect(start[0].width == 14 && end[0].width == 14)
        }
        test("eventLayoutsCoverMarkersInTimeOrder") {
            let bar = span("Trip", "2026-06-25", "2026-07-03")  // spans two rows
            let dot = point("Dentist", "2026-06-10")
            let unnamed = point("", "2026-06-12")
            let config = makeConfig(end: "2026-07-07", events: [bar, dot, unnamed])
            let layouts = TimelineRenderer(config: config, layout: .continuous).eventLayouts()
            expect(layouts.map(\.id) == [dot.id, bar.id])  // unnamed isn't drawn
            for layout in layouts {
                expect(layout.frame.insetBy(dx: -1, dy: -1).contains(layout.marker))
                expect(layout.frame.height > 14)  // marker plus label
            }
        }
        test("editorAnchorAtMarkerAndForUnnamed") {
            let named = point("A", "2026-06-10")
            let unnamed = point("", "2026-07-02")  // not drawn, not laid out
            let config = makeConfig(end: "2026-07-07", events: [named, unnamed])
            let renderer = TimelineRenderer(config: config, layout: .continuous)
            let x2 = renderer.leftMargin + 2 * renderer.dayWidth
            // Named: at its dot, from the axis up past the label
            let a = renderer.editorAnchor(for: named.id)
            expect(a?.minX == x2 && a?.minY == renderer.rows[0].baselineY)
            expect((a?.height ?? 0) > renderer.eventBaseOffset)
            // Unnamed: its day on row 2, up to the lowest label slot
            let b = renderer.editorAnchor(for: unnamed.id)
            expect(b?.minX == x2 && b?.minY == renderer.rows[1].baselineY)
            expect(renderer.editorAnchor(for: UUID()) == nil)
        }
        test("hitTestFindsBarEnds") {
            let bar = span("Bar", "2026-06-13", "2026-06-16")
            let config = makeConfig(end: "2026-06-22", events: [bar])
            let renderer = TimelineRenderer(config: config, layout: .continuous)
            let row = renderer.rows[0]
            let y = row.baselineY + renderer.rangeBaseOffset
            let startX = renderer.leftMargin + 5 * renderer.dayWidth
            let endX = renderer.leftMargin + 8 * renderer.dayWidth
            expect(renderer.eventHit(at: CGPoint(x: startX, y: y))?.part == .start)
            expect(renderer.eventHit(at: CGPoint(x: endX, y: y))?.part == .end)
            expect(
                renderer.eventHit(at: CGPoint(x: (startX + endX) / 2, y: y))?.part
                    == .whole)
        }

        // Event delete / duplicate (the data path behind the editor rows;
        // the original delete bug was SwiftUI view diffing, not reachable
        // headlessly, but the mutation semantics are locked down here)
        test("removingEventByID") {
            let a = point("A", "2026-06-10")
            let b = point("B", "2026-06-12")
            let config = makeConfig(events: [a, b])
            expect(config.removingEvent(id: a.id).events.map(\.name) == ["B"])
            // removing a missing id is a no-op
            expect(config.removingEvent(id: UUID()).events.count == 2)
        }
        test("duplicatingEventInsertsChronologicallyWithNewID") {
            let a = span("Trip", "2026-06-15", "2026-06-18")
            let later = point("Later", "2026-06-20")
            let config = makeConfig(events: [a, later])
            let result = config.duplicatingEvent(id: a.id)
            expect(result != nil)
            let after = result!.config
            expect(after.events.count == 3)
            expect(result!.newID != a.id)
            // duplicate keeps content and lands next to the original (index 1)
            let dup = after.events.first { $0.id == result!.newID }!
            expect(dup.name == "Trip" && dup.start == a.start && dup.end == a.end)
            expect(after.events.map(\.name) == ["Trip", "Trip", "Later"])
            // duplicating a missing id returns nil
            expect(config.duplicatingEvent(id: UUID()) == nil)
        }

        // MCP server
        test("mcpInitializeAndToolsList") {
            let initResponse = MCPServer.handle([
                "jsonrpc": "2.0", "id": 1, "method": "initialize",
                "params": ["protocolVersion": "2024-11-05"],
            ])
            let initResult = initResponse?["result"] as? [String: Any]
            expect(initResult?["protocolVersion"] as? String == "2024-11-05")

            let listResponse = MCPServer.handle([
                "jsonrpc": "2.0", "id": 2, "method": "tools/list",
            ])
            let tools =
                (listResponse?["result"] as? [String: Any])?["tools"]
                as? [[String: Any]]
            expect((tools?.count ?? 0) == 8)

            // Notifications get no response
            expect(
                MCPServer.handle([
                    "jsonrpc": "2.0", "method": "notifications/initialized",
                ]) == nil)
        }
        test("mcpCreateAddUpdateRenderFlow") {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("mcp-test-\(UUID().uuidString)")
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("t.timeline").path

            _ = try MCPServer.callTool(
                "create_timeline",
                ["path": file, "title": "MCP", "timeline_start": "2026-06-08"])
            _ = try MCPServer.callTool(
                "add_events",
                [
                    "path": file,
                    "events": [
                        ["name": "Dot", "start": "2026-06-15"],
                        ["name": "Bar", "start": "2026-06-10", "end": "2026-06-12"],
                    ],
                ])
            _ = try MCPServer.callTool(
                "update_event",
                [
                    "path": file, "name": "Dot", "important": true, "tentative": true,
                    "start": "2026-06-16",
                ])

            let parsed = try ConfigYAML.parse(
                try String(contentsOfFile: file, encoding: .utf8))
            expect(parsed.title == "MCP")
            expect(parsed.events.map(\.name) == ["Bar", "Dot"])  // sorted
            expect(parsed.events[1].important && parsed.events[1].tentative)
            expect(parsed.events[1].start == day("2026-06-16"))

            _ = try MCPServer.callTool("remove_event", ["path": file, "name": "Bar"])
            let afterRemove = try ConfigYAML.parse(
                try String(contentsOfFile: file, encoding: .utf8))
            expect(afterRemove.events.count == 1)

            // Render returns inline image content
            let pngPath = dir.appendingPathComponent("out.png").path
            let render = try MCPServer.callTool(
                "render_timeline", ["path": file, "output_path": pngPath])
            let contents = render["content"] as? [[String: Any]]
            expect(contents?.contains { $0["type"] as? String == "image" } == true)
            expect(FileManager.default.fileExists(atPath: pngPath))

            // PDF render works too
            let pdfPath = dir.appendingPathComponent("out.pdf").path
            _ = try MCPServer.callTool(
                "render_timeline", ["path": file, "output_path": pdfPath])
            let pdfData = FileManager.default.contents(atPath: pdfPath)
            expect(pdfData?.prefix(4) == Data("%PDF".utf8))

            // Duplicate create fails
            do {
                _ = try MCPServer.callTool("create_timeline", ["path": file])
                expect(false, "expected duplicate create to throw")
            } catch {}
        }

        // Natural-language event parser
        test("parserMonthNameSingleAndRange") {
            let ref = day("2026-06-01")
            let single = EventParser.parse("Submit paper July 18", relativeTo: ref)
            expect(single?.name == "Submit paper")
            expect(single?.start == day("2026-07-18"))
            expect(single?.end == nil)

            let range = EventParser.parse("Trip to Boston Jul 1-7", relativeTo: ref)
            expect(range?.name == "Trip to Boston")
            expect(range?.start == day("2026-07-01"))
            expect(range?.end == day("2026-07-07"))

            let cross = EventParser.parse("Cottage Jul 30 to Aug 3", relativeTo: ref)
            expect(cross?.start == day("2026-07-30"))
            expect(cross?.end == day("2026-08-03"))
        }
        test("parserNumericDates") {
            let ref = day("2026-06-01")
            let single = EventParser.parse("Dentist 7/15", relativeTo: ref)
            expect(single?.name == "Dentist")
            expect(single?.start == day("2026-07-15"))

            let withYear = EventParser.parse("Launch 1/5/2027", relativeTo: ref)
            expect(withYear?.start == day("2027-01-05"))

            let range = EventParser.parse("Camping 7/1-7/4", relativeTo: ref)
            expect(range?.start == day("2026-07-01"))
            expect(range?.end == day("2026-07-04"))
        }
        test("parserRelativeDates") {
            // 2026-06-10 is a Wednesday (weekday 2)
            let wed = day("2026-06-10")
            expect(EventParser.parse("Lunch today", relativeTo: wed)?.start == wed)
            expect(
                EventParser.parse("Call tomorrow", relativeTo: wed)?.start
                    == day("2026-06-11"))
            // next Friday from Wed = 2 days out, "next" skips a week
            expect(
                EventParser.parse("Review Friday", relativeTo: wed)?.start
                    == day("2026-06-12"))
            expect(
                EventParser.parse("Review next Friday", relativeTo: wed)?.start
                    == day("2026-06-19"))
        }
        test("parserNoDateDefaultsToToday") {
            let ref = day("2026-06-01")
            let event = EventParser.parse("Some idea", relativeTo: ref)
            expect(event?.name == "Some idea")
            expect(event?.start == ref)
            expect(event?.end == nil)
        }
        test("intelligenceReplyParsing") {
            // The Apple Intelligence path returns a TITLE/START/END reply;
            // this parses it (the model call itself isn't unit-testable).
            let single = EventIntelligence.parseReply(
                "TITLE: Dentist\nSTART: 2026-07-15\nEND: NONE", original: "x")
            expect(single?.name == "Dentist")
            expect(single?.start == day("2026-07-15"))
            expect(single?.end == nil)

            let range = EventIntelligence.parseReply(
                "TITLE: Trip\nSTART: 2026-07-01\nEND: 2026-07-07", original: "x")
            expect(range?.end == day("2026-07-07"))

            // Garbage / missing start → nil so the caller falls back
            expect(EventIntelligence.parseReply("nope", original: "x") == nil)
            // End before start is dropped
            let bad = EventIntelligence.parseReply(
                "TITLE: A\nSTART: 2026-07-10\nEND: 2026-07-01", original: "x")
            expect(bad?.end == nil)
        }
        test("parserListAndBullets") {
            let ref = day("2026-06-01")
            let list = """
                - Kickoff Jun 9
                * Design Jun 10-14
                Launch 6/20
                """
            let events = EventParser.parseList(list, relativeTo: ref)
            expect(events.count == 3)
            expect(events[0].name == "Kickoff")
            expect(events[0].start == day("2026-06-09"))
            expect(events[1].name == "Design")
            expect(events[1].end == day("2026-06-14"))
            expect(events[2].start == day("2026-06-20"))
        }

        test("parseICSAllDayRangeWithCRLF") {
            // Real calendar apps (Fantastical) drop CRLF .ics. In Swift
            // "\r\n" is one Character, so splitting on "\r"/"\n" individually
            // would leave it unparsed — guard that regression.
            let ics =
                "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\n"
                + "DTSTART;VALUE=DATE:20260701\r\nDTEND;VALUE=DATE:20260708\r\n"
                + "SUMMARY:Zach and Blair visiting\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
            let parsed = EventParser.parseICSEvents(ics)
            expect(parsed.count == 1)
            expect(parsed.first?.name == "Zach and Blair visiting")
            expect(parsed.first?.start == day("2026-07-01"))
            // All-day DTEND is exclusive, so Jul 8 → inclusive Jul 7.
            expect(parsed.first?.end == day("2026-07-07"))
        }

        test("parseICSReadsEveryEventNotAlarmsOrTimezones") {
            let ics = """
                BEGIN:VCALENDAR
                BEGIN:VTIMEZONE
                BEGIN:STANDARD
                DTSTART:19701101T020000
                END:STANDARD
                END:VTIMEZONE
                BEGIN:VEVENT
                DTSTART;TZID=America/Denver:20260301T090000
                DTEND;TZID=America/Denver:20260301T100000
                SUMMARY:Standup
                DESCRIPTION:Room 4
                BEGIN:VALARM
                DESCRIPTION:Reminder
                END:VALARM
                PRIORITY:9
                END:VEVENT
                BEGIN:VEVENT
                DTSTART;VALUE=DATE:20260310
                DTEND;VALUE=DATE:20260313
                SUMMARY:Offsite
                STATUS:TENTATIVE
                PRIORITY:1
                END:VEVENT
                END:VCALENDAR
                """
            let events = EventParser.parseICSEvents(ics)
            expect(events.map(\.name) == ["Standup", "Offsite"])
            expect(events[0].start == day("2026-03-01") && events[0].end == nil)
            expect(events[0].notes == "Room 4")  // not the alarm's
            expect(!events[0].important && !events[0].tentative)  // 9 is low
            expect(events[1].end == day("2026-03-12"))
            expect(events[1].important && events[1].tentative)
        }

        test("icsExportMapsEventsToAllDayVEvents") {
            var config = TimelineConfig()
            config.title = "Q1, plans"
            config.events = [
                TimelineEvent(name: "Kickoff", start: day("2026-03-02"), done: true),
                TimelineEvent(
                    name: "Sprint", start: day("2026-03-03"), end: day("2026-03-06"),
                    important: true, tentative: true, notes: "APIs; auth, docs\nand tests"),
                TimelineEvent(name: "", start: day("2026-03-04")),
            ]
            let ics = String(decoding: Exporter.icsData(for: config), as: UTF8.self)
            let lines = ics.components(separatedBy: "\r\n")
            expect(lines.first == "BEGIN:VCALENDAR" && lines.last == "")
            expect(lines.contains("X-WR-CALNAME:Q1\\, plans"))
            expect(lines.filter { $0 == "BEGIN:VEVENT" }.count == 2)  // unnamed skipped
            // Single day: DTEND is the next day (exclusive)
            expect(lines.contains("DTSTART;VALUE=DATE:20260302"))
            expect(lines.contains("DTEND;VALUE=DATE:20260303"))
            // Range Mar 3–6 → DTEND Mar 7
            expect(lines.contains("DTEND;VALUE=DATE:20260307"))
            expect(lines.contains("DESCRIPTION:APIs\\; auth\\, docs\\nand tests"))
            expect(lines.contains("STATUS:TENTATIVE") && lines.contains("PRIORITY:1"))
            expect(lines.contains { $0.hasPrefix("DTSTAMP:") && $0.hasSuffix("Z") && $0.count == 24 })
        }

        test("icsExportFoldsLongLinesAndRoundTrips") {
            var config = TimelineConfig()
            let long = String(repeating: "Très long événement ", count: 8)
                .trimmingCharacters(in: .whitespaces)
            config.events = [
                TimelineEvent(name: long, start: day("2026-05-01"), end: day("2026-05-03"),
                              tentative: true, notes: "Bring snacks, maps"),
                TimelineEvent(name: "Review", start: day("2026-05-10"), important: true),
            ]
            let ics = String(decoding: Exporter.icsData(for: config), as: UTF8.self)
            let lines = ics.components(separatedBy: "\r\n")
            expect(lines.allSatisfy { $0.utf8.count <= 75 })
            expect(lines.contains { $0.hasPrefix(" ") })
            let back = EventParser.parseICSEvents(ics)
            expect(back.count == 2)
            expect(back[0].name == long)
            expect(back[0].start == day("2026-05-01") && back[0].end == day("2026-05-03"))
            expect(back[0].tentative && back[0].notes == "Bring snacks, maps")
            expect(back[1].end == nil && back[1].important)
        }

        test("icsUIDsStableAcrossOpensAndDistinctForRepeats") {
            func uids(_ config: TimelineConfig) -> [String] {
                String(decoding: Exporter.icsData(for: config), as: UTF8.self)
                    .components(separatedBy: "\r\n").filter { $0.hasPrefix("UID:") }
            }
            var config = TimelineConfig()
            config.title = "Trip"
            config.events = [
                TimelineEvent(name: "Hike", start: day("2026-06-01")),
                TimelineEvent(name: "Hike", start: day("2026-06-03")),
            ]
            var reopened = config  // a fresh open: new event IDs, moved date
            reopened.events = config.events.map {
                TimelineEvent(name: $0.name, start: $0.start.shifted(days: 1))
            }
            expect(uids(config) == uids(reopened))
            expect(Set(uids(config)).count == 2)
        }

        test("addingEventsStretchesBoundsAndSorts") {
            var config = TimelineConfig()
            config.timelineStart = day("2026-04-10")
            config.timelineEnd = day("2026-04-20")
            config.events = [TimelineEvent(name: "Mid", start: day("2026-04-15"))]
            let added = config.adding([
                TimelineEvent(name: "Late", start: day("2026-04-25"), end: day("2026-04-27")),
                TimelineEvent(name: "Early", start: day("2026-04-05")),
            ])
            expect(added.events.map(\.name) == ["Early", "Mid", "Late"])
            expect(added.timelineStart == day("2026-04-05"))
            expect(added.timelineEnd == day("2026-04-27"))
        }

        test("parserRangeYearOnRight") {
            let ref = day("2026-11-06")
            let range = EventParser.parse("Break Nov 20 - Dec 30, 2025", relativeTo: ref)
            expect(range?.start == day("2025-11-20"))
            expect(range?.end == day("2025-12-30"))
            let wrap = EventParser.parse("Trip Dec 28 - Jan 3, 2027", relativeTo: ref)
            expect(wrap?.start == day("2026-12-28"))
            expect(wrap?.end == day("2027-01-03"))
            // No year anywhere: unchanged (current year)
            let plain = EventParser.parse("Camp Jul 1-7", relativeTo: ref)
            expect(plain?.start == day("2026-07-01"))
            expect(plain?.end == day("2026-07-07"))
        }
        test("parserDropsEmptiedBrackets") {
            let ref = day("2026-11-06")
            expect(EventParser.parse("CVPR (Nov 16)", relativeTo: ref)?.name == "CVPR")
            expect(EventParser.parse("Retreat [Jun 3]", relativeTo: ref)?.name == "Retreat")
        }
        test("parserDated") {
            let ref = day("2026-11-06")
            expect(EventParser.parseDated("CSI comms", relativeTo: ref) == nil)
            expect(EventParser.parse("CSI comms", relativeTo: ref)?.start == ref)
        }

        // Image import
        test("imageReplyParsing") {
            let today = day("2026-11-06")  // a Friday
            let reply = """
                Summer Salad Social | 06-09 | NONE | Tuesday | 7 PM, Finlayson's Backyard
                Conference | 2027-01-27 | 01-29 | NONE | NONE
                Winter break | 12-20 | 01-05 | NONE | NONE
                1. RF-LSK to MobiSys | 11-27 | NONE | NONE | NONE
                Sale | 2026-11-07 | NONE | Sat | NONE
                Here are the events I found:
                No date | soon | NONE | NONE | NONE
                """
            let events = ImageImport.parseReply(reply, today: today)
            expect(events.count == 5, "\(events.count)")
            guard events.count == 5 else { return }
            // Yearless → next occurrence; printed Tuesday, but 2027-06-09
            // is a Wednesday
            expect(events[0].start == day("2027-06-09"))
            expect(events[0].notes == "7 PM, Finlayson's Backyard")
            expect(events[0].mismatchedWeekday == "Tuesday")
            // Explicit year kept; yearless end takes the start's year
            expect(events[1].start == day("2027-01-27"))
            expect(events[1].end == day("2027-01-29"))
            expect(events[1].notes == "")
            // End rolls into the next year
            expect(events[2].start == day("2026-12-20"))
            expect(events[2].end == day("2027-01-05"))
            // List marker dropped
            expect(events[3].name == "RF-LSK to MobiSys")
            // Matching weekday isn't flagged
            expect(events[4].printedWeekday == "Saturday")
            expect(events[4].mismatchedWeekday == nil)
            expect(ImageImport.parseReply("NONE", today: today).isEmpty)
        }
        test("imageBasicFallback") {
            // OCR text from the bake-off images
            let ocr = """
                PAPERS
                O. POLAR SCOPE → CUPR (NOV 16)
                3. TRUCK SENSORS → DCOSS - 1OT (JAN 27)
                CSI COMMS
                Tuesday, June 9th
                """
            let events = ImageImport.basicCandidates(ocr: ocr, today: day("2026-11-06"))
            expect(events.count == 3, "\(events.count)")
            guard events.count == 3 else { return }
            expect(events[0].name == "O. POLAR SCOPE → CUPR", events[0].name)
            expect(events[0].start == day("2026-11-16"))
            // Past yearless dates roll forward
            expect(events[1].name == "TRUCK SENSORS → DCOSS - 1OT", events[1].name)
            expect(events[1].start == day("2027-01-27"))
            // The weekday is checked, not parsed as "next Tuesday"
            expect(events[2].start == day("2027-06-09"))
            expect(events[2].mismatchedWeekday == "Tuesday")
        }
        test("imageImportReview") {
            var config = makeConfig(start: "2026-11-01", end: "2026-12-31", events: [
                point("Kickoff", "2026-11-10"),
            ])
            let dup = ImportCandidate(name: " kickoff", start: day("2026-11-10"))
            let early = ImportCandidate(
                name: "Prep", start: day("2026-10-20"), end: day("2026-10-22"),
                notes: "Room 4")
            let late = ImportCandidate(name: "Launch", start: day("2027-01-15"))
            let unnamed = ImportCandidate(name: " ", start: day("2026-11-20"))
            expect(ImageImport.isDuplicate(dup, in: config.events))
            expect(!ImageImport.isDuplicate(late, in: config.events))
            expect(!ImageImport.isOutOfRange(dup, in: config))
            expect(ImageImport.isOutOfRange(early, in: config))
            expect(ImageImport.isOutOfRange(late, in: config))

            config = ImageImport.adding([late, unnamed, early], to: config)
            // Unnamed skipped; sorted; bounds stretched to fit
            expect(config.events.map(\.name) == ["Prep", "Kickoff", "Launch"])
            expect(config.events[0].notes == "Room 4")
            expect(config.events[0].end == day("2026-10-22"))
            expect(config.timelineStart == day("2026-10-20"))
            expect(config.timelineEnd == day("2027-01-15"))
            // Open-ended timelines have no range to stretch
            let open = ImageImport.adding([late], to: TimelineConfig())
            expect(open.timelineStart == nil && open.timelineEnd == nil)
        }

        // Exports
        test("pdfExportProducesValidData") {
            let config = makeConfig(
                end: "2026-07-20",
                events: [point("A", "2026-06-18"), span("B", "2026-07-01", "2026-07-07")])
            let data = try Exporter.pdfData(for: config)
            expect(data.count > 0)
            expect(data.prefix(4) == Data("%PDF".utf8))
        }
        test("pngExportSizeAndDPI") {
            let config = makeConfig(end: "2026-07-07", events: [point("A", "2026-06-18")])
            let data = try Exporter.pngData(for: config, scale: 2)
            let size = TimelineRenderer(config: config, layout: .continuous).canvasSize
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                    as? [CFString: Any]
            else { return expect(false) }
            expect(props[kCGImagePropertyPixelWidth] as? Int == Int(size.width * 2))
            expect(props[kCGImagePropertyDPIWidth] as? Double == 144)
        }

        if failureCount == 0 {
            print("All \(testCount) tests passed")
            return 0
        }
        print("\(failureCount) failure(s) across \(testCount) tests")
        return 1
    }
}

#endif
