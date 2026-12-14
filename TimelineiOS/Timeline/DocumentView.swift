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
    let fileURL: URL?
    @Environment(\.undoManager) private var undoManager
    @Environment(\.colorScheme) private var colorScheme

    @State private var editingEventID: UUID?
    /// The edited event was just added; it's discarded if closed unnamed.
    @State private var isNew = false
    /// Added with +: edited in a popover on the button, with quick add.
    @State private var fromButton = false
    @State private var showSettings = false
    @State private var searchQuery = ""
    @State private var isSearching = false
    /// Find is in use: its field replaces the magnifier in the toolbar.
    @State private var showFind = false
    @State private var scrollTarget: UUID?
    /// The config before the drag in progress, for its single undo step.
    @State private var dragOriginalConfig: TimelineConfig?
    /// Saved per document, as on the Mac.
    @State private var zoom: CGFloat

    init(document: TimelineDocument, fileURL: URL?) {
        _document = ObservedObject(wrappedValue: document)
        self.fileURL = fileURL
        _zoom = State(initialValue: Self.savedZoom(for: fileURL))
    }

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
            scrollTarget: $scrollTarget,
            zoom: $zoom,
            editor: { editor(quickAdd: false) }
        )
        .onAppear {
            if let fileURL { Self.resolveConflicts(at: fileURL) }
        }
        .onChange(of: zoom) {
            if let key = Self.zoomKey(for: fileURL) {
                UserDefaults.standard.set(Double(zoom), forKey: key)
            }
        }
        .focusedSceneValue(\.documentActions, DocumentActions(
            newEvent: startNewEvent,
            find: beginFind,
            printTimeline: printTimeline,
            copyImage: copyImage,
            zoom: { change in
                withAnimation(.snappy) {
                    switch change {
                    case .zoomIn: zoom = (zoom * 1.25).clamped(to: Canvas.zoomRange)
                    case .zoomOut: zoom = (zoom / 1.25).clamped(to: Canvas.zoomRange)
                    case .actualSize: zoom = 1
                    }
                }
            }))
        // The find field lives on a background view, so adding and removing
        // it doesn't rebuild the canvas. (iPadOS 26's minimized search,
        // .searchToolbarBehavior(.minimize), froze opening documents on an
        // iPadOS 27.0.1 device.)
        .background {
            if showFind {
                Color.clear
                    .searchable(
                        text: $searchQuery, isPresented: $isSearching, placement: .toolbar,
                        prompt: "Find Event")
                    .searchSuggestions {
                        ForEach(TimelineEvent.matching(searchQuery, in: document.config.events)) {
                            event in
                            // One line: suggestions don't show a second line
                            Button { openEvent(event.id) } label: {
                                Text(event.name.isEmpty ? "(untitled)" : event.name)
                                    + Text("   " + (event.end.map {
                                        "\(event.start.shortLabel) – \($0.shortLabel)"
                                    } ?? event.start.shortLabel))
                                        .foregroundStyle(.secondary)
                            }
                        }
                    }
            }
        }
        .onChange(of: isSearching) {
            if !isSearching {
                showFind = false
                searchQuery = ""
            }
        }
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

                // A phone has room for three buttons and puts the rest in a
                // "…" menu, where New Event's tap action is lost (only its
                // Paste submenu shows), so there it comes first
                if UIDevice.current.userInterfaceIdiom == .phone {
                    newEventMenu
                    shareMenu
                    settingsButton
                } else {
                    shareMenu
                    settingsButton
                    newEventMenu
                }

                if !showFind {
                    Button(action: beginFind) {
                        Label("Find Event", systemImage: "magnifyingglass")
                    }
                }
            }
        }
    }

    private var shareMenu: some View {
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
            ShareLink(
                item: ShareableCalendar(config: document.config, title: title),
                preview: SharePreview(title)
            ) {
                Label("Share Calendar File", systemImage: "calendar")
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
    }

    private var settingsButton: some View {
        Button {
            showSettings = true
        } label: {
            Label("Timeline Settings", systemImage: "slider.horizontal.3")
        }
        .popover(isPresented: $showSettings) {
            TimelineSettings(config: configBinding)
        }
    }

    @ViewBuilder private var newEventMenu: some View {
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

    /// The magnifier or ⌘F: closes the editor, as on the Mac, and brings in
    /// the find field with the keyboard up.
    private func beginFind() {
        closeEditor()
        showFind = true
        DispatchQueue.main.async { isSearching = true }  // once the field exists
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

    /// iCloud keeps both versions when two devices save a document at once,
    /// and iOS then holds the document back without asking which to keep
    /// (DocumentGroup has no conflict UI), so it never appears. Keep the
    /// newest; the others stay in the file's version history.
    private static func resolveConflicts(at url: URL) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url),
                  !conflicts.isEmpty
            else { return }
            NSFileCoordinator().coordinate(
                writingItemAt: url, options: .forReplacing, error: nil
            ) { url in
                let date = { (version: NSFileVersion?) in
                    version?.modificationDate ?? .distantPast
                }
                if let newest = conflicts.max(by: { date($0) < date($1) }),
                   date(newest) > date(NSFileVersion.currentVersionOfItem(at: url)) {
                    _ = try? newest.replaceItem(at: url)
                }
                for version in conflicts { version.isResolved = true }
            }
        }
    }

    private static func zoomKey(for url: URL?) -> String? {
        url.map { "zoom:\($0.path)" }
    }

    private static func savedZoom(for url: URL?) -> CGFloat {
        let saved = zoomKey(for: url).map { UserDefaults.standard.double(forKey: $0) } ?? 0
        return saved > 0 ? CGFloat(saved).clamped(to: Canvas.zoomRange) : 1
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

    /// A found event: scroll it into view, then open its editor (the
    /// popover can't anchor to an off-screen event). Waits for the keyboard
    /// to go: its inset changing after the scroll resets it.
    private func openEvent(_ id: UUID) {
        isSearching = false
        searchQuery = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            closeEditor()
            scrollTarget = id
            DispatchQueue.main.async { editingEventID = id }
        }
    }

    /// A dropped or pasted text/calendar event, opened for editing; several
    /// (a calendar file) are just added.
    private func createEvent(fromText text: String, droppedOn day: Day) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task { @MainActor in
            let events = await EventDrop.events(fromText: text, droppedOn: day)
            if events.count == 1 {
                insertEvent(events[0], fromButton: false)
            } else {
                // A calendar file: just add them all, in one undo step
                closeEditor()
                document.update(document.config.adding(events), undoManager: undoManager)
            }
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

private typealias Canvas = TimelineCanvas<EmptyView>

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
