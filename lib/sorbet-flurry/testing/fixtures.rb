# typed: true
# frozen_string_literal: true

module Flurry
  module Testing
    # Fixed structs/enums that `Testing.sorbet_type` draws from; test/support/fixtures.rb aliases them at top level.
    module Fixtures
      class LineItem < T::Struct
        const :sku, String
        const :quantity, Integer
        const :unit_price_cents, Integer
      end

      class Cart < T::Struct
        const :items, T::Array[LineItem]
        const :coupon, T.nilable(String)
      end

      class Color < T::Enum
        enums do
          Red = new("red")
          Green = new("green")
          Blue = new("blue")
        end
      end
    end
  end
end
