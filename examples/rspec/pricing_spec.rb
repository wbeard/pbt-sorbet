# frozen_string_literal: true

require "sorbet-flurry"
require "pbt"
require_relative "../support/pricing"

RSpec.describe Pricing do
  let(:quote_method) { described_class.instance_method(:quote) }

  it "never quotes a negative total" do
    Pbt.assert do
      Pbt.property(Flurry.from(Cart)) do |cart|
        expect(described_class.new(tax_rate: 0.0).quote(cart).total_cents).to be >= 0
      end
    end
  end

  it "quotes are internally consistent" do
    Pbt.assert do
      Pbt.property(Flurry.args(quote_method)) do |args|
        q = args.call(quote_method)
        expect(q.total_cents).to eq(q.subtotal_cents - q.discount_cents)
      end
    end
  end

  it "returns the declared type" do
    Pbt.assert do
      Pbt.property(Flurry.args(quote_method)) do |args|
        expect(Flurry.valid_return?(quote_method, args.call(quote_method))).to be(true)
      end
    end
  end

  it "composes with pbt tuples" do
    Pbt.assert do
      Pbt.property(Pbt.tuple(Flurry.from(Cart), Pbt.integer(min: 1, max: 20))) do |(cart, n)|
        expect(described_class.new(tax_rate: 0.0).quote(cart).total_cents * n).to be >= 0
      end
    end
  end

  it "reports a counterexample that starts with the call form" do
    expect do
      Pbt.assert(seed: 1) do
        Pbt.property(Flurry.args(quote_method)) { |args| expect(args.call(quote_method).total_cents).to eq(-1) }
      end
    end.to raise_error(Pbt::PropertyFailure) { |e| expect(e.message).to match(/counterexample: #<Pricing.*>\.\(<Cart/) }
  end

  it "refuses T.untyped until overridden" do
    expect { Flurry.args(described_class.method(:cart_from_json)) }.to raise_error(Flurry::UntypedError)
  end
end
