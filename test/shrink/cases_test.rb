# frozen_string_literal: true

require "test_helper"
require "support/shrink_bench"

class ShrinkCasesTest < Minitest::Test
  include ShrinkBench::Assertions

  ShrinkBench::CASES.each do |name, (type, holds, expected)|
    define_method(:"test_case_#{name}_shrinks_to_minimum") do
      expect_shrinks_to(expected) { ShrinkBench.property(type, holds) }
    end
  end

  def test_float_never_nan_or_infinite_by_default
    Pbt.assert(seed: 1, num_runs: ShrinkBench::NUM_RUNS) do
      Pbt.property(PbtSorbet.from(Float)) { |v| raise "non-finite #{v}" unless v.finite? }
    end
  end

  def with_results(fake)
    ShrinkBench.singleton_class.send(:alias_method, :real_results, :results)
    ShrinkBench.define_singleton_method(:results) { fake }
    yield
  ensure
    ShrinkBench.singleton_class.send(:alias_method, :results, :real_results)
    ShrinkBench.singleton_class.send(:remove_method, :real_results)
  end

  def test_regressed_reports_missing_baseline_key_instead_of_raising
    fake = { "a/1" => { "steps" => 1, "ms" => 1.0 } }
    out, = capture_io { with_results(fake) { assert ShrinkBench.regressed?({}) } }
    assert_includes out, "a/1"
    assert_includes out, "rake bench:shrink:record"
    quiet, = capture_io { with_results(fake) { refute ShrinkBench.regressed?(fake) } }
    refute_includes quiet, "FLAGGED"
  end
end
