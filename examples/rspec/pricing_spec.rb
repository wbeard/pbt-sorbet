# frozen_string_literal: true

require "pbt-sorbet"
require "pbt"
require_relative "../support/pricing"

RSpec.describe Pricing do
  # The minimal counterexample: a single -1 field, everything else minimal.
  let(:one_negative_field) { '(quantity=-1 sku="" unit_price_cents=1|quantity=1 sku="" unit_price_cents=-1)' }
  let(:counterexample) do
    /counterexample: #<Pricing[^>]*>\.\(<Cart coupon=nil items=\[<LineItem #{one_negative_field}>\]>\)/
  end
  let(:quote_method) { described_class.instance_method(:quote) }

  # Naive Pricing has a real bug: a negative quantity or price gives a negative total. pbt-sorbet finds it and pbt
  # shrinks to one item with a single -1 field. The next example states the precondition instead.
  it "never quotes a negative total (fails: finds the negative-price bug)" do
    (1..3).each do |seed|
      expect do
        Pbt.assert(seed: seed) do
          Pbt.property(PbtSorbet.args(quote_method)) { |args| expect(args.call(quote_method).total_cents).to be >= 0 }
        end
      end.to raise_error(Pbt::PropertyFailure, counterexample)
    end
  end

  it "never quotes a negative total given non-negative amounts (passes: scoped types: override)" do
    carts = PbtSorbet.from(Cart, types: { Integer => Pbt.integer(min: 0) })
    Pbt.assert do
      Pbt.property(carts) { |cart| expect(described_class.new(tax_rate: 0.0).quote(cart).total_cents).to be >= 0 }
    end
  end

  it "uses a registered LineItem generator everywhere" do
    PbtSorbet.register(LineItem) do
      Pbt.fixed_hash(
        { sku: Pbt.ascii_string(min: 3, max: 8).map { "SKU-#{_1}" },
          quantity: Pbt.integer(min: 1, max: 50),
          unit_price_cents: Pbt.integer(min: 1, max: 100_000) }
      ).map { LineItem.new(**_1) }
    end
    Pbt.assert do
      Pbt.property(PbtSorbet.args(quote_method)) do |args|
        expect(args.call(quote_method).total_cents).to be >= 0
        expect(args.positional.first.items).to all(have_attributes(sku: start_with("SKU-")))
      end
    end
  ensure
    PbtSorbet.reset!
  end

  it "quotes are internally consistent" do
    Pbt.assert do
      Pbt.property(PbtSorbet.args(quote_method)) do |args|
        q = args.call(quote_method)
        expect(q.total_cents).to eq(q.subtotal_cents - q.discount_cents)
      end
    end
  end

  it "returns the declared type" do
    Pbt.assert do
      Pbt.property(PbtSorbet.args(quote_method)) do |args|
        expect(PbtSorbet.valid_return?(quote_method, args.call(quote_method))).to be(true)
      end
    end
  end

  it "composes with pbt tuples" do
    Pbt.assert do
      Pbt.property(Pbt.tuple(PbtSorbet.from(Cart), Pbt.integer(min: 1, max: 20))) do |(cart, n)|
        expect(Array.new(n) { described_class.new(tax_rate: 0.0).quote(cart).total_cents }.uniq.size).to eq(1)
      end
    end
  end

  it "refuses T.untyped until overridden" do
    expect { PbtSorbet.args(described_class.method(:cart_from_json)) }.to raise_error(PbtSorbet::UntypedError)
  end

  it "accepts a per-parameter override for the T.untyped param" do
    # A stable override is a candidate for a real T::Struct in the sig. Random keys rarely hit "items", so this passes.
    meth = described_class.method(:cart_from_json)
    Pbt.assert do
      Pbt.property(PbtSorbet.args(meth, payload: PbtSorbet.json(root: :object))) do |args|
        expect(args.call(meth)).to be_a(Cart)
      end
    end
  end
end
