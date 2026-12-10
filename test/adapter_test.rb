# frozen_string_literal: true

require "test_helper"

class AdapterTest < Minitest::Test
  cover "PbtSorbet::SorbetAdapter*"
  A = PbtSorbet::SorbetAdapter

  class Point < T::Struct
    const :x, Integer
    const :y, T.nilable(Integer)
    const :z, Integer, default: 0
  end

  class Color < T::Enum
    enums do
      Red = new
      Green = new
    end
  end

  def kind(type) = A.kind(A.coerce(type))

  def test_simple_kinds
    [Integer, String, Float, Symbol].each { |k| assert_equal [:simple, k], kind(k) }
  end

  def test_boolean_untyped_struct_enum
    assert_equal [:boolean], kind(T::Boolean)
    assert_equal [:untyped], kind(T.untyped)
    assert_equal [:struct, Point], kind(Point)
    assert_equal [:enum, Color], kind(Color)
  end

  def test_nilable_is_union_in_any_order
    tag, branches = kind(T.nilable(Integer))
    assert_equal :union, tag
    assert_equal %w[Integer NilClass], branches.map(&:name).sort
  end

  def test_array_and_unsupported
    tag, elem = kind(T::Array[Integer])
    assert_equal [:array, "Integer"], [tag, elem.name]
    assert_equal :unsupported, kind(T.proc.void).first
  end

  def test_nil_type
    assert A.nil_type?(A.coerce(NilClass))
    refute A.nil_type?(A.coerce(Integer))
  end

  def test_props
    props = A.props(Point)
    assert_equal %i[x y z], props.keys
    assert_equal([false, true, true], props.values.map { |v| v[:optional] })
    assert_equal 0, props[:z][:default]
  end

  def test_coerce_rejects_garbage
    assert_raises(PbtSorbet::UnsupportedTypeError) { A.coerce("x") }
  end
end
