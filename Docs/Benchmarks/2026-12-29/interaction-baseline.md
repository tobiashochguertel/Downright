# Sidebar, search, Tasks and actions-menu interaction baseline

- **Date:** 2026-12-29
- **Environment:** macOS 26 (arm64), Swift 6 toolchain, Debug test build
  (`SCRATCH=.build-main Scripts/test.sh --filter InteractionPerformanceTraceTests`)
- **Fixture:** 200 open documents in one Git project (`docs/document-000.md` …
  `docs/document-199.md`), plus a 2,000-line document containing 200 task items.
- **Method:** `PerformanceTrace` spans captured through the test record sink with
  `downright.logLevel = debug` and signposts disabled. Durations are the
  in-process span around the named operation in Debug; Release timings will be
  faster and are not claimed here.

| Interaction | Component path | Span name | Debug duration |
| --- | --- | --- | --- |
| Fold project section (200 docs) | `ui.sidebar` | `fold` | 19.3 ms |
| Unfold project section (200 docs) | `ui.sidebar` | `unfold` | 21.0 ms |
| Collapse all sections | `ui.sidebar` | `collapse-all` | 18.3 ms |
| Expand all sections | `ui.sidebar` | `expand-all` | 19.9 ms |
| Open search (2,000-line doc) | `ui.search` | `open` | 45.1 ms |
| Close search (non-animated completion) | `ui.search` | `close` | 1.2 ms |
| Open Tasks panel (200 tasks) | `panels.tasks` | `open` | 148.2 ms |
| Close Tasks panel (200 tasks) | `panels.tasks` | `close` | 1,673.2 ms |
| Build actions overflow menu | `menu.actions` | `build` | 6.0 ms |
| Update actions overflow menu | `menu.actions` | `update` | 0.03 ms |

## Initial watch budgets (Debug test build)

These are regression thresholds for the instrumented interactions at the
representative fixture above, not release claims:

- Sidebar fold/unfold/collapse-all/expand-all: ≤ 50 ms.
- Search open: ≤ 100 ms; search close: ≤ 20 ms (excluding compositor
  animation completion when that path is exercised).
- Tasks panel open: ≤ 250 ms.
- Actions menu build/update: ≤ 20 ms.

## Finding

The sidebar actions, search open/close and actions-menu build/update are inside
the initial watch budgets. Opening the Tasks panel is 148 ms in Debug (inside
its initial budget). **Closing the Tasks panel took ~1.6 s twice in a row on the
2,000-line / 200-task document**, far above its budget. The close span wraps
`DocumentWindowController.closeTaskPanel()` → `closeInspector()`; the next step
is to split that path (floating surface dismissal, deep-view teardown or
document layout) with child spans and fix the dominant cost. Recorded as a
documented slow path follow-up rather than hidden.

## Reproducing

```bash
DOWNRIGHT_INTERACTION_BASELINE_OUTPUT=/tmp/interaction-baseline.txt \
  SCRATCH=.build-main Scripts/test.sh \
  --filter InteractionPerformanceTraceTests/representativeInteractionBaselinesAreRecordedWhenRequested
```

The recorder is the opt-in `representativeInteractionBaselinesAreRecordedWhenRequested`
test; the ordinary instrumentation test exercises the same spans without
writing a baseline file.
