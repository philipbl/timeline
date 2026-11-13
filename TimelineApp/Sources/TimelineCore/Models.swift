import Foundation

/// A calendar day, free of time zones — the class of bug we do not want.
package struct Day: Hashable, Comparable, CustomStringConvertible {
    package var year: Int
    package var month: Int
    package var day: Int

    package static let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()

    package init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Interpret a Date in the given calendar (defaults to the user's).
    package init(date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    /// Parse "2026-06-08" or "2026-6-8".
    package init?(string: String) {
        let parts = string.trimmingCharacters(in: .whitespaces).split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d)
        else { return nil }
        self.init(year: y, month: m, day: d)
    }

    package static func today() -> Day {
        Day(date: Date())
    }

    package var utcDate: Date {
        Day.utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// Date at noon local time, for DatePicker bindings.
    package var localDate: Date {
        Calendar.current.date(
            from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    package func shifted(days: Int) -> Day {
        let d = Day.utcCalendar.date(byAdding: .day, value: days, to: utcDate)!
        let c = Day.utcCalendar.dateComponents([.year, .month, .day], from: d)
        return Day(year: c.year!, month: c.month!, day: c.day!)
    }

    package func days(until other: Day) -> Int {
        Day.utcCalendar.dateComponents([.day], from: utcDate, to: other.utcDate).day!
    }

    /// Monday = 0 ... Sunday = 6 (matches Python's weekday()).
    package var weekday: Int {
        // Calendar weekday: Sunday = 1 ... Saturday = 7
        let w = Day.utcCalendar.component(.weekday, from: utcDate)
        return (w + 5) % 7
    }

    package var isWeekend: Bool { weekday == 5 || weekday == 6 }

    package static func < (lhs: Day, rhs: Day) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    package var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// "6/18" style label.
    package var shortLabel: String { "\(month)/\(day)" }
}

package struct TimelineEvent: Identifiable, Equatable {
    package var id = UUID()
    package var name: String = ""
    package var start: Day = .today()
    package var end: Day?
    package var done: Bool = false
    /// Important events get a box around their label.
    package var important: Bool = false
    /// Tentative events draw hollow/dashed with an italic label.
    package var tentative: Bool = false
    /// Optional note rendered in small gray text under the event label.
    package var notes: String = ""
    /// Explicit color override ("#RRGGBB"); nil means palette-assigned.
    package var colorHex: String?

    // Synthesized memberwise inits are internal; spelled out so the app
    // target can use it.
    package init(
        id: UUID = UUID(), name: String = "", start: Day = .today(), end: Day? = nil,
        done: Bool = false, important: Bool = false, tentative: Bool = false,
        notes: String = "", colorHex: String? = nil
    ) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
        self.done = done
        self.important = important
        self.tentative = tentative
        self.notes = notes
        self.colorHex = colorHex
    }

    package var isRange: Bool { end != nil }
    package var effectiveEnd: Day { end ?? start }
}

package struct CustomHoliday: Identifiable, Equatable {
    package var id = UUID()
    package var name: String = ""
    package var start: Day = .today()
    package var end: Day?

    package init(id: UUID = UUID(), name: String = "", start: Day = .today(), end: Day? = nil) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
    }

    package var effectiveEnd: Day { end ?? start }
}

package struct TimelineConfig: Equatable {
    package var title: String = ""
    package var timelineStart: Day?
    package var timelineEnd: Day?
    /// Days per timeline row; nil sizes rows automatically (~30pt/day).
    package var daysPerRow: Int?
    /// Gray bands behind weekends.
    package var shadeWeekends: Bool = true
    /// Gray bands behind holidays (US federal and custom).
    package var shadeHolidays: Bool = true
    /// Named color palette; nil uses the default ("bright").
    package var paletteName: String?
    /// User-defined palette ("#RRGGBB" list); overrides paletteName.
    package var customPalette: [String]?
    package var events: [TimelineEvent] = []
    package var customHolidays: [CustomHoliday] = []

    package init() {}

    /// A copy with one event moved or resized by whole days, clamped to
    /// explicit timeline bounds. Used by canvas dragging.
    package func shiftingEvent(
        id: UUID, part: TimelineRenderer.EventHitPart, by dayDelta: Int
    ) -> TimelineConfig {
        guard let index = events.firstIndex(where: { $0.id == id }) else {
            return self
        }
        var copy = self
        var event = copy.events[index]
        let duration = event.start.days(until: event.effectiveEnd)

        switch part {
        case .whole:
            var newStart = event.start.shifted(days: dayDelta)
            if let bound = timelineStart, newStart < bound { newStart = bound }
            if let bound = timelineEnd {
                let lastStart = bound.shifted(days: -duration)
                if newStart > lastStart { newStart = lastStart }
            }
            if event.end != nil {
                event.end = newStart.shifted(days: duration)
            }
            event.start = newStart

        case .start:
            var newStart = event.start.shifted(days: dayDelta)
            if let bound = timelineStart, newStart < bound { newStart = bound }
            if newStart > event.effectiveEnd { newStart = event.effectiveEnd }
            event.start = newStart

        case .end:
            guard event.end != nil else { return self }
            var newEnd = event.effectiveEnd.shifted(days: dayDelta)
            if let bound = timelineEnd, newEnd > bound { newEnd = bound }
            if newEnd < event.start { newEnd = event.start }
            event.end = newEnd
        }

        copy.events[index] = event
        copy.events.sort { $0.start < $1.start }
        return copy
    }

    /// A copy with the event removed; a no-op if the id isn't present.
    package func removingEvent(id: UUID) -> TimelineConfig {
        var copy = self
        copy.events.removeAll { $0.id == id }
        return copy
    }

    /// A copy with a duplicate of the event (fresh id), inserted in
    /// chronological order. Returns the copy and the new id, or nil if
    /// the source id isn't present.
    package func duplicatingEvent(id: UUID) -> (config: TimelineConfig, newID: UUID)? {
        guard let original = events.first(where: { $0.id == id }) else { return nil }
        var copy = original
        copy.id = UUID()
        var result = self
        let index = result.events.firstIndex { copy.start < $0.start }
            ?? result.events.endIndex
        result.events.insert(copy, at: index)
        return (result, copy.id)
    }

    package static func starter() -> TimelineConfig {
        var config = TimelineConfig()
        config.title = "Timeline"
        config.timelineStart = .today()
        config.events = [
            TimelineEvent(name: "First Event", start: Day.today().shifted(days: 3)),
            TimelineEvent(
                name: "A Longer Task",
                start: Day.today().shifted(days: 5),
                end: Day.today().shifted(days: 9)),
        ]
        return config
    }
}
