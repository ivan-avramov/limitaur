# Stale plates: review record

Light four-eyes run of 2026-12-27 on docs/proposals/stale-plates.md. Baseline ec9e40c. Go: the operator's "make the change, and push a new release", given before the specification was written; the operator confirmed the 200 s threshold, the two exits, the eight styles and the flaky-test fix during the run. The step-back was the designer's own (no panel research): one style only, dimming the fill, or keeping the blank slot were each already set aside by the operator in conversation.

## Cast

- Designer: claude-fable-5-2 (this session).
- Implementer and fix round: claude-sonnet-5-6, fresh session each.
- Checker: gpt-6.2-sol through codex, one continued session, three deliveries, 12 tests added, one amended.
- Panel: codex gpt-6.3-astra and claude opus (claude-opus-5-6), one opinion on the candidate and one verify on the final candidate, both in checkout context. Opus and the implementer share the designer's vendor.

## Findings and dispositions

| # | Raised by | Finding | Disposition |
|---|---|---|---|
| 1 | codex | A plated metric promoted from outside the monitor's eight candidates was announced "fresh" | Adopted, fixed; reproducer SPPromotion fails on candidate 1 and passes on the final candidate |
| 2 | codex | Duplicate detection in the retention loop is quadratic | Declined: supported sizes are a few accounts with a handful of metrics |
| 3 | codex | A slow successful refresh at the 180 s interval can show a plate briefly | Adopted as proposed: rule kept, claim corrected |
| 4 | codex, opus | CHANGELOG entries and two comments contradicted the new behaviour | Adopted, fixed |
| 5 | codex | Tests did not pin the colour table or a stale warning-level fill | Adapted: checker tests SPTable and SPWarningFill; a hosted General picker test and a demo-export test declined (exports rendered and inspected by the designer) |
| 6 | codex, opus | The checker miscounted the amended assertions | Corrected by the checker: nine |
| 7 | opus (major) | A changed credential during a throttle still empties the bars | Declined for this increment, shown to the operator, who chose to ship ("p13: ship"); residual and backlog |
| 8 | opus | Preference protocol has default implementations | Adapted: recorded in specification item 8 |
| 9 | checker | With a frozen clock just short of a transition the one-shot timer re-arms repeatedly | Declined: not reproduced with a running clock; residual |
| 10 | codex (verify) | A promoted ninth metric can read "fresh" between its row's nominal deadline and 200 s | Declined: needs more than eight metrics and a coinciding reset; residual |
| 11 | codex (verify) | The checker's second report misdescribes one implementer test | No product change |
| 12 | operator | Setup race behind the intermittent r9MergeKeepsNewerSnapshotAndLatchesRetention failure | Fixed in the test's Rig; not reproduced before or after, so the evidence is the reasoning plus passing runs |
| 13 | designer | The checker test SPDemoAndDraw failed in every serial run (`swift test --no-parallel`, as the release gate runs it): it assumed nothing re-projects during a 150 ms sleep in demo mode, but a status draw does, by design | Returned to the checker, which traced the draw and amended the test; product unchanged |

Verify: opus NOTHING OF SUBSTANCE; codex findings 10 and 11 above.

## Amended existing assertions (AC8)

Nine, each from "old data leaves the bars" to "one slot stays": SessionContinuityBFreshnessTests 22 and 103; ThrottleFreshnessBoundaryTests 16, 49 and 65; ThrottleFreshnessPresentationTests 19; PresentationActionTests 261, 264 (unavailable-slot count 6 to 5) and 266.

## Evidence

Final candidate rebuilt on a clean baseline by the checker and by the designer: `swift test` 686 core and 267 UI tests, zero failures, three consecutive designer runs in parallel mode; after the amendment of finding 13 the checker ran the serial suite with zero failures. Demo exports of the eight styles in both themes rendered from the final candidate. Product 140 added lines against 150 (AppUI.swift 67 of 70; Monitor.swift + Models.swift 38 of 45; Design, Settings and Main 35 of 35, 37 counting removed lines). Tests: implementer 138 lines, checker 330, against a stated 250. The Python suites and the release gate are due at the release.
