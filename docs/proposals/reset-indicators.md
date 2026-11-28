# Edge tick and reset countdown

The operator wants to see how soon a visible quota resets while glancing at Limitaur, get a countdown on hover, and see it more prominently on click. The accepted three-bar prototype uses a short tab attached to the left edge of each usage track. Success means the tab reads as belonging to one bar at menu-bar size and the two text surfaces give that window's remaining time.

Baseline `ae27f60a43ece0542466d3f97c68b14639a9d8df`. Target 120 changed production lines and 160 test lines. Presentation only. Use the existing clock, update cadence, ranked metrics and expiration decisions. Preserve ranking, provider health, raw percentages, warning colors and accessible account and freshness information.

## Visible behavior

- In the default layout draw a foreground tab about 1.3 pt high extending 2.5 pt left, touching its own 5 × 18 pt track. Existing slot width, gap and labels apply for one through eight indicators. The center moves from bottom to top with the elapsed fraction, inset enough to keep the whole tab within the track height.
- For an eligible selected metric with a displayable future reset and a finite positive duration, compute elapsed fraction as one minus remaining time divided by duration. If the remaining time exceeds the supported window, omit the tab. Use a numeric duration when present. For Claude, recognize exact weekly kinds (weekly, weekly_all, weekly_scoped, seven_day and its provider-defined scoped variants) as seven days and explicit five_hour kinds and their scoped variants as five hours. Do not infer duration from a window glyph, model name, free-form label or the word session. A bare session kind needs independent duration evidence. Spend windows without a duration retain their text countdown.
- Hover over the whole status item for one line per selected window, in displayed order, with provider/account, metric or scope, percent and relative reset. For quota countdowns below a day, keep minute precision (80 minutes displays as “resets in 1h 20m”). Keep the absolute reset and existing health and freshness detail available to assistive technology. Preserve existing unknown, unavailable, cached and due semantics.
- On click, use the existing metric and shared-budget rows. Display the countdown at the same type size and emphasis as the percentage, in neutral foreground. Give long names room by moving the countdown to a separate line if necessary. Keep the absolute local date on hover over the countdown and preserve accessibility and conflict detail.
- Recalculate with the current presentation clock on normal updates, wake and opening the panel. Never add a network request, a new repeating timer, a preference or a provider schema change for this feature.

## Acceptance

1. Render the screenshot's Codex weekly, Claude scoped weekly and Claude weekly shapes at actual size. Each has an attached, separated tick. Check light and dark appearance, normal and warning fills, first/last slots and one/eight indicators. Compare against the accepted three-bar edge-tick example.
2. With 4h remaining in a five-hour window the tick is 20% up. With 20 min remaining it is about 93% up. Verify that clock passage moves it even when usage stays constant. A known reset without a known duration yields a countdown only. A missing or expired reset, a conflicted metric or an unavailable slot has no tick. Existing reset-due behavior survives a wall-clock reversal.
3. Hover lists the same windows in order as the bars. The clicked panel still shows all account metrics, including windows outside the selected count. A long model-scoped label leaves both the percentage and countdown readable. Test the shared-budget row, unknown reset, and due state. Keep all existing tests passing or document baseline failures.

The operator selected the edge tick and text surfaces. The eligibility and text hierarchy above are proposed implementation decisions. Installation, release and experimental layouts are outside this increment.
