# frozen_string_literal: true

require "test_helper"
require "support/recursive_fixtures"
require "support/shrink_bench"

# Pins behaviour mutant found unguarded: error paths and messages, depth propagation through every container,
# and recursion detection inside every container kind.
class CompilerMutationTest < Minitest::Test # rubocop:disable Metrics/ClassLength
  cover "PbtSorbet::Compiler*"

  include ShrinkBench::Assertions

  DEPTHS = [2, 4].freeze

  def teardown = PbtSorbet.reset!

  # Recursion hidden inside one container kind each, behind a nilable so it can terminate.
  class ArrRec < T::Struct
    const :x, T.nilable(T::Array[ArrRec])
  end

  class SetRec < T::Struct
    const :x, T.nilable(T::Set[SetRec])
  end

  class HashRec < T::Struct
    const :x, T.nilable(T::Hash[Symbol, HashRec])
  end

  class TupRec < T::Struct
    const :x, T.nilable([Integer, TupRec])
  end

  class ShapeRec < T::Struct
    const :x, T.nilable({ a: ShapeRec })
  end

  class UnionInArray < T::Struct
    const :x, T::Array[T.any(Integer, UnionInArray)]
  end

  # A recursive struct reached through a non-recursive container: depth must carry across the container.
  class ViaTuple < T::Struct
    const :x, [Integer, Node]
  end

  class ViaShape < T::Struct
    const :x, T::Utils.coerce({ a: Node })
  end

  class ViaUnion < T::Struct
    const :x, T.nilable(Node)
  end

  class ViaWideUnion < T::Struct
    const :x, T.any(Integer, String, Node)
  end

  class ViaHash < T::Struct
    const :x, T::Hash[Symbol, Node]
  end

  class ViaHashKey < T::Struct
    const :x, T::Hash[Node, Integer]
  end

  # Every union branch recurses, so past max_depth nothing can terminate.
  class AllRec < T::Struct
    const :x, T.any(AllRec, T::Hash[Symbol, AllRec])
  end

  class Leaf < T::Struct
    const :n, Integer
  end

  class Item < T::Struct
    const :xs, T::Array[Integer]
    const :grid, T::Array[T::Array[Integer]]
    const :leaves, T::Array[Leaf]
    const :by_name, T::Hash[Symbol, Leaf]
    const :kids, T::Array[Item]
  end

  # Recursion that reaches its start only through an intermediate struct: the intermediate must be built lazily.
  class ChainB < T::Struct; end
  class ChainC < T::Struct; end

  class ChainA < T::Struct
    const :b, T.nilable(ChainB)
  end

  class ChainB < T::Struct
    const :c, ChainC
  end

  class ChainC < T::Struct
    const :a, T.nilable(ChainA)
  end

  # Three-struct cycle: the same lazily compiled type is reached under different in-progress stacks.
  class CycB < T::Struct; end
  class CycC < T::Struct; end

  class CycA < T::Struct
    const :b, T.nilable(CycB)
    const :c, T.nilable(CycC)
  end

  class CycB < T::Struct
    const :c, T.nilable(CycC)
    const :a, T.nilable(CycA)
  end

  class CycC < T::Struct
    const :a, T.nilable(CycA)
    const :b, T.nilable(CycB)
  end

  def nesting(value)
    case value
    when T::Struct then 1 + value.class.props.keys.map { |k| nesting(value.public_send(k)) }.max
    when Array, Set then value.map { nesting(_1) }.max || 0
    when Hash then (value.keys + value.values).map { nesting(_1) }.max || 0
    else 0
    end
  end

  def draws(type, count: 100)
    arb = PbtSorbet.from(type)
    (1..count).map { |seed| arb.generate(Random.new(seed)) }
  end

  def untyped_path(type) = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.from(type) }.path

  def test_untyped_paths_name_the_container_slot
    assert_equal %i[element], untyped_path(T::Array[T.untyped])
    assert_equal %i[element], untyped_path(T::Set[T.untyped])
    assert_equal %i[keys], untyped_path(T::Hash[T.untyped, Integer])
    assert_equal %i[values], untyped_path(T::Hash[Symbol, T.untyped])
    assert_equal [1], untyped_path([Integer, T.untyped])
    assert_equal [:a], untyped_path({ a: T.untyped })
    assert_equal %i[values keys], untyped_path(T::Hash[Symbol, T::Hash[T.untyped, Integer]])
    assert_equal [:element, 1, :a], untyped_path(T::Array[[Integer, { a: T.untyped }]])
  end

  def test_untyped_message_uses_the_type_label
    assert_includes assert_raises(PbtSorbet::UntypedError) {
      PbtSorbet.from(T.untyped)
    }.message, "can't generate T.untyped"
    error = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.from(T::Array[T.untyped]) }
    assert_equal "T::Array[T.untyped]", error.label
  end

  class RecUntypedB < T::Struct; end

  class RecUntypedA < T::Struct
    const :kids, T::Array[RecUntypedB]
  end

  class RecUntypedB < T::Struct
    const :back, T.nilable(RecUntypedA)
    const :x, T.untyped # rubocop:disable Sorbet/ForbidUntypedStructProps
  end

  def test_untyped_behind_a_recursive_collection_reports_its_path
    assert_equal %i[kids element x], untyped_path(RecUntypedA)
  end

  def test_every_branch_of_a_wide_union_is_reachable
    [T.any(Integer, String, Symbol), T.any(Integer, String, Symbol, Float, T::Boolean, Color)].each do |type|
      arb = PbtSorbet.from(type)
      classes = (1..300).map { |seed| arb.generate(Random.new(seed)).class }.uniq
      assert_operator classes.size, :>=, T::Utils.coerce(type).types.size - 1, type.to_s
    end
  end

  def test_union_shrinks_to_its_first_declared_branch
    expect_shrinks_to("") { ShrinkBench.property(T.any(String, Integer, Symbol), ->(_) { false }) }
    expect_shrinks_to(0) { ShrinkBench.property(T.any(Integer, String, Symbol), ->(_) { false }) }
  end

  def test_label_defaults_to_the_type_name_without_pbt_sorbet_from
    compiler = PbtSorbet::Compiler.new(config: PbtSorbet::Config.new, scope: PbtSorbet::Scope.new)
    assert_equal "T.untyped", assert_raises(PbtSorbet::UntypedError) { compiler.compile(T.untyped) }.label
  end

  # AllRec's hash branch can be empty, so past max_depth the cheapest branch ends the recursion.
  def test_union_whose_every_branch_recurses_ends_in_its_collection_branch
    PbtSorbet.configure { |c| c.max_depth = 3 }
    arb = PbtSorbet.from(AllRec)
    values = (1..100).map { |seed| arb.generate(Random.new(seed)) }
    assert(values.all? { |v| nesting_of(v) <= 3 })
  end

  def nesting_of(value)
    inner = value.x.is_a?(Hash) ? value.x.values : [value.x]
    1 + (inner.map { nesting_of(_1) }.max || 0)
  end

  def test_union_with_no_finite_branch_has_no_terminator
    error = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(NoTermA) }
    assert error.message.start_with?("recursive type NoTermA has no terminating branch"), error.message
    assert_equal %i[x branch], error.path
  end

  def test_unsupported_error_names_the_type_and_path
    error = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(T::Array[T.proc.void]) }
    assert_equal "can't compile T.proc.params().returns(<VOID>)", error.message
    assert_equal %i[element], error.path
    error = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from([Integer, Object]) }
    assert_equal "can't compile Object", error.message
    assert_equal [1], error.path
    assert_equal %i[next], assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(Bad) }.path
  end

  def test_recursion_is_detected_inside_every_container_kind
    [ArrRec, SetRec, HashRec, TupRec, ShapeRec, UnionInArray].each do |type|
      PbtSorbet.configure { |c| c.max_depth = 3 }
      values = draws(type)
      assert(values.all? { |v| nesting(v) <= 3 }, type.name)
      assert(values.any? { |v| nesting(v) == 3 }, "#{type.name} never reaches max_depth")
    end
  end

  def test_depth_carries_through_non_recursive_containers
    [ViaTuple, ViaShape, ViaUnion, ViaWideUnion, ViaHash, ViaHashKey].each do |type|
      DEPTHS.each do |max|
        PbtSorbet.configure { |c| c.max_depth = max }
        assert(draws(type).all? { |v| nesting(v) <= max }, "#{type.name} max_depth #{max}")
      end
    end
  end

  def test_recursive_structs_reach_exactly_max_depth
    [Node, Rose].each do |type|
      DEPTHS.each do |max|
        PbtSorbet.configure { |c| c.max_depth = max }
        sizes = draws(type, count: 200).map { |v| nesting(v) }
        assert_equal max, sizes.max, "#{type.name} max_depth #{max}"
      end
    end
  end

  module BuildCounter
    class << self
      attr_accessor :count
    end

    def new(...)
      BuildCounter.count += 1
      super
    end
  end
  ChainB.singleton_class.prepend(BuildCounter)

  def chain_b_count(value) = value&.b.nil? ? 0 : 1 + chain_b_count(value.b.c.a)

  def test_recursion_through_an_intermediate_struct_is_built_lazily
    arb = PbtSorbet.from(ChainA)
    (1..100).each do |seed|
      BuildCounter.count = 0
      tree = arb.generate(Random.new(seed))
      assert_operator BuildCounter.count, :<=, chain_b_count(tree) * 2, "seed #{seed}"
    end
  end

  def test_cycle_of_structs_stays_bounded
    DEPTHS.each do |max|
      PbtSorbet.configure { |c| c.max_depth = max }
      [CycA, CycB, CycC].each do |type|
        sizes = draws(type, count: 200).map { nesting(_1) }
        assert_operator sizes.max, :<=, max, "#{type.name} max_depth #{max}"
        assert_equal max, sizes.max, "#{type.name} max_depth #{max}"
      end
    end
  end

  def test_one_thunk_choice_returns_the_arbitrary_itself
    compiler = PbtSorbet::Compiler.new(config: PbtSorbet::Config.new, scope: PbtSorbet::Scope.new)
    arb = Pbt.constant(5)
    assert_same arb, compiler.send(:choose, [-> { arb }], false)
    refute_same arb, compiler.send(:choose, [-> { arb }], true)
  end

  def test_choice_builds_branches_eagerly_up_to_four_and_lazily_past_four
    compiler = PbtSorbet::Compiler.new(config: PbtSorbet::Config.new, scope: PbtSorbet::Scope.new)
    [[2, 2], [4, 4], [5, 0]].each do |size, built|
      calls = 0
      thunks = Array.new(size) do
        lambda {
          calls += 1
          Pbt.constant(0)
        }
      end
      compiler.send(:choose, thunks, false)
      assert_equal built, calls, "#{size} branches"
    end
  end

  def test_depth_limit_empties_only_recursive_collections
    PbtSorbet.configure { |c| c.max_depth = 2 }
    deepest = draws(Item, count: 200).select { |v| v.kids.any? }.flat_map(&:kids)
    refute_empty deepest
    assert(deepest.all? { |i| i.kids.empty? })
    # non-recursive collections keep their coverage at max_depth
    %i[xs grid leaves by_name].each { |prop| assert(deepest.any? { |i| i.public_send(prop).any? }, prop.to_s) }
  end

  def test_wide_union_branches_are_built_lazily_and_validly
    type = T.nilable(T.any(Integer, String, Float, Symbol, Color))
    arb = PbtSorbet.from(type)
    t = T::Utils.coerce(type)
    values = (1..200).map { |s| arb.generate(Random.new(s)) }
    assert(values.all? { PbtSorbet::SorbetAdapter.recursively_valid?(t, _1) })
    assert_includes values, nil
  end
end
