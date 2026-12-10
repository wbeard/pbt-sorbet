# frozen_string_literal: true

require "minitest/autorun"
require "pbt-sorbet"
require "pbt"
require_relative "../support/pricing"

class PricingTest < Minitest::Test
  # The minimal counterexample: a single -1 field, everything else minimal.
  ONE_NEGATIVE_FIELD = '(quantity=-1 sku="" unit_price_cents=1|quantity=1 sku="" unit_price_cents=-1)'

  def quote_method = Pricing.instance_method(:quote)

  # Naive Pricing has a real bug: a negative quantity or price gives a negative total. pbt-sorbet finds it and pbt
  # shrinks to one item with a single -1 field. The next test states the precondition instead.
  def test_never_quotes_a_negative_total_fails_finding_the_negative_price_bug
    (1..3).each do |seed|
      e = assert_raises(Pbt::PropertyFailure) do
        Pbt.assert(seed: seed) do
          Pbt.property(PbtSorbet.args(quote_method)) do |args|
            assert_operator args.call(quote_method).total_cents, :>=, 0
          end
        end
      end
      assert_match(
        /counterexample: #<Pricing[^>]*>\.\(<Cart coupon=nil items=\[<LineItem #{ONE_NEGATIVE_FIELD}>\]>\)/o,
        e.message
      )
    end
  end

  def test_never_quotes_a_negative_total_given_non_negative_amounts_passes_with_scoped_types_override
    carts = PbtSorbet.from(Cart, types: { Integer => Pbt.integer(min: 0) })
    Pbt.assert do
      Pbt.property(carts) { |cart| assert_operator Pricing.new(tax_rate: 0.0).quote(cart).total_cents, :>=, 0 }
    end
  end

  def test_uses_a_registered_line_item_generator_everywhere
    PbtSorbet.register(LineItem) do
      Pbt.fixed_hash(
        { sku: Pbt.ascii_string(min: 3, max: 8).map { "SKU-#{_1}" },
          quantity: Pbt.integer(min: 1, max: 50),
          unit_price_cents: Pbt.integer(min: 1, max: 100_000) }
      ).map { LineItem.new(**_1) }
    end
    Pbt.assert do
      Pbt.property(PbtSorbet.args(quote_method)) do |args|
        assert_operator args.call(quote_method).total_cents, :>=, 0
        args.positional.first.items.each { |i| assert i.sku.start_with?("SKU-") }
      end
    end
  ensure
    PbtSorbet.reset!
  end

  def test_quotes_are_internally_consistent
    Pbt.assert do
      Pbt.property(PbtSorbet.args(quote_method)) do |args|
        q = args.call(quote_method)
        assert_equal q.subtotal_cents - q.discount_cents, q.total_cents
      end
    end
  end

  def test_returns_the_declared_type
    Pbt.assert do
      Pbt.property(PbtSorbet.args(quote_method)) do |args|
        assert PbtSorbet.valid_return?(quote_method, args.call(quote_method))
      end
    end
  end

  def test_composes_with_pbt_tuples
    Pbt.assert do
      Pbt.property(Pbt.tuple(PbtSorbet.from(Cart), Pbt.integer(min: 1, max: 20))) do |(cart, n)|
        assert_equal 1, Array.new(n) { Pricing.new(tax_rate: 0.0).quote(cart).total_cents }.uniq.size
      end
    end
  end

  def test_refuses_untyped_until_overridden
    assert_raises(PbtSorbet::UntypedError) { PbtSorbet.args(Pricing.method(:cart_from_json)) }
  end

  def test_accepts_a_per_parameter_override_for_the_untyped_param
    # A stable override is a candidate for a real T::Struct in the sig. Random keys rarely hit "items", so this passes.
    meth = Pricing.method(:cart_from_json)
    Pbt.assert do
      Pbt.property(PbtSorbet.args(meth, payload: PbtSorbet.json(root: :object))) do |args|
        assert_kind_of Cart, args.call(meth)
      end
    end
  end
end
