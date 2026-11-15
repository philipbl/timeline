import SwiftUI
import TimelineCore
import UniformTypeIdentifiers

/// Turning dropped or pasted text into an event, shared by the Mac and iPad
/// canvases.
public enum EventDrop {
    /// What a canvas accepts as event text: calendar events (which may come
    /// with no plain-text flavor), text, RTF, and links.
    public static let textTypes: [UTType] = [
        UTType("com.apple.ical.ics")!, .calendarEvent, .rtf, .plainText, .text, .url,
    ]

    /// The event for dropped or pasted text: iCalendar is read directly
    /// (SUMMARY/DTSTART/DTEND, no natural-language guessing); other text goes
    /// through the natural-language parser, else becomes the name of an event
    /// on `day`.
    public static func event(fromText text: String, droppedOn day: Day) async -> TimelineEvent {
        if text.contains("BEGIN:VEVENT"), let parsed = EventParser.parseICS(text) {
            return TimelineEvent(name: parsed.name, start: parsed.start, end: parsed.end)
        }
        if let parsed = await EventIntelligence.parse(text, relativeTo: .today()) {
            return TimelineEvent(name: parsed.name, start: parsed.start, end: parsed.end)
        }
        return TimelineEvent(
            name: text.trimmingCharacters(in: .whitespacesAndNewlines), start: day)
    }

    /// The text of a dropped item, tried as iCalendar, plain text, RTF, then
    /// a link. Calls back off the main thread.
    public static func loadText(
        from provider: NSItemProvider, completion: @escaping (String?) -> Void
    ) {
        if provider.hasItemConformingToTypeIdentifier("com.apple.ical.ics") {
            // Calendar apps (Fantastical, Calendar) drop an .ics event with
            // no plain-text flavor; hand the raw iCalendar to the parser.
            provider.loadDataRepresentation(
                forTypeIdentifier: "com.apple.ical.ics"
            ) { data, _ in
                completion(data.flatMap { String(data: $0, encoding: .utf8) })
            }
        } else if provider.canLoadObject(ofClass: NSString.self) {
            _ = provider.loadObject(ofClass: NSString.self) { obj, _ in
                completion(obj as? String)
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.rtf.identifier) {
            // RTF (e.g. some calendar apps): decode to plain text.
            provider.loadDataRepresentation(
                forTypeIdentifier: UTType.rtf.identifier
            ) { data, _ in
                let string = data.flatMap {
                    try? NSAttributedString(
                        data: $0,
                        options: [.documentType: NSAttributedString.DocumentType.rtf],
                        documentAttributes: nil)
                }?.string
                completion(string)
            }
        } else if provider.canLoadObject(ofClass: NSURL.self) {
            _ = provider.loadObject(ofClass: NSURL.self) { obj, _ in
                completion((obj as? URL)?.absoluteString)
            }
        } else {
            completion(nil)
        }
    }
}
