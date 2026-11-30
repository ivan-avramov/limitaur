# Reset ticks for monthly spend windows

**Goal.** The reset-indicator edge tick (`docs/proposals/reset-indicators.md`) is omitted on monthly spend bars, because those metrics carry a reset date but no window duration. An operator on prepaid or metered accounts (Cursor spend, Claude monthly spend, shared budget) therefore sees no tick at all. Solving it means each such bar shows the same edge tick, positioned by the elapsed fraction of its billing period, derived only from period boundaries Limitaur already has, with the `$` window code and all other presentation unchanged.

Baseline `bec875c`. Budget: 30 changed production lines, 150 test lines. Light mode.

## Scope

- `UsageMetric` gains `public var windowStart: Date?`: the instant the metric's current window began. Optional, `nil` by default, a labelled init parameter `windowStart: Date? = nil` placed after `windowDuration`. Existing call sites compile unchanged.
- `resetElapsedFraction(_:now:)` (`Sources/LimitaurCore/Models.swift`) resolves duration in this order: `metric.windowDuration`, then `claudeWindowDuration(ranked)`, then `reset − windowStart` when `windowStart` is present and strictly before the reset. All existing guards (conflict, valid percent, displayable future reset, finite positive duration, `0 < remaining ≤ duration`) apply unchanged.
- Producers set `windowStart`:
  - **Cursor** (`UsageDecoder.cursor`, `Sources/LimitaurCore/Cursor.swift`): the billing cycle's `startDateEpochMillis`, already parsed by `cursorPeriod`.
  - **Claude monthly spend** (`id: "spend"` in the Claude decoder, `Sources/LimitaurCore/Decoders.swift`): the latest configured `spendResetDay` reset strictly before the computed `resetsAt`.
  - **Shared budget** (`budgetCandidate`, `Sources/LimitaurCore/Budget.swift`): the latest `budget.config.resetDay` reset strictly before `budget.resetsAt`.
- `windowCode(for:)` is not changed; spend metrics keep `$` because they still carry no `windowDuration`.

## Settled constraints (operator)

- Keep the `$` window code on spend bars.
- Cursor start comes from the API; Claude spend and shared-budget start come from the configured `MonthlyResetDay`.
- No new network request, timer, preference or provider schema change. No prediction or pacing indicator (AGENTS.md).

## Assumptions

- `MonthlyResetDay.nextReset(after:)` and `periodStart(containing:)` return adjacent configured resets; resets fall at 00:00 UTC, so "latest reset strictly before R" equals `periodStart(containing: R − 1 s)`.
- Snapshots are not persisted, so no decoding of stored metrics is affected.

## Supported conditions

- Cursor billing cycles as `cursorPeriod` already validates: `start < end`, at most 62 days.
- `MonthlyResetDay` values `.day(1…28)` and `.lastDay`.
- Claude `extra_usage` (no reset in the response) is unchanged: no countdown, no tick, `windowStart` nil.

## Traced paths

- **Success.** Cursor cycle 2026-11-01T00:00Z → 2026-12-01T00:00Z, now 2026-11-16T00:00Z, spend 40 %. Metric `spend`, `resetsAt` 12-01, `windowStart` 11-01. `resetElapsedFraction` → duration 30 d, remaining 15 d → 0.5. Projection's `resetElapsedFractions` holds 0.5 for that slot; the beside layout draws the tick at mid-track. `windowCode` → `$`.
- **Failure.** Same metric with the wall clock reversed to 2026-10-20: remaining 42 d > duration 30 d → nil, no tick, countdown text as today. A metric with `windowStart ≥ resetsAt` → nil.

## Acceptance

1. Cursor decoder: for a fixture cycle `S…E`, the `spend` metric has `windowStart == S`, `resetsAt == E`, `windowCode == "$"`.
2. Claude decoder with spend enabled: for `.day(1)` at 2026-11-29T12:00Z, `windowStart` 2026-11-01T00:00Z and `resetsAt` 2026-12-01T00:00Z; for `.day(15)` at 2026-11-10, start 2026-10-15, reset 2026-11-15; for `.lastDay` at 2026-03-05, start 2026-02-28, reset 2026-03-31; at exactly a reset instant `R`, `windowStart == R`. `windowCode == "$"`. An `extra_usage` metric has `windowStart == nil`.
3. `budgetCandidate`: the metric's `windowStart` is the configured reset immediately before `budget.resetsAt`, for `.day(1)` and `.lastDay`; `windowCode == "$"`.
4. `resetElapsedFraction`: start 11-01, reset 12-01 → 0.5 at 11-16 and about 0.9667 at 11-30; nil before start, at or after reset, with `windowStart ≥ resetsAt`, with conflicting observations, and with unknown percent. A metric with both `windowDuration` and `windowStart` uses `windowDuration`. Clock passage moves the fraction with usage constant.
5. Menu bar (beside layout): a projected Cursor spend metric with `windowStart` draws an attached tick left of its track; the same metric without `windowStart` draws none.
6. The full `swift test` suite passes or fails only as on the baseline. Whole-`UsageMetric` equality now includes `windowStart`; the two existing assertions that compare whole spend metrics (`claudeObservedSpendShape`, `budgetCandidateRanksAmongMembers`) expect it.

## Non-goals

Ticks in the dropdown; any pace, projection or "ahead/behind" colour or text; tooltip or accessibility text changes; demo data; `extra_usage`; changing Codex or Claude quota-window behaviour.

## Open questions

None.
