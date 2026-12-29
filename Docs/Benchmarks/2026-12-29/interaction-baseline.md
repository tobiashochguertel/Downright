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
