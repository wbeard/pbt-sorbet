# frozen_string_literal: true

require "test_helper"
require "timeout"

# A hang here means the termination analysis called a type finite that the compiler cannot cut.
class CompilerRecursionHangTest < Minitest::Test
  cover "PbtSorbet::Compiler*"

  Testing = PbtSorbet::Testing

  class KwNode
    extend T::Sig

    sig { params(child: KwNode).void }
    def initialize(child: KwNode.allocate)
      @child = child
    end
  end

  class PosNode
    extend T::Sig

    sig { params(child: PosNode).void }
    def initialize(child = nil)
      @child = child
    end
  end

  class HashKeyStruct < T::Struct
    const :h, T::Hash[HashKeyStruct, Integer]
  end

  class Abstract
    extend T::Sig
    extend T::Helpers

    abstract!
  end

  class NoSig
    def initialize(_arg); end
  end

  def teardown = PbtSorbet.reset!

  def draws(type, count: 30)
    Timeout.timeout(5) do
      arb = PbtSorbet.from(type)
      (1..count).map { |seed| arb.generate(Random.new(seed)) }
    end
  end

  def test_optional_self_init_params_build
    [KwNode, PosNode].each do |klass|
      draws(klass).each { |v| assert_instance_of klass, v }
    end
  end

  def test_hash_keyed_by_self_builds
    values = draws(HashKeyStruct)
    values.each { |v| assert T::Utils.coerce(HashKeyStruct).recursively_valid?(v) }
  end

  def test_genuinely_unterminating_types_still_raise
    t1 = Class.new(T::Struct)
    t1.const :t, T.unsafe([T.nilable(Integer), t1])
    shape = Class.new(T::Struct)
    shape.const :s, T::Utils.coerce({ a: shape })
    [t1, shape].each do |k|
      error = Timeout.timeout(5) { assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(k) } }
      assert_includes error.message, "no terminating branch"
    end
  end

  def test_union_of_self_and_array_of_self_builds
    k = Class.new(T::Struct)
    k.const :c, T.unsafe(T).any(k, T::Array[k])
    assert_equal 30, draws(k).size
  end

  def test_unbuildable_classes_have_infinite_height
    heights = PbtSorbet::Heights.new(PbtSorbet::Scope.new)
    assert_equal Float::INFINITY, heights.of(Abstract)
    assert_equal Float::INFINITY, heights.of(NoSig)
  end

  # Property: generated recursive classes (optional self params) and structs (incl. hash-key self edges) always
  # build, never nest past max_depth, and produce valid values.
  def test_generated_self_referencing_types_terminate
    Pbt.assert(**Testing.run_options) do
      Pbt.property(Pbt.tuple(Testing.recursive_class(max_fields: 3), Pbt.integer(min: 1, max: 4))) do |klass, depth|
        Timeout.timeout(5) do
          PbtSorbet.configure { _1.max_depth = depth }
          values = PbtSorbet.from(klass).then { |a| (1..5).map { |s| a.generate(Random.new(s)) } }
          values.each { |v| raise "nesting #{chain(v)} > #{depth}" if chain(v) > depth }
        end
      end
    end
  end

  def chain(obj)
    return 0 unless obj

    1 + obj.instance_variables.map { chain(obj.instance_variable_get(_1)) }.max.to_i
  end
end
