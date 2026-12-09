# frozen_string_literal: true

require "test_helper"
require "support/fixtures"

# Regression guards with generous bounds (loaded CI runners), not targets.
class PerformanceTest < Minitest::Test
  BRANCHES = Array.new(8) do
    Class.new(T::Struct) do
      const :a, Integer
      const :b, String
      const :c, T::Boolean
    end
  end.freeze

  # Measured (Ruby 3.3): 100 Cart-array draws ~6 ms mean each; 8-branch union ~0.01 ms.
  # 50 ms is a loose CI-safe ceiling (brief value), not a target.
  BUDGET_MS = 50.0

  def setup = Flurry.reset!
  def teardown = Flurry.reset!

  def mean_draw_ms(type, draws: 100)
    arb = Flurry.from(type)
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Pbt.assert(seed: 1, num_runs: draws) { Pbt.property(arb) { |_| nil } }
    (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000 / draws
  end

  def test_large_cart_generation_under_budget
    Flurry.configure { |c| c.array_max = 50 }
    ms = mean_draw_ms(T::Array[Cart])
    assert_operator ms, :<, BUDGET_MS, "mean #{ms.round(2)} ms per draw"
  end

  def test_wide_union_generation_not_exponential
    ms = mean_draw_ms(T.any(*BRANCHES))
    assert_operator ms, :<, BUDGET_MS, "mean #{ms.round(2)} ms per draw"
  end

  def test_shrink_of_large_array_completes_within_10000_steps
    Flurry.configure { |c| c.array_max = 200 }
    details = Pbt.check(seed: 1, num_runs: 100) do
      Pbt.property(Flurry.from(T::Array[Integer])) { |a| raise "too big" if a.size > 100 }
    end
    assert details.failed
    assert_equal 101, details.counterexample.size
    assert_operator details.num_shrinks, :<, 10_000
  end
end
