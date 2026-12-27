# Stale plates

Status: ACCEPTED 2026-12-27 (light four-eyes; the operator: "p13: ship"); record docs/reviews/stale-plates-review.md, residuals docs/backlog/stale-plates-residuals.md. Operator decisions of 2026-12-27: last values never leave the bars for being old; an old slot gets a plate behind it; default style faded orange; the style is configurable in Settings; "make the change" (Go, given before this text was written). Supersedes for the bars: "no stale data in bars" (docs/proposals/unhealthy-marker.md) and the bar-visibility purpose of the retention cap (docs/proposals/throttle-paced-freshness.md). Budget: product ≤ 150 changed lines (Monitor.swift + Models.swift ≤ 45, AppUI.swift ≤ 70, Design.swift + SettingsWindow.swift + LimitaurMain.swift ≤ 35), new tests ≤ 250 lines, documentation ≤ 40 lines besides this file.

## Goal

When a provider stops answering (rate limited, unavailable or failing), the menu-bar bars drop that account's last usage after the freshness window and show a marker instead, so during a long throttle the operator sees no numbers at all. Solving this means the bars keep the last known value for as long as it can still be true, and a slot whose data is old is unmistakably marked as old by a coloured plate behind it, in a style the operator chooses in Settings, without changing how fresh bars, the dropdown, polling or the freshness rules behave.

## Scope

`Sources/LimitaurCore/Models.swift` (one constant), `Sources/LimitaurCore/Monitor.swift` (`projectDisplay` and `PresentationState` only), `Sources/Limitaur/Design.swift` (`StaleStyle`), `Sources/Limitaur/AppUI.swift` (`RingView`, the preference store, `AppController`), `Sources/Limitaur/SettingsWindow.swift` (General tab), `Sources/Limitaur/LimitaurMain.swift` (demo render), tests, README, CHANGELOG.

## Settled constraints

- (operator) A slot keeps its last value; a plate behind the slot marks old data; fill colours (foreground, yellow above 80 %, red above 95 %) are unchanged; default style is the faded orange plate; the operator picks the style in Settings.
- (operator, confirmed 2026-12-27 during the run) Data is old from 200 s after its fetch (`PollingPolicy.ceiling + 20`), not 180 s, so a healthy account polled every 180 s does not normally flash a plate (a refresh slower than 20 s at that interval can show one briefly). A metric leaves when its own reset time has passed. A row that needs sign-in keeps today's behaviour and its "×" marker. The eight plate styles are offered; the two track-only styles of the first mock-up are not, because their cue disappears as the bar fills.
- (AGENTS.md) Native Swift/AppKit, no dependencies; distinguish unknown, unavailable, stale and zero; no prediction; never print or persist credentials.
- (designer) The `Monitor` actor, `display()`, `MonitorDisplay`, request scheduling, freshness deadlines, retention, row health and row messages are not changed. The dropdown is not changed.

## Design

### Core

1. `Models.swift`: `public let staleMarkAge: TimeInterval = PollingPolicy.ceiling + 20` (200 s).
2. `projectDisplay`: `rows` and `eligible` (including the shared-budget insertion) are computed exactly as today. Then `retained` is built: for each projected row in `rows` order whose `snapshot` is non-nil and whose projected `health` is not `.unauthenticated`, for each metric of that snapshot in order with `validatedPercent(metric.usedPercent) != nil`, whose id is not in the row's projected `expirations.metrics` (these already include a reset time at or before `wallNow`), and for which neither `eligible` nor the `retained` built so far holds a candidate with the same provider, account and metric id: `PresentationCandidate(metric: RankedMetric(snapshot: snapshot, metric: metric), freshnessDeadline: row.freshnessDeadline, snapshotGeneration: row.snapshotGeneration, nominalDeadline: row.freshnessDeadline)`.
3. The shown list is `eligible + retained` sorted by `ranksBefore` on the metric; `selectedCandidates` is its first `count` elements. Everything `projectDisplay` derives from `selectedCandidates` today (`selected`, labels, tooltip, `resetElapsedFractions`) is derived from this list the same way; a retained slot therefore reads "cached" in the accessibility summary and tooltip once its row's freshness deadline has passed, and (revision 2) a slot that is stale by item 4 always reads "cached", never "fresh".
4. `PresentationState` gains two fields:
   - `public let staleSelected: [Bool]`, one element per element of `selected`: true when a projected row has the candidate's non-nil `snapshotGeneration`, that row has a `fetchedInstant`, and `monotonicNow >= fetchedInstant + staleMarkAge`; otherwise false (the shared-budget slot and candidates without a clock proof are never stale).
   - `public let nextTransition: TimeInterval?`: the earliest monotonic instant strictly after `monotonicNow` at which a selected slot turns stale (`fetchedInstant + staleMarkAge`) or a selected metric's reset time passes (`absoluteDisplayDeadline(resetsAt, wallNow:, monotonicNow:)`); nil when there is none.
5. `unavailableProviders`, `signInProviders`, `providerWarning`, row health and messages are computed exactly as today. A provider can therefore show retained bars and, when a slot is free, its marker too, as it already can during the freshness window.

### App

6. `Design.swift`: `enum StaleStyle: String, CaseIterable` with cases and Settings titles: `bluePlate` "Blue plate", `purplePlate` "Purple plate", `yellowPlate` "Yellow plate", `orangePlate` "Orange plate", `sepiaPlate` "Sepia plate", `orangeOutline` "Orange outline", `orangeStripes` "Orange stripes", `greyPlate` "Grey plate". `static let fallback = StaleStyle.orangePlate`.
7. `RingView`: `var staleSlots: [Bool] = []` and `var staleStyle: StaleStyle = .fallback`, each setting `needsDisplay` on change. For a slot index `i < selected.count` with `staleSlots[i] == true`, in every layout and before anything else of that slot is drawn, the plate is drawn: the rounded rectangle `slot.insetBy(dx: -2, dy: -1.5)`, corner radius 4, filled per the table (sRGB 0–255 with alpha; light / dark by the view's effective appearance). A slot that is not stale, a marker slot and an empty slot are drawn exactly as before, whatever `staleSlots` and `staleStyle` hold.

   | Style | Light fill | Dark fill | Extra |
   |---|---|---|---|
   | bluePlate | 0,122,255 α0.30 | 10,132,255 α0.50 | |
   | purplePlate | 175,82,222 α0.30 | 191,90,242 α0.50 | |
   | yellowPlate | 255,204,0 α0.40 | 255,214,10 α0.38 | |
   | orangePlate | 255,149,0 α0.34 | 255,159,10 α0.44 | |
   | sepiaPlate | 150,112,62 α0.42 | 178,140,92 α0.52 | |
   | orangeOutline | 255,149,0 α0.08 | 255,159,10 α0.10 | 1.1 pt stroke just inside the plate edge: 240,140,0 light, 255,159,10 dark |
   | orangeStripes | 255,149,0 α0.12 | 255,159,10 α0.14 | 45° stripes 1.5 pt wide every 3.2 pt, clipped to the plate: 240,130,0 α0.50 light, 255,159,10 α0.55 dark |
   | greyPlate | 0,0,0 α0.13 | 255,255,255 α0.17 | beside layout only: that slot's provider and window glyphs at 50 % alpha |

8. Preference: the style is stored as its raw value under the defaults key `staleStyle` through `IndicatorPreferenceStore` (two new requirements, `loadStaleStyle()` and `saveStaleStyle(_:)`, implemented by both stores; revision 2: a protocol extension gives test stores a fallback that loads `.fallback` and saves nothing); a missing or unknown value loads as `.fallback`. Demo mode uses the memory store.
9. `AppController`: sets `rings.staleStyle` at launch and on change; `refreshProjection` copies `staleSelected` into `rings.staleSlots` when it differs; the status-draw change check also compares `staleSelected`. A one-shot timer is armed for `nextTransition` in the manner of `armBudgetRefresh` (not in demo; re-armed only when the instant changes; on fire it re-projects and requests a local display). No repeating timer, and a projection at an unchanged clock requests nothing.
10. Settings, General ▸ Menu bar: a menu-style `Picker("Stale bars", …)` over `StaleStyle.allCases` by title, working in demo like the indicator count; `SettingsModel` gains `staleStyle`, `setStaleStyle(_:)` and a defaulted `onStaleStyle` initializer parameter. The section footer becomes "Number of usage bars shown in the menu bar. A bar whose data is more than 200 seconds old keeps its last value on this background."
11. Demo render (`LimitaurMain.swift`, beside the existing `png(…)` calls): for each style and theme, `stale-<rawValue>-<theme>.png` with four indicators, slots 0–2 stale at 29, 86 and 97 % and slot 3 fresh at 11 %.

Success path: Claude succeeds at T and is throttled from then on; Codex is healthy. Until T+200 the bars are as today. From T+200 Claude's slots keep their values and rank and are drawn on the plate; Codex's slot is untouched. At the next Claude success the new snapshot replaces them and the plates go.
Failure path: while Claude is stale its weekly metric's reset time passes: that slot leaves at that instant (the `nextTransition` timer), the other Claude slot stays. If instead Claude's credential is rejected, its rows turn unauthenticated: its slots leave at the freshness deadline as today and the "×" marker shows.

## Acceptance criteria

- AC1 A row with a snapshot fetched at T and projected health throttled, unavailable, failed or stale keeps its valid, unexpired metrics in `selected` at any projection time at or after its freshness deadline (checked at T+10 000 s), with the same metric values.
- AC2 `staleSelected` is false at T+199.999 and true at T+200; it is true for a slot still inside a retention when its age is at least 200 s; `nextTransition` equals T+200 before that instant and never equals a past instant.
- AC3 A metric whose reset time is at or before `wallNow` is not selected, and before that time `nextTransition` is at most its instant. The metrics of an unauthenticated row are not retained, and its provider is in `signInProviders`.
- AC4 Retained and fresh candidates are ranked together by `ranksBefore` (a retained 90 % precedes a fresh 50 %); a metric present in both lists appears once; `selected.count`, `staleSelected.count` and `resetElapsedFractions.count` are equal and at most `count`.
- AC5 `MonitorDisplay` and every `PresentationState` field other than `selected`, `staleSelected`, `nextTransition`, `resetElapsedFractions`, `accessibilitySummary` and `statusTooltip` are unchanged for the same input; `Monitor` actor code is unchanged.
- AC6 Rendering, beside layout, light and dark: (a) a non-stale slot's own rectangle renders identically for every style and whatever the other slots' staleness; (b) for every style a stale slot has non-transparent pixels inside the plate outside the bar and glyph areas where the non-stale slot is transparent; (c) every two styles render a stale slot differently, and light differs from dark; (d) the bar's fill pixels are identical stale and not stale; (e) marker and empty slots never get a plate.
- AC7 The style loads as `orangePlate` when the key is missing or invalid, persists when set, applies to the view at once, and the General tab lists the eight styles.
- AC8 The full `swift test` suite passes. An existing assertion may be amended only if it fails because it pins "old data leaves the bars" at the projection or controller level; each is listed with its old and new form. No test is deleted.

## Coverage plan

Regression set: the whole `swift test` suite (core and UI targets). Implementer: `swift build` and `swift test` in its copy. Checker: rebuilds the export on a clean baseline, runs `swift test` and its own tests. Designer: `swift test` three times on the final candidate. The Python suites and the release gate are due at the release, not at Accept.

## Non-goals

Dropdown changes; accessibility wording beyond "cached"; marker membership; removing the retention cap or freshness horizon; track-only styles; carrying snapshots across a relaunch; a stale shared-budget slot; per-provider styles.

## Residuals

- (revision 2, change review, declined major shown to the operator) A changed credential during a throttle still empties the bars: the monitor drops the old token's snapshot when it rebinds a profile to a new token, and the projection can only retain what the row still holds. Carrying a snapshot across a credential change touches the account-identity boundary and is a strict-mode increment of its own.
- A synthetic row without a fetch instant keeps its value without a plate; rows from the live monitor always carry one.
- With a frozen clock just short of a transition the one-shot timer re-arms repeatedly; a running clock crosses the instant at once.

- A provider with retained bars also shows its "…" marker when a slot is free.
- Usage can have moved on since the fetch; the plate says the value is old, not how far off it is.

Revision 2 after the checker's first delivery (gpt-6.2-sol) and the change review (codex gpt-6.3-astra, claude opus); not re-reviewed. The operator also asked for the setup race in the existing test `r9MergeKeepsNewerSnapshotAndLatchesRetention` to be fixed in this increment.
