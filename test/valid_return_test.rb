# frozen_string_literal: true

# rubocop:disable Naming/MethodParameterName, Sorbet/BlockMethodDefinition -- terse fixtures

require "test_helper"
require_relative "support/sig_fixtures"

class ValidReturnTest < Minitest::Test
  cover "PbtSorbet::Compiler*"
  cover "PbtSorbet::SigReader*"
  cover "PbtSorbet.valid_return?"

  Testing = PbtSorbet::Testing

  def returning(type)
    klass = Class.new
    klass.extend(T::Sig)
    klass.sig { returns(type) }
    klass.define_method(:m) { nil }
    klass.instance_method(:m)
  end

  def test_agrees_with_recursively_valid
    pair = Testing.sorbet_type.bind do |type|
      other = Testing.sorbet_type.bind { |t| PbtSorbet.from(t) }
      Pbt.tuple(Pbt.constant(type), Pbt.one_of(PbtSorbet.from(type), other))
    end
    Pbt.assert(**Testing.run_options) do
      Pbt.property(pair) do |(type, value)|
        expected = T::Utils.coerce(type).recursively_valid?(value)
        raise "#{type.inspect} vs #{value.inspect}" unless PbtSorbet.valid_return?(returning(type), value) == expected
      end
    end
  end

  def test_void_is_always_true
    meth = Class.new do
      extend T::Sig

      sig { void }
      def m; end
    end.instance_method(:m)
    any = Pbt.one_of(Pbt.integer, Pbt.string, Pbt.array(Pbt.boolean), Pbt.nil)
    Pbt.assert(**Testing.run_options) do
      Pbt.property(any) do |v|
        raise v.inspect unless PbtSorbet.valid_return?(meth, v)
      end
    end
  end

  def test_void_returns_true_for_anything
    meth = Class.new do
      extend T::Sig

      sig { void }
      def m; end
    end.instance_method(:m)
    [nil, 1, "x"].each { |v| assert PbtSorbet.valid_return?(meth, v) }
  end

  def test_generics_are_checked_recursively
    meth = returning(T::Array[Integer])
    assert PbtSorbet.valid_return?(meth, [1])
    refute PbtSorbet.valid_return?(meth, ["a"])
    assert T::Array[Integer].valid?(["a"])
  end

  def test_nilable_and_struct_returns
    assert PbtSorbet.valid_return?(returning(T.nilable(Integer)), nil)
    refute PbtSorbet.valid_return?(returning(T.nilable(Integer)), "x")
    cart = PbtSorbet::Testing::Fixtures::Cart
    assert PbtSorbet.valid_return?(returning(cart), PbtSorbet.from(cart).then { |a| draw(a) })
    refute PbtSorbet.valid_return?(returning(cart), 1)
  end

  def test_no_sig_raises_no_sig_error
    e = assert_raises(PbtSorbet::NoSigError) { PbtSorbet.valid_return?(Pricing.instance_method(:unsigned), 1) }
    assert_equal "no sig for Pricing#unsigned", e.message
  end

  def test_works_for_class_methods
    meth = Pricing.method(:cart_from_json)
    assert PbtSorbet.valid_return?(meth, PbtSorbet::Testing::Fixtures::Cart.new(items: []))
    refute PbtSorbet.valid_return?(meth, 1)
  end

  def test_integrated
    klass = Class.new do
      extend T::Sig

      sig { params(a: Integer).returns(Integer) }
      def m(a) = a
    end
    meth = klass.instance_method(:m)
    Pbt.assert(**Testing.run_options) do
      Pbt.property(PbtSorbet.args(meth)) { |args| raise "bad" unless PbtSorbet.valid_return?(meth, args.call(meth)) }
    end
  end

  def draw(arb)
    out = nil
    Pbt.assert(num_runs: 1, **Testing.run_options.except(:num_runs)) { Pbt.property(arb) { |v| out = v } }
    out
  end
end

# rubocop:enable Naming/MethodParameterName, Sorbet/BlockMethodDefinition
