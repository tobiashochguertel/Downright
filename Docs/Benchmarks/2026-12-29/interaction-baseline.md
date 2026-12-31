# Sidebar, search, Tasks and actions-menu interaction baseline

- **Date:** 2026-12-29
- **Environment:** macOS 26 (arm64), Swift 6 toolchain, Debug test build
  (`SCRATCH=.build-main Scripts/test.sh --filter InteractionPerformanceTraceTests`)
- **Fixture:** 200 open documents in one Git project (`docs/document-000.md` …
  `docs/document-199.md`), plus a 2,000-line document containing 200 task items.
- **Method:** `PerformanceTrace` spans captured through the test record sink with
  `downright.logLevel = debug` and signposts disabled. The document window is
  keyed (`makeKeyAndOrderFront`) before the floating Tasks panel is opened, as
  it is in the real app. Durations are the in-process span around the named
  operation in Debug; Release timings will be faster and are not claimed here.

| Interaction | Component path | Span name | Debug duration |
| --- | --- | --- | --- |
| Fold project section (200 docs) | `ui.sidebar` | `fold` | 17.2 ms |
| Unfold project section (200 docs) | `ui.sidebar` | `unfold` | 18.4 ms |
| Collapse all sections | `ui.sidebar` | `collapse-all` | 17.5 ms |
| Expand all sections | `ui.sidebar` | `expand-all` | 18.5 ms |
| Open search (2,000-line doc) | `ui.search` | `open` | 26.3 ms |
| Close search (non-animated completion) | `ui.search` | `close` | 1.3 ms |
| Open Tasks panel (200 tasks) | `panels.tasks` | `open` | 103.7 ms |
| Close Tasks panel (200 tasks) | `panels.tasks` | `close` | 0.5 ms |
| Build actions overflow menu | `menu.actions` | `build` | 0.4 ms |
| Update actions overflow menu | `menu.actions` | `update` | 0.002 ms |

## Initial watch budgets (Debug test build)

These are regression thresholds for the instrumented interactions at the
representative fixture above, not release claims:

- Sidebar fold/unfold/collapse-all/expand-all: ≤ 50 ms.
- Search open: ≤ 100 ms; search close: ≤ 20 ms (excluding compositor
  animation completion when that path is exercised).
- Tasks panel open: ≤ 250 ms; close: ≤ 250 ms.
- Actions menu build/update: ≤ 20 ms.

## Finding and resolution

An earlier run recorded `panels.tasks close` at ~1.6 s twice in a row on the
2,000-line / 200-task document, while every other interaction was tens of
milliseconds or less. Child spans added to `closeInspector()` isolated the cost:
`close.makeKey` was ~1.57 s and the rest of close was
sub-millisecond (`close.ring` <0.001 ms, `close.viewportRepair` 0.1 ms,
`close.dismissFloatingSurface` 0.01 ms, `close.makeFirstResponder` 0.1 ms,
`close.refreshToolbar` 0.1 ms).

The cause was the test fixture, not the close path: the fixture opened the
document without ever giving the document window its first key transition, so
closing the nonactivating floating panel called `makeKey()` and triggered the
deferred first-render restore (`windowDidBecomeKey` →
`restoreInitialReadingPositionIfReady`) over 2,000 lines. A real reader's window
has already completed that transition before opening the Tasks panel. The
baseline test now keys the window before measuring (`makeKeyAndOrderFront`)
and the same close measures **0.5 ms** (`close.makeKey` 0.011 ms). The test
asserts the close stays under 250 ms and that the child spans remain present,
so a regression that reintroduces a key-transition stall on this path fails the
interaction trace test.

## Reproducing

```bash
DOWNRIGHT_INTERACTION_BASELINE_OUTPUT=/tmp/interaction-baseline.txt \
  SCRATCH=.build-main Scripts/test.sh \
  --filter InteractionPerformanceTraceTests/representativeInteractionBaselinesAreRecordedWhenRequested
```

The recorder is the opt-in `representativeInteractionBaselinesAreRecordedWhenRequested`
test; the ordinary instrumentation test exercises the same spans without
writing a baseline file.

## 2026-12-31 follow-up: sidebar, widget and search fixes

- **Environment:** same Debug test build and fixtures as above
  (`SCRATCH=.build-main Scripts/test.sh`); sidebar toggle on
  200 documents with 2 widgets, widget drag on 20 documents + 17-row outline,
  search open on the 2,000-line document.
- **GPU sampling:** `ioreg -r -d 1 -c IOAccelerator` `Device Utilization %`
  sampled `0.05 s` apart on an isolated Release `/Applications/Downright.app`
  instance (build 965, support directory `/tmp/downright-gpu-baseline`), 20
  idle samples and 100 samples across four sidebar toggles. Baseline idle mean
  3.2% (peak 11%), toggle peak **65%**.

### Sidebar toggle (200 documents, 2 widgets, 4 toggles)

| Measurement | Baseline | After |
| --- | --- | --- |
| `ui.sidebar.toggle` span (median) | 1365.0 ms (320–2702 ms) | 35.7 ms (24–57 ms) |
| Toggle + layout wall time (median) | 1456.2 ms (438–2806 ms) | 98.4 ms (82–129 ms) |
| `ui.sidebar.apply` | 300–2691 ms | 6–41 ms |
| `ui.theme.apply` during toggle | 2.8–7.1 ms | none (unchanged sheet skipped) |
| `ui.sidebar.widgets` / `ui.sidebar.tabs` | 0.3 ms / 18–20 ms | 0.02–0.04 ms / <0.01 ms |

The dominant cost was the preference handler reapplying the entire theme
style sheet, recreating sidebar rows/widgets and restacking the content row on
every collapsed-flag change. The after path skips unchanged sheets and widget
cards, rearranges the stack only when topology changes, and avoids the full
window layout.

### Live WindowServer GPU after-fix

The first after-fix attempt ran while the login session was locked
(`IOConsoleLocked = Yes`); with the display asleep the WindowServer did not
composite window updates and `Device Utilization %` sampled `0` for all 100
samples, so it was discarded. After unlocking, the same isolated-install
protocol was repeated with the installed Release build 979, an isolated
support directory (`/tmp/downright-gpu-after2`), the same document and
preferences, the window resized to the baseline's 1852 × 728 frame and four
real `Left Sidebar` toolbar clicks through CGEvent.

The machine was busy with other applications during this run, so ambient GPU
load was 16–27%, unlike the 3.2% idle baseline. Sampling `Device Utilization %`
every 0.1 s for 100 samples across the four toggles gave:

| Sample | Baseline (idle) | After run 1 | After run 2 |
| --- | --- | --- | --- |
| Idle mean / peak | 3.2% / 11% | 16.3% / 21% | 16.4% / 19% |
| Toggle mean / peak | 5.9% / 65% | 18.5% / 35% | 17.3% / 30% |
| Peak added over idle peak | +54 pp | +14 pp | +11–14 pp |

Peak GPU use added by toggling the sidebar dropped from **+54 percentage
points above idle** to **+11–14 percentage points above idle**; the absolute
peak fell from 65% to 30–35% even while background GPU load was ~16% higher
than during the baseline.

### Widget height drag (20 documents, 17 outline rows)

| Measurement | Baseline | After (clean run) |
| --- | --- | --- |
| Drag gesture (`WindowInput.drag`, 12 steps) | 5.9 ms | 4.9 ms |
| Post-drag `layoutIfNeeded` | 5.8 ms | 4.0 ms |
| `ui.sidebar.widget.drag-end` | 4.2 ms | 3.4 ms |
| `ui.sidebar.widget.mouse-up` | 4.2 ms | 3.4 ms |

Each `drag-apply` stays at ~0.003–0.05 ms. The cursor reset runs on mouse-up,
cancel and mouse-exit; the host no longer double-invalidates the card layout or
re-applies sidebar configuration after persistence. (An earlier after run under
parallel test load measured 11.0 / 8.2 / 7.9 / 8.0 ms; the clean isolated rerun
above is the representative number.)

### Toolbar Find open (2,000-line document, first click)

| Measurement | Baseline | After |
| --- | --- | --- |
| Click-to-open span (`ui.search.open`) | 38.6 ms | 29.5–32.6 ms (22.1 ms in an earlier run) |
| `open.prepare` (build + attach + layout) | 27.8 ms | 26.8–29.1 ms |
| `open.focus` | 5.2 ms | 1.2–2.6 ms |
| `open.toolbar` | 5.2 ms | 0.14–0.15 ms |

The first click now opens and focuses the bar immediately (toolbar controls
accept first mouse, entrance is one short opacity fade, no forced full-window
layout) and repeated clicks preserve the last query.


## 2026-12-31 follow-up: toolbar feedback implicit animation

The residual GPU peak observed on real toolbar clicks was isolated with a
non-intrusive in-app probe (no global mouse events; the cursor and frontmost
window were never touched). An injected loop toggled the left sidebar 20 times
over 5 s with `performClick(nil)`; a second variant called `window.becomeKey()`
and simulated hover, press and on-state feedback in-process, reproducing the
real mouse path without moving the user's pointer.

The probe identified the cost as toolbar feedback layers, not sidebar layout:
assigning `CALayer.opacity` / `transform` during event handling inherited
AppKit's implicit 0.25 s Core Animation action, so every hover, press and
isOn change started WindowServer animations. (A no-sidebar/no-feedback control
measured only +2.0 pp.)

| Probe (5 s rapid toggles, 20 samples/s) | Idle pre | Toggle | Idle post | Toggle minus idle |
| --- | --- | --- | --- | --- |
| Before: implicit feedback animation | 18.4% | 26.0% | 16.1% | **+8.8 pp** |
| After: `CATransaction.setDisableActions(true)` | 16.8–21.8% | 20.2–24.1% | 16.0–20.6% | **+1.4 to +6.1 pp** (avg +3.1 pp) |

After the fix five runs averaged +3.1 pp over adjacent idle blocks, compared
with +8.8 pp before; the no-sidebar control measured +2.0 pp, so the
systematic compositor-animation bump is gone and the remainder is ambient
noise. The visual hover/press/on state remains immediate (no fade or press
scale animation).
