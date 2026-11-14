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
    @ViewBuilder let editor: () -> Editor

    @Environment(\.colorScheme) private var colorScheme
    @State private var zoom: CGFloat = 1
    @State private var gestureBaseZoom: CGFloat?
    @State private var dragTarget:
        (id: UUID, part: TimelineRenderer.EventHitPart, anchorDay: Day)?
    @State private var dragDelta = 0
    @State private var dropTargeted = false

    var body: some View {
        let dark = colorScheme == .dark
        let renderer = TimelineRenderer(config: config, layout: .continuous)
        let canvas = renderer.canvasSize

        GeometryReader { geo in
            // 100% fits a full row to the width; shorter timelines share
            // that scale (and sit centered) rather than filling it
            let displayWidth =
                canvas.width * max(geo.size.width - 48, 200) * zoom / renderer.fullRowWidth
            let scale = displayWidth / canvas.width

            ScrollView([.horizontal, .vertical]) {
                Color.clear
                    .frame(width: displayWidth, height: canvas.height * scale)
                    .contentShape(Rectangle())
                    .background(TiledCanvas(config: config, dark: dark))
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
        }
        .background(Color(hex: dark ? "#1B1B20" : "#FAFAFC"))
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if gestureBaseZoom == nil { gestureBaseZoom = zoom }
                    zoom = min(max((gestureBaseZoom ?? 1) * value.magnification, 0.25), 3)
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
            dragTarget = (hit.id, hit.part, renderer.day(at: point))
            dragDelta = 0
        case .changed:
            guard let target = dragTarget else { return }
            dragDelta = target.anchorDay.days(until: renderer.day(at: point))
            onMoveEvent(target.id, target.part, dragDelta, false)
        case .ended, .cancelled, .failed:
            guard let target = dragTarget else { return }
            onMoveEvent(target.id, target.part, dragDelta, true)
            dragTarget = nil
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

/// Draws the renderer's vectors into a CATiledLayer, so only the tiles on
/// screen are rasterized and memory tracks the screen, not the canvas (a
/// whole-canvas bitmap reached hundreds of MB on the Mac).
private struct TiledCanvas: UIViewRepresentable {
    let config: TimelineConfig
    let dark: Bool

    func makeUIView(context: Context) -> TiledView { TiledView() }

    func updateUIView(_ view: TiledView, context: Context) {
        view.show(config: config, dark: dark)
    }

    final class TiledView: UIView {
        override class var layerClass: AnyClass { NoFadeTiledLayer.self }

        // CATiledLayer draws tiles on background threads: what they read
        // sits behind the lock.
        private let lock = NSLock()
        private var renderer: TimelineRenderer?
        private var background: CGColor?
        private var size: CGSize = .zero

        private var shown: (config: TimelineConfig, dark: Bool)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false  // SwiftUI takes the taps
            (layer as? CATiledLayer)?.tileSize = CGSize(width: 512, height: 512)
        }

        required init?(coder: NSCoder) { fatalError() }

        /// Redraws only when the drawing changes, not on every SwiftUI
        /// update (opening the editor, say).
        func show(config: TimelineConfig, dark: Bool) {
            if let shown, shown.config == config, shown.dark == dark { return }
            shown = (config, dark)
            let renderer = TimelineRenderer(
                config: config, layout: .continuous,
                theme: dark ? .dark : .light, showToday: true)
            let background = TimelineRenderer.cg(dark ? "#1B1B20" : "#FAFAFC")
            lock.withLock {
                self.renderer = renderer
                self.background = background
            }
            setNeedsDisplay()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let newSize = bounds.size
            let changed = lock.withLock {
                defer { size = newSize }
                return size != newSize
            }
            if changed { setNeedsDisplay() }  // zoomed
        }

        override func draw(_ rect: CGRect) {
            let (renderer, background, size) = lock.withLock {
                (self.renderer, self.background, self.size)
            }
            guard let renderer, let ctx = UIGraphicsGetCurrentContext(), size.width > 0
            else { return }
            if let background {
                ctx.setFillColor(background)
                ctx.fill(rect)
            }
            // Flip to the renderer's bottom-left origin
            let scale = size.width / renderer.canvasSize.width
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: scale, y: -scale)
            renderer.drawPage(0, in: ctx)
        }
    }

    /// Tiles appear at once instead of fading in on every redraw.
    final class NoFadeTiledLayer: CATiledLayer {
        override class func fadeDuration() -> CFTimeInterval { 0 }
    }
}
