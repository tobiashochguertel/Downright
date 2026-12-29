# ADR 0004: Performance instrumentation and Aspect-Oriented Programming

- **Status:** Accepted (2026-12-29)
- **Date:** 2026-12-29
- **Scope:** performance tracing for `DownrightApp` components and functions
- **Question:** Should performance measurements be added with a third-party
  Aspect-Oriented Programming (AOP) library, runtime method hooking, or an
  explicit compile-time tracing layer?

## Context

The reader asked for performance logging from components and functions, and
collected AOP links to evaluate:
[steipete/Aspects](https://github.com/steipete/Aspects),
[iKrisLiu/Aspect](https://github.com/iKrisLiu/Aspect),
[woshiccm/Aspect](https://github.com/woshiccm/Aspect),
[MrAlek/Swiftalytics](https://github.com/MrAlek/Swiftalytics),
[0x0c/swift-aspect-oriented-macro](https://github.com/0x0c/swift-aspect-oriented-macro),
and [623637646/SwiftHook](https://github.com/623637646/SwiftHook), plus the
CocoaPods Aspect page, the SwiftHook Swift Package Index page, and articles by
Luis Recuenco (The Swift Cooperative), Thibault Wittemberg (Genetec Tech), and
WeZZard ("A Story of Implementing Aspect-Oriented Programming in Objective-C
and Swift"). The intended consumer is component-path logging from ADR 0003
(`ui.sidebar`, `search`, `panels.tasks`, `menu.actions`, …) and the release
performance budgets.

## Findings

| Candidate | Maintenance / age (checked 2026-12-29) | Mechanism | Requirements / coverage | Risk assessment |
| --- | --- | --- | --- | --- |
| `steipete/Aspects` | 8.4k stars, **archived**; README states "I STRICTLY DO NOT RECOMMEND TO USE Aspects IN PRODUCTION CODE" | Objective-C method swizzling with dynamic subclasses and `_objc_msgForward` | Objective-C classes only; conflicts with message forwarding; static methods unsupported | Rejected: archived, explicit production warning. |
| `iKrisLiu/Aspect` | 9 stars, last push 2022 | Objective-C runtime swizzling (`hook` after/before/instead) | Swift methods need `@objc dynamic`; Objective-C only | Rejected: old/small, runtime-only, no pure-Swift coverage. |
| `woshiccm/Aspect` | 56 stars, last push 2019 | Pure-Swift wrapper over Objective-C `@objc dynamic` selectors | Swift 4–5 era; requires `@objc dynamic` | Rejected: stale, same runtime constraints. |
| `MrAlek/Swiftalytics` | 47 stars, last push 2018 | Analytics DSL over swizzled `UIViewController` lifecycle | View tracking analytics, not timings; UIKit-era | Rejected: stale and wrong purpose. |
| `0x0c/swift-aspect-oriented-macro` | 2 stars, new (2026); README points at `akiramatsuda` package URL | SE-0415 `BodyMacro` rewrites function bodies at compile time with before/after/around advice | Swift 6 / macOS 14+; macro target; advice closures still written at call site | Promising compile-time idea, but too new/tiny to depend on as the sole mechanism; macro expansion still needs our timing API. |
| `623637646/SwiftHook` | 336 stars, last push 2025; latest release 3.5.3 ~2 years ago; 478 commits | Objective-C runtime + `libffi` hooking for before/after/instead | `@objc dynamic` selectors; depends on libffi; no pure-Swift methods | Rejected as default: valuable for tests/interposition, but swizzling/libffi in the release path is too fragile for pervasive timings. |
| Decorator / protocol composition (Recuenco article) | Pattern, no dependency | Wrappers around service protocols; compile-time, type-safe | Invasive for existing concrete views/controllers; manual composition | Useful for service seams, too invasive for general view/layout functions. |
| Property wrappers / scoped accessors (Wittemberg article) | Language feature | Wraps stored properties; requires annotating properties | Only property access, not arbitrary functions; annotation remains | Rejected as general mechanism; acceptable for targeted properties. |
| Explicit scoped spans + Apple `OSSignposter` / `Logger` | First-party, maintained | `ContinuousClock` measurement, `OSSignposter` signposts, `AppLog` component timing | Pure Swift/AppKit, no selector/dynamic requirement; works in debug, release and Instruments | **Chosen** as the reliable base; ergonomic helpers can later be generated or wrapped by a macro if justified. |

Prototype measurement (this workstation, arm64, macOS 26, Swift 6 toolchain):
a no-op `@inline(never)` increment loop of 500,000 iterations, a
`ContinuousClock` span, and an `OSSignposter` begin/end pair around each
iteration:

| Variant | Debug (`-Onone`) | Release (`-O`) |
| --- | --- | --- |
| Baseline loop | 71.0 ms | 0.49 ms |
| `ContinuousClock` span | 72.5 ms (+~3 ns/op) | 22.8 ms (~46 ns/op) |
| `OSSignposter` interval | 601 ms (~1.2 µs/op) | 467 ms (~0.93 µs/op) |

The signpost cost is acceptable for user-driven interactions but not for
unconditional per-line calls. A cheap enabled check must guard signpost and
clock spans so the disabled path stays near zero. Numbers are informative for
choosing the mechanism, not a benchmark of Downright itself.

## Decision

Adopt an **explicit scoped-span instrumentation layer** (`PerformanceTrace`)
on top of native Apple facilities rather than a runtime AOP dependency:

1. Spans are declared at the call site with a component path and a stable
   operation name (for example `ui.sidebar` + `fold`, `search` + `open`,
   `panels.tasks` + `toggle`, `menu.actions` + `open`). The API returns the
   original value/throws unchanged and is `@inline(__always)` on the disabled
   check.
2. The enabled gate is per component from the component-path logging config
   (ADR 0003), plus slow-call promotion above `AppLog.slowThreshold`. Disabled
   spans perform only a defaults/config check and do not create signpost IDs
   or clock readings where avoidable.
3. Enabled spans emit an `OSSignposter` interval (Instruments os_signpost
   timeline) and a structured `AppLog` timing line through the component path.
   Nested spans include parent/child identity.
4. Existing `TabSwitchTrace` and `WindowTrace` keep their semantics and move
   onto the same facility (or interoperate with it) in the implementation
   branch.
5. Rules for adding measurements: measure user-visible transitions at
   interaction boundaries first; use stable lowercase component paths and
   operation names; never put document content, paths or secrets in span names
   or metadata; keep background/high-frequency loops off unless sampled; and
   record a baseline before setting a budget.

Revisit a Swift macro wrapper only if explicit spans become too verbose and a
maintained SE-0415 macro implementation is available; runtime swizzling stays
rejected for production instrumentation. The implementation todo
`component-performance-instrumentation` carries this decision into code and
tests; `profile-sidebar-panel-interactions` uses it for the requested
interaction timings.

## Consequences

- No new third-party dependency, no Objective-C runtime swizzling and no
  release/notarisation behaviour change.
- Measurements appear in the same unified-log/Instruments lanes as the rest of
  Downright's diagnostics and can be filtered by component path.
- Call sites are explicit, which keeps behavior visible and testable. Adding a
  new measurement is a small scoped edit rather than a global hook.
- If a macro/decorator layer is added later, it only needs to generate calls to
  this span API.
