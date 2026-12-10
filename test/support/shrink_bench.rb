# frozen_string_literal: true

require "json"
require "pbt"
require "sorbet-flurry"
require_relative "fixtures"

# Shared by test/shrink/cases_test.rb and `rake bench:shrink`: cases a-m, each a type and a predicate that
# must hold; the property fails when it does not, and pbt shrinks to the minimal violating value.
module ShrinkBench
  SEEDS = [1, 2, 3].freeze
  NUM_RUNS = 100

  def self.carts_qty(carts) = carts.sum { |c| c.items.sum(&:quantity) }

  one_cart = ->(v) { v.items.size == 1 && v.items[0].quantity == 11 && v.coupon.nil? }
  # name => [type, predicate that must hold, expected minimum (value or checking proc)]
  CASES = {
    "a" => [T::Array[Integer], ->(v) { v.sum <= 100 }, [101]],
    "b" => [String, ->(v) { v.size <= 10 }, " " * 11],
    "c" => [T::Array[T::Array[Integer]], ->(v) { v.size < 2 }, [[], []]],
    "d" => [LineItem, ->(v) { v.unit_price_cents >= 0 }, LineItem.new(sku: "", quantity: 0, unit_price_cents: -1)],
    "e" => [Cart, ->(v) { carts_qty([v]) <= 10 }, one_cart],
    "f" => [Cart, ->(v) { v.coupon.nil? || v.items.any? }, Cart.new(items: [], coupon: "")],
    "g" => [T::Array[T.any(Integer, String)], ->(v) { v.none?(String) }, [""]],
    "h" => [T::Array[Cart], ->(v) { carts_qty(v) <= 10 }, ->(v) { v.size == 1 && one_cart.call(v[0]) }],
    "i" => [Float, ->(v) { v <= 100.0 }, ->(v) { v > 100.0 && v < 100.01 }],
    "j" => [T::Set[Integer], ->(_) { false }, Set.new],
    "k" => [[Integer, String], ->(v) { v[0] <= 5 }, [6, ""]],
    "l" => [{ a: Integer, b: T.nilable(String) }, ->(v) { v[:a] <= 5 }, { a: 6, b: nil }],
    "m" => [Node, ->(_) { false }, Node.new(value: 0, left: nil, right: nil)]
  }.freeze

  def self.property(type, holds)
    Pbt.property(Flurry.from(type)) { |v| raise "property failed" unless holds.call(v) }
  end

  # Structs have no value equality; compare structurally.
  def self.plain(value)
    case value
    when T::Struct then value.class.props.keys.to_h { |k| [k, plain(value.public_send(k))] }.merge(class: value.class)
    when Array then value.map { plain(_1) }
    else value
    end
  end

  # [accepted shrink steps, wall ms, minimal value, failed?] for one case and seed.
  def self.run(name, seed)
    type, holds, = CASES.fetch(name)
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    details = Pbt.check(seed: seed, num_runs: NUM_RUNS) { property(type, holds) }
    ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000
    [details.num_shrinks, ms.round(1), details.counterexample, details.failed]
  end

  def self.results
    CASES.keys.product(SEEDS).to_h do |name, seed|
      steps, ms, = run(name, seed)
      ["#{name}/#{seed}", { "steps" => steps, "ms" => ms }]
    end
  end

  # Prints a row per case/seed; true if any regressed. Steps are deterministic per seed, so >1.5x flags.
  # Wall time is noisy across machines: flag only a 1.5x slowdown that is also > 50 ms slower.
  def self.regressed?(base)
    results.map do |key, now|
      was = base[key]
      if was.nil?
        puts "#{key.ljust(4)} no baseline entry  FLAGGED (run `rake bench:shrink:record` after an intended change)"
        next true
      end
      bad = now["steps"] > was["steps"] * 1.5 || (now["ms"] > was["ms"] * 1.5 && now["ms"] - was["ms"] > 50)
      puts "#{key.ljust(4)} steps #{now["steps"]} (base #{was["steps"]})  ms #{now["ms"]} (base #{was["ms"]})" \
           "#{"  FLAGGED" if bad}"
      bad
    end.any?
  end

  module Assertions
    # The block returns a Pbt::Property expected to fail on every seed; its minimal counterexample (bare value,
    # one arbitrary) must equal `expected`, or satisfy it when it is a Proc.
    def expect_shrinks_to(expected, seeds: SEEDS, &blk)
      seeds.each do |seed|
        details = Pbt.check(seed: seed, num_runs: NUM_RUNS, &blk)
        assert details.failed, "seed #{seed}: property was not falsified"
        actual = details.counterexample
        ok = expected.is_a?(Proc) ? expected.call(actual) : ShrinkBench.plain(expected) == ShrinkBench.plain(actual)
        assert ok, "seed #{seed}: shrank to #{actual.inspect}, expected #{expected.inspect}"
      end
    end
  end
end
