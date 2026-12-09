# frozen_string_literal: true

require "sorbet-runtime"

class LineItem < T::Struct
  const :sku, String
  const :quantity, Integer
  const :unit_price_cents, Integer
end

class Cart < T::Struct
  const :items, T::Array[LineItem]
  const :coupon, T.nilable(String)
end

class Quote < T::Struct
  const :subtotal_cents, Integer
  const :discount_cents, Integer
  const :total_cents, Integer
end

class Pricing
  extend T::Sig

  sig { params(tax_rate: Float).void }
  def initialize(tax_rate:)
    @tax_rate = tax_rate # ponytail: kept for the sig; tax is not part of Quote yet
  end

  # Negative quantities and prices count as zero, so a quote is never negative.
  sig { params(cart: Cart).returns(Quote) }
  def quote(cart)
    subtotal = cart.items.sum { |i| [i.quantity, 0].max * [i.unit_price_cents, 0].max }
    discount = cart.coupon ? subtotal / 10 : 0
    Quote.new(subtotal_cents: subtotal, discount_cents: discount, total_cents: subtotal - discount)
  end

  sig { params(payload: T::Hash[String, T.untyped]).returns(Cart) }
  def self.cart_from_json(payload)
    items = payload.fetch("items", []).map do |i|
      LineItem.new(sku: i["sku"], quantity: i["quantity"], unit_price_cents: i["unit_price_cents"])
    end
    Cart.new(items: items, coupon: payload["coupon"])
  end
end
