# frozen_string_literal: true

require "test_helper"
require "support/fixtures"

class CompilerCompositeTest < Minitest::Test
  cover "PbtSorbet::Compiler*"

  def teardown = PbtSorbet.reset!

  def assert_all_valid(type, arb = PbtSorbet.from(type))
    t = T::Utils.coerce(type)
    Pbt.assert(seed: 1, num_runs: 200) do
      Pbt.property(arb) do |v|
        raise "#{v.inspect} invalid for #{type}" unless PbtSorbet::SorbetAdapter.recursively_valid?(t, v)
      end
    end
  end

  def minimal(type, seed)
    Pbt.check(seed: seed, num_runs: 20) { Pbt.property(PbtSorbet.from(type)) { |_| raise "always" } }.counterexample
  end

  def test_struct_builds_instances_with_valid_props
    [LineItem, Cart].each { |k| assert_all_valid(k) }
    Pbt.assert(seed: 1, num_runs: 200) do
      Pbt.property(PbtSorbet.from(LineItem)) { |v| raise "not LineItem" unless v.is_a?(LineItem) }
    end
  end

  def test_enum_shrinks_to_first_value
    assert_equal Color.values.first, minimal(Color, 1)
    assert_all_valid(Color)
  end

  def test_array_respects_array_max
    [[10, nil], [3, 3]].each do |limit, cfg|
      PbtSorbet.configure { |c| c.array_max = cfg } if cfg
      Pbt.assert(seed: 1, num_runs: 100) do
        Pbt.property(PbtSorbet.from(T::Array[Integer])) { |a| raise "#{a.size} > #{limit}" if a.size > limit }
      end
    end
  end

  def test_hash_generates_valid_pairs
    assert_all_valid(T::Hash[Symbol, Integer])
  end

  def test_nilable_shrinks_to_nil
    [1, 2, 3].each { |seed| assert_nil minimal(T.nilable(String), seed) }
  end

  def test_union_shrinks_to_first_branch_nil_first
    type = T.any(String, NilClass, Integer) # rubocop:disable Sorbet/ForbidTAnyWithNil
    [1, 2, 3].each { |seed| assert_nil minimal(type, seed) }
  end

  def test_single_branch_union_returns_branch_arbitrary
    compiler = PbtSorbet::Compiler.new(config: PbtSorbet.config.dup.freeze, scope: PbtSorbet::Scope.new(types: {}))
    arb = compiler.send(:union, [T::Utils.coerce(Integer)], path: [], depth: 0)
    Pbt.assert(seed: 1, num_runs: 50) { Pbt.property(arb) { |v| raise "not Integer" unless v.is_a?(Integer) } }
  end

  def test_wide_union_generates_valid_values
    assert_all_valid(T.any(Integer, String, Float, Symbol, NilClass)) # rubocop:disable Sorbet/ForbidTAnyWithNil
  end
end
