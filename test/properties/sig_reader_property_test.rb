# frozen_string_literal: true

require "test_helper"

class SigReaderPropertyTest < Minitest::Test
  cover "PbtSorbet::SigReader*"

  Testing = PbtSorbet::Testing

  def with_args(**opts, &)
    arb = Testing.signed_method(**opts).bind { |m| Pbt.tuple(Pbt.constant(m), PbtSorbet.args(m)) }
    Pbt.assert(**Testing.run_options) { Pbt.property(arb, &) }
  end

  def bound(meth) = meth.bind(meth.owner.new)

  def test_call_passes_exactly_positional_and_keywords
    with_args do |meth, args|
      expected = [args.positional, args.keywords]
      raise "bound: #{args.call(bound(meth)).inspect} != #{expected.inspect}" unless args.call(bound(meth)) == expected

      with_receiver = args.with(receiver: meth.owner.new)
      raise "unbound: #{args.inspect}" unless with_receiver.call(meth) == expected
    end
  end

  def test_inspect_contains_each_arg_inspect
    with_args do |_, args|
      text = args.inspect
      args.positional.each { |a| raise "#{text} lacks #{a.inspect}" unless text.include?(a.inspect) }
      args.keywords.each { |k, v| raise "#{text} lacks #{k}: #{v.inspect}" unless text.include?("#{k}: #{v.inspect}") }
    end
  end

  def test_omitted_optional_keywords_use_the_default
    with_args(defaults: true) do |meth, args|
      defaults = meth.owner.defaults
      _, resolved_kw = args.call(bound(meth))
      meth.owner.optional_keywords.each do |k|
        want = args.keywords.fetch(k) { defaults.fetch(k) }
        raise "#{k}: #{resolved_kw[k].inspect} != #{want.inspect}" unless resolved_kw.fetch(k) == want
      end
    end
  end

  def test_omitted_optional_positionals_use_the_default
    with_args(defaults: true) do |meth, args|
      owner = meth.owner
      req = owner.required_count
      present = [args.positional.size - req, owner.optional_count].min
      want = args.positional.first(req + present) + owner.optional_positionals.drop(present) +
             args.positional.drop(req + owner.optional_count)
      got, = args.call(bound(meth))
      raise "positional #{got.inspect} != #{want.inspect} for #{args.inspect}" unless got == want
    end
  end

  def test_rest_and_keyrest_are_generated
    seen = Set.new
    arb = Testing.signed_method.bind { |m| Pbt.tuple(Pbt.constant(m), PbtSorbet.args(m)) }
    Pbt.assert(**Testing.run_options, num_runs: 300) do
      Pbt.property(arb) do |meth, args|
        sig = PbtSorbet::SorbetAdapter.signature(meth)
        seen << (sig.rest_type && args.positional.size > meth.owner.required_count + meth.owner.optional_count)
        seen << (sig.keyrest_type && args.keywords.size > sig.kwarg_types.size ? :kw : nil)
      end
    end
    assert_includes seen, true
    assert_includes seen, :kw
  end

  # sorbet-runtime reads a Hash positional as keywords when the sig has `**keyrest` and optionals are omitted
  # (seed 105 found `opt p0: {a:, b:}, opt p1, opt p2, **p4` called with only p0), so the generator must not emit it.
  def hashy?(type)
    case PbtSorbet::SorbetAdapter.kind(PbtSorbet::SorbetAdapter.coerce(type))
    in [:hash | :shape, *] then true
    in [:union, branches] then branches.any? { |b| hashy?(b) }
    else false
    end
  end

  def test_no_keyrest_after_a_hash_typed_positional
    check = lambda do |opts|
      Pbt.assert(**opts) do
        Pbt.property(Testing.signed_method) do |meth|
          sig = PbtSorbet::SorbetAdapter.signature(meth)
          bad = sig.keyrest_type && sig.arg_types.any? { |_, type| hashy?(type) }
          raise "keyrest with Hash positional: #{sig.parameters}" if bad
        end
      end
    end
    check.call(Testing.run_options)
    check.call(seed: 105, num_runs: 300)
  end

  def test_seed_105_regression
    arb = Testing.signed_method.bind { |m| Pbt.tuple(Pbt.constant(m), PbtSorbet.args(m)) }
    Pbt.assert(seed: 105, num_runs: 100) do
      Pbt.property(arb) { |meth, args| args.call(bound(meth)) }
    end
  end

  def test_both_omitted_and_present_optionals_occur
    seen = []
    arb = Testing.signed_method(defaults: true).bind { |m| Pbt.tuple(Pbt.constant(m), PbtSorbet.args(m)) }
    Pbt.assert(**Testing.run_options, num_runs: 200) do
      Pbt.property(arb) { |m, a| seen.concat(m.owner.optional_keywords.map { |k| a.keywords.key?(k) }) }
    end
    assert_equal Set[false, true], seen.to_set
  end
end
