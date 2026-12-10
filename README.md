# sorbet-flurry

Flurry compiles Sorbet types into [pbt](https://github.com/ohbarye/pbt) arbitraries. Your property tests stay plain pbt; Flurry hands them generators built from your `sig`s and `T::Struct`s. It adds no runner, test-framework adapter or reporter.

Every `ruby` block below runs in CI (`bin/check-readme`) against the fixtures in `examples/support/pricing.rb`: `LineItem`, `Cart`, `Quote` and `Pricing`.

## Install

```ruby
# no-run
gem "sorbet-flurry"
```

Runtime dependencies are exactly `pbt` and `sorbet-runtime`. Ruby 3.3 or newer.

pbt version policy: Flurry supports `pbt >= 1.0, < 2` and uses only pbt's public API. CI runs the minimum and latest pbt; today both are 1.0.0.

## Flurry.from

An arbitrary for any Sorbet type.

```ruby
require "sorbet-flurry"
require "pbt"
require_relative "examples/support/pricing"

Pbt.assert(num_runs: 20) do
  Pbt.property(Flurry.from(Cart)) { |cart| raise "bad cart" unless cart.is_a?(Cart) }
end

# Composes with everything in pbt
Pbt.assert(num_runs: 20) do
  Pbt.property(Pbt.tuple(Flurry.from(T::Array[T.nilable(Integer)]), Pbt.integer(min: 1, max: 20))) do |list, n|
    raise "bad" unless list.is_a?(Array) && n.between?(1, 20)
  end
end

# Scoped overrides: any pbt arbitrary, applied at any depth, this call only
cart = Flurry.from(Cart, types: { String => Pbt.ascii_string(max: 8), Integer => Pbt.integer(min: 0) })
Pbt.assert(num_runs: 20) do
  Pbt.property(cart) { |c| raise "negative" if c.items.any? { _1.quantity.negative? } }
end
```

Precedence: scoped `types:` override, then the registry (`Flurry.register`), then inference.

## Flurry.args

An arbitrary of a method's arguments, read from its sig. For an `UnboundMethod` it also builds a receiver from the owner's `initialize` sig. Values are `Flurry::Args` (receiver, positional, keywords) with `#call(method)` to apply them.

```ruby
require "sorbet-flurry"
require "pbt"
require_relative "examples/support/pricing"

quote = Pricing.instance_method(:quote)
Pbt.assert(num_runs: 20) do
  Pbt.property(Flurry.args(quote)) do |args|
    q = args.call(quote)
    raise "inconsistent" unless q.total_cents == q.subtotal_cents - q.discount_cents
  end
end

# Per-parameter override: every keyword is a parameter name
nonempty = Flurry.from(Cart).filter { _1.items.any? }
Pbt.assert(num_runs: 20) do
  Pbt.property(Flurry.args(quote, cart: nonempty)) { |args| raise "empty" if args.positional.first.items.empty? }
end
```

A method without a sig raises `Flurry::NoSigError`.

## Flurry.valid_return?

Checks a value against a method's declared return type with `recursively_valid?` (generics are erased at runtime, so `valid?` is not enough). Always true for `void`.

```ruby
require "sorbet-flurry"
require "pbt"
require_relative "examples/support/pricing"

quote = Pricing.instance_method(:quote)
Pbt.assert(num_runs: 20) do
  Pbt.property(Flurry.args(quote)) { |args| raise "bad return" unless Flurry.valid_return?(quote, args.call(quote)) }
end
```

## Flurry.register

A project-wide default generator for a type (put it in your test helper). Scoped `types:` overrides still win.

```ruby
require "sorbet-flurry"
require "pbt"
require_relative "examples/support/pricing"

Flurry.register(LineItem) do
  Pbt.fixed_hash(
    sku: Pbt.ascii_string(min: 3, max: 8).map { "SKU-#{_1}" },
    quantity: Pbt.integer(min: 1, max: 50),
    unit_price_cents: Pbt.integer(min: 1, max: 100_000)
  ).map { LineItem.new(**_1) }
end

Pbt.assert(num_runs: 20) do
  Pbt.property(Flurry.from(LineItem)) { |i| raise "bad sku" unless i.sku.start_with?("SKU-") && i.quantity >= 1 }
end
```

## T.untyped

`T.untyped` cannot be generated. Flurry raises `Flurry::UntypedError` when the arbitrary is built, naming the path, and the fix is to record the convention your code relies on as an override.

```ruby
require "sorbet-flurry"
require "pbt"
require_relative "examples/support/pricing"

cart_from_json = Pricing.method(:cart_from_json)

begin
  Flurry.args(cart_from_json)
  raise "expected UntypedError"
rescue Flurry::UntypedError => e
  puts e.message
end

# Fix: pass an arbitrary for the parameter. The fixture reads "items" and "coupon", so keep those keys out.
payload = Flurry.json(root: :object).filter { !_1.key?("items") && !_1.key?("coupon") }
Pbt.assert(num_runs: 20) do
  Pbt.property(Flurry.args(cart_from_json, payload: payload)) do |args|
    raise "bad return" unless Flurry.valid_return?(cart_from_json, args.call(cart_from_json))
  end
end
```

## Flurry.json

A ready-made JSON-shaped arbitrary: nil, booleans, integers, finite floats, strings, arrays and string-keyed hashes. Use `Flurry.json` (`root: :any`) wherever the type is plain `T.untyped`, and `Flurry.json(root: :object)`, which always yields a Hash, for a `T::Hash[String, T.untyped]` parameter.

```ruby
require "sorbet-flurry"
require "pbt"

Pbt.assert(num_runs: 20) do
  Pbt.property(Flurry.json(root: :object)) { |h| raise "not a hash" unless h.is_a?(Hash) }
end
Pbt.assert(num_runs: 20) do
  Pbt.property(Flurry.json(max_depth: 2)) { |_v| nil }
end
```

A stable override is a candidate for a real `T::Struct` in the sig.

## Configuration

```ruby
require "sorbet-flurry"

Flurry.configure do |c|
  c.string_max = 20     # pbt defaults strings and arrays to max 10
  c.array_max = 10
  c.max_depth = 4       # recursive types fall back to nil past this depth
end
```

`string_max` and `array_max` must be Integers >= 1 and `max_depth` an Integer >= 0, otherwise `ArgumentError`; `Flurry.configure` needs a block. The root struct is depth 1, so `max_depth = 0` makes every recursive nilable nil. Configuration is snapshotted when an arbitrary is built (`Flurry.from`, `Flurry.args`, `Flurry.json`): later changes never affect arbitraries you already hold. `Flurry.reset!` restores the defaults and clears the registry.

Flurry's defaults are `string_max = 20`, `array_max = 10` and `max_depth = 4`.

Run options (`num_runs`, `seed`, `verbosity`) stay on `Pbt.assert`; Flurry adds none.

## Determinism

Replay depends on pbt's seed. Code under test, `map`/`filter` blocks and registered generators that call `rand`, `Random`, `SecureRandom` or `Time.now` make a failure impossible to replay or shrink reliably; draw randomness from pbt arbitraries only.

## Known limitations

- `max_depth` is a target, not a hard cap, when required props force nesting: a recursive cycle whose only exit sits behind required edges (`Order { items: T::Array[Item] }`, `Item { order: Order }`) still builds the required structs it needs, so a value can nest up to the cycle's required height past `max_depth` (never with a nilable or collection edge to cut instead). Past `max_depth`, recursing nilable branches become nil, recursive collections (and hash keys) are empty, and defaulted props and optional `initialize` params are omitted.
- sorbet-runtime's sig wrapper can misread a trailing Hash positional as keywords when the sig has `**kwrest` and no required keyword, raising `TypeError` on call.
- `T.proc` and `T.type_parameter` are unsupported (a non-nilable `T.proc` block parameter is rejected when the args arbitrary is built; a nilable one is called without a block).
- Unions wider than four branches and recursive unions draw the branch index with `bind` instead of a tuple (nil-first still holds).
