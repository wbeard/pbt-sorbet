# frozen_string_literal: true

require "test_helper"
require_relative "../support/fixtures"

# Precedence: scoped `types:`, then registry, then inference, at any depth.
class PrecedencePropertyTest < Minitest::Test # rubocop:disable Metrics/ClassLength -- oracle helpers beside the property
  cover "PbtSorbet::Scope*"
  cover "PbtSorbet::Registry*"
  cover "PbtSorbet::Compiler*"

  Testing = PbtSorbet::Testing
  Adapter = PbtSorbet::SorbetAdapter
  BOOKKEEPING = { Integer => [7_000_001, 7_000_002], Float => [4.2e-300, 4.3e-300],
                  Symbol => %I[\x01scoped \x01registry] }.freeze

  # One sentinel value per (type, source) that inference cannot produce: out-of-range numbers and symbols
  # compare with `==`; strings and structs are fresh objects compared by identity.
  def sentinel(type, source) = (@sentinels ||= {})[[type, source]] ||= make_sentinel(type, source)

  def make_sentinel(type, source)
    i = source == :scoped ? 0 : 1
    klass = Adapter.kind(type).last
    return BOOKKEEPING.fetch(klass).fetch(i) if BOOKKEEPING.key?(klass)

    return "\x01#{source}" if klass == String

    build_struct(klass)
  end

  def build_struct(klass) # rubocop:disable Metrics/CyclomaticComplexity
    case klass.name.split("::").last
    when "LineItem" then LineItem.new(sku: "s", quantity: 1, unit_price_cents: 1)
    when "Cart" then Cart.new(items: [], coupon: nil)
    when "WithDefault" then WithDefault.new
    when "WithNilable" then WithNilable.new(s: nil)
    when "WithPropAndConst" then WithPropAndConst.new(label: "l")
    when "Empty" then Empty.new
    when "Node" then Node.new(value: 1, left: nil, right: nil)
    when "Rose" then Rose.new(kids: [])
    end
  end

  def same?(expected, value)
    expected.is_a?(String) || expected.is_a?(T::Struct) ? expected.equal?(value) : expected == value
  end

  # Types worth overriding: tag-able leaves and structs reachable from `type`.
  def candidates(type, seen = Set.new) # rubocop:disable Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity -- one arm per kind
    type = Adapter.coerce(type)
    case Adapter.kind(type)
    in [:simple, k] then BOOKKEEPING.key?(k) ? [type] : []
    in [:struct, k]
      seen.add?(k) ? [type, *Adapter.props(k).values.flat_map { |i| candidates(i[:type], seen) }] : []
    in [:array | :set, e] then candidates(e, seen)
    in [:hash, k, v] then candidates(k, seen) + candidates(v, seen)
    in [:tuple, ts] then ts.flat_map { candidates(_1, seen) }
    in [:shape, ts] then ts.values.flat_map { candidates(_1, seen) }
    in [:union, bs] then bs.flat_map { candidates(_1, seen) }
    else []
    end.uniq
  end

  def subset(all)
    Pbt.array(Pbt.boolean, min: all.size, max: all.size).map { |bits| all.zip(bits).select(&:last).map(&:first) }
  end

  def scenario
    Testing.sorbet_type(max_depth: 2).bind do |type|
      all = candidates(type)
      Pbt.tuple(Pbt.constant(type), subset(all), subset(all))
    end
  end

  # nil when `value` is right for `type` under the two override sets, else a description of the first wrong slot.
  def wrong_slot(type, value, scoped, registered) # rubocop:disable Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
    type = Adapter.coerce(type)
    walk = ->(t, v) { wrong_slot(t, v, scoped, registered) }
    source = if scoped.include?(type)
               :scoped
             elsif registered.include?(type)
               :registry
             end
    return same?(sentinel(type, source), value) ? nil : "#{type} got #{value.inspect}, wanted #{source}" if source

    case Adapter.kind(type)
    in [:array | :set, e] then value.filter_map { walk.call(e, _1) }.first
    in [:hash, k, v] then value.filter_map { |key, val| walk.call(k, key) || walk.call(v, val) }.first
    in [:tuple, ts] then ts.zip(value).filter_map { |t, v| walk.call(t, v) }.first
    in [:shape, ts] then ts.filter_map { |k, t| walk.call(t, value[k]) }.first
    in [:struct, k] then struct_wrong(k, value, walk)
    in [:union, bs] then union_wrong(bs, value, walk)
    else inferred_wrong(type, value)
    end
  end

  # A default-valued prop may be omitted, so its default is not a generated slot.
  def struct_wrong(klass, value, walk)
    Adapter.props(klass).filter_map do |name, info|
      got = value.public_send(name)
      walk.call(info[:type], got) unless info[:optional] && !info[:default].nil? && got == info[:default]
    end.first
  end

  def union_wrong(branches, value, walk)
    errors = branches.select { _1.recursively_valid?(value) }.map { walk.call(_1, value) }
    if errors.empty?
      "no branch of #{branches.map(&:name)} fits #{value.inspect}"
    else
      (errors.first unless errors.include?(nil))
    end
  end

  # A leaf slot carrying no override must not hold a sentinel.
  def inferred_wrong(type, value)
    leaked = BOOKKEEPING.values.flatten.include?(value) || (value.is_a?(String) && value.start_with?("\x01"))
    leaked ? "#{type} inferred but got sentinel #{value.inspect}" : nil
  end

  def build(type, scoped, registered, swap: false)
    registry = PbtSorbet::Registry.new
    registered.each { |t| registry.register(t) { Pbt.constant(sentinel(t, swap ? :scoped : :registry)) } }
    types = scoped.to_h { |t| [t, Pbt.constant(sentinel(t, swap ? :registry : :scoped))] }
    PbtSorbet::Compiler.new(config: PbtSorbet::Config.new,
                            scope: PbtSorbet::Scope.new(types: types,
                                                        registry: registry)).compile(type)
  end

  def check(type, scoped, registered, **)
    Pbt.check(seed: 1, num_runs: 20) do
      Pbt.property(build(type, scoped, registered, **)) do |v|
        bad = wrong_slot(type, v, scoped, registered)
        raise bad if bad
      end
    end
  end

  # Readable counterexample (pbt prints the raw T::Types internals): the type and both subsets by name.
  def report(type, scoped, registered, run)
    return unless run.failed

    names = ->(ts) { ts.map(&:name).inspect }
    raise "precedence broken for #{Adapter.coerce(type).name} scoped=#{names.call(scoped)} " \
          "registry=#{names.call(registered)}: #{run.error_message}"
  end

  def test_precedence
    Pbt.assert(**Testing.run_options) do
      Pbt.property(scenario) do |type, scoped, registered|
        report(type, scoped, registered, check(type, scoped, registered))
      end
    end
  end

  def test_broken_precedence_is_reported_with_shrunk_type_and_subsets
    arb = Pbt.constant([T::Array[Integer], [T::Utils.coerce(Integer)], [T::Utils.coerce(Integer)]])
    e = assert_raises(Pbt::PropertyFailure) do
      Pbt.assert(seed: 1, num_runs: 20) do
        Pbt.property(arb) do |type, scoped, registered|
          report(type, scoped, registered, check(type, scoped, registered, swap: true))
        end
      end
    end
    assert_includes e.message, 'precedence broken for T::Array[Integer] scoped=["Integer"] registry=["Integer"]'
  end
end
