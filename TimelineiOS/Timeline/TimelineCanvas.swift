import SwiftUI
import TimelineCore
import TimelineUI
import UIKit

/// The scrollable, pinch-zoomable timeline. Taps work like clicks on the Mac
/// canvas: an event opens its editor in a popover at the event, an empty day
/// (its label area or date labels) adds an event there. Press and hold an
/// event, then drag, to move it (or a bar's end, to resize it) — a plain
/// drag scrolls.
struct TimelineCanvas<Editor: View>: View {
    /// 100% already fits the width, so zooming out would only shrink the
    /// text.
    static var zoomRange: ClosedRange<CGFloat> { 1...3 }

    let config: TimelineConfig
    let editingEventID: UUID?
    @Binding var editorPresented: Bool
    let onTapEvent: (UUID) -> Void
    let onTapDay: (Day) -> Void
    /// (event, part, days moved, released): live while dragging, then once
    /// on release.
    let onMoveEvent: (UUID, TimelineRenderer.EventHitPart, Int, Bool) -> Void
    /// Text or a calendar event dropped on the canvas, with the day under
    /// the drop point.
    let onDropText: (String, Day) -> Void
    /// Set to an event to scroll it into view; reset once handled.
    @Binding var scrollTarget: UUID?
    @Binding var zoom: CGFloat
    @ViewBuilder let editor: () -> Editor

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("showTodayMarker") private var showToday = true
    @State private var gestureBaseZoom: CGFloat?
    @State private var dragTarget:
        (id: UUID, part: TimelineRenderer.EventHitPart, anchorDay: Day)?
    @State private var dragDelta = 0
    @State private var dropTargeted = false
    @State private var viewport = ViewportHandle()
    @State private var position = ScrollPosition()

    var body: some View {
        let dark = colorScheme == .dark

        GeometryReader { geo in
            // On a phone a full row would be unreadably small: show as many
            // days per row as fit at full size instead (the document's own
            // days per row is unchanged)
            let rowDays = UIDevice.current.userInterfaceIdiom == .phone
                ? Int((geo.size.width - 48 - 108) / 30) + 1 : nil
            let renderer = TimelineRenderer(config: config, layout: .continuous, rowDays: rowDays)
            let canvas = renderer.canvasSize
            // 100% fits a full row to the width; shorter timelines share
            // that scale (and sit centered) rather than filling it
            let displayWidth =
                canvas.width * max(geo.size.width - 48, 200) * zoom / renderer.fullRowWidth
            let scale = displayWidth / canvas.width
            // The canvas's top-left in the scroll content (centered when
            // narrower than the view, plus the 24pt padding)
            let canvasOrigin = CGPoint(
                x: max(0, (geo.size.width - displayWidth - 48) / 2) + 24, y: 24)

            ScrollView([.horizontal, .vertical]) {
                Color.clear
                    .frame(width: displayWidth, height: canvas.height * scale)
                    .contentShape(Rectangle())
                    .gesture(HoldToDrag { state, location in
                        handleHold(
                            state, at: location, renderer, scale: scale,
                            canvasHeight: canvas.height)
                    })
                    .sensoryFeedback(.impact, trigger: dragTarget?.id) { _, new in
                        new != nil  // picked up
                    }
                    .sensoryFeedback(.selection, trigger: dragDelta)
                    // Drag an event in from Calendar, or text from Notes etc.
                    .onDrop(of: EventDrop.textTypes, isTargeted: $dropTargeted) {
                        providers, location in
                        guard let provider = providers.first else { return false }
                        let day = renderer.day(at: CGPoint(
                            x: location.x / scale, y: canvas.height - location.y / scale))
                        EventDrop.loadText(from: provider) { text in
                            guard let text,
                                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            else { return }
                            DispatchQueue.main.async { onDropText(text, day) }
                        }
                        return true
                    }
                    .overlay {
                        if dropTargeted {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Color.accentColor, lineWidth: 2)
                        }
                    }
                    .onTapGesture { location in
                        // View points are top-left; the renderer's bottom-left
                        let point = CGPoint(
                            x: location.x / scale, y: canvas.height - location.y / scale)
                        if let hit = renderer.eventHit(at: point) {
                            onTapEvent(hit.id)
                        } else if let day = renderer.dayColumn(at: point) {
                            onTapDay(day)
                        }
                    }
                    // Held long enough to drag: highlight what moves — a glow
                    // on the dot or bar, or a knob on the grabbed bar end
                    .overlay(alignment: .topLeading) {
                        ZStack(alignment: .topLeading) {
                            Color.clear  // canvas-sized: guides measure from its corner
                            if let target = dragTarget {
                                ForEach(
                                    Array(renderer.pickUpShapes(for: target.id, part: target.part)
                                        .enumerated()),
                                    id: \.offset
                                ) { _, shape in
                                    // Big enough to show around a fingertip
                                    let width = max(shape.width * scale + 24, 60)
                                    let height = max(
                                        shape.height * scale + 24,
                                        shape.width > shape.height && target.part == .whole
                                            ? 44 : 60)
                                    // Placed by alignment guides, not .position
                                    // (which makes the frame canvas-sized), so
                                    // it grows and shrinks around itself
                                    // instead of sliding toward the middle
                                    PickUpMark(isEnd: target.part != .whole)
                                        .frame(width: width, height: height)
                                        .alignmentGuide(.leading) { _ in
                                            width / 2 - shape.midX * scale
                                        }
                                        .alignmentGuide(.top) { _ in
                                            height / 2 - (canvas.height - shape.midY) * scale
                                        }
                                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                                }
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    // VoiceOver: the drawing is one flat view, so each event
                    // gets an element of its own, in time order; activating
                    // one opens its editor, as a tap does
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(config.title.isEmpty ? "Timeline" : config.title)
                    .accessibilityChildren {
                        let events = Dictionary(
                            config.events.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                        ForEach(renderer.eventLayouts(), id: \.id) { layout in
                            if let event = events[layout.id] {
                                // Accessibility before .position, which
                                // would stretch the element to the canvas
                                Rectangle()
                                    .frame(
                                        width: layout.frame.width * scale,
                                        height: layout.frame.height * scale)
                                    .accessibilityLabel(event.name)
                                    .accessibilityValue(event.spokenDetails)
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAction { onTapEvent(event.id) }
                                    .position(
                                        x: layout.frame.midX * scale,
                                        y: (canvas.height - layout.frame.midY) * scale)
                            }
                        }
                    }
                    .popover(
                        isPresented: $editorPresented,
                        attachmentAnchor: .rect(.rect(
                            anchor(renderer, scale: scale, canvasHeight: canvas.height))),
                        content: editor)
                    .padding(24)
                    // Top-aligned; leftover height collects at the bottom
                    .frame(
                        minWidth: geo.size.width, minHeight: geo.size.height,
                        alignment: .top)
            }
            .scrollPosition($position)
            .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])  // no wobble when it fits (100%)
            // Center the event, within the content. (A point, not
            // ScrollViewReader: its scrollTo centered the whole canvas.)
            .onChange(of: scrollTarget) {
                guard let id = scrollTarget else { return }
                scrollTarget = nil
                guard let marker = renderer.eventLayouts().first(where: { $0.id == id })?.marker
                else { return }
                let content = CGSize(
                    width: max(geo.size.width, displayWidth + 48),
                    height: max(geo.size.height, canvas.height * scale + 48))
                let x = canvasOrigin.x + marker.x * scale - geo.size.width / 2
                let y = canvasOrigin.y + (canvas.height - marker.y) * scale - geo.size.height / 2
                position.scrollTo(point: CGPoint(
                    x: min(max(x, 0), content.width - geo.size.width),
                    y: min(max(y, 0), content.height - geo.size.height)))
            }
            // The drawing sits behind the scroll view and follows it; the
            // content above is transparent and takes the gestures
            .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: {
                _, offset in viewport.scroll(to: offset)
            }
            // Under the toolbar too, like the scroll view itself, whose
            // content offset counts from there
            .background(
                ViewportCanvas(
                    handle: viewport, config: config, rowDays: rowDays, dark: dark,
                    showToday: showToday,
                    scale: scale, canvasOrigin: canvasOrigin)
                .ignoresSafeArea())
        }
        .background(Color(hex: dark ? "#1B1B20" : "#FAFAFC"))
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if gestureBaseZoom == nil { gestureBaseZoom = zoom }
                    zoom = ((gestureBaseZoom ?? 1) * value.magnification)
                        .clamped(to: Self.zoomRange)
                }
                .onEnded { _ in gestureBaseZoom = nil })
    }

    /// Hold, then drag: the event follows the finger a day at a time (delta
    /// = days from the day grabbed to the day under the finger, so dragging
    /// to another row works too). A cancelled hold ends the drag where it
    /// is, so its undo step and snapshot still close.
    private func handleHold(
        _ state: UIGestureRecognizer.State, at location: CGPoint,
        _ renderer: TimelineRenderer, scale: CGFloat, canvasHeight: CGFloat
    ) {
        // View points are top-left; the renderer's bottom-left
        let point = CGPoint(x: location.x / scale, y: canvasHeight - location.y / scale)
        switch state {
        case .began:
            guard let hit = renderer.eventHit(at: point) else { return }
            withAnimation(.spring(duration: 0.25, bounce: 0.4)) {
                dragTarget = (hit.id, hit.part, renderer.day(at: point))
            }
            dragDelta = 0
        case .changed:
            guard let target = dragTarget else { return }
            dragDelta = target.anchorDay.days(until: renderer.day(at: point))
            onMoveEvent(target.id, target.part, dragDelta, false)
        case .ended, .cancelled, .failed:
            guard let target = dragTarget else { return }
            onMoveEvent(target.id, target.part, dragDelta, true)
            withAnimation(.easeOut(duration: 0.15)) { dragTarget = nil }
            dragDelta = 0
        default:
            break
        }
    }

    /// The renderer's editor anchor in this view's top-left coordinates.
    private func anchor(
        _ renderer: TimelineRenderer, scale: CGFloat, canvasHeight: CGFloat
    ) -> CGRect {
        guard let id = editingEventID, let r = renderer.editorAnchor(for: id)
        else { return .zero }
        return CGRect(
            x: r.minX * scale, y: (canvasHeight - r.maxY) * scale,
            width: 1, height: max(r.height * scale, 1))
    }
}

/// The picked-up highlight: a glowing ring around a dot or bar, sized to
/// show around a fingertip, with a knob on a bar end being resized.
private struct PickUpMark: View {
    let isEnd: Bool

    var body: some View {
        ZStack {
            Capsule()  // a circle around a dot or bar end
                .fill(Color.accentColor.opacity(0.15))
                .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: 2.5))
                .shadow(color: Color.accentColor.opacity(0.5), radius: 6)
            if isEnd {
                Circle()  // the knob, on the end itself
                    .fill(.white)
                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 3))
                    .frame(width: 16, height: 16)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            }
        }
    }
}

/// A UIKit long press. SwiftUI's long-press-then-drag gesture stops the
/// canvas's ScrollView from scrolling at all (even as a simultaneous
/// gesture); UIKit's fails as soon as the finger moves before the hold
/// completes, leaving plain drags to the scroll view.
private struct HoldToDrag: UIGestureRecognizerRepresentable {
    let onChange: (UIGestureRecognizer.State, CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.3
        return recognizer
    }

    func handleUIGestureRecognizerAction(
        _ recognizer: UILongPressGestureRecognizer, context: Context
    ) {
        onChange(recognizer.state, context.converter.localLocation)
    }
}

/// Draws the visible part of the canvas into a view the size of the
/// viewport, behind the scroll view, on the main thread. Memory follows the
/// screen, not the canvas. (A CATiledLayer inside the scroll view rendered
/// tiles on a background thread whose Core Animation commits could lay out
/// UIKit windows off the main thread, crashing when the keyboard was
/// mid-animation.)
private struct ViewportCanvas: UIViewRepresentable {
    let handle: ViewportHandle
    let config: TimelineConfig
    let rowDays: Int?
    let dark: Bool
    let showToday: Bool
    let scale: CGFloat
    /// The canvas's top-left corner in scroll-content coordinates.
    let canvasOrigin: CGPoint

    func makeUIView(context: Context) -> ViewportView {
        let view = ViewportView()
        handle.view = view
        return view
    }

    func updateUIView(_ view: ViewportView, context: Context) {
        view.show(config: config, rowDays: rowDays, dark: dark, showToday: showToday)
        view.scale = scale
        view.canvasOrigin = canvasOrigin
        view.setNeedsDisplay()
    }
}

/// Passes scroll offsets straight to the drawing view. Not observed by
/// SwiftUI, so scrolling doesn't re-run the canvas body (which rebuilds the
/// renderer's layout).
private final class ViewportHandle {
    weak var view: ViewportView?

    func scroll(to offset: CGPoint) {
        view?.offset = offset
        view?.setNeedsDisplay()
    }
}

private final class ViewportView: UIView {
    var offset: CGPoint = .zero
    var scale: CGFloat = 1
    var canvasOrigin: CGPoint = .zero
    private var renderer: TimelineRenderer?
    private var background = TimelineRenderer.cg("#FAFAFC")
    private var shown: (config: TimelineConfig, rowDays: Int?, dark: Bool, showToday: Bool)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false  // SwiftUI takes the taps
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Rebuilds the renderer only when the drawing changes.
    func show(config: TimelineConfig, rowDays: Int?, dark: Bool, showToday: Bool) {
        if let shown, shown.config == config, shown.rowDays == rowDays, shown.dark == dark,
           shown.showToday == showToday { return }
        shown = (config, rowDays, dark, showToday)
        renderer = TimelineRenderer(
            config: config, layout: .continuous,
            theme: dark ? .dark : .light, showToday: showToday, rowDays: rowDays)
        background = TimelineRenderer.cg(dark ? "#1B1B20" : "#FAFAFC")
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setFillColor(background)
        ctx.fill(rect)
        guard let renderer else { return }
        // To the canvas's place on screen, flipped to the renderer's
        // bottom-left origin; drawPage skips rows outside the clip
        let height = renderer.canvasSize.height * scale
        ctx.translateBy(x: canvasOrigin.x - offset.x, y: canvasOrigin.y - offset.y + height)
        ctx.scaleBy(x: scale, y: -scale)
        renderer.drawPage(0, in: ctx)
    }
}
