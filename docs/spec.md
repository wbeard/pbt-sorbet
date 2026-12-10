> Renamed: this library is now pbt-sorbet (module `PbtSorbet`); the text below still says Flurry / `sorbet-flurry`.

# Flurry: Design Spec

Dec 8, 2026 · @William Beard

## Overview

Flurry (gem: `sorbet-flurry`) turns Sorbet types into pbt arbitraries, and nothing more. Teams keep writing tests the way they do now, with RSpec or Minitest and `Pbt.assert` / `Pbt.property`; Flurry only replaces hand-built generators with ones derived from their types and sigs.

```ruby
it "never quotes a negative total" do
  Pbt.assert do
    Pbt.property(Flurry.from(Cart)) do |cart|
      expect(Pricing.new(tax_rate: 0.0).quote(cart).total_cents).to be >= 0
    end
  end
end
```

**Why on pbt.** A spike compiled Sorbet types to pbt arbitraries and ran ten failing properties over nested structs, arrays and unions on three seeds. Every case shrank to a small, obviously minimal value in under 10 ms, including struct-in-array-in-struct shapes built with plain `.map`, because pbt shrinks through recorded sample trees rather than inverting mappers. The one defect, unions never shrinking toward nil, is fixed in Flurry's compiler.

## Goals

- `Flurry.from(type)` returns a plain pbt arbitrary for any supported Sorbet type, including structs, enums, unions, collections and tuples.
- `Flurry.args(method)` returns an arbitrary of a method's arguments, derived from its sig.
- Compose freely with pbt: Flurry arbitraries go anywhere pbt arbitraries do, and pbt arbitraries work as Flurry overrides.
- Shrink well: nil-first unions, sensible sizes, bounded recursion.

## Non-goals

- A test runner API (forall, call wrappers, discards, custom reporting); pbt and the user's test framework own running and reporting.
- A generation or shrinking engine (pbt owns it), or generic generators pbt already ships.
- RSpec or Minitest adapters.
- Stateful testing, Ractor workers, or a codebase-wide fuzzer.

## Constraints

- Ruby 3.3+ (inherited from pbt). Runtime dependencies: pbt and sorbet-runtime.
- pbt's public API only: no reaching into Sample, runner internals or private constants, because pbt is pre-1.0.
- No test-framework dependency: Flurry loads and works without RSpec or Minitest.

## Public API

The whole API is a handful of functions that return pbt arbitraries or answer type questions: `Flurry.from`, `Flurry.args`, `Flurry.valid_return?`, `Flurry.register`, `Flurry.json` and `Flurry.configure`. The examples use this code under test:

```ruby
# typed: strict
class LineItem < T::Struct
  const :sku, String
  const :quantity, Integer
  const :unit_price_cents, Integer
end

class Cart < T::Struct
  const :items, T::Array[LineItem]
  const :coupon, T.nilable(String)
end

class Pricing
  extend T::Sig

  sig { params(tax_rate: Float).void }
  def initialize(tax_rate:) = @tax_rate = tax_rate

  sig { params(cart: Cart).returns(Quote) }
  def quote(cart) = ...

  sig { params(payload: T::Hash[String, T.untyped]).returns(Cart) }
  def self.cart_from_json(payload) = ...
end
```

### Flurry.from

```ruby
Flurry.from(Cart)                             # a plain pbt arbitrary
Flurry.from(T::Array[T.nilable(Integer)])

# Composes with everything in pbt
Pbt.tuple(Flurry.from(Cart), Pbt.integer(min: 1, max: 20))
Flurry.from(Cart).filter { _1.items.any? }
Flurry.from(Cart).map { CartPresenter.new(_1) }

# Scoped overrides: any pbt arbitrary, applied at any depth, this call only
Flurry.from(Cart, types: { String => Pbt.ascii_string(max: 8), Integer => Pbt.integer(min: 0) })
```

Precedence: scoped `types:` override, then registry, then inference.

### Flurry.args

An arbitrary of a method's arguments, read from its sig. For an `UnboundMethod` it also builds a receiver from the owner's `initialize` sig. Values are `Flurry::Args` (receiver, positional, keywords) with `#call(method)` to apply them.

```ruby
it "quotes are internally consistent" do
  Pbt.assert do
    Pbt.property(Flurry.args(Pricing.instance_method(:quote))) do |args|
      q = args.call(Pricing.instance_method(:quote))
      expect(q.total_cents).to eq(q.subtotal_cents - q.discount_cents)
    end
  end
end

Flurry.args(Pricing.instance_method(:quote), cart: Flurry.from(Cart).filter { _1.items.any? })   # per-parameter override
```

Every keyword is a parameter name, so `Flurry.args` has no `types:`; scoped type overrides for args come via `Flurry.register` or per-parameter overrides.

A method without a sig raises `Flurry::NoSigError`.

### Flurry.valid_return?

Checks a value against a method's declared return type with `recursively_valid?` (generics are erased at runtime, so `valid?` is not enough). Returns true for void.

```ruby
Pbt.property(Flurry.args(meth)) { |args| expect(Flurry.valid_return?(meth, args.call(meth))).to be(true) }
```

### Registry

```ruby
# Project-wide default (spec_helper). Scoped types: overrides still win.
Flurry.register(LineItem) do
  Pbt.fixed_hash(
    sku: Pbt.ascii_string(min: 3, max: 8).map { "SKU-#{_1}" },
    quantity: Pbt.integer(min: 1, max: 50),
    unit_price_cents: Pbt.integer(min: 1, max: 100_000),
  ).map { LineItem.new(**_1) }
end
```

### T.untyped

`T.untyped` cannot be generated. Flurry raises when the arbitrary is built, naming the path:

```
Flurry::UntypedError: can't generate Pricing.cart_from_json(payload)
  at path: payload → values → T.untyped
  fix: pass `payload: <arbitrary>` or tighten the sig
```

An override records the convention the code relies on; `Flurry.json` is a ready-made JSON-shaped arbitrary. A stable override is a candidate for a real `T::Struct` in the sig.

### Configuration

```ruby
Flurry.configure do |c|
  c.string_max = 20     # pbt defaults strings and arrays to max 10
  c.array_max = 10
  c.max_depth = 4       # recursive types fall back to nil past this depth
end
```

Run options (`num_runs`, `seed`, `max_shrinks`, `verbosity`) stay on `Pbt.assert`; Flurry adds none.

## Architecture

Flurry is a single library that sits between a team's existing pbt tests and its Sorbet types. Tests call pbt as they do today; Flurry hands them arbitraries, built from sorbet-runtime's type objects using pbt's public API.

The test framework and pbt's runner never see Flurry, only the arbitraries it returns.

```
lib/
  sorbet-flurry.rb          # entry point: require "sorbet-flurry"
  sorbet-flurry/
    compiler.rb             # Sorbet type → pbt arbitrary
    sig_reader.rb           # method → Flurry::Args arbitrary
    args.rb                 # Flurry::Args value + #call
    registry.rb  scope.rb   # defaults and scoped overrides
    sorbet_adapter.rb       # the only file touching sorbet-runtime internals
    json.rb  config.rb  errors.rb  version.rb
```

The codebase is one pack. Two boundaries matter: sorbet-runtime internals (`T::Types::*`, signature fields, `T::Private::Types::Void`) only through `sorbet_adapter.rb`, and pbt only through its public API.

### Compiler

Walks a `T::Types::*` tree and returns a pbt arbitrary. It tracks scope (overrides in force), path (for error messages) and depth (for recursive types).

```ruby
module Flurry
  class Compiler
    def compile(type, path: [], depth: 0)
      type = SorbetAdapter.coerce(type)
      override = @scope.override_for(type)            # scoped types:, then registry
      return override if override

      case SorbetAdapter.kind(type)
      in [:simple, Integer]   then Pbt.integer
      in [:simple, String]    then Pbt.string(max: @config.string_max)
      in [:array, elem]       then Pbt.array(compile(elem, path: [*path, :element], depth:), max: @config.array_max)
      in [:union, branches]   then union(branches, path:, depth:)
      in [:struct, klass]     then struct(klass, path:, depth: depth + 1)
      in [:untyped]           then raise UntypedError.new(path)
      # ... see Type mapping
      end
    end

    private def struct(klass, path:, depth:)
      props = SorbetAdapter.props(klass).to_h { |name, t| [name, compile(t, path: [*path, name], depth:)] }
      Pbt.fixed_hash(**props).map { klass.new(**_1) }   # no unmapper needed: pbt shrinks through sample trees
    end
  end
end
```

### SigReader and Args

`Flurry.args(method, **overrides)` reads the sig and builds one arbitrary for the whole call: receiver (from the owner's `initialize` sig when the method is unbound), positional args and keyword args, combined with `Pbt.fixed_hash` and mapped to a `Flurry::Args`. Optional keywords are sometimes omitted to exercise defaults.

```ruby
Args = Data.define(:receiver, :positional, :keywords) do
  def call(meth)
    target = meth.is_a?(UnboundMethod) ? meth.bind(receiver) : meth
    target.call(*positional, **keywords)
  end

  def inspect = "#{receiver&.inspect}.(#{[*positional.map(&:inspect), *keywords.map { "#{_1}: #{_2.inspect}" }].join(', ')})"
end
```

`inspect` matters: pbt prints the minimal counterexample with it, so a failing `Args` reads like the call that failed.

### Determinism

All randomness comes from pbt, seeded per run. Flurry's mapping code must not call `rand` or `Time.now`; user code that does makes pbt's replay unreliable.

### Type mapping

Each Sorbet type compiles to a pbt arbitrary. Most map directly; unions, sizes and recursion need Flurry-specific encodings so shrinking reaches the simplest value.

| Sorbet type | pbt arbitrary | Spike status |
| --- | --- | --- |
| Integer | `Pbt.integer` | Verified |
| String | `Pbt.string(max: string_max)`; pbt's default max of 10 is too small | Verified |
| Float | `Pbt.float` | Generated; shrinking unverified |
| Symbol | `Pbt.symbol` | Verified |
| T::Boolean | `Pbt.boolean` | Verified |
| T::Enum | `Pbt.constant_from(*values)`, shrinks toward the first value | Verified |
| T.nilable(X), T.any(A, B) | Index-tuple union, nil branch first (below) | Verified |
| T::Array[X] | `Pbt.array(max: array_max)` | Verified |
| T::Hash[K, V] | `Pbt.hash` | Verified |
| T::Set[X] | `Pbt.array(...).map(&:to_set)` | Unverified |
| [A, B] tuples | `Pbt.tuple` | Unverified |
| {a: A} shapes | `Pbt.fixed_hash` | Unverified |
| T::Struct | `Pbt.fixed_hash(props in order).map { klass.new(**_1) }` | Verified; defaults and optional props unverified |
| T.untyped | Raises `UntypedError` with its path | n/a |
| User classes | Registry, else built from the `initialize` sig | n/a |
| T.proc, T.type_parameter | Later milestone | n/a |

### Unions

pbt's `one_of` keeps shrinking inside the branch it picked, so `T.nilable(String)` minimizes to `""` instead of nil. Flurry draws the branch index as a shrinkable integer instead. Past the depth limit only the branches that recurse into a struct being compiled are dropped (typically leaving nil alone); non-recursive branches stay. Generating every recursing branch would never terminate. Unions wider than four branches, and recursive unions, draw the index with `bind` and build only the chosen branch.

```ruby
def union(branches, path:, depth:)
  nil_first = branches.sort_by { SorbetAdapter.nil_type?(_1) ? 0 : 1 }
  return Pbt.constant(nil) if depth >= @config.max_depth && SorbetAdapter.nil_type?(nil_first.first)

  arbs = nil_first.map { compile(_1, path:, depth:) }
  return arbs.first if arbs.size == 1
  Pbt.tuple(Pbt.integer(min: 0, max: arbs.size - 1), *arbs).map { |i, *vs| vs[i] }
end
```

The tuple generates every branch on each draw. That is cheap for nilables but wasteful for wide unions: wide (more than four branches) or recursive unions draw the index with `bind` and build only the chosen branch.

### Sizes and recursion

pbt has fixed per-arbitrary maxima and no size growth over a run, so Flurry sets `string_max` and `array_max` itself. Recursive structs (`T.nilable(Node)` inside `Node`) rely on the depth limit above; a recursive type with no nil branch raises at compile time.

### sorbet-runtime notes

- Use `recursively_valid?`, never `valid?`: generics are erased at runtime, so `T::Array[Integer].valid?(["a"])` is true.
- `T::Utils.signature_for_method` returns nil for methods without a sig and forces lazily defined sigs.
- The signature exposes `arg_types`, `kwarg_types`, `req_kwarg_names`, `rest_type`, `block_type`, `return_type`.
- `T::Struct` exposes props with type, optional and default information.

## Shrinking

pbt does all shrinking. Flurry's job is to compile types into arbitraries that pbt can shrink well, and to catch any pbt upgrade that makes shrinking worse.

### How pbt shrinks

- `Pbt.property` records each generated value with a lazy tree of shrink candidates (a sample). Mapped values shrink through that tree, so `.map { klass.new(**_1) }` needs no inverse function.
- Shrinking is greedy: the first failing candidate wins and there is no backtracking. The cap is 10,000 accepted steps.
- Integers shrink toward 0; arrays try shorter slices, then single deletions, then each element; tuples and fixed hashes shrink one slot at a time; `constant_from` shrinks toward earlier choices.
- `one_of` and `frequency` never move to an earlier branch, which is why Flurry encodes unions itself.
- `RunDetails#num_shrinks` counts accepted steps; attempts are not exposed.

### Shrink benchmark suite

The spike's cases become a permanent test suite with known minimal results. CI runs it on every PR and against pbt's latest release, so a pbt upgrade that degrades shrinking fails loudly.

| Case | Type | Property | Minimal result |
| --- | --- | --- | --- |
| a | `T::Array[Integer]` | sum <= 100 | `[101]` |
| b | `String` | size <= 10 | 11 spaces |
| c | `T::Array[T::Array[Integer]]` | size < 2 | `[[], []]` |
| d | `LineItem` | unit_price_cents >= 0 | `LineItem(sku: "", quantity: 0, unit_price_cents: -1)` |
| e | `Cart` | total quantity <= 10 | one item, quantity 11, coupon: nil |
| f | `Cart` | `coupon.nil? \|\| items.any?` | `Cart(items: [], coupon: "")` |
| g | `T::Array[T.any(Integer, String)]` | no strings | `[""]` |
| h | `T::Array[Cart]` | each cart's quantity <= 10 | one cart, one item, quantity 11, coupon: nil |

```ruby
expect_shrinks_to(LineItem.new(sku: "", quantity: 0, unit_price_cents: -1), seeds: [1, 2, 3]) do
  Flurry.from(LineItem).then { |arb| Pbt.property(arb) { raise if _1.unit_price_cents < 0 } }
end
```

The suite records accepted steps and wall time per case; a jump of more than 50% is flagged.

### pbt gaps and upstream plan

| Gap | Flurry's workaround | Upstream |
| --- | --- | --- |
| `one_of` never shrinks to an earlier branch | Index-tuple union encoding | PR: yield earlier-branch samples first, as fast-check and Hypothesis do |
| No size parameter or growth over runs | `string_max` and `array_max` config | Discuss; a larger change |
| No recursive-arbitrary combinator | Depth limit in the compiler | PR: a letrec-style combinator |
| Shrink attempts not exposed | Report accepted steps only | PR: add a field to `RunDetails` |
| No mid-test draws | Not in v1; `bind` covers known dependencies | Discuss; medium effort |
| Ractor with closures and structs untested | Default to `worker: :none` | n/a |

When an upstream change lands and Flurry's minimum pbt version includes it, the matching workaround is deleted.

## Codebase health

Flurry is tested with pbt and with itself: properties over generated Sorbet types check the compiler, and static checks enforce the two boundaries, sorbet-runtime only through the adapter and pbt only through its public API.

| Tool | Scope | Protects |
| --- | --- | --- |
| Properties (Flurry + pbt) | compiler, sig reader | Generated values match their types; override and registry precedence |
| Unit tests (Minitest) | errors, config, Args, adapter | Error paths and edge cases |
| Shrink benchmark suite | compiler encodings, pbt upgrades | Shrink quality and speed |
| Example suite | README-style RSpec and Minitest files | Flurry composes with plain pbt tests in both frameworks |
| Sorbet `typed: strict` | all of lib/ | Internal correctness |
| RuboCop + rubocop-sorbet + rubocop-performance + custom cops | all of lib/ | Boundaries, determinism, style |
| Boundary test (Prism) | all of lib/ | Adapter isolation, pbt public API, no test-framework constants |
| mutant | compiler, sig reader | That tests catch bugs |
| SimpleCov (branch) | all | A floor, not a target |

### Core properties

`Flurry::Testing.sorbet_type` is a pbt arbitrary that generates Sorbet types up to a given depth, so type coverage is checked automatically rather than by a hand-kept list.

```ruby
# Generated values match their type, including every shrink candidate pbt tries.
Pbt.assert do
  Pbt.property(Flurry::Testing.sorbet_type(max_depth: 3).bind { |t| Pbt.tuple(Pbt.constant(t), Flurry.from(t)) }) do |type, value|
    raise "#{type} produced #{value.inspect}" unless T::Utils.coerce(type).recursively_valid?(value)
  end
end

# Flurry.args values satisfy the method's parameter types.
Pbt.assert do
  Pbt.property(Flurry::Testing.signed_method.bind { |m| Pbt.tuple(Pbt.constant(m), Flurry.args(m)) }) do |meth, args|
    raise unless Flurry::Testing.args_match_sig?(meth, args)
  end
end
```

### Boundary test

```ruby
PBT_PUBLIC = %w[Pbt.integer Pbt.string Pbt.array Pbt.tuple Pbt.fixed_hash Pbt.hash Pbt.one_of
                Pbt.constant Pbt.constant_from Pbt.float Pbt.symbol Pbt.boolean]

Dir["lib/sorbet-flurry/**/*.rb"].each do |file|
  refs = constant_references(Prism.parse_file(file))
  assert_empty pbt_refs(refs) - PBT_PUBLIC, "#{file} uses pbt internals"
  assert_empty refs.grep(/\A(RSpec|Minitest)\b/), "#{file} depends on a test framework"
  assert_empty refs.grep(/\AT::(Types|Private)/), "#{file} bypasses sorbet_adapter" unless file.end_with?("sorbet_adapter.rb")
end
```

The pbt allowlist grows deliberately, one reviewed API at a time.

### Custom cops

- No `rand`, `Random`, `SecureRandom` or `Time.now` in lib/: randomness comes from pbt.
- No `send`, `instance_variable_get` or `const_get` on pbt objects.

### Compatibility

The sorbet-runtime adapter and the pbt dependency are the main long-term risks, so CI runs Ruby 3.3, 3.4 and 4.0 against the minimum and latest supported versions of both gems. A nightly job also runs against pbt's main branch and the newest sorbet-runtime.

### Other practices

- README code blocks are extracted and run in CI.
- Every command in AGENTS.md runs in CI, so instructions can't go stale.
- A public API snapshot (`api_surface.txt`: public constants, methods, sigs) is diffed in CI.
- mutant: confirm its license terms for this project's release model before relying on it.

## CI/CD

PRs run fast parallel checks, the merge queue reruns them on top of main with heavier jobs, nightly runs hunt for new bugs without blocking, and releases publish through RubyGems trusted publishing behind a human approval.

Agents drive every step up to the merge queue; GitHub Actions does everything after a merge, and publishing waits on a person.

The repo lives under a GitHub organization, because merge queues are only available for public org-owned repos or private repos on Enterprise Cloud.

### PR checks and merge queue

One workflow handles both events, because required checks must also report on `merge_group` or queued PRs never merge. A single `ci-ok` job is the only required check, so matrix changes never touch branch rules.

```yaml
# .github/workflows/ci.yml
on:
  pull_request:
  merge_group:

concurrency:
  group: ci-${{ github.event.pull_request.number || github.sha }}
  cancel-in-progress: true

permissions:
  contents: read

jobs:
  lint:           # rubocop
  typecheck:      # srb tc
  boundary:       # boundary test: adapter isolation, pbt public API, no test-framework constants
  unit:
    strategy:
      fail-fast: false
      matrix:
        ruby: ["3.3", "3.4", "4.0"]
        sorbet_runtime: [min, latest]
        pbt: [min, latest]
  properties:
    env:
      FLURRY_TEST_SEED: ${{ github.sha }}   # our suite's seed, so red checks reproduce
  examples:       # RSpec and Minitest example files using pbt + Flurry
  shrink_quality: # benchmark cases vs known minimal results, pbt min and latest
  package:        # gem build, gem install, require "sorbet-flurry" without RSpec/Minitest loaded
  agents_md:      # every command in AGENTS.md runs
  api_surface:    # api_surface.txt matches lib/
  mutant_changed:
    if: github.event_name == 'pull_request'
    # bundle exec mutant run --since origin/main
  properties_deep:
    if: github.event_name == 'merge_group'
    env: { FLURRY_TEST_RUNS: "1000" }

  ci-ok:
    if: always()
    needs: [lint, typecheck, boundary, unit, properties, examples, shrink_quality,
            package, agents_md, api_surface, mutant_changed, properties_deep]
    runs-on: ubuntu-latest
    steps:
      - run: |
          echo '${{ toJSON(needs) }}' | jq -e 'all(.[]; .result == "success" or .result == "skipped")'
```

Targets: PR checks about 5 minutes, merge queue about 10. Anything slower moves to nightly.

### Nightly

```yaml
# .github/workflows/nightly.yml
on:
  schedule: [{ cron: "17 9 * * *" }]
  workflow_dispatch:

jobs:
  random_seeds:  # 20 shards, random seed each, 1000 runs
  upstream_head: # pbt main branch + newest sorbet-runtime + Ruby head, continue-on-error
  mutant_full:   # all of lib/
  report:
    if: failure()
    # gh issue create --label nightly-failure, with seed and replay command
```

### Release

Publishing uses RubyGems trusted publishing with the `release-gem` action: GitHub Actions exchanges an OIDC token for a short-lived RubyGems token, so no long-lived API key exists. The trusted publisher is configured with the `release` environment, which requires a human approval.

1. The release agent reads merged PRs since the last tag, proposes the version bump, and opens a "Release vX.Y.Z" PR updating `CHANGELOG.md` and `lib/sorbet-flurry/version.rb`. It goes through normal checks and the queue.
2. CI diffs `api_surface.txt`. A removal with a patch bump fails the release PR. Pre-1.0, a breaking change is a minor bump.
3. On merge, `release.yml` tags the version and creates the GitHub Release.
4. The publish job waits on the `release` environment; Will or Sam approves.
5. A verify job installs the gem from rubygems.org in a clean container and runs `examples/smoke.rb`.

```yaml
# .github/workflows/release.yml
on:
  push:
    branches: [main]
    paths: [lib/sorbet-flurry/version.rb]

jobs:
  tag:
    permissions: { contents: write }
  publish:
    needs: tag
    environment: release
    permissions:
      id-token: write
      contents: write
    steps:
      - uses: actions/checkout@v4
      - uses: ruby/setup-ruby@v1
        with: { bundler-cache: true, ruby-version: ruby }
      - uses: rubygems/release-gem@v1
  verify:
    needs: publish
    # gem install sorbet-flurry -v <version> && ruby examples/smoke.rb
```

### Repository settings

- Ruleset on main: PR required, merge queue required, `ci-ok` required, 0 approvals required, squash merges only, no force pushes.
- Auto-merge disabled. Agents merge only through `bin/merge-pr` (see Agent workflow).
- Ruleset on `v*` tags: only the release workflow creates them.
- Workflow default permissions read-only; `contents: write` and `id-token: write` granted per job.
- Dependabot or Renovate pins Actions to commit SHAs and groups sorbet-runtime bumps.

## Agent workflow

Claude sessions write, review and merge code; GitHub Actions does everything a merge triggers. Merging goes only through a gate script that checks CI and a review pinned to the head commit, and every post-merge action is denied locally.

### Roles

| Role | Runs | Does | Never does |
| --- | --- | --- | --- |
| Author (coding agent) | Local Claude session | Implements, then /ship | Merges without the gate |
| Reviewer (review skill) | Local, posts via `gh pr review` | Comments marked must-fix or nit; posts `agent-review` status on the head SHA when clean | Pushes commits |
| Steward (/steward) | Local | Fixes red checks and must-fix comments | Resolves a reviewer thread without a commit addressing it |
| Merger | Local | Runs `bin/merge-pr <n>` | Runs `gh pr merge` directly |
| Release agent | On demand | Drafts the release PR | Tags, publishes |
| Will / Sam | GitHub UI | Approves the `release` environment, edits the gate and settings | |

Loop limits: at most 3 review rounds, then the PR gets a `needs-human` label and the loops stop.

### Merge gate

```ruby
#!/usr/bin/env ruby
# bin/merge-pr <number>: the only way agents merge (adds the PR to the merge queue)
require "json"

pr = JSON.parse(`gh pr view #{ARGV.fetch(0)} --json number,isDraft,labels,headRefOid,statusCheckRollup`)
head = pr["headRefOid"]
labels = pr["labels"].map { _1["name"] }

abort "draft PR"                  if pr["isDraft"]
abort "needs-human label is set"  if labels.include?("needs-human")
abort "ci-ok is not green"        unless pr["statusCheckRollup"].any? { _1["name"] == "ci-ok" && _1["conclusion"] == "SUCCESS" }

clean = `gh api repos/{owner}/{repo}/commits/#{head}/statuses --jq '.[] | select(.context=="agent-review") | .state'`.lines.first&.strip
abort "no clean agent review for #{head[0, 7]}" unless clean == "success"

exec "gh", "pr", "merge", pr["number"].to_s, "--squash"
```

The reviewer posts the status on the exact commit it reviewed, so a later push invalidates it:

```sh
gh api repos/{owner}/{repo}/statuses/$HEAD_SHA \
  -f state=success -f context=agent-review -f description="no must-fix findings"
```

`agent-review` is not a required check in GitHub; only `bin/merge-pr` reads it, so it doesn't block the merge queue.

### Local permissions

Every action a merge triggers in a workflow is denied locally, and the gate and settings can't be edited by the agents they bind. Verify the rule syntax against the installed Claude Code version.

```jsonc
// .claude/settings.json
{
  "permissions": {
    "allow": ["Bash(bin/merge-pr *)"],
    "deny": [
      "Bash(gh pr merge*)",
      "Bash(git push origin main*)", "Bash(git push * main*)",
      "Bash(git tag*)", "Bash(git push --tags*)", "Bash(git push * v[0-9]*)",
      "Bash(gh release*)", "Bash(gem push*)", "Bash(gh workflow run*)",
      "Bash(gh api *pending_deployments*)",
      "Bash(git push --force*)",
      "Edit(bin/merge-pr)", "Write(bin/merge-pr)", "Edit(.claude/settings.json)"
    ]
  }
}
```

The root AGENTS.md repeats these commands in its never-do list with the reason for each, because deny rules match how a command is written and a wrapper script could get around them.

### Instruction files

```
AGENTS.md              # all project instructions
CLAUDE.md              # one line: @AGENTS.md
REVIEW.md              # review-only rules, self-contained
```

- AGENTS.md holds the content; CLAUDE.md is one line, `@AGENTS.md`, so Claude Code loads it in every case and other agents read the same file.
- Flurry is one pack, so root files cover everything. If a second pack is ever added, it gets its own AGENTS.md, CLAUDE.md and REVIEW.md, and the boundary test starts enforcing a pack rule.
- REVIEW.md contains no `@` imports or references. The review skill reads it explicitly, since local `/code-review` does not load it.
- The gemspec's `files` is an explicit allowlist, so none of these ship in the gem.
- The boundary test asserts all three files exist and CLAUDE.md is exactly `@AGENTS.md`.

AGENTS.md covers, in order: purpose (Sorbet types to pbt arbitraries, nothing more); exact commands (setup, each test tier, `srb tc`, `rubocop`, `bench:shrink`, seed replay); boundaries (sorbet-runtime only via the adapter, pbt public API only, no test-framework dependency); invariants (no randomness outside pbt, `recursively_valid?` for return checks, nil-first index-tuple unions, depth limit forces nil); a "when you change X, also do Y" table (new type kind → `Flurry::Testing.sorbet_type` coverage and a benchmark case; encoding change → before/after `bench:shrink` numbers; public API change → `api_surface.txt`, CHANGELOG, README; adapter change → run the version matrix); the scope guard (no forall, adapters or reporters: propose those in an issue); the workflow (/ship, `bin/merge-pr`, PR description with test evidence); the never-do list with reasons.

REVIEW.md (under ~60 lines) covers: must-fix items with how to detect each; the evidence rule (every behavioral claim cites file:line); paths to skip (`sorbet/rbi/**`, `gemfiles/*.lock`, `spike/**`); loop rules (max 3 rounds, then needs-human; post the `agent-review` status when clean; never merge).

### Prompt for the coding agent

> Write AGENTS.md, CLAUDE.md (only "@AGENTS.md") and REVIEW.md at the repo root, as described in the Agent workflow section of the spec. Derive commands and paths from the actual repo and verify each command runs. REVIEW.md is self-contained, with no imports or links. Keep REVIEW.md under ~60 lines and AGENTS.md under ~80 lines; long files dilute the rules.

## Milestones

Start from the spike's compiler and harden it before building the API on top. Each milestone ends when its exit criteria pass in CI.

1. **Repo and pipeline.** Org repo, rulesets, ci.yml with ci-ok and the version matrix, RuboCop, Sorbet, boundary test, AGENTS.md / CLAUDE.md / REVIEW.md, .claude/settings.json, bin/merge-pr.
   Exit: an empty PR goes through review, the gate and the merge queue.
2. **Compiler on pbt.** Port the spike's compiler behind the adapter: primitives, enums, arrays, hashes, structs, nil-first index-tuple unions, string_max and array_max; `Flurry::Testing.sorbet_type`.
   Exit: the validity property passes across generated types; shrink benchmark cases a–h pass on 3 seeds against pbt min and latest.
3. **Close the spike's gaps.** Float shrinking in a failing case; struct props with defaults and optional props; T::Set, tuples and shapes; depth-limited recursive structs; UntypedError paths; timing on large inputs.
   Exit: each gap has a benchmark case or a property, and recursive types terminate.
4. **Sig helpers.** `Flurry.args` (SigReader, receivers from initialize, optional keywords sometimes omitted, `Args#call`, readable inspect), `Flurry.valid_return?`, `NoSigError`.
   Exit: the Pricing examples run as plain pbt tests in both the RSpec and Minitest example suites.
5. **Overrides and helpers.** Registry, scoped `types:` overrides, per-parameter overrides on `Flurry.args`, `Flurry.json`, `Flurry.configure`.
   Exit: precedence properties pass; README examples run in CI.
6. **First release.** API snapshot, changelog, trusted publisher configured, release workflow.
   Exit: 0.1.0 published and verified from rubygems.org.
7. **Upstream and later.** Contact pbt's maintainer; open PRs for earlier-branch `one_of` shrinking, shrink attempts in `RunDetails`, and a recursive combinator; delete workarounds as they land. Later, only on demand: `T.proc` stubs, `T.type_parameter`, and a runner layer (forall, reporting) as a separate pack or gem.

## Decisions and open questions

| Decision | Choice | Reason |
| --- | --- | --- |
| Scope | Types only: arbitraries and sig helpers; no runner, adapters or reporting | Teams keep writing pbt tests as they do now; the smallest useful product; a runner layer can follow as a separate pack if users ask |
| Engine | pbt, as a dependency | The spike shrank all cases, including nested structs, to minimal values on 3/3 seeds in under 10 ms; building our own engine would duplicate months of work |
| Integration | Separate gem using pbt's public API, not a fork or merge | Ships independently; pbt stays the engine; pre-1.0 internals stay out of reach |
| Name | Flurry; gem `sorbet-flurry`, module `Flurry`, files under `lib/sorbet-flurry/` | `flurry` alone is taken on rubygems.org; `lib/sorbet/` would claim Sorbet's namespace and `lib/flurry/` would collide with the flurry gem's files |
| Type source | sorbet-runtime at runtime | Resolved types for free |
| Unions | Nil-first index tuple; wide or recursive unions draw the index with `bind` | pbt's `one_of` never shrinks to earlier branches |
| Return check | A helper (`valid_return?`), not automatic | No runner to hook into |
| T.untyped | Raise with a path | Forces the convention to be written down as an override |
| Boundaries | Prism boundary test, not Packwerk | Three rules |
| Merging | Agents via `bin/merge-pr`; auto-merge off; 0 approvals | Authors can't approve their own PRs; the gate checks CI and a head-pinned review |
| Publishing | Trusted publishing behind the `release` environment | No long-lived keys; a human approves every release |

### Open questions

- Reserve `sorbet-flurry` on rubygems.org (its page returned no gem on 2026-12-09).
- pbt version policy: which minimum to support, and how fast to follow pbt releases while it is pre-1.0.
- Whether pbt's maintainer wants a Sorbet integration upstream.
- Whether users will want a runner layer; revisit after 0.1.0 feedback.
- mutant licensing for this project's release model.
- Whether to turn on hosted Claude Code Review in addition to the local review skill.
