# frozen_string_literal: true

require "test_helper"

class CompilerExtraShapesTest < Minitest::Test
  cover "PbtSorbet::Compiler*"

  def teardown = PbtSorbet.reset!

  def minimal(type, &holds)
    holds ||= ->(_) { false }
    Pbt.check(seed: 1, num_runs: 100) do
      Pbt.property(PbtSorbet.from(type)) { |v| raise "failed" unless holds.call(v) }
    end.counterexample
  end

  def assert_all(type, &check)
    Pbt.assert(seed: 1, num_runs: 200) { Pbt.property(PbtSorbet.from(type), &check) }
  end

  def test_set_values_are_sets_within_array_max
    assert_all(T::Set[Integer]) { |s| raise "bad #{s.inspect}" unless s.is_a?(Set) && s.size <= 10 }
  end

  def test_set_shrinks_to_empty
    assert_equal Set.new, minimal(T::Set[Integer])
  end

  def test_tuple_has_fixed_arity_and_types
    assert_all([Integer, String]) do |v|
      raise "bad #{v.inspect}" unless v.size == 2 && v[0].is_a?(Integer) && v[1].is_a?(String)
    end
  end

  def test_tuple_shrinks_slotwise
    assert_equal [6, ""], minimal([Integer, String]) { |(a, _)| a <= 5 }
  end

  def test_shape_has_exact_keys
    assert_all({ a: Integer, b: T.nilable(String) }) { |h| raise "bad #{h.inspect}" unless h.keys == %i[a b] }
  end

  def test_shape_shrinks
    assert_equal({ a: 6, b: nil }, minimal({ a: Integer, b: T.nilable(String) }) { |h| h[:a] <= 5 })
  end
end
