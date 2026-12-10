# frozen_string_literal: true

# rubocop:disable Naming/MethodParameterName, Sorbet/BlockMethodDefinition, Metrics/ClassLength -- terse fixtures

require "test_helper"
require_relative "support/sig_fixtures"

class SigReaderTest < Minitest::Test
  cover "PbtSorbet::SigReader*"

  Testing = PbtSorbet::Testing
  M = Pricing.instance_method(:m)

  def draws(arb, count = 200)
    out = []
    Pbt.assert(num_runs: count, **Testing.run_options.except(:num_runs)) { Pbt.property(arb) { |v| out << v } }
    out
  end

  def test_no_sig_raises_no_sig_error
    e = assert_raises(PbtSorbet::NoSigError) { PbtSorbet.args(Pricing.instance_method(:unsigned)) }
    assert_equal "no sig for Pricing#unsigned", e.message
  end

  def test_no_sig_message_for_singleton_method
    klass = Class.new { def self.bar; end }
    klass.define_singleton_method(:to_s) { "Foo" }
    assert_equal "no sig for Foo.bar", assert_raises(PbtSorbet::NoSigError) {
      PbtSorbet.args(klass.method(:bar))
    }.message
  end

  def test_positional_and_keyword_args_match_sig
    Pbt.assert(**Testing.run_options) do
      Pbt.property(PbtSorbet.args(M)) do |args|
        raise "#{args.inspect} does not match the sig" unless Testing.args_match_sig?(M, args)
      end
    end
  end

  def test_required_keyword_always_present_optional_sometimes_omitted
    meth = Pricing.instance_method(:kw)
    seen = draws(PbtSorbet.args(meth)).map(&:keywords)
    assert(seen.all? { |k| k.key?(:k) })
    assert(seen.any? { |k| k.key?(:o) })
    assert(seen.any? { |k| !k.key?(:o) })
  end

  def test_optional_positional_is_trailing_and_sometimes_omitted
    seen = draws(PbtSorbet.args(M)).map { |a| a.positional.size }
    assert_equal [1, 2], seen.uniq.sort
  end

  def test_omitted_optional_shrinks_first
    min = Pbt.check(seed: 1, num_runs: 20) { Pbt.property(PbtSorbet.args(M)) { |_| raise "always" } }.counterexample
    assert_equal({}, min.keywords)
    assert_equal [0], min.positional
  end

  def test_lazy_sig_is_forced
    klass = Class.new do
      extend T::Sig

      sig { params(a: String).void }
      def lazy(a); end
    end
    meth = klass.instance_method(:lazy)
    values = draws(PbtSorbet.args(meth), 20)
    assert(values.all? { |args| args.positional.size == 1 && args.positional.first.is_a?(String) })
    assert(values.all? { |args| args.keywords.empty? })
  end

  def test_rest_and_kwrest_params_generate_valid_arrays_and_hashes
    meth = Pricing.instance_method(:splat)
    all = draws(PbtSorbet.args(meth))
    assert(all.all? { |a| Testing.args_match_sig?(meth, a) })
    assert(all.any? { |a| a.positional.size > 1 })
    assert(all.any? { |a| a.keywords.any? })
  end

  def test_rest_is_dropped_when_an_optional_is_omitted
    meth = Pricing.instance_method(:mixed)
    all = draws(PbtSorbet.args(meth))
    assert(all.all? { |a| Testing.args_match_sig?(meth, a) })
    assert(all.any? { |a| a.positional.size > 3 })
  end

  def test_required_block_param_raises_at_build
    meth = Pricing.instance_method(:required_block)
    e = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.args(meth) }
    assert_equal "can't generate block parameter :blk of Pricing#required_block (T.proc is not supported)\n  " \
                 "at path: blk\n  fix: declare it T.nilable(T.proc...) so no block is passed", e.message
    assert_equal %i[blk], e.path
  end

  def test_required_block_override_is_still_rejected_as_unknown_parameter
    e = assert_raises(PbtSorbet::Error) { PbtSorbet.args(Pricing.instance_method(:required_block), blk: Pbt.integer) }
    assert_equal "no parameter :blk on Pricing#required_block (parameters: a)", e.message
  end

  def test_block_param_is_not_generated_and_call_without_block
    meth = Pricing.instance_method(:with_block)
    obj = Pricing.new
    draws(PbtSorbet.args(meth), 20).each do |a|
      assert_equal 1, a.positional.size
      assert_empty a.keywords
      a.call(meth.bind(obj))
    end
  end

  def test_untyped_param_raises_untyped_error_naming_the_param
    e = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.args(Pricing.instance_method(:untyped_param)) }
    assert_equal <<~MSG.chomp, e.message
      can't generate Pricing#untyped_param(x)
        at path: x → T.untyped
        fix: pass `x: <arbitrary>` or tighten the sig
    MSG
  end

  def test_untyped_param_raises_untyped_error_with_method_path
    e = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.args(Pricing.method(:cart_from_json)) }
    assert_equal <<~MSG.chomp, e.message
      can't generate Pricing.cart_from_json(payload)
        at path: payload → values → T.untyped
        fix: pass `payload: <arbitrary>` or tighten the sig
    MSG
  end

  def test_untyped_in_every_param_kind_names_the_param_and_path
    {
      untyped_optional: "opt → element", untyped_keyword: "key", untyped_rest: "rest → element",
      untyped_kwrest: "opts → values"
    }.each do |name, path|
      meth = Pricing.instance_method(name)
      param = path[/\A\w+/]
      e = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.args(meth) }
      assert_equal "can't generate Pricing##{name}(#{param})\n  at path: #{path} → T.untyped\n  " \
                   "fix: pass `#{param}: <arbitrary>` or tighten the sig", e.message
    end
  end

  def test_kwrest_keys_never_overwrite_named_keywords
    meth = Pricing.instance_method(:named_and_kwrest)
    arb = PbtSorbet.args(meth, opts: Pbt.constant({ named: "clash", other: 1 }))
    draws(arb, 50).each do |args|
      refute_equal "clash", args.keywords[:named]
      assert_equal 1, args.keywords[:other]
    end
  end

  def test_override_replaces_the_param_arbitrary
    arb = PbtSorbet.args(Pricing.method(:cart_from_json), payload: Pbt.constant({ "a" => 1 }))
    assert_equal [{ "a" => 1 }], draws(arb, 5).map { |a| a.positional.first }.uniq
  end

  def test_args_values_satisfy_sig
    Pbt.assert(**Testing.run_options) do
      Pbt.property(Testing.signed_method.bind { |m| Pbt.tuple(Pbt.constant(m), PbtSorbet.args(m)) }) do |meth, args|
        raise "#{args.inspect} does not match the sig of #{meth}" unless Testing.args_match_sig?(meth, args)
      end
    end
  end

  def test_signed_method_forms_a_valid_arbitrary_for_the_reader
    Pbt.assert(**Testing.run_options) do
      Pbt.property(Testing.signed_method) { |m| raise "no sig" unless T::Utils.signature_for_method(m) }
    end
  end
end
# rubocop:enable Naming/MethodParameterName, Sorbet/BlockMethodDefinition, Metrics/ClassLength
