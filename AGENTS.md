# pbt-sorbet

Compiles Sorbet types into pbt arbitraries. That is all: no forall, adapters or reporters (propose those in an issue).

## Commands

Run from the repo root, Ruby via mise (3.3).

```sh
mise install && bundle install          # no-ci setup
bundle exec rake test                   # unit + property tests
bundle exec rake properties             # property tests (test/properties/*_test.rb; empty set passes)
bundle exec rake boundary               # boundary + instruction-file tests
bundle exec rake lint                   # RuboCop
bundle exec rake typecheck              # srb tc
bundle exec rake boundary test lint typecheck   # no-ci full local gate (also the default rake task)
bundle exec rake test:shrink            # shrink benchmark cases a-m x seeds 1-3
bundle exec rake performance           # timing guards (test/performance_test.rb; excluded from rake test, one CI leg)
bundle exec bin/check-readme            # run README.md's ruby blocks, one process per section (CI job readme)
bundle exec bin/api-surface --check     # api_surface.txt vs lib/ (CI api_surface); `--write` regenerates
bundle exec rake bench:shrink           # per-case shrink steps and ms; fails if steps > 1.5x bench/shrink_baseline.json
bundle exec rake bench:shrink:record    # no-ci rewrite the baseline (run only for an intended encoding change)
bundle exec ruby -Itest -Ilib test/merge_pr_test.rb   # one test file
PBT_SORBET_TEST_SEED=42 bundle exec rake test   # replay a property failure with its seed
PBT_SORBET_TEST_SEED=<run_id>-<shard> PBT_SORBET_TEST_RUNS=1000 bundle exec rake properties   # no-ci replay a nightly failure
(cd examples && export BUNDLE_GEMFILE=$PWD/Gemfile && bundle install --quiet && bundle exec rspec && bundle exec ruby minitest/pricing_test.rb && bundle exec ruby smoke.rb)   # RSpec + Minitest examples (own Gemfile; CI job examples)
bundle exec mutant run --since HEAD~1   # no-ci mutation-test the diff (PR CI `mutant_changed` runs it non-gating; nightly `mutant_full` runs all; jobs 4 in .mutant.yml)
BUNDLE_GEMFILE=gemfiles/min.gemfile PBT_SORBET_PBT=min bundle exec rake test   # no-ci version-matrix leg (min|latest)
```

Notes: `sorbet/config` ignores `/test` (`srb tc` skips tests). Matrix: ruby 3.3/3.4/4.0 x sorbet-runtime
(`gemfiles/{min,latest}.gemfile`) x pbt (`PBT_SORBET_PBT=min|latest`). Min sorbet-runtime is 0.5.9767 (lowest verified; 0.5.9763 and older raise "negative argument" in sig handling of `m(a, b = 1, *r, c:)`;
0.5.5175 and 0.4.4253 also break on Ruby 3.3 keyword args). pbt min == latest (1.0.0): identical legs for now. pbt version policy: min is 1.0.0; follow pbt minor releases within two weeks via the nightly `upstream_head` job. Mutant: tests declare `cover` precisely (a Config mutation never runs compiler suites); keep PBT_SORBET_TEST_RUNS at default (10 runs let survivors through). Extra CI: `properties_deep` (merge queue, 1000 runs), `nightly.yml` (20 seed shards, pbt main).
`bin/check-agents-md` (CI `agents_md`) runs every command above except `# no-ci` ones.

## Boundaries

- sorbet-runtime internals (`T::Types::*`, `T::Private::*`) only in `lib/pbt-sorbet/sorbet_adapter.rb`.
- pbt public API only (`Pbt.integer`, `Pbt.array`, ... no `Sample`, runner internals, private constants).
- No RSpec/Minitest constants in `lib/`; pbt-sorbet must load with neither.
- Runtime deps are exactly `pbt` and `sorbet-runtime`.

## Invariants

- No `rand`, `Random`, `SecureRandom`, `Time.now` in `lib/`; randomness comes only from pbt.
- Validity checks use `recursively_valid?`, never `valid?`.
- Union branches: nil first. Up to four plain branches use an index tuple; wider or recursive unions draw the index with `bind` and build only the chosen branch (`Pbt.one_of` is never used: it does not shrink to nil).
- `max_depth` (root struct = level 1) is a target, not a hard cap. Past it, recursing union branches drop to nil, recursive collections (hash keys included) are empty, and defaulted props and optional `initialize` params of a recursing type are omitted; required edges still build what they must. Non-recursive nilables keep their coverage. Defaults: `string_max = 20`, `array_max = 10`, `max_depth = 4`.
- Property tests seed from `PBT_SORBET_TEST_SEED` so failures reproduce.

## When you change X, also do Y

| Change | Also |
| --- | --- |
| new type kind | `PbtSorbet::Testing.sorbet_type` coverage and a benchmark case |
| new sig parameter kind | `PbtSorbet::Testing.signed_method` coverage and `args_match_sig?` |
| encoding change | before/after `bench:shrink` numbers in the PR |
| public API change | `api_surface.txt`, CHANGELOG, README |
| sorbet adapter change | run the version matrix |
| Gemfile.lock change (incl. Dependabot PRs) | `bundle exec tapioca gem` and commit `sorbet/rbi/gems`; CI's `tapioca gem --verify` enforces it |
| new command | add it here and make sure it runs |

## Workflow

`/ship`, `/steward` and the review skill are user-level skills, not shipped in this repo. Write the failing
test first, implement, run the full local gate, open a PR whose description includes test evidence. Merge only
with `bin/merge-pr <number>`: it needs green `ci-ok`, no draft, no `needs-human` label, and a clean `agent-review`
status on the head commit posted by `pbt-sorbet-reviewer[bot]`. A release is: merge the version bump PR, then a human runs the `release` workflow on main (it publishes to RubyGems first, then tags and creates the GitHub Release). Run from another branch it publishes the prerelease `<VERSION>.beta.<run_number>` instead (the base VERSION must be unpublished). At most 3 review rounds, then label `needs-human`.

## Never do (deny rules match how a command is written; a wrapper would bypass them, so do not wrap)

- `gh pr merge`: skips the gate that checks CI and the head-pinned review.
- `git push origin main`, `git push --force`: main changes only through the merge queue; history is never rewritten.
- `git tag`, `git push --tags`, `gh release`, `gem push`: publishing waits on a person.
- `gh workflow run`, `gh api *pending_deployments*`: releasing is a human's job. `release.yml` is `workflow_dispatch` only; a person clicking Run workflow (main: release, other branch: beta) is the approval gate.
- Edit `bin/merge-pr`, `bin/lib/merge_gate.rb` or `.claude/settings.json`: the gate must not be editable by the agents it binds.

Deny rules are not a security boundary (`git -C`, `bash -c`, `env` prefixes bypass them); this list is the real rule.
