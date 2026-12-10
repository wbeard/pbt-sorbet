# frozen_string_literal: true

require "test_helper"
require "json"

class JsonTest < Minitest::Test
  cover "PbtSorbet.json"

  def teardown = PbtSorbet.reset!

  # Container levels: scalars are 0, [[]] is 2.
  def nesting(value)
    case value
    when Array then 1 + (value.map { nesting(_1) }.max || 0)
    when Hash then 1 + (value.values.map { nesting(_1) }.max || 0)
    else 0
    end
  end

  def check_all(arb, &blk) = Pbt.assert(**PbtSorbet::Testing.run_options) { Pbt.property(arb, &blk) }

  # Random max_depth, string_max and array_max per run; yields the json arbitrary and the limits.
  def with_limits
    limits = Pbt.tuple(Pbt.integer(min: 0, max: 5), Pbt.integer(min: 1, max: 6), Pbt.integer(min: 1, max: 6))
    check_all(limits) do |depth, strmax, arrmax|
      PbtSorbet.configure do |c|
        c.string_max = strmax
        c.array_max = arrmax
      end
      yield PbtSorbet.json(max_depth: depth), depth, strmax, arrmax
    end
  end

  def children(value)
    case value
    when Array then value
    when Hash then value.values
    else []
    end
  end

  def check_bounds(value, strmax, arrmax)
    raise "string > #{strmax}" if value.is_a?(String) && value.size > strmax
    raise "collection > #{arrmax}" if children(value).size > arrmax
    raise "non-String key" if value.is_a?(Hash) && !value.keys.all?(String)

    children(value).each { check_bounds(_1, strmax, arrmax) }
  end

  def test_json_values_round_trip
    with_limits do |arb, *|
      Pbt.assert(num_runs: 20) do
        Pbt.property(arb) { |v| raise "#{v.inspect} lost in JSON" unless JSON.parse(JSON.generate(v)) == v }
      end
    end
  end

  def test_json_depth_and_keys
    with_limits do |arb, depth, strmax, arrmax|
      Pbt.assert(num_runs: 20) do
        Pbt.property(arb) do |v|
          raise "nesting #{nesting(v)} > #{depth}" if nesting(v) > depth

          check_bounds(v, strmax, arrmax)
        end
      end
    end
  end

  def test_json_depth_zero_is_scalar
    check_all(PbtSorbet.json(max_depth: 0)) { |v| raise "container #{v.inspect}" if v.is_a?(Array) || v.is_a?(Hash) }
  end

  def test_json_shrinks_to_nil
    [1, 2, 3].each do |seed|
      assert_nil Pbt.check(seed: seed, num_runs: 20) {
        Pbt.property(PbtSorbet.json) { |_|
          raise "always"
        }
      }.counterexample
    end
  end

  def test_json_terminates_under_default_config
    check_all(PbtSorbet.json) { |v| raise "too deep" if nesting(v) > PbtSorbet.config.max_depth }
  end

  def test_json_defaults_to_config_max_depth
    PbtSorbet.configure { |c| c.max_depth = 1 }
    check_all(PbtSorbet.json) { |v| raise "too deep" if nesting(v) > 1 }
  end

  def test_json_object_root
    with_limits do |_, depth, strmax, arrmax|
      Pbt.assert(num_runs: 20) do
        Pbt.property(PbtSorbet.json(max_depth: depth, root: :object)) do |v|
          raise "not a Hash: #{v.inspect}" unless v.is_a?(Hash)
          raise "nesting #{nesting(v)} > #{[depth, 1].max}" if nesting(v) > [depth, 1].max
          raise "lost in JSON" unless JSON.parse(JSON.generate(v)) == v

          check_bounds(v, strmax, arrmax)
        end
      end
    end
  end

  def test_json_object_root_shrinks_to_empty_hash
    [1, 2, 3].each do |seed|
      arb = PbtSorbet.json(root: :object)
      assert_equal({}, Pbt.check(seed: seed, num_runs: 20) { Pbt.property(arb) { |_| raise "always" } }.counterexample)
    end
  end

  def test_json_unknown_root_raises
    assert_raises(ArgumentError) { PbtSorbet.json(root: :array) }
  end
end
