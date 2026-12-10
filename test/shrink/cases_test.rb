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
      Pbt.property(Flurry.from(Float)) { |v| raise "non-finite #{v}" unless v.finite? }
    end
  end
end
