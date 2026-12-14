# Timeline — project guide

Native SwiftUI macOS app (and an iPad/iPhone app in progress) for `.timeline`
documents (plain YAML). Renders visual timelines (dots for single days, bars
for ranges) to a live canvas, PDF, PNG, print, and Quick Look. Also ships an MCP server and Claude plugin. GPLv3,
public at github.com/philipbl/timeline.

Toolchain: the Mac app is Swift Package Manager only — Command Line Tools are
enough — Swift 6.x, macOS 26 SDK; deployment targets macOS 14 / iOS 17 (the
package) / iPadOS 18 (the iPad app, for `UIGestureRecognizerRepresentable`).
Package is in `TimelineApp/` (dependencies: Yams, and llama.cpp as a prebuilt
`binaryTarget` xcframework pinned to a release — no Xcode/Metal compile). The
iPad app is the one Xcode project, `TimelineiOS/Timeline.xcodeproj` (needs
Xcode), a thin app target over the package's `TimelineCore` and `TimelineUI`
products.
The old Python/ReportLab CLI (`timeline.py`) is gone; renderer comments that
mention it are historical.

## Current state

- Latest release: **v2.4.0** (2026-11-12) — import events from images
  (Gemma 4 on-device, review sheet), ⌘N adds an event, recent documents
  survive updates, PDF/PNG drag-out works in Chromium apps. v2.3.x added
  click-an-empty-day-to-add and tentative events and drew the canvas
  directly instead of as a bitmap (~430–770 MB → ~96 MB). `main` is the
  release branch.
- Unreleased on `main` since v2.4.0 (Mac): no extra Untitled window beside
  restored documents, every timeline at the same scale at 100%, find
  scrolls to the event and closes the editor, no wobble when the canvas
  fits, new timelines span three weeks from today at 21 days per row,
  .ics export (File › Export as Calendar…; iOS Share menu; `--render
  x.ics`; MCP `render_timeline`) and dropping a multi-event .ics adds
  them all.
- iPad and iPhone app on `main` (unreleased, not distributed yet,
  version 0.1, bundle ID `com.philipbl.timeline.ios`, device family 1,2).
  iPhone: rows show as many days as fit at full size (`rowDays` in the
  renderer, ~9 portrait / ~20 landscape; the document's days per row is
  unchanged), popovers become content-fitted sheets (`popoverFrame()`), and
  the toolbar puts New Event before Share/Settings because items in the "…"
  overflow lose a Menu's primary action. Works: document
  browser (Files / On My iPad › Timeline), the canvas (vector drawing of
  the visible part, pinch zoom 100–300% saved per document, light/dark), tap
  an event to edit in a popover, tap an empty day to add, + with quick add
  (long-press + to paste an event), timeline settings, undo/redo buttons,
  press-and-hold then drag to move an event or resize a bar end (one undo
  step; a plain drag scrolls), share PDF/image, print, copy image, drop
  text or calendar events on the canvas, Find Event (behind a magnifying
  glass), a glow/knob showing what a hold picked up, a colorful browser
  screen,
  hardware-keyboard shortcuts (`Commands.swift`), app settings in the
  Settings app (`Settings.bundle`), thumbnails in Files, VoiceOver (one
  element per event), sharing an .ics calendar file. Not built yet: image import (Gemma left out: the
  pinned llama.cpp build has no Simulator slice and the model is 5 GB),
  `timeline://` links (iOS can't open a document in a DocumentGroup from
  code, and the sandbox limits paths to the app's folder — App Intents
  would be the way), auto-scroll while dragging near an edge, finger-sized
  hit slop (bar ends use the Mac's 8pt handles, scaled by zoom). iCloud:
  documents in iCloud Drive work through the document browser, on devices
  too (version conflicts resolved on open, newest wins). On iPhone,
  Timeline Settings still shows the document's days per row, not the
  fewer the phone shows.
- Deferred ideas (discussed, not built): drag across empty days to create a
  range event; a hover cue showing which day a click would add.
- Known gaps: no VoiceOver on the Mac canvas (one flat drawing — biggest
  gap; the iPad's per-event elements from `eventLayouts()` would carry over); no
  canvas keyboard navigation or multi-select; no
  `LSApplicationCategoryType` in `Info.plist`.

## Build / test / run

```bash
make app        # assemble + sign build/Timeline.app (also runs lsregister)
make run-app    # build + launch
make test       # in-binary self-test suite (TimelineApp --self-test, debug only)
make docs       # regenerate docs/*.png golden images (CI compares against these)
make icon       # regenerate AppIcon.icns (+ the iPad's full-bleed AppIcon.png) / DocIcon.icns (make doc-icon) from scripts/
# iPad app for the Simulator (also builds TimelineCore/TimelineUI for iOS; CI runs this)
xcodebuild -project TimelineiOS/Timeline.xcodeproj -scheme Timeline \
  -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO
```

On a device: open `TimelineiOS/Timeline.xcodeproj`, pick a team under
Signing & Capabilities, run. Files in the app's sources folder
(`TimelineiOS/Timeline/`) join the target automatically (synchronized folder),
so adding one doesn't touch the project file.

There is no XCTest/swift-testing (no Xcode). Tests live in `SelfTests.swift` and
run via `--self-test`; add one `test("…")` per behavior. Other CLI modes of the
same binary:

- `--render in.timeline out.png|pdf [--dark]` — headless render
- `--compare a.png b.png <tolerance>` — golden-image diff (used by CI)
- `--mcp` — MCP server over stdio
- `--extract-events file… [--basic]` — run image import headlessly (Gemma if
  downloaded); the way to check extraction without driving the UI
- `--import-sheet file…` (debug only) — the import sheet alone in an unfocused
  window, running for real; prints the window number for
  `screencapture -l <n>`. The way to look at the sheet without driving the UI

After a code change: `make test`. For renderer changes, `--render` a fixture
(scratch `.timeline` file) and look at the PNG in light and dark, then
`make docs` if `example.timeline` output changed. For UI changes, `make app`
and launch on a **scratch copy** of a document; don't drive the app with
synthetic mouse/keyboard events (it misfires on the maintainer's live
session) — have the maintainer try the interaction. Quitting/relaunching
Timeline closes every open document window, so ask first.

The iPad app is different: the Simulator is isolated, so drive it yourself
(build with `-destination 'platform=iOS Simulator,id=<udid>'`, install and
launch, tap, screenshot). Injected taps on switches need a ~0.15 s press; a
bare tap can miss. Drop a test document into the app's folder with
`cp x.timeline "$(xcrun simctl get_app_container <udid> com.philipbl.timeline.ios data)/Documents/"`.

## Architecture

Three layers:

- `Sources/TimelineCore` (library: `TimelineRenderer`, `Models`, `ConfigYAML`,
  `USHolidays`, `EventParser`, `Exporter`): no AppKit or SwiftUI; used by the Mac app,
  both Quick Look extensions and the iPad app.
- `Sources/TimelineUI` (library: `TimelineDocument`, `EventEditor`,
  `EditorControls`, `TimelineSettings`, `EventIntelligence`, `Sharing`,
  `EventDrop`): SwiftUI shared
  by the Mac and iPad apps. Platform differences are `#if os(macOS)` inside
  these files (iOS: native switches, regular-size controls, 360pt popovers).
- `Sources/TimelineApp` (the Mac app) and `TimelineiOS/Timeline` (the iPad
  app: `TimelineiOSApp`, `DocumentView` — toolbar and editor state mirroring
  `ContentView`'s — `TimelineCanvas` — a transparent SwiftUI scroll view
  taking taps, pinch and drops over a view behind it that draws the visible
  part of the canvas — `Commands`, and `Settings.bundle`; plus a
  `TimelineThumbnail` extension target compiling the Mac's
  `ThumbnailProvider.swift`).

Anything used across modules is `public` (the iPad project is outside the
package, so `package` access can't reach it). Structs the apps create need an
explicit `public init`, because synthesized memberwise inits are internal.

| File | Role |
|---|---|
| `TimelineRenderer.swift` | Core Graphics / Core Text renderer, PDF-style bottom-left coordinates. Layout, drawing, hit testing (`eventHit`, `day(at:)`, `dayColumn(at:)`). Shared by preview, export, print, Quick Look, MCP. Single source of truth. Two layouts: `.paged` (letter landscape PDF/print) and `.continuous` (canvas/PNG). |
| `Models.swift` | `Day` (timezone-free), `TimelineConfig`, `TimelineEvent`, `CustomHoliday`, config mutations (`shiftingEvent`, `removingEvent`, `duplicatingEvent`). |
| `ConfigYAML.swift` | Parse via Yams; serialize **by hand**. |
| `TimelineDocument.swift` | `ReferenceFileDocument`; all edits go through `document.update(_:undoManager:)` for undo. |
| `ContentView.swift` | Window: canvas, + button, toolbar (settings popover, focus, export, share), find panel, editor state, export/print, live reload from disk (`FileWatcher`), per-document zoom/focus saved in UserDefaults. |
| `PreviewView.swift` | Canvas: the renderer draws vectors straight into an `NSView` (`CanvasDrawing`; AppKit tiles it, so memory tracks the window, not the canvas); a transparent SwiftUI shape on top takes click/drag/drop/hover; the `EditorPopover` (hand-rolled `NSPopover`). |
| `EventEditor.swift` | Event form (quick-add NL field for + events, name, dates, Done/Important/Tentative, color, notes). |
| `EditorControls.swift` | Shared controls: `DayPicker`, `OptionalDayRow`, `CustomPaletteEditor`, `HolidayRow`, `Color(hex:)`, `EditorSwitchStyle`. |
| `TimelineSettings.swift` | Per-document settings popover (title, dates, days per row, shading, palette, custom holidays). |
| `Settings.swift` | App settings window (⌘,): `showTodayMarker`, `useAppleIntelligence`, `defaultPalette` (for new docs). |
| `Commands.swift` | Menu commands + shortcuts, routed to the key window via `focusedSceneValue(\.timelineActions)`. |
| `EventParser.swift` / `EventIntelligence.swift` | Deterministic NL parser (tested) + `.ics` parsing (every VEVENT; nested VALARMs skipped); optional Apple Intelligence parser (off by default — nondeterministic). |
| `EventSearch.swift` | ⌘F find panel. |
| `Exporter.swift` / `Sharing.swift` | PDF/PNG/.ics output; `ShareLink`/drag-out `Transferable`. .ics UIDs hash title + name (+ repeat index), since event IDs aren't saved. |
| `ImageImport.swift` | Image/PDF import pipeline: drop/paste inputs → pages, Vision OCR, Gemma prompt + reply parsing (`NAME \| START \| END \| WEEKDAY \| NOTES`), year resolution (MM-DD → next occurrence; weekday mismatch flagged, not "fixed"), basic EventParser fallback, duplicate/out-of-range checks, `adding` (one undo step, stretches explicit bounds). |
| `Gemma.swift` | `GemmaModel` (download from a pinned Hugging Face revision, SHA-256 check, Settings state; files in `~/Library/Application Support/Timeline/Models`) and `GemmaRunner` actor (llama.cpp + mtmd: image + prompt → reply, thinking on, greedy). |
| `ImportSheet.swift` | `ImportSession` (runs pages, streams rows, falls back on Gemma failure) and the review sheet; while reading, `ScanPreview` shows the page with Vision's text boxes and a sweeping scan line (static with Reduce Motion). |
| `MCPServer.swift` | `--mcp` JSON-RPC server; tools `create_timeline`, `read_timeline`, `add_events`, `update_event`, `remove_event`, `add_holiday`, `set_timeline_options`, `render_timeline`. |
| `DeepLink.swift` | `timeline://add-event` and `timeline://open`. |
| `Main.swift` | Entry point: CLI modes, else the SwiftUI app. |

Quick Look targets (`Sources/TimelineQuickLook`, `Sources/TimelineThumbnail`)
depend on `TimelineCore`; check them headlessly with
`qlmanage -x -t -s 512 -o <dir> example.timeline` (without `-x` it hangs).
Plugin: `.claude-plugin/` (plugin + marketplace), `.mcp.json` →
`bin/timeline-mcp.sh`, `skills/timeline/SKILL.md`.

## `.timeline` format

Top level: `title`, `timeline_start`, `timeline_end` (omit both → bounds come
from events and past days aren't crossed off), `days_per_row` (3–60),
`shade_weekends`, `shade_holidays`, `palette` (name or list of hex),
`custom_holidays`, `events`. Event keys: `name`, `start`, `end` (makes a bar),
`done`, `important`, `tentative`, `notes`, `color`.

How flags render: done → gray + strikethrough; important → box around label;
tentative → hollow ring / dashed bar over a faint tint, italic label dimmed by
`Theme.tentativeAlpha`, with the axis clipped out from under the marker.
Unnamed events aren't drawn and take no palette slot (palette colors are
assigned chronologically).

**Adding an event field** touches: `Models` (property + `TimelineEvent`'s `public init`), `ConfigYAML` (parse + serialize),
`EventEditor`, `MCPServer` (`add_events` + `update_event` schemas and
handlers), `DeepLink`, renderer, `README.md`, `skills/timeline/SKILL.md`, and
the YAML/MCP round-trip tests in `SelfTests`.

## Canvas interactions

- Zoom 100% fits a **full row** to the window (`TimelineRenderer.fullRowWidth`),
  not the canvas's actual width, so every timeline shows at the same scale;
  one shorter than a row sits centered instead of stretching. Same on iPad;
  on iPhone a "row" is the narrower one that fits at full size. No bounce
  when the canvas fits (`scrollBounceBehavior(.basedOnSize, axes:)` — the
  default axes are vertical only).
- Click an event → editor popover on the canvas. Drag an event to move it;
  drag a bar end to resize (one undo step per drag).
- Click empty space in a row's band (label area above the axis through the
  date labels below) → new event on that day, editor anchored there, no
  quick-add field, name field focused. Range bars sit on the axis and stack
  **upward**, so the date labels are never covered — clicking them always
  adds, even under a multi-day bar.
- While an editor is open, an empty click only closes it (never adds).
- "+" button or ⌘N (New Event; New Timeline is ⇧⌘N) → new event on today,
  editor anchored to the button (⌘N leaves focus mode to show it), with the
  quick-add field. Return there fills the fields once, then the field hides
  and Name takes focus. Return in the name field closes the editor;
  ⌘Return closes from anywhere.
- New events left blank are discarded on close; Escape discards a new event
  and just closes an existing one. Editor state in `ContentView`:
  `editingEventID`, `isNewEvent` (+ button), `isNewOnCanvas` (click-added).
- Drop text / calendar events (`.ics`) on the canvas → parsed into an event
  (an `.ics` with several events adds them all in one undo step, no editor).
  ⇧⌘V creates one from clipboard text; ⇧⌘C copies the image.
- Drop/paste (⇧⌘V) images or PDFs → import sheet (rows stream in; check,
  edit, import). First time without the model: alert offering the Gemma
  download; "Not Now" is remembered (`gemmaDownloadDeclined`) and uses the
  basic importer. Intel Macs always use the basic importer.

## Patterns & gotchas

- Colors must be sRGB (`CGColor(srgbRed:)`) or the canvas mismatches SwiftUI.
- Renderer text uses **CoreText** attribute keys, not AppKit — the Quick Look
  appex targets don't link AppKit (`-e _NSExtensionMain` linker hack).
- The editor popover (`PreviewView.EditorPopover`) is a hand-rolled `NSPopover`
  with `behavior = .applicationDefined` (survives app switches; repositions in
  place when the edited event changes, otherwise stays put). Its host view is
  click-through (`hitTest` → nil). Its `anchorRect` is in bottom-left canvas
  coordinates. Size it with `NSHostingController.sizingOptions =
  [.preferredContentSize]`. Editor toggles use a pure-SwiftUI
  `EditorSwitchStyle`, because AppKit `NSSwitch` renders inactive-gray on first
  show inside an `.applicationDefined` popover.
- Don't go back to rendering the canvas as one bitmap `Image`: SwiftUI and
  CoreAnimation hold ~3 copies, which reached 430–770 MB for a year-long
  timeline. `drawPage` skips rows outside the clip so tile redraws stay
  cheap. Measure with `footprint <pid>`.
- iPad canvas drawing: not a `CATiledLayer` inside the scroll view — it
  draws tiles on a background thread whose Core Animation commits can lay
  out UIKit windows off the main thread (crashed when the keyboard
  animated). A plain view behind the scroll view draws the visible rect
  from `onScrollGeometryChange`'s offset (~2 ms a frame).
- iPad scroll-to: `ScrollViewReader.scrollTo` in the 2-axis scroll view
  centered the whole canvas (it centers the ForEach element's frame, which
  `.position` stretches); `ScrollPosition.scrollTo(point:)` with a computed,
  clamped center works. Scroll after the search keyboard has gone: its
  inset changing resets the offset.
- iPad popovers: focus set in `onAppear` is dropped on a device while the
  popover animates in (the Simulator keeps it, so it looks fine there);
  `EventEditor` waits ~0.4 s on iOS. A plain write to an open document's
  file isn't picked up on iPad (only coordinated writes, as iCloud makes,
  might be) — no file watcher there yet.
- The document browser screen is a `DocumentGroupLaunchScene`; the system
  picks its title color (a foreground style on the title is ignored).
- iCloud conflicts: when two devices save a document before syncing, iOS
  holds it back until the conflict is resolved, and DocumentGroup has no UI
  for that — the document loads, even appears to SwiftUI, but never shows,
  and New Document greys out. `DocumentView` keeps the newest version on
  open. Check a Mac copy with `NSFileVersion.unresolvedConflictVersionsOfItem`.
- Find's magnifier is a toolbar button that adds the `.searchable` field on
  a background view; iPadOS 26's `.searchToolbarBehavior(.minimize)` logs an
  Auto Layout "exceeds internal limits" warning whenever a document opens.
- iPadOS refuses programmatic `UIPasteboard` reads from a button; pasting
  an event uses `PasteButton`. The Simulator has no VoiceOver, and SwiftUI
  builds no accessibility tree without it — check VoiceOver on a device.
- iPad canvas: SwiftUI's `LongPressGesture().sequenced(before: DragGesture())`
  on ScrollView content stops the ScrollView scrolling at all, even as a
  `simultaneousGesture` (iPadOS 27). The hold-to-drag is a UIKit
  `UILongPressGestureRecognizer` via `UIGestureRecognizerRepresentable`
  instead: it fails when the finger moves early, so swipes scroll, and it
  reports `.cancelled`, which ends the drag (closing its undo step).
- Launch: SwiftUI's DocumentGroup opens an untitled window by itself and
  ignores `applicationShouldOpenUntitledFile`, so restored documents got an
  extra Untitled. On macOS 15+ the scene's launch window is suppressed
  (`TimelineAppMain`; `TimelineAppMainLegacy` keeps macOS 14) and
  `applicationDidFinishLaunching` opens the new document only for the
  "open application" Apple event with nothing restored
  (`launchIsDefaultUserInfoKey` is useless: false even for a plain launch).
  Test launch behavior with a throwaway copy (own bundle ID, LSHandlerRank
  None, no PlugIns) started via `open -a`: a binary run from Terminal gets
  no launch event, and a force-killed copy has its windows restored by
  macOS on the next launch, so have it quit itself.
- No double-click handler on the canvas: pairing it with single-click delays
  every click ~0.3 s.
- In Swift, `"\r\n"` is a **single Character** — split lines on `\.isNewline`,
  not by comparing to `"\r"`/`"\n"` (real `.ics` files are CRLF).
- Image drag-out lives on the export **toolbar buttons** (`.onDrag`), not the
  canvas — the canvas drag gesture is reserved for moving events.
- `timeline://` only acts on `.timeline` files (the scheme is web-reachable and
  rewrites the target). The renderer clamps the span (~12 years) so a crafted/typo
  date range can't produce a giant bitmap.
- Multiple `Timeline.app` copies in different paths (worktrees, Trash) hijack
  Quick Look via LaunchServices; `make app` re-registers the active build.
- `ConfigYAML.serialize` folds newlines in notes to spaces on reload (minor);
  document autosave drops YAML comments.
- `bin/timeline-mcp.sh` builds the release binary only if it's missing, so a
  stale binary keeps serving old tools — `swift build -c release` after MCP
  changes. Installed plugins are a cached snapshot: bump
  `.claude-plugin/plugin.json` `version` and run `claude plugin update`.
- Gemma: chosen by a bake-off (Nov 2026) over Apple's on-device model —
  image + OCR text with thinking on got 7/7 on real photos; image-only or
  thinking-off missed events, and Apple's model ignored the output format.
  Thinking costs ~25 s per image on an M3 Pro.
- llama.cpp's C API can't run Jinja, so `GemmaRunner` hand-writes Gemma 4's
  chat format (`<|turn>…<turn|>`; `<|think|>` in the system turn enables
  thinking; the answer follows `<channel|>`). Re-check it if the model or
  llama.cpp release changes. Bumping llama.cpp: new URL + checksum in
  `Package.swift` (the `sha256` of the zip).
- `GGML_METAL_NO_RESIDENCY` is set before the llama backend starts:
  residency sets assert at exit if a model is still loaded, so quitting
  mid-import would crash.
- `make app` signs ad-hoc with `identifier "com.philipbl.timeline"` as the
  designated requirement. The default ad-hoc requirement is the build's
  cdhash, and `sharedfilelistd` wipes the app's recent documents (Dock
  menu, Open Recent) whenever a build doesn't match it. Tradeoff: anything
  signed with that identifier satisfies it, including for privacy (TCC)
  grants.
- `make app` copies `llama.framework` into `Contents/Frameworks` and signs
  it; the executable has an `@executable_path/../Frameworks` rpath.
- CI runners may have older Xcode — guard macOS-26-only APIs with `#if compiler`
  + `#available`.

## Conventions

- Commit per fix/feature (Conventional Commits); work on feature branches and
  merge into `main` with `--no-ff` (`Merge <feature>` messages).
- Release: annotated tag `git tag -a vX.Y.Z -m "vX.Y.Z — summary"`, push
  `main` and the tag. The tag triggers `.github/workflows/release.yml` (builds
  `Timeline.zip`, ad-hoc signed, GitHub release); `make app` reads the version
  from `git describe`. CI (`ci.yml`) on `main`/PRs builds, runs the self-tests,
  and compares the example render to `docs/example.png`.
- Versioning by user expectation: a redesign is a major bump (v2.0.0), additive
  features minor, fixes to obviously expected behavior patch — even when the fix
  is new code.
