# frozen_string_literal: true

# rubocop:disable Naming/MethodParameterName -- terse fixtures

require "sorbet-flurry/testing"
require_relative "fixtures"

# Methods with sigs for the SigReader tests.
class Pricing
  extend T::Sig

  sig { params(tax_rate: Float).void }
  def initialize(tax_rate: 0.0) = @tax_rate = tax_rate

  sig { params(cart: Cart).returns(Integer) }
  def quote(cart) = cart.items.size

  sig { params(payload: T::Hash[String, T.untyped]).returns(Cart) }
  def self.cart_from_json(payload) = payload

  sig { params(a: Integer, b: String, c: T.nilable(Integer)).void }
  def m(a, b = "x", c: nil); end

  sig { params(a: Integer, k: String, o: T.nilable(Integer)).void }
  def kw(a, k:, o: nil); end

  sig { params(a: Integer, rest: Integer, opts: String).void }
  def splat(a, *rest, **opts); end

  sig { params(a: Integer, named: Integer, opts: Integer).void }
  def named_and_kwrest(a, named: 1, **opts); end

  sig { params(a: Integer, blk: T.nilable(T.proc.void)).void }
  def with_block(a, &blk); end # rubocop:disable Naming/BlockForwarding -- the sig names it

  sig { params(a: Integer, blk: T.proc.void).void }
  def required_block(a, &blk); end # rubocop:disable Naming/BlockForwarding -- the sig names it

  sig { params(a: Integer, b: String, rest: Integer).void }
  def mixed(a, b = "x", *rest); end

  sig { params(a: Integer, opt: T::Array[T.untyped]).void }
  def untyped_optional(a, opt = []); end

  sig { params(a: Integer, key: T.untyped).void }
  def untyped_keyword(a, key:); end

  sig { params(rest: T.untyped).void }
  def untyped_rest(*rest); end

  sig { params(opts: T.untyped).void }
  def untyped_kwrest(**opts); end

  sig { params(x: T.untyped).void }
  def untyped_param(x); end

  sig { params(a: Integer).void }
  def lazy(a); end

  def unsigned(a); end
end
# rubocop:enable Naming/MethodParameterName
