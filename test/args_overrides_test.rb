# frozen_string_literal: true

require "test_helper"
require_relative "support/sig_fixtures"

class ArgsOverridesTest < Minitest::Test
  cover "PbtSorbet::SigReader*"

  Testing = PbtSorbet::Testing

  class Pricing
    extend T::Sig

    sig { params(cart: Cart).void }
    def quote(cart); end

    sig { params(payload: T::Hash[String, T.untyped]).void }
    def self.from_json(payload); end

    sig { params(items: Integer, opts: Integer, blk: T.nilable(T.proc.void)).void }
    def splats(*items, **opts, &blk); end # rubocop:disable Naming/BlockForwarding -- sig names the block

    sig { params(first: Integer, second: Integer, req: Integer, opt: Integer).void }
    def mixed(first, second = 0, req:, opt: 0); end
  end

  def each_arg(arb, &blk)
    Pbt.assert(**Testing.run_options) { Pbt.property(arb, &blk) }
  end

  def test_per_parameter_override_wins
    nonempty = PbtSorbet.from(Cart).filter { _1.items.any? }
    each_arg(PbtSorbet.args(Pricing.instance_method(:quote), cart: nonempty)) do |args|
      raise "empty cart" unless args.positional.first.items.any?
    end
  end

  def test_override_untyped_param_resolves_untyped_error
    assert_raises(PbtSorbet::UntypedError) { PbtSorbet.args(Pricing.method(:from_json)) }
    each_arg(PbtSorbet.args(Pricing.method(:from_json), payload: Pbt.constant({}))) do |args|
      raise "not overridden" unless args.positional == [{}]
    end
  end

  def test_unknown_param_name_raises
    e = assert_raises(PbtSorbet::Error) { PbtSorbet.args(Pricing.instance_method(:quote), bogus: Pbt.integer) }
    assert_equal "no parameter :bogus on ArgsOverridesTest::Pricing#quote (parameters: cart)", e.message
  end

  def test_non_arbitrary_override_raises
    e = assert_raises(PbtSorbet::Error) { PbtSorbet.args(Pricing.instance_method(:quote), cart: 5) }
    assert_equal "override for parameter :cart must be a Pbt arbitrary, got Integer", e.message
  end

  def test_override_beats_registry
    PbtSorbet.register(Integer) { Pbt.constant(1) }
    each_arg(PbtSorbet.args(Pricing.instance_method(:mixed), first: Pbt.constant(7))) do |args|
      raise "override lost" unless args.positional.first == 7 && args.keywords.fetch(:req) == 1
    end
  end

  def test_override_for_keyword_param_and_optionals_still_omitted
    seen = []
    each_arg(PbtSorbet.args(Pricing.instance_method(:mixed), req: Pbt.constant(9), opt: Pbt.constant(8))) do |args|
      raise "k lost" unless args.keywords.fetch(:req) == 9

      seen << args.keywords.key?(:opt)
    end
    assert_equal 2, seen.uniq.size
  end

  def test_rest_and_kwrest_overrides_replace_the_whole_collection
    meth = Pricing.instance_method(:splats)
    each_arg(PbtSorbet.args(meth, items: Pbt.constant([1, 2, 3]), opts: Pbt.constant({ x: 1 }))) do |args|
      raise "rest lost" unless args.positional == [1, 2, 3] && args.keywords == { x: 1 }
    end
  end

  def test_block_param_is_not_overridable
    e = assert_raises(PbtSorbet::Error) { PbtSorbet.args(Pricing.instance_method(:splats), blk: Pbt.integer) }
    assert_equal "no parameter :blk on ArgsOverridesTest::Pricing#splats (parameters: items, opts)", e.message
  end
end
