# frozen_string_literal: true

require "test_helper"

class ErrorsTest < Minitest::Test
  def test_hierarchy
    [Flurry::UntypedError, Flurry::NoSigError, Flurry::UnsupportedTypeError].each do |k|
      assert_operator k, :<, Flurry::Error
    end
    assert_operator Flurry::Error, :<, StandardError
  end

  def test_untyped_message_for_args
    e = Flurry::UntypedError.new(%i[payload values], label: "Pricing.cart_from_json(payload)", param: :payload)
    assert_equal <<~MSG.chomp, e.message
      can't generate Pricing.cart_from_json(payload)
        at path: payload → values → T.untyped
        fix: pass `payload: <arbitrary>` or tighten the sig
    MSG
    assert_equal %i[payload values], e.path
  end

  def test_untyped_message_for_from
    e = assert_raises(Flurry::UntypedError) { Flurry.from(T::Array[T.untyped]) }
    assert_equal <<~MSG.chomp, e.message
      can't generate T::Array[T.untyped]
        at path: element → T.untyped
        fix: pass `types: { T.untyped => <arbitrary> }` or tighten the type
    MSG
  end
end
