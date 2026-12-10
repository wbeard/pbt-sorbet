# frozen_string_literal: true

require "test_helper"

class ErrorsTest < Minitest::Test
  cover "PbtSorbet::Error*"
  cover "PbtSorbet::NoSigError*"
  cover "PbtSorbet::UnsupportedTypeError*"
  cover "PbtSorbet::UntypedError*"
  def test_hierarchy
    [PbtSorbet::UntypedError, PbtSorbet::NoSigError, PbtSorbet::UnsupportedTypeError].each do |k|
      assert_operator k, :<, PbtSorbet::Error
    end
    assert_operator PbtSorbet::Error, :<, StandardError
  end

  def test_untyped_message_for_args
    e = PbtSorbet::UntypedError.new(%i[payload values], label: "Pricing.cart_from_json(payload)", param: :payload)
    assert_equal <<~MSG.chomp, e.message
      can't generate Pricing.cart_from_json(payload)
        at path: payload → values → T.untyped
        fix: pass `payload: <arbitrary>` or tighten the sig
    MSG
    assert_equal %i[payload values], e.path
  end

  def test_untyped_message_for_from
    e = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.from(T::Array[T.untyped]) }
    assert_equal <<~MSG.chomp, e.message
      can't generate T::Array[T.untyped]
        at path: element → T.untyped
        fix: pass `types: { T.untyped => <arbitrary> }` or tighten the type
    MSG
  end
end
