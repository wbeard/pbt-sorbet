# Review rules (review only; self-contained)

Mark each finding `must-fix` or `nit`. Every behavioral claim cites `file:line`. No citation, no finding.

## Skip

`sorbet/rbi/**`, `gemfiles/*.lock`, `spike/**`, `Gemfile.lock`.

## Must-fix, and how to detect each

- Test framework in `lib/`: grep `lib/` for `RSpec`, `Minitest`; `rake boundary` must pass.
- pbt internals used: any `Pbt::` constant or method outside the public API (`Pbt.integer`, `string`, `array`,
  `tuple`, `fixed_hash`, `hash`, `one_of`, `constant`, `constant_from`, `float`, `symbol`, `boolean`).
- sorbet-runtime internals (`T::Types::*`, `T::Private::*`) outside `lib/sorbet-flurry/sorbet_adapter.rb`.
- Randomness in `lib/`: `rand`, `Random`, `SecureRandom`, `Time.now`; `send`, `instance_variable_get`,
  `const_get` on pbt objects.
- `valid?` used where `recursively_valid?` is required.
- Union arbitrary not nil-first, or `Pbt.one_of` not used past four branches.
- New runtime dependency beyond `pbt` and `sorbet-runtime`.
- Behavior change without a test; an invariant tested only by examples instead of a property.
- Public API change without `api_surface.txt`, CHANGELOG and README updates.
- Encoding change without before/after `bench:shrink` numbers in the PR description.
- Any edit to `bin/merge-pr`, `bin/lib/merge_gate.rb` or `.claude/settings.json`: needs-human, never approve.
- Any step in a workflow, script or doc that merges, tags, publishes or approves a deployment outside the gate.
- CI changes that make `ci-ok` stop depending on every job.

## Nit

Naming, comment wording, style that RuboCop already allows.

## Loop rules

- At most 3 review rounds per PR; after the third, label the PR `needs-human` and stop.
- Review the head commit only; a later push invalidates the review.
- When there are no must-fix findings, post the `agent-review` status on the exact head SHA:
  `gh api repos/{owner}/{repo}/statuses/$HEAD_SHA -f state=success -f context=agent-review -f description="no must-fix findings"`
- The `agent-review` status is posted only with the reviewer app token (`GH_TOKEN` from the `flurry-reviewer` app); never post it with your own login.
- Never push commits. Never merge.
