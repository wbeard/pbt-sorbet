# frozen_string_literal: true

require "test_helper"

class CompilerPrimitivesTest < Minitest::Test
  cover "Flurry::Compiler*"

  def teardown = Flurry.reset!

  def test_primitives_generate_valid_values
    [Integer, String, Float, Symbol, T::Boolean, NilClass].each do |type|
      t = T::Utils.coerce(type)
      Pbt.assert(seed: 1, num_runs: 50) do
        Pbt.property(Flurry.from(type)) do |v|
          raise "#{v.inspect} invalid for #{type}" unless Flurry::SorbetAdapter.recursively_valid?(t, v)
        end
      end
    end
  end

  def test_string_max_default_and_configured
    [[20, nil], [5, 5]].each do |limit, cfg|
      Flurry.configure { |c| c.string_max = cfg } if cfg
      Pbt.assert(seed: 1, num_runs: 50) do
        Pbt.property(Flurry.from(String)) { |s| raise "#{s.size} > #{limit}" if s.size > limit }
      end
    end
  end

  def test_unsupported
    assert_raises(Flurry::UnsupportedTypeError) { Flurry.from("x") }
    assert_raises(Flurry::UnsupportedTypeError) { Flurry.from(T.proc.void) }
  end

  def test_untyped_raises_at_build_time
    assert_raises(Flurry::UntypedError) { Flurry.from(T.untyped) }
  end
end
