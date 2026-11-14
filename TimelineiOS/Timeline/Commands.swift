import SwiftUI

/// What the focused document offers the menu bar and keyboard shortcuts.
struct DocumentActions {
    var newEvent: () -> Void
    var find: () -> Void
    var printTimeline: () -> Void
    var copyImage: () -> Void
    var zoom: (_ change: ZoomChange) -> Void
}

enum ZoomChange { case zoomIn, zoomOut, actualSize }

extension FocusedValues {
    @Entry var documentActions: DocumentActions?
}

/// Hardware-keyboard shortcuts, as on the Mac: ⌘N adds an event. (New
/// timelines come from the document browser: iOS has no newDocument action
/// to put in a menu.)
struct DocumentCommands: Commands {
    @FocusedValue(\.documentActions) private var actions
    @AppStorage("showTodayMarker") private var showTodayMarker = true

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Event") { actions?.newEvent() }
                .keyboardShortcut("n")
                .disabled(actions == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { actions?.printTimeline() }
                .keyboardShortcut("p")
                .disabled(actions == nil)
        }
        CommandGroup(after: .pasteboard) {
            Button("Copy Image") { actions?.copyImage() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(actions == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Find Event…") { actions?.find() }
                .keyboardShortcut("f")
                .disabled(actions == nil)
        }
        CommandGroup(after: .toolbar) {
            Toggle("Show Today Marker", isOn: $showTodayMarker)
            Button("Zoom In") { actions?.zoom(.zoomIn) }
                .keyboardShortcut("=")
                .disabled(actions == nil)
            Button("Zoom Out") { actions?.zoom(.zoomOut) }
                .keyboardShortcut("-")
                .disabled(actions == nil)
            Button("Actual Size") { actions?.zoom(.actualSize) }
                .keyboardShortcut("0")
                .disabled(actions == nil)
        }
    }
}
