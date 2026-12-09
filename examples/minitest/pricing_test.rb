# frozen_string_literal: true

require "minitest/autorun"
require "sorbet-flurry"
require "pbt"
require_relative "../support/pricing"

class PricingTest < Minitest::Test
  def quote_method = Pricing.instance_method(:quote)

  def test_never_quotes_a_negative_total
    Pbt.assert do
      Pbt.property(Flurry.from(Cart)) do |cart|
        assert_operator Pricing.new(tax_rate: 0.0).quote(cart).total_cents, :>=, 0
      end
    end
  end

  def test_quotes_are_internally_consistent
    Pbt.assert do
      Pbt.property(Flurry.args(quote_method)) do |args|
        q = args.call(quote_method)
        assert_equal q.subtotal_cents - q.discount_cents, q.total_cents
      end
    end
  end

  def test_returns_the_declared_type
    Pbt.assert do
      Pbt.property(Flurry.args(quote_method)) do |args|
        assert Flurry.valid_return?(quote_method, args.call(quote_method))
      end
    end
  end

  def test_composes_with_pbt_tuples
    Pbt.assert do
      Pbt.property(Pbt.tuple(Flurry.from(Cart), Pbt.integer(min: 1, max: 20))) do |(cart, n)|
        assert_operator Pricing.new(tax_rate: 0.0).quote(cart).total_cents * n, :>=, 0
      end
    end
  end

  def test_reports_a_counterexample_that_starts_with_the_call_form
    e = assert_raises(Pbt::PropertyFailure) do
      Pbt.assert(seed: 1) do
        Pbt.property(Flurry.args(quote_method)) { |args| assert_equal(-1, args.call(quote_method).total_cents) }
      end
    end
    assert_match(/counterexample: #<Pricing.*>\.\(<Cart/, e.message)
  end

  def test_refuses_untyped_until_overridden
    assert_raises(Flurry::UntypedError) { Flurry.args(Pricing.method(:cart_from_json)) }
  end
end
