# Limitaur

- Build native Swift/AppKit for macOS 26+. Keep runtime dependencies empty.
- Follow docs/specification.md and its approved addenda docs/compact-bars.md, docs/labelled-bars.md, docs/proposals/cursor-provider.md, docs/proposals/settings-and-dropdown.md, docs/proposals/shared-budget.md and docs/proposals/provider-codes.md.
- Use four-eyes for non-trivial work and every credential/data-boundary change; dispatched phase workers perform only their assigned phase.
- Never print, persist, commit or transmit credentials or raw account responses. Keep provider authentication read-only.
- Distinguish unknown, unavailable, stale, unlimited and zero. Do not infer plan-specific limits.
- Use system menu-bar foreground tint for normal fill; warning >80%, critical >95%. Do not add prediction.
- Run code and tests in the copy the brief names.
- Before any test that uses the keyboard or mouse, give the operator a heads-up in the current chat, estimate the time needed, and request an uninterrupted hands-off window. Wait for explicit confirmation before starting input. If more time is needed, pause and ask for an extension. Notify the operator as soon as input testing ends, including on failure or interruption.
- Commit coherent accepted work. Push only on explicit approval in the current turn.
- State a line-count budget per increment before design. A review finding becomes a requirement only by operator decision; otherwise it goes to a backlog.
- Development infrastructure such as sandboxes is its own project, never built inside a product increment.
