# Backlog: stale plates residuals

Status: backlog, recorded with the stale-plates increment (2026-12-27, record docs/reviews/stale-plates-review.md). None becomes a requirement without an operator decision.

- **Credential change during a throttle.** When a profile rebinds to a new token while its provider is throttled, the monitor drops the old token's snapshot, so the bars go empty until the throttle ends. Keeping it means treating "same profile and source" as the same account for Claude and Cursor, whose credentials carry no account id: an identity-boundary change, strict mode.
- **Marker beside retained bars.** A provider with retained bars also shows its "…" marker when a slot is free.
- **Fresh wording before 200 s.** A metric promoted from outside the monitor's eight candidates reads "fresh" until its plate appears.
- **Timer under a frozen clock.** The one-shot transition timer re-arms repeatedly if the clock stops just short of the instant; a floor on the interval would bound it.
- **Row without a fetch instant.** A synthetic row keeps its value without a plate; the live monitor always supplies the instant.
- **Retention machinery.** The Retry-After retention and its 360 s cap now decide only when a row reads "Cached usage stale"; they could be simplified.
- **Quadratic duplicate check** in the projection, immaterial at supported sizes.
