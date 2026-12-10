# frozen_string_literal: true

require "test_helper"
require "support/fixtures"
require "support/shrink_bench"

class CompilerStructPropsTest < Minitest::Test
  cover "PbtSorbet::Compiler*"

  include ShrinkBench::Assertions

  def draws(type, runs = 200)
    seen = []
    Pbt.assert(seed: 1, num_runs: runs) { Pbt.property(PbtSorbet.from(type)) { |v| seen << v } }
    seen
  end

  def test_struct_with_default_prop_omits_it_sometimes
    ns = draws(WithDefault).map(&:n)
    assert_includes ns, 7
    assert(ns.any? { _1 != 7 })
  end

  def test_nilable_prop_without_default_builds
    ss = draws(WithNilable).map(&:s)
    assert_includes ss, nil
    assert ss.any?(String)
  end

  def test_struct_with_zero_props_builds
    assert(draws(Empty, 5).all?(Empty))
  end

  def test_shrinks_default_prop_toward_omitted
    expect_shrinks_to(->(v) { v.n == 7 }) { Pbt.property(PbtSorbet.from(WithDefault)) { |_| raise "always" } }
  end

  def test_prop_mutable_struct_builds
    vs = draws(WithPropAndConst)
    assert(vs.all?(WithPropAndConst))
    assert(vs.any? { _1.qty.zero? })
    assert(vs.any? { !_1.qty.zero? })
  end
end
