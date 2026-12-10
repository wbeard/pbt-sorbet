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

  # Run via `rake performance` (excluded from `rake test`). Timings include pbt's run-loop overhead.
  # Median of 5 timed runs of 100 draws after a warm-up run (Ruby 3.3): Cart-array ~5.9 ms/draw -> budget 60 ms
  # (~10x); 8-branch union ~0.009 ms/draw -> budget 5 ms (floor; ~550x). Guards, not targets.
  CART_BUDGET_MS = 60.0
  UNION_BUDGET_MS = 5.0

  def setup = PbtSorbet.reset!
  def teardown = PbtSorbet.reset!

  def median_draw_ms(type, draws: 100)
    arb = PbtSorbet.from(type)
    time = lambda do
      t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      Pbt.assert(seed: 1, num_runs: draws) { Pbt.property(arb) { |_| nil } }
      (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000 / draws
    end
    time.call # warm-up
    Array.new(5) { time.call }.sort[2]
  end

  def test_large_cart_generation_under_budget
    PbtSorbet.configure { |c| c.array_max = 50 }
    ms = median_draw_ms(T::Array[Cart])
    assert_operator ms, :<, CART_BUDGET_MS, "median #{ms.round(2)} ms per draw"
  end

  def test_wide_union_generation_not_exponential
    ms = median_draw_ms(T.any(*BRANCHES))
    assert_operator ms, :<, UNION_BUDGET_MS, "median #{ms.round(2)} ms per draw"
  end

  def test_shrink_of_large_array_completes_within_10000_steps
    PbtSorbet.configure { |c| c.array_max = 200 }
    details = Pbt.check(seed: 1, num_runs: 100) do
      Pbt.property(PbtSorbet.from(T::Array[Integer])) { |a| raise "too big" if a.size > 100 }
    end
    assert details.failed
    assert_equal 101, details.counterexample.size
    assert_operator details.num_shrinks, :<, 10_000
  end
end
