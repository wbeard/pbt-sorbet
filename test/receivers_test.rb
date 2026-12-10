# frozen_string_literal: true

# rubocop:disable Sorbet/BlockMethodDefinition, Naming/MethodParameterName, Lint/EmptyClass, Metrics/ClassLength -- terse fixtures

require "test_helper"
require_relative "support/sig_fixtures"

class ReceiversTest < Minitest::Test
  cover "PbtSorbet::SigReader*"
  cover "PbtSorbet::Compiler*"

  Testing = PbtSorbet::Testing

  class Quote < T::Struct
    const :cents, Integer
  end

  class Shop
    extend T::Sig

    sig { params(rate: Float).void }
    def initialize(rate:) = @rate = rate

    sig { params(n: Integer).returns(Quote) }
    def quote(n) = Quote.new(cents: n)

    attr_reader :rate
  end

  class Widget
    def initialize(size) = @size = size
  end

  class Plain; end

  class Chain
    extend T::Sig

    sig { params(parent: T.nilable(Chain)).void }
    def initialize(parent) = @parent = parent

    def depth = @parent ? @parent.depth + 1 : 1
  end

  class Forever
    extend T::Sig

    sig { params(again: Forever).void }
    def initialize(again) = @again = again
  end

  class Outer
    extend T::Sig

    sig { params(inner: Inner).void }
    def initialize(inner:) = @inner = inner
  end

  class Inner
    extend T::Sig

    sig { params(thing: T.untyped).void }
    def initialize(thing:) = @thing = thing
  end

  class Opt
    extend T::Sig

    sig { params(a: Integer, b: String).void }
    def initialize(a, b = "x")
      (@a = a
       @b = b)
    end
  end

  def test_unbound_method_builds_receiver_from_initialize_sig
    meth = Shop.instance_method(:quote)
    Pbt.assert(**Testing.run_options) do
      Pbt.property(PbtSorbet.args(meth)) do |args|
        unless args.receiver.is_a?(Shop) && args.receiver.rate.is_a?(Float)
          raise "bad receiver #{args.receiver.inspect}"
        end
        raise "not a Quote" unless args.call(meth).is_a?(Quote)
      end
    end
  end

  def test_generated_signed_methods_get_receivers_of_the_owner
    Pbt.assert(**Testing.run_options) do
      Pbt.property(Testing.signed_method) do |meth|
        Pbt.assert(num_runs: 5, **Testing.run_options.except(:num_runs)) do
          Pbt.property(PbtSorbet.args(meth)) do |args|
            raise "receiver is not an owner instance" unless args.receiver.is_a?(meth.owner)

            args.call(meth)
          end
        end
      end
    end
  end

  def test_bound_method_has_nil_receiver
    Pbt.assert(num_runs: 10, **Testing.run_options.except(:num_runs)) do
      Pbt.property(PbtSorbet.args(Shop.new(rate: 1.0).method(:quote))) do |args|
        raise "receiver" unless args.receiver.nil?
      end
    end
  end

  def test_class_method_has_nil_receiver
    assert_raises(PbtSorbet::UntypedError) { PbtSorbet.args(Pricing.method(:cart_from_json)) }
  end

  def test_user_class_param_built_from_initialize_sig
    holder = Class.new do
      extend T::Sig

      sig { params(shop: Shop).void }
      def take(shop); end
    end
    [PbtSorbet.args(holder.instance_method(:take)).map { |a| a.positional.first }, PbtSorbet.from(Shop)].each do |arb|
      Pbt.assert(**Testing.run_options) do
        Pbt.property(arb) { |s| raise "not a Shop" unless s.is_a?(Shop) && s.rate.is_a?(Float) }
      end
    end
  end

  class Shape
    extend T::Helpers

    abstract!
  end

  def test_abstract_class_raises_at_build
    e = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(Shape) }
    assert_equal "can't generate abstract class #{Shape}\n  fix: register a generator with " \
                 "`PbtSorbet.register(#{Shape})` or pass `types:`", e.message
    e = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(T::Array[Shape]) }
    assert_includes e.message, "at path: element"
  end

  def test_top_level_error_has_no_empty_path_line
    refute_includes assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(Date) }.message, "at path"
  end

  def test_user_class_without_initialize_sig_raises_unsupported
    e = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(Widget) }
    assert_equal "no sig for #{Widget}#initialize; register a generator with PbtSorbet.register(#{Widget})", e.message
    e = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(T::Array[Widget]) }
    assert_includes e.message, "at path: element"
    assert_equal %i[element], e.path
  end

  def test_receiver_class_with_zero_arg_initialize_builds
    klass = Class.new do
      extend T::Sig

      sig { void }
      def go; end
    end

    Pbt.assert(num_runs: 5, **Testing.run_options.except(:num_runs)) do
      Pbt.property(PbtSorbet.args(klass.instance_method(:go))) { |a| raise "x" unless a.receiver.is_a?(klass) }
    end
    Pbt.assert(num_runs: 5, **Testing.run_options.except(:num_runs)) do
      Pbt.property(PbtSorbet.from(Plain)) { |p| raise "x" unless p.instance_of?(Plain) }
    end
  end

  def test_receiver_errors_carry_the_receiver_path
    klass = Class.new do
      extend T::Sig

      def initialize(size) = @size = size

      sig { void }
      def go; end
    end
    e = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.args(klass.instance_method(:go)) }
    assert_equal %i[receiver], e.path
  end

  def test_user_class_that_always_recurses_has_no_terminator
    e = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(Forever) }
    assert_includes e.message, "recursive type #{Forever} has no terminating branch"
    assert_equal %i[again], e.path
  end

  def test_sig_params_start_at_depth_zero
    PbtSorbet.configure { |c| c.max_depth = 2 }
    holder = Class.new do
      extend T::Sig

      sig { params(rose: Rose).void }
      def take(rose); end
    end
    arb = PbtSorbet.args(holder.instance_method(:take)).map { |a| a.positional.first }
    seen = []
    Pbt.assert(**Testing.run_options) { Pbt.property(arb) { |r| seen << r.kids.size } }
    assert(seen.any?(&:positive?), "nested kids never generated")
  ensure
    PbtSorbet.reset!
  end

  class NeedsThing
    extend T::Sig

    sig { params(thing: T.untyped).void }
    def initialize(thing) = @thing = thing

    sig { params(rate: Integer).void }
    def run(rate); end
  end

  def test_untyped_receiver_initialize_param_hints_register_not_override
    e = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.args(NeedsThing.instance_method(:run)) }
    assert_equal <<~MSG.chomp, e.message
      can't generate #{NeedsThing}#initialize(thing)
        at path: receiver → thing → T.untyped
        fix: register a generator with `PbtSorbet.register(#{NeedsThing})` or tighten the sig
    MSG
  end

  class Deep
    extend T::Sig

    sig { params(inner: Inner).void }
    def initialize(inner) = @inner = inner

    sig { params(rate: Integer).void }
    def run(rate); end
  end

  class Top
    extend T::Sig

    sig { params(inner: Inner).void }
    def go(inner); end
  end

  def test_nested_initialize_hint_names_the_innermost_class
    e = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.args(Deep.instance_method(:run)) }
    assert_includes e.message, "fix: register a generator with `PbtSorbet.register(#{Inner})` or tighten the sig"
  end

  def test_top_level_param_of_user_class_hints_override
    e = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.args(Top.instance_method(:go)) }
    assert_includes e.message, "fix: pass `inner: <arbitrary>` or tighten the sig"
  end

  def test_nested_user_class_errors_carry_the_full_path
    e = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.from(Outer) }
    assert_equal %i[inner thing], e.path
  end

  def test_optional_initialize_params_are_sometimes_omitted
    Pbt.assert(**Testing.run_options) { Pbt.property(PbtSorbet.from(Opt)) { |o| raise "x" unless o.is_a?(Opt) } }
  end

  def test_recursive_user_class_respects_max_depth
    seen = []
    Pbt.assert(**Testing.run_options) { Pbt.property(PbtSorbet.from(Chain)) { |c| seen << c.depth } }
    assert_equal PbtSorbet.config.max_depth, seen.max
  end

  def test_receiver_shrinks_with_args
    min = Pbt.check(seed: 1, num_runs: 20) do
      Pbt.property(PbtSorbet.args(Shop.instance_method(:quote))) { |_| raise "always" }
    end.counterexample
    assert_equal 0.0, min.receiver.rate
    assert_equal [0], min.positional
  end
end
# rubocop:enable Sorbet/BlockMethodDefinition, Naming/MethodParameterName, Lint/EmptyClass, Metrics/ClassLength
