# pbt-sorbet

[![Gem Version](https://img.shields.io/gem/v/pbt-sorbet)](https://rubygems.org/gems/pbt-sorbet)
[![CI](https://github.com/wbeard/pbt-sorbet/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/wbeard/pbt-sorbet/actions/workflows/ci.yml?query=branch%3Amain)

pbt-sorbet compiles Sorbet types into [pbt](https://github.com/ohbarye/pbt) arbitraries. Your property tests stay plain pbt; pbt-sorbet hands them generators built from your `sig`s and `T::Struct`s. It adds no runner, test-framework adapter or reporter.

Every `ruby` block below runs in CI (`bin/check-readme`) against the fixtures in `examples/support/pricing.rb`: `LineItem`, `Cart`, `Quote` and `Pricing`.

## Install

```ruby
# no-run
gem "pbt-sorbet"
```

Prereleases (`X.Y.Z.beta.N`, cut from a branch by the `release` workflow) install only with an explicit version: `gem install pbt-sorbet -v X.Y.Z.beta.N`.

Runtime dependencies are exactly `pbt` and `sorbet-runtime`. Ruby 3.3 or newer.

pbt version policy: pbt-sorbet supports `pbt >= 1.0, < 2` and uses only pbt's public API. CI runs the minimum and latest pbt; today both are 1.0.0.

## PbtSorbet.from

An arbitrary for any Sorbet type.

```ruby
require "pbt-sorbet"
require "pbt"
require_relative "examples/support/pricing"

Pbt.assert(num_runs: 20) do
  Pbt.property(PbtSorbet.from(Cart)) { |cart| raise "bad cart" unless cart.is_a?(Cart) }
end

# Composes with everything in pbt
Pbt.assert(num_runs: 20) do
  Pbt.property(Pbt.tuple(PbtSorbet.from(T::Array[T.nilable(Integer)]), Pbt.integer(min: 1, max: 20))) do |list, n|
    raise "bad" unless list.is_a?(Array) && n.between?(1, 20)
  end
end

# Scoped overrides: any pbt arbitrary, applied at any depth, this call only
cart = PbtSorbet.from(Cart, types: { String => Pbt.ascii_string(max: 8), Integer => Pbt.integer(min: 0) })
Pbt.assert(num_runs: 20) do
  Pbt.property(cart) { |c| raise "negative" if c.items.any? { _1.quantity.negative? } }
end
```

Precedence: scoped `types:` override, then the registry (`PbtSorbet.register`), then inference.

## PbtSorbet.args

An arbitrary of a method's arguments, read from its sig. For an `UnboundMethod` it also builds a receiver from the owner's `initialize` sig. Values are `PbtSorbet::Args` (receiver, positional, keywords) with `#call(method)` to apply them.

```ruby
require "pbt-sorbet"
require "pbt"
require_relative "examples/support/pricing"

quote = Pricing.instance_method(:quote)
Pbt.assert(num_runs: 20) do
  Pbt.property(PbtSorbet.args(quote)) do |args|
    q = args.call(quote)
    raise "inconsistent" unless q.total_cents == q.subtotal_cents - q.discount_cents
  end
end

# Per-parameter override: every keyword is a parameter name
nonempty = PbtSorbet.from(Cart).filter { _1.items.any? }
Pbt.assert(num_runs: 20) do
  Pbt.property(PbtSorbet.args(quote, cart: nonempty)) { |args| raise "empty" if args.positional.first.items.empty? }
end
```

A method without a sig raises `PbtSorbet::NoSigError`.

## PbtSorbet.valid_return?

Checks a value against a method's declared return type with `recursively_valid?` (generics are erased at runtime, so `valid?` is not enough). Always true for `void`.

```ruby
require "pbt-sorbet"
require "pbt"
require_relative "examples/support/pricing"

quote = Pricing.instance_method(:quote)
Pbt.assert(num_runs: 20) do
  Pbt.property(PbtSorbet.args(quote)) { |args| raise "bad return" unless PbtSorbet.valid_return?(quote, args.call(quote)) }
end
```

## PbtSorbet.register

A project-wide default generator for a type (put it in your test helper). Scoped `types:` overrides still win.

```ruby
require "pbt-sorbet"
require "pbt"
require_relative "examples/support/pricing"

PbtSorbet.register(LineItem) do
  Pbt.fixed_hash(
    sku: Pbt.ascii_string(min: 3, max: 8).map { "SKU-#{_1}" },
    quantity: Pbt.integer(min: 1, max: 50),
    unit_price_cents: Pbt.integer(min: 1, max: 100_000)
  ).map { LineItem.new(**_1) }
end

Pbt.assert(num_runs: 20) do
  Pbt.property(PbtSorbet.from(LineItem)) { |i| raise "bad sku" unless i.sku.start_with?("SKU-") && i.quantity >= 1 }
end
```

## T.untyped

`T.untyped` cannot be generated. pbt-sorbet raises `PbtSorbet::UntypedError` when the arbitrary is built, naming the path, and the fix is to record the convention your code relies on as an override.

```ruby
require "pbt-sorbet"
require "pbt"
require_relative "examples/support/pricing"

cart_from_json = Pricing.method(:cart_from_json)

begin
  PbtSorbet.args(cart_from_json)
  raise "expected UntypedError"
rescue PbtSorbet::UntypedError => e
  puts e.message
end

# Fix: pass an arbitrary for the parameter. The fixture reads "items" and "coupon", so keep those keys out.
payload = PbtSorbet.json(root: :object).filter { !_1.key?("items") && !_1.key?("coupon") }
Pbt.assert(num_runs: 20) do
  Pbt.property(PbtSorbet.args(cart_from_json, payload: payload)) do |args|
    raise "bad return" unless PbtSorbet.valid_return?(cart_from_json, args.call(cart_from_json))
  end
end
```

## PbtSorbet.json

A ready-made JSON-shaped arbitrary: nil, booleans, integers, finite floats, strings, arrays and string-keyed hashes. Use `PbtSorbet.json` (`root: :any`) wherever the type is plain `T.untyped`, and `PbtSorbet.json(root: :object)`, which always yields a Hash, for a `T::Hash[String, T.untyped]` parameter.

```ruby
require "pbt-sorbet"
require "pbt"

Pbt.assert(num_runs: 20) do
  Pbt.property(PbtSorbet.json(root: :object)) { |h| raise "not a hash" unless h.is_a?(Hash) }
end
Pbt.assert(num_runs: 20) do
  Pbt.property(PbtSorbet.json(max_depth: 2)) { |_v| nil }
end
```

A stable override is a candidate for a real `T::Struct` in the sig.

## Configuration

```ruby
require "pbt-sorbet"

PbtSorbet.configure do |c|
  c.string_max = 20     # pbt defaults strings and arrays to max 10
  c.array_max = 10
  c.max_depth = 4       # recursive types fall back to nil past this depth
end
```

`string_max` and `array_max` must be Integers >= 1 and `max_depth` an Integer >= 0, otherwise `ArgumentError`; `PbtSorbet.configure` needs a block. The root struct is depth 1, so `max_depth = 0` makes every recursive nilable nil. Configuration is snapshotted when an arbitrary is built (`PbtSorbet.from`, `PbtSorbet.args`, `PbtSorbet.json`): later changes never affect arbitraries you already hold. `PbtSorbet.reset!` restores the defaults and clears the registry.

pbt-sorbet's defaults are `string_max = 20`, `array_max = 10` and `max_depth = 4`.

Run options (`num_runs`, `seed`, `verbosity`) stay on `Pbt.assert`; pbt-sorbet adds none.

## Determinism

Replay depends on pbt's seed. Code under test, `map`/`filter` blocks and registered generators that call `rand`, `Random`, `SecureRandom` or `Time.now` make a failure impossible to replay or shrink reliably; draw randomness from pbt arbitraries only.

## Known limitations

- `max_depth` is a target, not a hard cap, when required props force nesting: a recursive cycle whose only exit sits behind required edges (`Order { items: T::Array[Item] }`, `Item { order: Order }`) still builds the required structs it needs, so a value can nest up to the cycle's required height past `max_depth` (never with a nilable or collection edge to cut instead). Past `max_depth`, recursing nilable branches become nil, recursive collections (and hash keys) are empty, and defaulted props and optional `initialize` params are omitted.
- sorbet-runtime's sig wrapper can misread a trailing Hash positional as keywords when the sig has `**kwrest` and no required keyword, raising `TypeError` on call.
- `T.proc` and `T.type_parameter` are unsupported (a non-nilable `T.proc` block parameter is rejected when the args arbitrary is built; a nilable one is called without a block).
- Unions wider than four branches and recursive unions draw the branch index with `bind` instead of a tuple (nil-first still holds).
