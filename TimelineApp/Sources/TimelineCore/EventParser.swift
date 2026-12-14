import Foundation

/// Result of parsing a free-text event line.
public struct ParsedEvent: Equatable {
    public var name: String
    public var start: Day
    public var end: Day?

    public init(name: String, start: Day, end: Day? = nil) {
        self.name = name
        self.start = start
        self.end = end
    }
}

/// Lightweight natural-language parser for event entry and paste-to-create.
/// Pulls a date or date range out of a line of text and treats the rest
/// as the title. Deliberately dependency-free and fully testable; the
/// Apple Intelligence path (when available) layers on top of this for
/// fuzzier input, falling back here.
public enum EventParser {

    private static let months: [String: Int] = [
        "jan": 1, "january": 1, "feb": 2, "february": 2, "mar": 3, "march": 3,
        "apr": 4, "april": 4, "may": 5, "jun": 6, "june": 6, "jul": 7, "july": 7,
        "aug": 8, "august": 8, "sep": 9, "sept": 9, "september": 9,
        "oct": 10, "october": 10, "nov": 11, "november": 11, "dec": 12,
        "december": 12,
    ]

    // Monday = 0 ... Sunday = 6, matching Day.weekday
    private static let weekdays: [String: Int] = [
        "monday": 0, "mon": 0, "tuesday": 1, "tue": 1, "tues": 1,
        "wednesday": 2, "wed": 2, "thursday": 3, "thu": 3, "thurs": 3,
        "friday": 4, "fri": 4, "saturday": 5, "sat": 5, "sunday": 6, "sun": 6,
    ]

    private static let rangeSeparators = [
        "–", "—", "-", " to ", " through ", " until ", " thru ",
    ]

    /// Parse a single line into an event. Returns nil only if no usable
    /// title remains; a line with no date defaults to `today`.
    public static func parse(
        _ rawText: String, relativeTo today: Day = .today(),
        defaultYear: Int? = nil
    ) -> ParsedEvent? {
        let text = stripBullet(rawText)
        guard !text.isEmpty else { return nil }
        return parseDated(text, relativeTo: today, defaultYear: defaultYear)
            ?? ParsedEvent(name: text, start: today, end: nil)
    }

    /// Like `parse`, but nil when the line has no date (image import skips
    /// undated lines instead of putting them on today).
    public static func parseDated(
        _ rawText: String, relativeTo today: Day = .today(),
        defaultYear: Int? = nil
    ) -> ParsedEvent? {
        let text = stripBullet(rawText)
        let year = defaultYear ?? today.year
        guard !text.isEmpty,
              let (range, start, end) = findDateExpression(
                in: text, today: today, year: year)
        else { return nil }
        let name = cleanTitle(byRemoving: range, from: text)
        // If stripping the date leaves nothing, keep the whole text
        return ParsedEvent(name: name.isEmpty ? text : name, start: start, end: end)
    }

    /// Trim, and drop a leading markdown bullet or checkbox.
    private static func stripBullet(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(
            of: #"^\s*(?:[-*+]|\d+\.)\s+(?:\[[ xX]?\]\s+)?"#,
            with: "", options: .regularExpression)
    }

    /// Every event in iCalendar text (.ics): one dragged from Fantastical or
    /// Calendar, or a whole file Timeline exported. Deterministic — reads
    /// SUMMARY, DTSTART/DTEND, DESCRIPTION, STATUS:TENTATIVE and PRIORITY
    /// 1–4 (high → important) straight from each VEVENT, skipping what's
    /// nested inside one (an alarm's DESCRIPTION isn't the event's).
    public static func parseICSEvents(_ raw: String) -> [TimelineEvent] {
        // Unfold continued lines (RFC 5545: a CRLF + space/tab continues).
        let unfolded = raw
            .replacingOccurrences(of: "\r\n ", with: "")
            .replacingOccurrences(of: "\r\n\t", with: "")
            .replacingOccurrences(of: "\n ", with: "")
            .replacingOccurrences(of: "\n\t", with: "")

        var events: [TimelineEvent] = []
        var properties: [String: String]?  // inside a VEVENT: name → value
        var nested = 0                     // depth of VALARM etc. inside it
        // Character.isNewline matches CRLF too (it's a single grapheme in
        // Swift), unlike comparing against "\r"/"\n" individually.
        for rawLine in unfolded.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let colon = line.firstIndex(of: ":") else { continue }
            // "DTSTART;VALUE=DATE" → "DTSTART"
            let name = line[..<colon].prefix { $0 != ";" }.uppercased()
            let value = String(line[line.index(after: colon)...])
            switch (name, value.uppercased()) {
            case ("BEGIN", "VEVENT"):
                properties = [:]
                nested = 0
            case ("END", "VEVENT"):
                if let properties, let event = icsEvent(properties) { events.append(event) }
                properties = nil
            case ("BEGIN", _) where properties != nil: nested += 1
            case ("END", _) where properties != nil: nested = max(nested - 1, 0)
            default:
                if nested == 0, properties?[name] == nil { properties?[name] = value }
            }
        }
        return events
    }

    private static func icsEvent(_ properties: [String: String]) -> TimelineEvent? {
        guard let startValue = properties["DTSTART"], let start = icsDay(startValue)
        else { return nil }
        var end: Day?
        if let endDay = properties["DTEND"].flatMap(icsDay) {
            // All-day (no time in the value) DTEND is exclusive: the morning
            // after the last day.
            let allDay = !startValue.uppercased().contains("T")
            let last = max(allDay ? endDay.shifted(days: -1) : endDay, start)
            end = last == start ? nil : last
        }
        let name = unescapeICS(properties["SUMMARY"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return TimelineEvent(
            name: name.isEmpty ? "Event" : name, start: start, end: end,
            important: (1...4).contains(Int(properties["PRIORITY"] ?? "") ?? 0),
            tentative: properties["STATUS"]?.uppercased() == "TENTATIVE",
            notes: unescapeICS(properties["DESCRIPTION"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func icsDay(_ value: String) -> Day? {
        let digits = Array(value.prefix { $0.isNumber })
        guard digits.count >= 8,
              let y = Int(String(digits[0..<4])),
              let m = Int(String(digits[4..<6])),
              let d = Int(String(digits[6..<8]))
        else { return nil }
        return Day(year: y, month: m, day: d)
    }

    private static func unescapeICS(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: " ")
            .replacingOccurrences(of: "\\N", with: " ")
            .replacingOccurrences(of: "\\,", with: ",")
            .replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// Parse multiple lines (e.g. a pasted list) into events.
    public static func parseList(
        _ text: String, relativeTo today: Day = .today(),
        defaultYear: Int? = nil
    ) -> [ParsedEvent] {
        text.split(whereSeparator: \.isNewline).compactMap {
            parse(String($0), relativeTo: today, defaultYear: defaultYear)
        }
    }

    // MARK: - Date expression search

    /// Finds the first date or range in the text. Returns the matched
    /// character range plus the resolved start/end.
    private static func findDateExpression(
        in text: String, today: Day, year: Int
    ) -> (Range<String.Index>, Day, Day?)? {
        // Try ranges first (they contain single dates), then singles
        if let result = findRange(in: text, today: today, year: year) {
            return result
        }
        if let (range, day) = findSingleDate(in: text, today: today, year: year) {
            return (range, day, nil)
        }
        return nil
    }

    private static func findRange(
        in text: String, today: Day, year: Int
    ) -> (Range<String.Index>, Day, Day?)? {
        let lower = text.lowercased()
        for separator in rangeSeparators {
            guard let sepRange = lower.range(of: separator) else { continue }
            let leftText = String(text[text.startIndex..<sepRange.lowerBound])
            let rightText = String(text[sepRange.upperBound...])

            guard let (leftRange, leftDay) = findSingleDate(
                in: leftText, today: today, year: year, anchorAtEnd: true)
            else { continue }
            guard let (rightRel, endDayRaw) = findSingleDate(
                in: rightText, today: today, year: year,
                contextMonth: leftDay.month)
            else { continue }

            // A year only on the right covers both ends: "Nov 20 - Dec 30,
            // 2025", or "Dec 28 - Jan 3, 2027" (start in the year before).
            var startDay = leftDay
            let yearPattern = #"\b\d{4}\b"#
            if leftText.range(of: yearPattern, options: .regularExpression) == nil,
               rightText.range(of: yearPattern, options: .regularExpression) != nil {
                startDay.year = endDayRaw.year
                if endDayRaw < startDay { startDay.year -= 1 }
            }

            // The end might land before the start when only a day was
            // given on the right ("Jul 31 - 2" never happens, but guard)
            var endDay = endDayRaw
            if endDay < startDay { endDay = startDay }

            // Map the right match back into the original string
            let rightStart = text.index(
                sepRange.upperBound,
                offsetBy: text.distance(
                    from: rightText.startIndex, to: rightRel.lowerBound))
            let fullRange = leftRange.lowerBound..<rightStart
            // Extend to include the right match end
            let rightEnd = text.index(
                sepRange.upperBound,
                offsetBy: text.distance(
                    from: rightText.startIndex, to: rightRel.upperBound))
            _ = fullRange
            return (leftRange.lowerBound..<rightEnd, startDay, endDay)
        }
        return nil
    }

    /// Finds a single date in `text`. With `anchorAtEnd`, prefers the
    /// last match (so "Trip Jul 1" picks the date, not stray numbers).
    /// `contextMonth` lets the right side of a range omit the month
    /// ("Jul 1-7" → 7 means Jul 7).
    private static func findSingleDate(
        in text: String, today: Day, year: Int,
        anchorAtEnd: Bool = false, contextMonth: Int? = nil
    ) -> (Range<String.Index>, Day)? {
        var matches: [(Range<String.Index>, Day)] = []

        // 1. Month name + day [+ year]: "Jul 1", "July 1, 2026"
        matches += scan(
            text,
            pattern:
                #"(?i)\b([a-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s*(\d{4}))?"#
        ) { groups in
            guard let month = months[groups[1].lowercased()] else { return nil }
            guard let day = Int(groups[2]) else { return nil }
            let y = groups.count > 3 && !groups[3].isEmpty ? Int(groups[3])! : year
            return Day(year: y, month: month, day: day)
        }

        // 2. Numeric m/d[/y]: "7/1", "7/1/2026", "07/01/26"
        matches += scan(
            text, pattern: #"\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#
        ) { groups in
            guard let month = Int(groups[1]), let day = Int(groups[2]),
                (1...12).contains(month), (1...31).contains(day)
            else { return nil }
            var y = year
            if groups.count > 3, !groups[3].isEmpty, let parsed = Int(groups[3]) {
                y = parsed < 100 ? 2000 + parsed : parsed
            }
            return Day(year: y, month: month, day: day)
        }

        // 3. Bare day number, only when a context month is supplied
        //    (right side of a same-month range, "Jul 1-7")
        if let contextMonth {
            matches += scan(text, pattern: #"\b(\d{1,2})\b"#) { groups in
                guard let day = Int(groups[1]), (1...31).contains(day)
                else { return nil }
                return Day(year: year, month: contextMonth, day: day)
            }
        }

        // 4. Relative terms
        matches += relativeMatches(in: text, today: today)

        guard !matches.isEmpty else { return nil }
        matches.sort { $0.0.lowerBound < $1.0.lowerBound }
        return anchorAtEnd ? matches.last : matches.first
    }

    private static func relativeMatches(
        in text: String, today: Day
    ) -> [(Range<String.Index>, Day)] {
        var result: [(Range<String.Index>, Day)] = []

        for (range, _) in scanRanges(text, pattern: #"(?i)\btoday\b"#) {
            result.append((range, today))
        }
        for (range, _) in scanRanges(text, pattern: #"(?i)\btomorrow\b"#) {
            result.append((range, today.shifted(days: 1)))
        }
        for (range, _) in scanRanges(text, pattern: #"(?i)\byesterday\b"#) {
            result.append((range, today.shifted(days: -1)))
        }
        // "next <weekday>" / "this <weekday>" / bare "<weekday>".
        // Weekday names go in the alternation (longest first) so "next"
        // can only match the prefix, never be mistaken for the weekday.
        let names = weekdays.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        for (range, groups) in scanGroups(
            text, pattern: #"(?i)\b(?:(next|this)\s+)?(\#(names))\b"#)
        {
            guard let weekday = weekdays[groups[2].lowercased()] else { continue }
            let forceNext = groups[1].lowercased() == "next"
            result.append((range, nextWeekday(weekday, from: today, forceNext: forceNext)))
        }
        return result
    }

    /// The next date on `weekday`. Bare/"this" picks today if it matches,
    /// else the upcoming one; "next" always skips to the following week.
    private static func nextWeekday(
        _ weekday: Int, from today: Day, forceNext: Bool
    ) -> Day {
        var delta = (weekday - today.weekday + 7) % 7
        if forceNext { delta = delta == 0 ? 7 : delta + 7 }
        return today.shifted(days: delta)
    }

    // MARK: - Title cleanup

    private static func cleanTitle(
        byRemoving range: Range<String.Index>, from text: String
    ) -> String {
        var title = text
        title.removeSubrange(range)
        // Brackets that only held the date: "CVPR (Nov 16)" → "CVPR"
        title = title.replacingOccurrences(
            of: #"[(\[]\s*[)\]]"#, with: "", options: .regularExpression)
        // Drop connector words left dangling where the date was
        title = title.replacingOccurrences(
            of: #"(?i)\s*\b(on|from|due|by|the|at)\b\s*$"#,
            with: "", options: .regularExpression)
        // Collapse any whitespace run — including newlines, so a date line
        // followed by the title on the next line folds to one clean title.
        title = title.replacingOccurrences(
            of: #"\s+"#, with: " ", options: .regularExpression)
        return title.trimmingCharacters(
            in: CharacterSet(charactersIn: " \t\n\r-–—,:"))
    }

    // MARK: - Regex helpers

    private static func scan(
        _ text: String, pattern: String,
        transform: ([String]) -> Day?
    ) -> [(Range<String.Index>, Day)] {
        scanGroups(text, pattern: pattern).compactMap { range, groups in
            transform(groups).map { (range, $0) }
        }
    }

    private static func scanRanges(
        _ text: String, pattern: String
    ) -> [(Range<String.Index>, [String])] {
        scanGroups(text, pattern: pattern)
    }

    /// Returns each match's range and its capture groups (group 0 = whole).
    private static func scanGroups(
        _ text: String, pattern: String
    ) -> [(Range<String.Index>, [String])] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var results: [(Range<String.Index>, [String])] = []
        for match in regex.matches(in: text, range: fullRange) {
            guard let swiftRange = Range(match.range, in: text) else { continue }
            var groups: [String] = []
            for i in 0..<match.numberOfRanges {
                let r = match.range(at: i)
                groups.append(r.location == NSNotFound ? "" : nsText.substring(with: r))
            }
            results.append((swiftRange, groups))
        }
        return results
    }
}
