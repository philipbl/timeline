import SwiftUI
import TimelineCore
import TimelineUI
import UIKit
import UniformTypeIdentifiers

/// One open document: the canvas and its toolbar.
// ponytail: editor state mirrors the Mac ContentView's (new events left
// blank are discarded on close); move it into TimelineUI if it grows.
struct DocumentView: View {
    @ObservedObject var document: TimelineDocument
    @Environment(\.undoManager) private var undoManager
    @Environment(\.colorScheme) private var colorScheme

    @State private var editingEventID: UUID?
    /// The edited event was just added; it's discarded if closed unnamed.
    @State private var isNew = false
    /// Added with +: edited in a popover on the button, with quick add.
    @State private var fromButton = false
    @State private var showSettings = false
    /// The config before the drag in progress, for its single undo step.
    @State private var dragOriginalConfig: TimelineConfig?

    var body: some View {
        TimelineCanvas(
            config: document.config,
            editingEventID: editingEventID,
            editorPresented: Binding(
                get: { editingEventID != nil && !fromButton },
                set: { if !$0 { closeEditor() } }),
            onTapEvent: { id in
                closeEditor()
                editingEventID = id
            },
            onTapDay: { day in
                insertEvent(TimelineEvent(name: "", start: day), fromButton: false)
            },
            onMoveEvent: moveEvent,
            onDropText: createEvent(fromText:droppedOn:),
            editor: { editor(quickAdd: false) }
        )
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                // Re-read on every edit: each one changes the config
                Button { undoManager?.undo() } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .disabled(!(undoManager?.canUndo ?? false))
                Button { undoManager?.redo() } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward")
                }
                .disabled(!(undoManager?.canRedo ?? false))

                Menu {
                    ShareLink(
                        item: ShareablePDF(config: document.config, title: title),
                        preview: SharePreview(title)
                    ) {
                        Label("Share PDF", systemImage: "doc.richtext")
                    }
                    ShareLink(
                        item: ShareableTimeline(
                            config: document.config, title: title,
                            dark: colorScheme == .dark),
                        preview: SharePreview(title)
                    ) {
                        Label("Share Image", systemImage: "photo")
                    }
                    Divider()
                    Button(action: printTimeline) {
                        Label("Print…", systemImage: "printer")
                    }
                    Button(action: copyImage) {
                        Label("Copy Image", systemImage: "doc.on.doc")
                    }
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }

                Button {
                    showSettings = true
                } label: {
                    Label("Timeline Settings", systemImage: "slider.horizontal.3")
                }
                .popover(isPresented: $showSettings) {
                    TimelineSettings(config: configBinding)
                }

                // Tap: new event today; long-press: paste one from the
                // clipboard. A PasteButton, since iPadOS refuses a plain
                // programmatic clipboard read.
                Menu {
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first else { return }
                        Task { @MainActor in createEvent(fromText: text, droppedOn: .today()) }
                    }
                } label: {
                    Label("New Event", systemImage: "plus")
                } primaryAction: {
                    startNewEvent()
                }
                .popover(
                    isPresented: Binding(
                        get: { editingEventID != nil && fromButton },
                        set: { if !$0 { closeEditor() } })
                ) {
                    editor(quickAdd: true)
                }
            }
        }
    }

    @ViewBuilder private func editor(quickAdd: Bool) -> some View {
        if let id = editingEventID, let binding = eventBinding(id) {
            EventEditor(
                event: binding,
                onDelete: { deleteEvent(id) },
                onClose: closeEditor,
                onCancel: { isNew ? deleteEvent(id) : closeEditor() },
                referenceDay: .today(),
                showQuickAdd: quickAdd,
                // Unnamed events have no palette slot yet: predict the color
                resolvedColorHex: TimelineRenderer.resolvedColorHex(
                    for: document.config)[id]
                    ?? TimelineRenderer.predictedColorHex(
                        for: document.config, start: binding.wrappedValue.start))
        }
    }

    private var title: String {
        document.config.title.isEmpty ? "Timeline" : document.config.title
    }

    /// The paged PDF, as the Mac prints it (landscape letter).
    private func printTimeline() {
        guard let pdf = try? Exporter.pdfData(for: document.config) else { return }
        let info = UIPrintInfo.printInfo()
        info.jobName = title
        info.orientation = .landscape
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printingItem = pdf
        controller.present(animated: true)
    }

    /// The canvas image (current appearance) on the clipboard, as ⇧⌘C does
    /// on the Mac.
    private func copyImage() {
        guard let png = try? Exporter.pngData(
            for: document.config, scale: 2, dark: colorScheme == .dark)
        else { return }
        UIPasteboard.general.setData(png, forPasteboardType: UTType.png.identifier)
    }

    private var configBinding: Binding<TimelineConfig> {
        Binding(
            get: { document.config },
            set: { document.update($0, undoManager: undoManager) })
    }

    /// Looks the event up by id (not index) and re-sorts on write.
    private func eventBinding(_ id: UUID) -> Binding<TimelineEvent>? {
        guard document.config.events.contains(where: { $0.id == id }) else {
            return nil
        }
        return Binding(
            get: { document.config.events.first { $0.id == id } ?? TimelineEvent() },
            set: { newValue in
                var config = document.config
                guard let index = config.events.firstIndex(where: { $0.id == id })
                else { return }
                config.events[index] = newValue
                config.events.sort { $0.start < $1.start }
                document.update(config, undoManager: undoManager)
            })
    }

    /// Move or resize by whole days during a drag (as the Mac's
    /// ContentView does): live changes skip the undo manager, the release
    /// registers one undo step.
    private func moveEvent(
        id: UUID, part: TimelineRenderer.EventHitPart, dayDelta: Int, isFinal: Bool
    ) {
        if dragOriginalConfig == nil { dragOriginalConfig = document.config }
        guard let original = dragOriginalConfig else { return }
        let shifted = original.shiftingEvent(id: id, part: part, by: dayDelta)
        if isFinal {
            document.config = original  // so the undo snapshot covers the drag
            document.update(shifted, undoManager: undoManager)
            dragOriginalConfig = nil
        } else if document.config != shifted {
            document.config = shifted
        }
    }

    /// A dropped or pasted text/calendar event, opened for editing.
    private func createEvent(fromText text: String, droppedOn day: Day) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task { @MainActor in
            insertEvent(
                await EventDrop.event(fromText: text, droppedOn: day), fromButton: false)
        }
    }

    /// + : a new event today, clamped to the timeline's explicit bounds.
    private func startNewEvent() {
        var start = Day.today()
        if let lower = document.config.timelineStart, start < lower { start = lower }
        if let upper = document.config.timelineEnd, upper < start { start = upper }
        insertEvent(TimelineEvent(name: "", start: start), fromButton: true)
    }

    /// Insert in chronological order and open it for editing.
    private func insertEvent(_ event: TimelineEvent, fromButton: Bool) {
        closeEditor()  // discards a still-blank new event first
        var config = document.config
        let index = config.events.firstIndex { event.start < $0.start }
            ?? config.events.endIndex
        config.events.insert(event, at: index)
        document.update(config, undoManager: undoManager)
        editingEventID = event.id
        isNew = true
        self.fromButton = fromButton
    }

    private func closeEditor() {
        if isNew, let id = editingEventID,
           let event = document.config.events.first(where: { $0.id == id }),
           event.name.trimmingCharacters(in: .whitespaces).isEmpty {
            deleteEvent(id)
        }
        editingEventID = nil
        isNew = false
        fromButton = false
    }

    private func deleteEvent(_ id: UUID) {
        document.update(document.config.removingEvent(id: id), undoManager: undoManager)
        editingEventID = nil
        isNew = false
        fromButton = false
    }
}
