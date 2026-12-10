# frozen_string_literal: true

require "test_helper"

class ConfigTest < Minitest::Test
  def teardown = Flurry.reset!

  def test_defaults
    c = Flurry::Config.new
    assert_equal [20, 10, 4], [c.string_max, c.array_max, c.max_depth]
  end

  def test_configure_mutates_and_reset_restores
    Flurry.configure { |c| c.string_max = 5 }
    assert_equal 5, Flurry.config.string_max
    Flurry.reset!
    assert_equal 20, Flurry.config.string_max
  end

  def test_invalid_values_raise_argument_error
    c = Flurry::Config.new
    assert_raises(ArgumentError) { c.string_max = 0 }
    assert_raises(ArgumentError) { c.array_max = "3" }
    assert_raises(ArgumentError) { c.max_depth = -1 }
    assert_raises(ArgumentError) { Flurry.configure }
  end

  def test_from_snapshots_config
    Flurry.configure { |c| c.string_max = 5 }
    arb = Flurry.from(String)
    Flurry.configure { |c| c.string_max = 50 }
    Pbt.assert(seed: 1, num_runs: 50) { Pbt.property(arb) { |s| raise "too long" if s.size > 5 } }
  end
end
