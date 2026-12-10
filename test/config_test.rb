# frozen_string_literal: true

require "test_helper"
require "support/fixtures"

class ConfigTest < Minitest::Test
  cover "PbtSorbet::Config*"
  def teardown = PbtSorbet.reset!

  def test_defaults
    c = PbtSorbet::Config.new
    assert_equal [20, 10, 4], [c.string_max, c.array_max, c.max_depth]
  end

  def test_configure_mutates_and_reset_restores
    PbtSorbet.configure { |c| c.string_max = 5 }
    assert_equal 5, PbtSorbet.config.string_max
    PbtSorbet.reset!
    assert_equal 20, PbtSorbet.config.string_max
  end

  def test_invalid_values_raise_argument_error
    c = PbtSorbet::Config.new
    assert_raises(ArgumentError) { c.string_max = 0 }
    assert_raises(ArgumentError) { c.array_max = "3" }
    assert_raises(ArgumentError) { c.max_depth = -1 }
    assert_raises(ArgumentError) { PbtSorbet.configure }
  end

  def test_from_snapshots_config
    PbtSorbet.configure { |c| c.string_max = 5 }
    arb = PbtSorbet.from(String)
    PbtSorbet.configure { |c| c.string_max = 50 }
    Pbt.assert(seed: 1, num_runs: 50) { Pbt.property(arb) { |s| raise "too long" if s.size > 5 } }
  end

  def test_configure_accepts_exactly_positive_integers
    anything = Pbt.one_of(Pbt.integer(min: -3, max: 5), Pbt.float, Pbt.ascii_string, Pbt.constant(nil), Pbt.boolean,
                          Pbt.array(Pbt.integer, max: 2))
    Pbt.assert(**PbtSorbet::Testing.run_options) do
      Pbt.property(anything) do |v|
        { :string_max= => 1, :array_max= => 1, :max_depth= => 0 }.each do |setter, min|
          ok = v.is_a?(Integer) && v >= min
          begin
            PbtSorbet::Config.new.public_send(setter, v)
            raise "#{setter} accepted #{v.inspect}" unless ok
          rescue ArgumentError
            raise "#{setter} rejected #{v.inspect}" if ok
          end
        end
      end
    end
  end

  def test_rejection_messages_name_the_setting_and_minimum
    { string_max: 1, array_max: 1, max_depth: 0 }.each do |name, min|
      e = assert_raises(ArgumentError) { PbtSorbet::Config.new.public_send(:"#{name}=", min - 1) }
      assert_equal "#{name} must be an Integer >= #{min}, got #{(min - 1).inspect}", e.message
    end
  end

  def test_string_max_rejects_zero_negative_and_non_integer
    [0, -1, 2.0, "3", nil].each { |v| assert_raises(ArgumentError) { PbtSorbet::Config.new.string_max = v } }
  end

  def test_max_depth_zero_makes_recursive_nilables_nil
    PbtSorbet.configure { |c| c.max_depth = 0 }
    Pbt.assert(**PbtSorbet::Testing.run_options) do
      Pbt.property(PbtSorbet.from(Node)) { |n| raise "not nil" if n.left || n.right }
    end
  end

  def test_configuration_changes_do_not_mutate_arbitraries_already_built
    arrays = PbtSorbet.from(T::Array[Integer])
    PbtSorbet.configure { |c| c.array_max = 50 }
    Pbt.assert(**PbtSorbet::Testing.run_options) { Pbt.property(arrays) { |a| raise "grew" if a.size > 10 } }
  end

  def test_run_options_reads_leading_zero_runs_as_decimal
    Pbt.assert(**PbtSorbet::Testing.run_options, seed: 1) do
      Pbt.property(Pbt.integer(min: 1, max: 5000), Pbt.integer(min: 0, max: 3)) do |n, zeros|
        raw = ("0" * zeros) + n.to_s
        assert_equal n, PbtSorbet::Testing.run_options({ "PBT_SORBET_TEST_RUNS" => raw }).fetch(:num_runs), raw
      end
    end
    assert_equal 10, PbtSorbet::Testing.run_options({ "PBT_SORBET_TEST_RUNS" => "010" }).fetch(:num_runs)
    assert_equal 8, PbtSorbet::Testing.run_options({ "PBT_SORBET_TEST_RUNS" => "08" }).fetch(:num_runs)
  end
end
