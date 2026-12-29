# ADR 0003: Component-path logging and diagnostic backends

- **Status:** Accepted (2026-12-29)
- **Date:** 2026-12-29
- **Scope:** `DownrightApp` diagnostics (`AppLog`, `AppDebugLog`)
- **Question:** How should Downright let a reader raise log detail for one
  component without flooding the unified log and diagnostic file with every
  component?

## Context

`AppLog` wrote every message with a flat category string and one global
`downright.logLevel`. The unified log is always mirrored, while the rotating
file is gated by `downright.debugLoggingEnabled` (Settings → Diagnostics).
Adding detail for a single area such as the sidebar or the renderer therefore
meant raising the level for the whole app, hiding the interesting lines among
everything else.

## Research

The Swift logging ecosystem was checked before extending `AppLog`:

| Option | Findings | Decision |
| --- | --- | --- |
| `apple/swift-log` | Maintained Apache-2.0 logging API with structured metadata and custom `LogHandler`s. Per-component filtering is explicitly a backend concern (issue #215), not built into the API. | Keep as a possible future API facade, not required for component routing today. |
| `apple/swift-log-oslog` | Official OSLog backend (`OSLogHandler` plus `RedactionLogHandler`), currently an alpha 0.1.x package. | Not adopted while alpha; OSLog itself is already the native backend. |
| `sushichop/Puppy` | Flexible multi-transport library (console, file, syslog, oslog). | Not adopted; the existing rotating-file and unified-log sinks already cover Downright's diagnostics. |
| `SwiftyBeaver`, `XCGLogger` | Mature console/file loggers with destinations and filters. | Rejected: file/console-oriented, heavier than the existing OSLog mirror, no component hierarchy advantage. |
| `CocoaLumberjack` | Fast Objective-C logging framework with loggers/formatters. | Rejected: adds an Objective-C dependency for capabilities already covered. |
| `AmirShayegh/SwiftLogger` | Dot-separated hierarchical subsystems with parent inheritance. | Its model matches the need, but the package is tiny/new (1 star); the path-resolution layer is small and lives on top of the maintained OSLog backend instead. |

Apple's `OSLog`/`Logger` remains the production unified-log backend. The
existing `AppDebugLog` owns the opt-in rotating file and privacy-safe message
rules.

## Decision

Keep `AppLog` as the app-facing façade and add a small **component path** layer
on top of the existing OSLog and file sinks:

- Every log call carries a `LogComponent` such as `ui.sidebar.projects` or
  `render.textview`. Existing literal categories (`document`, `session`, …)
  remain valid as one-segment paths.
- Resolution is exact component override → nearest parent component override →
  global `downright.logLevel`. Overrides are stored in the
  `downright.logComponentLevels` defaults dictionary and are read on every call,
  so changes need neither a restart nor an observer.
- The unified log category is the component path, letting Console and `log`
  filter directly to the area under investigation. The file line keeps its
  `[component.path]` prefix.
- Slow measurements keep the existing promotion rule: a measurement above
  `slowThreshold` is still emitted at level `off` so Release stalls remain
  visible.
- A `ComponentLogger` (`AppLog.logger("ui.sidebar")`) exposes the same gate and
  timing helpers without repeating the path at every call site.

Configure one component from a terminal:

```bash
defaults write com.ezzy.downright downright.logComponentLevels \
  -dict-add ui.sidebar debug
defaults write com.ezzy.downright downright.logComponentLevels \
  -dict-add render.textview trace
```

`defaults delete com.ezzy.downright downright.logComponentLevels` clears the
overrides. Deleting the app's domain or calling `AppLog.clearLevel(for:)` from
tests behaves the same.

## Consequences

- Turning up one component cannot raise the noise floor for unrelated paths.
- The per-component map is tiny and validated on read; malformed values fall
  back to inheritance.
- A future move to `swift-log` can wrap this resolution in a `LogHandler`
  without changing call sites. If `swift-log-oslog` leaves alpha, it is the
  natural backend adapter.
- The Settings diagnostics panel keeps its simple file-logging switch; the
  per-component dictionary is an explicit developer/diagnostic defaults key
  documented here and in `Docs/ARCHITECTURE.md`.
