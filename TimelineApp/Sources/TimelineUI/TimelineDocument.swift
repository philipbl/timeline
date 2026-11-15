import SwiftUI
import TimelineCore
import UniformTypeIdentifiers

extension UTType {
    /// Our own document type (.timeline) so the app doesn't claim every
    /// YAML file on the system. The contents are still plain YAML.
    public static var timelineDocument: UTType {
        UTType(exportedAs: "com.philipbl.timeline", conformingTo: .yaml)
    }
}

/// Reference document so edits can register undo: every change goes
/// through update(_:undoManager:), giving ⌘Z/⇧⌘Z for free.
public final class TimelineDocument: ReferenceFileDocument {
    public typealias Snapshot = TimelineConfig

    @Published public var config: TimelineConfig

    // .yaml stays openable (File > Open an existing events.yaml) but the
    // app only claims .timeline in Finder and always saves as .timeline
    public static var readableContentTypes: [UTType] { [.timelineDocument, .yaml] }
    public static var writableContentTypes: [UTType] { [.timelineDocument] }

    public init() {
        var starter = TimelineConfig.starter()
        // Apply the user's default palette (Settings ▸ New Documents).
        if let name = UserDefaults.standard.string(forKey: "defaultPalette"),
           name != TimelineRenderer.palettes[0].name,
           TimelineRenderer.palettes.contains(where: { $0.name == name }) {
            starter.paletteName = name
        }
        config = starter
    }

    public init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let text = String(data: data, encoding: .utf8)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        config = try ConfigYAML.parse(text)
    }

    public func snapshot(contentType: UTType) throws -> TimelineConfig {
        config
    }

    public func fileWrapper(
        snapshot: TimelineConfig, configuration: WriteConfiguration
    ) throws -> FileWrapper {
        let text = ConfigYAML.serialize(snapshot)
        return FileWrapper(regularFileWithContents: Data(text.utf8))
    }

    /// Apply a change with undo support.
    public func update(_ newConfig: TimelineConfig, undoManager: UndoManager?) {
        guard newConfig != config else { return }
        let old = config
        config = newConfig
        undoManager?.registerUndo(withTarget: self) { document in
            document.update(old, undoManager: undoManager)
        }
    }
}
