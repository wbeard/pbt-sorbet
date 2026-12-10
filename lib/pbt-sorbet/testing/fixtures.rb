# typed: true
# frozen_string_literal: true

module PbtSorbet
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

      class WithDefault < T::Struct
        const :n, Integer, default: 7
      end

      class WithNilable < T::Struct
        const :s, T.nilable(String)
      end

      class WithPropAndConst < T::Struct
        prop :label, String
        const :qty, Integer, default: 0
      end

      class Empty < T::Struct
      end

      class Node < T::Struct
        const :value, Integer
        const :left, T.nilable(Node)
        const :right, T.nilable(Node)
      end

      class Rose < T::Struct
        const :kids, T::Array[Rose]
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
