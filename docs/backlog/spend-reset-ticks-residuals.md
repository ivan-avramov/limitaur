# Spend reset-tick residuals

Recorded at the Accept of the spend reset-tick increment (2026-11-29, change review: gpt-5.6-sol-high, claude-opus-5-5). Operator's call; none is a requirement until decided.

- **S1** (sol, major; declined as pre-existing) Shared-budget expiry is recomputed from the current wall clock in `sharedBudget`/`budgetCandidate` and ignores the members' sticky expirations. Cross a reset, then reverse the clock without a refetch: the shared-budget bar reappears, and now carries a tick. The bar's reappearance is baseline behaviour. Candidate change: reject expired member spend in `sharedBudget`; test forward-across-reset-then-reverse with observations retained.
- **S2** (opus, minor) Members are accepted on `periodEnd` alone, so a member whose period starts on a different day (Claude `.lastDay` vs budget `.day(28)` in February; a Cursor cycle starting mid-month) draws its tick at a different height from the budget's. Scope request: also require the member's `windowStart` to match the budget's start, or derive Claude's spend reset day from the budget setting, or warn when they differ.
- **S3** (opus, minor) Test gaps: no test runs decoded Claude and Cursor rows through `sharedBudget` → `projectDisplay`; no menu-bar drawing test for a Claude or shared-budget spend tick.
- **S4** (sol, minor) Tests reach `windowStart` through Codable JSON (a baseline-compile workaround) and pin synthesized equality and encoding; a later custom `Codable` or `Equatable` would break them without changing tick behaviour. Candidate change: build metrics with the init and drop the API-contract tests.
- **Budget** Production 14 added / 9 removed lines against 30; tests 565 new lines plus two amended assertions against 150. Kept as is at Accept.
- **Observed** `SessionContinuityCImplementerTests.twoNudgersOnOneWorkDirectoryNeverRunTheChildTogether` failed once at `exclusiveLock(root + "/probe")` in a full run; passed alone three times and in the next full run.
