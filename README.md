# Timeline

A native Mac app for creating timeline PDFs and images. Edit events in a
form, watch the timeline render live, and export to PDF, PNG, or a
calendar file.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/example-dark.png">
  <img alt="Example timeline" src="docs/example.png">
</picture>

## Features

- **Live preview** — the timeline re-renders as you type, with pinch
  zoom and panning; follows the system light/dark appearance
- **Point & range events** — dots for single days, bars for ranges;
  events sharing a day split the dot into half-circles
- **Smart layout** — wraps long timelines across rows, stacks
  overlapping ranges, and keeps labels from colliding (leader lines
  connect raised labels to their markers)
- **Weekends & holidays** — US federal holidays and weekends are shaded
  with names printed under the dates; add custom holidays, or turn
  shading off
- **Color palettes** — bright (default), muted, and jewel palettes;
  colors assign chronologically so neighboring events never match, with
  per-event overrides
- **Done events** — struck through and grayed out
- **Tentative events** — hollow dot or dashed bar, italic label
- **Import from images** — drop a photo of a flyer, an invitation, a
  screenshot, handwritten notes, or a PDF on the canvas (or paste one with
  ⇧⌘V) and review the dated events found in it before importing. Uses
  Google's Gemma 4 (E4B), downloaded on first use (~5.2 GB, Apple silicon)
  and run entirely on your Mac; without it, basic text recognition is used.
  Manage the model in Settings
- **Export** — paged PDF (US letter, landscape), single PNG at up to
  288 dpi, or an .ics calendar file (File › Export as Calendar…) that
  Calendar, Google Calendar, and Outlook import as all-day events.
  Dropping an .ics file on the canvas adds its events
- **Finder integration** — custom document icon and Quick Look
  previews for .timeline files (select one and press Space)

## Installing

Grab **Timeline.zip** from the latest GitHub release, unzip, and drag
Timeline.app to Applications. Builds are ad-hoc signed: right-click →
Open on first launch.

Releases are cut by pushing a version tag:

```bash
git tag v1.0.0 && git push origin v1.0.0
```

## Building from source

Requires Xcode command line tools (Swift 6).

```bash
make app       # build build/Timeline.app
make run-app   # build and launch
make test      # run the self-test suite
```

## Documents

The app saves `.timeline` files — plain YAML, friendly to version
control (existing `.yaml` configs open via File > Open):

```yaml
title: "Project Timeline"
timeline_start: "2026-06-08"   # optional; defaults to today
timeline_end: "2026-07-20"     # optional; defaults to the last event
days_per_row: 22               # optional; days per timeline row
shade_weekends: true           # optional; default true
shade_holidays: true           # optional; default true
palette: "bright"              # optional; bright | muted | jewel | ocean |
                               #   sunset | forest, or a custom color list:
                               #   palette: ["#D62828", "#003049", "#588157"]

custom_holidays:
  - start: "2026-07-08"
    end: "2026-07-09"
    name: "Lab Retreat"

events:
  - name: "Submit Paper"
    start: "2026-06-18"
  - name: "Family Visiting"
    start: "2026-07-01"
    end: "2026-07-07"
    tentative: true            # not confirmed yet
  - name: "Big Deadline"
    start: "2026-06-18"
    important: true            # boxed label
    notes: "submit by 5pm"     # small gray line under the label
  - name: "Finished Task"
    start: "2026-06-09"
    done: true
    color: "#3A86FF"           # optional override
```

See [example.timeline](example.timeline) for a fuller example.

## Claude plugin

The repo is a Claude Code plugin: an MCP server for managing and
rendering timelines (PNG renders come back inline so the model can see
the result, PDF for print output) plus a skill that teaches Claude the
workflow.

```bash
claude plugin marketplace add philipbl/timeline   # or a local path
claude plugin install timeline@timeline
```

The server binary builds itself on first connection (needs Swift).
Tools: `create_timeline`, `read_timeline`, `add_events`,
`update_event`, `remove_event`, `add_holiday`, `set_timeline_options`,
`render_timeline`.

Manual registration without the plugin:

```bash
claude mcp add -s user timeline -- \
  /path/to/build/Timeline.app/Contents/MacOS/Timeline --mcp
```

Note: if a document is open in the app while Claude edits the file, the
app won't reload it automatically — close and reopen, or let Claude
work on files you don't have open.

## URL scheme

`timeline://` links work from Shortcuts, scripts, or other apps:

```
timeline://add-event?file=~/plan.timeline&name=Dentist&start=2026-06-15
timeline://add-event?file=~/plan.timeline&name=Trip&start=today&end=2026-06-20&important=true
timeline://open?file=~/plan.timeline
```

`add-event` accepts `name`, `start` (required; `YYYY-MM-DD` or `today`),
plus optional `end`, `done`, `important`, `tentative`, and `color`. If
the document is open, the window updates live; otherwise it opens.

## Headless rendering

The app binary doubles as a CLI for scripting and CI:

```bash
TimelineApp/.build/release/TimelineApp --render events.timeline out.pdf
TimelineApp/.build/release/TimelineApp --render events.timeline out.png
TimelineApp/.build/release/TimelineApp --render events.timeline out.ics
TimelineApp/.build/release/TimelineApp --extract-events flyer.jpg   # [--basic]
```

`--extract-events` prints the events image import would find, one
`NAME | START | END | WEEKDAY | NOTES` line each (Gemma if downloaded;
`--basic` for text recognition only).

## Third-party

Image import uses [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT)
and Google's [Gemma 4](https://ai.google.dev/gemma) model (Apache 2.0),
which is downloaded separately, not bundled.

## License

Copyright (C) 2026 Philip Lundrigan

This program is free software: you can redistribute it and/or modify it
under the terms of the GNU General Public License as published by the Free
Software Foundation, either version 3 of the License, or (at your option)
any later version. See [LICENSE](LICENSE) for the full text.
