import Foundation

/// A calendar day, free of time zones — the class of bug we do not want.
public struct Day: Hashable, Comparable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int

    public static let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Interpret a Date in the given calendar (defaults to the user's).
    public init(date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    /// Parse "2026-06-08" or "2026-6-8".
    public init?(string: String) {
        let parts = string.trimmingCharacters(in: .whitespaces).split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d)
        else { return nil }
        self.init(year: y, month: m, day: d)
    }

    public static func today() -> Day {
        Day(date: Date())
    }

    public var utcDate: Date {
        Day.utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// Date at noon local time, for DatePicker bindings.
    public var localDate: Date {
        Calendar.current.date(
            from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    public func shifted(days: Int) -> Day {
        let d = Day.utcCalendar.date(byAdding: .day, value: days, to: utcDate)!
        let c = Day.utcCalendar.dateComponents([.year, .month, .day], from: d)
        return Day(year: c.year!, month: c.month!, day: c.day!)
    }

    public func days(until other: Day) -> Int {
        Day.utcCalendar.dateComponents([.day], from: utcDate, to: other.utcDate).day!
    }

    /// Monday = 0 ... Sunday = 6 (matches Python's weekday()).
    public var weekday: Int {
        // Calendar weekday: Sunday = 1 ... Saturday = 7
        let w = Day.utcCalendar.component(.weekday, from: utcDate)
        return (w + 5) % 7
    }

    public var isWeekend: Bool { weekday == 5 || weekday == 6 }

    public static func < (lhs: Day, rhs: Day) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// "6/18" style label.
    public var shortLabel: String { "\(month)/\(day)" }
}

public struct TimelineEvent: Identifiable, Equatable {
    public var id = UUID()
    public var name: String = ""
    public var start: Day = .today()
    public var end: Day?
    public var done: Bool = false
    /// Important events get a box around their label.
    public var important: Bool = false
    /// Tentative events draw hollow/dashed with an italic label.
    public var tentative: Bool = false
    /// Optional note rendered in small gray text under the event label.
    public var notes: String = ""
    /// Explicit color override ("#RRGGBB"); nil means palette-assigned.
    public var colorHex: String?

    // Synthesized memberwise inits are internal; spelled out so the app
    // target can use it.
    public init(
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

    public var isRange: Bool { end != nil }
    public var effectiveEnd: Day { end ?? start }

    /// Events whose name or notes contain `query`, ignoring case; none for
    /// an empty query. Backs find on both the Mac and iPad.
    public static func matching(_ query: String, in events: [TimelineEvent]) -> [TimelineEvent] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        return events.filter {
            $0.name.lowercased().contains(q) || $0.notes.lowercased().contains(q)
        }
    }

    /// Dates, flags and notes, for VoiceOver to read after the name.
    public var spokenDetails: String {
        let spoken = { (day: Day) in day.localDate.formatted(.dateTime.month(.wide).day()) }
        var parts = [end.map { "\(spoken(start)) to \(spoken($0))" } ?? spoken(start)]
        if done { parts.append("done") }
        if important { parts.append("important") }
        if tentative { parts.append("tentative") }
        if !notes.isEmpty { parts.append(notes) }
        return parts.joined(separator: ", ")
    }
}

public struct CustomHoliday: Identifiable, Equatable {
    public var id = UUID()
    public var name: String = ""
    public var start: Day = .today()
    public var end: Day?

    public init(id: UUID = UUID(), name: String = "", start: Day = .today(), end: Day? = nil) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
    }

    public var effectiveEnd: Day { end ?? start }
}

public struct TimelineConfig: Equatable {
    public var title: String = ""
    public var timelineStart: Day?
    public var timelineEnd: Day?
    /// Days per timeline row; nil sizes rows automatically (~30pt/day).
    public var daysPerRow: Int?
    /// Gray bands behind weekends.
    public var shadeWeekends: Bool = true
    /// Gray bands behind holidays (US federal and custom).
    public var shadeHolidays: Bool = true
    /// Named color palette; nil uses the default ("bright").
    public var paletteName: String?
    /// User-defined palette ("#RRGGBB" list); overrides paletteName.
    public var customPalette: [String]?
    public var events: [TimelineEvent] = []
    public var customHolidays: [CustomHoliday] = []

    public init() {}

    /// A copy with the events added, explicit bounds stretched to show them,
    /// and events kept in date order. Used by image import and multi-event
    /// calendar drops (one undo step either way).
    public func adding(_ newEvents: [TimelineEvent]) -> TimelineConfig {
        var config = self
        for event in newEvents {
            config.events.append(event)
            if let lower = config.timelineStart, event.start < lower {
                config.timelineStart = event.start
            }
            if let upper = config.timelineEnd, upper < (event.end ?? event.start) {
                config.timelineEnd = event.end ?? event.start
            }
        }
        config.events.sort { $0.start < $1.start }
        return config
    }

    /// A copy with one event moved or resized by whole days, clamped to
    /// explicit timeline bounds. Used by canvas dragging.
    public func shiftingEvent(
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
    public func removingEvent(id: UUID) -> TimelineConfig {
        var copy = self
        copy.events.removeAll { $0.id == id }
        return copy
    }

    /// A copy with a duplicate of the event (fresh id), inserted in
    /// chronological order. Returns the copy and the new id, or nil if
    /// the source id isn't present.
    public func duplicatingEvent(id: UUID) -> (config: TimelineConfig, newID: UUID)? {
        guard let original = events.first(where: { $0.id == id }) else { return nil }
        var copy = original
        copy.id = UUID()
        var result = self
        let index = result.events.firstIndex { copy.start < $0.start }
            ?? result.events.endIndex
        result.events.insert(copy, at: index)
        return (result, copy.id)
    }

    public static func starter() -> TimelineConfig {
        var config = TimelineConfig()
        config.title = "Timeline"
        // Three weeks from today: 21 days, one full row
        config.timelineStart = .today()
        config.timelineEnd = Day.today().shifted(days: 20)
        config.daysPerRow = 21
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
