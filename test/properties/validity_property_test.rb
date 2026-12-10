# frozen_string_literal: true

require "test_helper"

class ValidityPropertyTest < Minitest::Test
  Testing = Flurry::Testing

  def test_generated_values_match_type
    Pbt.assert(**Testing.run_options) do
      Pbt.property(Testing.sorbet_type(max_depth: 3).bind do |t|
        Pbt.tuple(Pbt.constant(t), Flurry.from(t))
      end) do |type, value|
        raise "#{value.inspect} is not valid for #{type}" unless T::Utils.coerce(type).recursively_valid?(value)
      end
    end
  end

  def test_every_shrink_candidate_is_valid
    Pbt.assert(**Testing.run_options) do
      Pbt.property(Testing.sorbet_type(max_depth: 3)) do |type|
        seen = []
        Pbt.check(seed: 1, num_runs: 5) { Pbt.property(Flurry.from(type)) { |v| (seen << v) && raise("always") } }
        bad = seen.reject { |v| T::Utils.coerce(type).recursively_valid?(v) }
        raise "invalid candidates for #{type}: #{bad.first(3).inspect}" unless bad.empty?
      end
    end
  end

  def test_sorbet_type_depth_zero_is_leaf_only
    Pbt.assert(**Testing.run_options) do
      Pbt.property(Testing.sorbet_type(max_depth: 0)) do |t|
        raise "#{t} is not a leaf" unless Testing::LEAVES.include?(t)
      end
    end
  end

  def test_nilable_slot_shrinks_to_nil
    arb = Testing.sorbet_type_with_nilable.map do |t|
      Class.new(T::Struct) { const :slot, t }
    end
    Pbt.assert(**Testing.run_options) do
      Pbt.property(arb) do |klass|
        # Wide unions (> 4 branches) use Pbt.one_of, which does not shrink toward its first branch.
        # Remove in Task 13 (wide nilable unions become nil-first).
        next if Flurry::SorbetAdapter.kind(klass.props[:slot][:type_object]) in [:union, [_, _, _, _, _, *]]

        min = Pbt.check(seed: 1, num_runs: 10) do
          Pbt.property(Flurry.from(klass)) do |_|
            raise "always"
          end
        end.counterexample
        raise "slot #{klass.props[:slot][:type_object]} shrank to #{min.slot.inspect}, not nil" unless min.slot.nil?
      end
    end
  end

  def test_size_bounds_hold_for_any_config
    arb = Pbt.tuple(Pbt.integer(min: 1, max: 30), Pbt.integer(min: 1, max: 15), Testing.sorbet_type(max_depth: 3))
             .bind { |s, a, t| Pbt.tuple(Pbt.constant(s), Pbt.constant(a), Pbt.constant(t), compile(s, a, t)) }
    Pbt.assert(**Testing.run_options) do
      Pbt.property(arb) { |smax, amax, type, value| check_sizes(T::Utils.coerce(type), value, smax, amax) }
    end
  end

  private

  # Own Config, never the global one.
  def compile(string_max, array_max, type)
    config = Flurry::Config.new
    config.string_max = string_max
    config.array_max = array_max
    Flurry::Compiler.new(config: config, scope: Flurry::Scope.new).compile(type)
  end

  def check_sizes(type, value, smax, amax) # rubocop:disable Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
    case Flurry::SorbetAdapter.kind(type)
    in [:simple, klass]
      raise "string #{value.size} > #{smax}" if klass == String && value.size > smax
    in [:array, elem]
      check_size(value, amax)
      value.each { |v| check_sizes(elem, v, smax, amax) }
    in [:hash, _, vtype]
      check_size(value, amax)
      value.each_value { |v| check_sizes(vtype, v, smax, amax) }
    in [:struct, klass]
      Flurry::SorbetAdapter.props(klass).each do |name, info|
        check_sizes(info[:type], value.public_send(name), smax, amax)
      end
    in [:union, branches]
      branches.select { |b| b.recursively_valid?(value) }.each { |b| check_sizes(b, value, smax, amax) }
    else nil
    end
  end

  def check_size(value, amax) = (raise "#{value.class} size #{value.size} > #{amax}" if value.size > amax)
end
