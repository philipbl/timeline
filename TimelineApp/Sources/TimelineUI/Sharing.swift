import SwiftUI
import TimelineCore
import UniformTypeIdentifiers

/// A lazily-rendered PNG of a timeline, for ShareLink and drag-and-drop.
/// The bytes are produced only when a share destination or drop target
/// actually asks for them, so constructing one is cheap.
public struct ShareableTimeline: Transferable {
    public let config: TimelineConfig
    public let title: String
    public let dark: Bool

    public init(config: TimelineConfig, title: String, dark: Bool) {
        self.config = config
        self.title = title
        self.dark = dark
    }

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            try Exporter.pngData(for: item.config, scale: 2, dark: item.dark)
        }
        .suggestedFileName { $0.fileName }
    }

    /// Extension-less base name; the system appends the type's extension.
    public var baseName: String {
        let base = title.isEmpty ? "timeline" : title
        return base.lowercased().replacingOccurrences(of: " ", with: "-")
    }

    /// Full file name with extension, for ShareLink's suggestedFileName.
    public var fileName: String { baseName + ".png" }
}

/// The paged, paper-style PDF of a timeline, rendered when shared.
public struct ShareablePDF: Transferable {
    public let config: TimelineConfig
    public let title: String

    public init(config: TimelineConfig, title: String) {
        self.config = config
        self.title = title
    }

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { item in
            try Exporter.pdfData(for: item.config)
        }
        .suggestedFileName {
            ShareableTimeline(config: $0.config, title: $0.title, dark: false).baseName
                + ".pdf"
        }
    }
}

/// The timeline's events as an iCalendar (.ics) file, built when shared.
public struct ShareableCalendar: Transferable {
    public let config: TimelineConfig
    public let title: String

    public init(config: TimelineConfig, title: String) {
        self.config = config
        self.title = title
    }

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .ics) { item in
            Exporter.icsData(for: item.config)
        }
        .suggestedFileName {
            ShareableTimeline(config: $0.config, title: $0.title, dark: false).baseName
                + ".ics"
        }
    }
}

extension UTType {
    /// iCalendar files (.ics), as Calendar declares them.
    public static let ics = UTType("com.apple.ical.ics")!
}
