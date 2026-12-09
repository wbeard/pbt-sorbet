# frozen_string_literal: true

require "test_helper"
require "support/recursive_fixtures"

# Pins behaviour mutant found unguarded: error paths and messages, depth propagation through every container,
# and recursion detection inside every container kind.
class CompilerMutationTest < Minitest::Test # rubocop:disable Metrics/ClassLength
  cover "Flurry::Compiler*"

  DEPTHS = [2, 4].freeze

  def teardown = Flurry.reset!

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
    const :x, { a: Node }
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

  class Item < T::Struct
    const :xs, T::Array[Integer]
    const :kids, T::Array[Item]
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
    arb = Flurry.from(type)
    (1..count).map { |seed| arb.generate(Random.new(seed)) }
  end

  def untyped_path(type) = assert_raises(Flurry::UntypedError) { Flurry.from(type) }.path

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
    assert_includes assert_raises(Flurry::UntypedError) { Flurry.from(T.untyped) }.message, "can't generate T.untyped"
    error = assert_raises(Flurry::UntypedError) { Flurry.from(T::Array[T.untyped]) }
    assert_equal "T::Array[T.untyped]", error.label
  end

  def test_label_defaults_to_the_type_name_without_flurry_from
    compiler = Flurry::Compiler.new(config: Flurry::Config.new, scope: Flurry::Scope.new)
    assert_equal "T.untyped", assert_raises(Flurry::UntypedError) { compiler.compile(T.untyped) }.label
  end

  def test_union_whose_every_branch_recurses_has_no_terminator
    error = assert_raises(Flurry::UnsupportedTypeError) { Flurry.from(AllRec) }
    assert error.message.start_with?("recursive type #{AllRec.name} has no terminating branch"), error.message
    assert_equal %i[x branch x branch x branch x], error.path
  end

  def test_unsupported_error_names_the_type_and_path
    error = assert_raises(Flurry::UnsupportedTypeError) { Flurry.from(T::Array[T.proc.void]) }
    assert_equal "can't compile T.proc.params().returns(<VOID>)", error.message
    assert_equal %i[element], error.path
    error = assert_raises(Flurry::UnsupportedTypeError) { Flurry.from([Integer, Object]) }
    assert_equal "can't compile Object", error.message
    assert_equal [1], error.path
    assert_equal %i[next], assert_raises(Flurry::UnsupportedTypeError) { Flurry.from(Bad) }.path
  end

  def test_recursion_is_detected_inside_every_container_kind
    [ArrRec, SetRec, HashRec, TupRec, ShapeRec, UnionInArray].each do |type|
      Flurry.configure { |c| c.max_depth = 3 }
      values = draws(type)
      assert(values.all? { |v| nesting(v) <= 3 }, type.name)
      assert(values.any? { |v| nesting(v) == 3 }, "#{type.name} never reaches max_depth")
    end
  end

  def test_depth_carries_through_non_recursive_containers
    [ViaTuple, ViaShape, ViaUnion, ViaWideUnion, ViaHash, ViaHashKey].each do |type|
      DEPTHS.each do |max|
        Flurry.configure { |c| c.max_depth = max }
        assert(draws(type).all? { |v| nesting(v) <= max }, "#{type.name} max_depth #{max}")
      end
    end
  end

  def test_recursive_structs_reach_exactly_max_depth
    [Node, Rose, Item].each do |type|
      DEPTHS.each do |max|
        Flurry.configure { |c| c.max_depth = max }
        sizes = draws(type, count: 200).map { |v| nesting(v) }
        assert_equal max, sizes.max, "#{type.name} max_depth #{max}"
      end
    end
  end

  def test_depth_limit_empties_only_recursive_collections
    Flurry.configure { |c| c.max_depth = 2 }
    deepest = draws(Item, count: 200).select { |v| v.kids.any? }.flat_map(&:kids)
    refute_empty deepest
    assert(deepest.all? { |i| i.kids.empty? })
    assert(deepest.any? { |i| i.xs.any? }, "non-recursive arrays must keep coverage at max_depth")
  end

  def test_wide_union_branches_are_built_lazily_and_validly
    type = T.nilable(T.any(Integer, String, Float, Symbol, Color))
    arb = Flurry.from(type)
    t = T::Utils.coerce(type)
    values = (1..200).map { |s| arb.generate(Random.new(s)) }
    assert(values.all? { Flurry::SorbetAdapter.recursively_valid?(t, _1) })
    assert_includes values, nil
  end
end
