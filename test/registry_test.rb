# frozen_string_literal: true

require "test_helper"
require_relative "support/fixtures"

class RegistryTest < Minitest::Test # rubocop:disable Metrics/ClassLength -- one test per pinned behavior
  cover "PbtSorbet::Registry*"
  cover "PbtSorbet::Scope*"
  cover "PbtSorbet::Compiler*"

  SKU_ITEM = lambda do
    Pbt.fixed_hash(
      { sku: Pbt.ascii_string(min: 3, max: 8).map { "SKU-#{_1}" },
        quantity: Pbt.integer(min: 1, max: 50),
        unit_price_cents: Pbt.integer(min: 1, max: 100_000) }
    ).map { LineItem.new(**_1) }
  end

  class Shop
    extend T::Sig

    sig { params(item: LineItem).void }
    def initialize(item:) = @item = item

    sig { params(item: LineItem).returns(LineItem) }
    def echo(item) = item

    attr_reader :item
  end

  def each_value(arb, runs: 30, &)
    Pbt.assert(seed: 1, num_runs: runs) { Pbt.property(arb, &) }
  end

  def test_register_applies_everywhere
    PbtSorbet.register(LineItem, &SKU_ITEM)
    each_value(PbtSorbet.from(Cart)) { |c| c.items.each { |i| assert i.sku.start_with?("SKU-") } }
    each_value(PbtSorbet.from(T::Array[LineItem])) { |a| a.each { |i| assert i.sku.start_with?("SKU-") } }
    each_value(PbtSorbet.args(Shop.instance_method(:echo))) do |args|
      assert args.positional.first.sku.start_with?("SKU-")
      assert args.receiver.item.sku.start_with?("SKU-")
    end
  end

  def test_scoped_types_beat_registry
    PbtSorbet.register(Integer) { Pbt.constant(1) }
    each_value(PbtSorbet.from(T::Array[Integer], types: { Integer => Pbt.constant(2) })) { |a| assert_equal [2] * a.size, a }
    each_value(PbtSorbet.from(T::Array[Integer])) { |a| assert_equal [1] * a.size, a }
  end

  def test_scoped_types_apply_at_any_depth_this_call_only
    scoped = PbtSorbet.from(Cart, types: { Integer => Pbt.constant(7) })
    plain = PbtSorbet.from(Cart)
    each_value(scoped) { |c| c.items.each { |i| assert_equal [7, 7], [i.quantity, i.unit_price_cents] } }
    values = []
    each_value(plain) { |c| values.concat(c.items.map(&:quantity)) }
    refute_equal [7], values.uniq
  end

  def test_scoped_override_for_primitive
    types = { String => Pbt.ascii_string(max: 8), Integer => Pbt.integer(min: 0) }
    each_value(PbtSorbet.from(Cart, types: types)) do |c|
      assert_operator c.coupon.to_s.size, :<=, 8
      c.items.each do |i|
        assert_operator i.sku.size, :<=, 8
        assert_operator i.quantity, :>=, 0
        assert_operator i.unit_price_cents, :>=, 0
      end
    end
  end

  def test_pbt_arbitrary_works_as_override
    each_value(PbtSorbet.from(Cart,
                              types: { LineItem => Pbt.constant(LineItem.new(sku: "a", quantity: 1,
                                                                             unit_price_cents: 1)) })) do |c|
      c.items.each { |i| assert_equal "a", i.sku }
    end
  end

  def test_pbt_sorbet_arbitrary_works_as_override
    nonempty = PbtSorbet.from(Cart).filter { _1.items.any? }
    each_value(PbtSorbet.from(T::Array[Cart], types: { Cart => nonempty })) { |a| a.each { |c| assert_predicate c.items, :any? } }
  end

  def test_override_arbitrary_is_used_without_inspecting_its_type
    each_value(PbtSorbet.from(T::Array[T.untyped], types: { T.untyped => Pbt.integer })) { |a| a.each { |x| assert_kind_of Integer, x } }
  end

  def test_string_and_simple_type_match
    each_value(PbtSorbet.from(String, types: { T::Utils.coerce(String) => Pbt.constant("x") })) { |s| assert_equal "x", s }
  end

  def test_register_block_returning_non_arbitrary_raises_at_first_use
    PbtSorbet.register(LineItem) { 5 }
    e = assert_raises(PbtSorbet::Error) { PbtSorbet.from(Cart) }
    assert_equal "register(LineItem) block must return a Pbt arbitrary, got Integer",
                 e.message.sub("PbtSorbet::Testing::Fixtures::", "")
  end

  def test_non_arbitrary_scoped_override_raises
    e = assert_raises(PbtSorbet::Error) { PbtSorbet.from(Integer, types: { T.nilable(Integer) => 5 }) }
    assert_equal "types: override for T.nilable(Integer) must be a Pbt arbitrary, got Integer", e.message
  end

  def test_register_non_type_raises
    assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.register(5) { Pbt.integer } }
  end

  def test_register_without_block_raises
    e = assert_raises(ArgumentError) { PbtSorbet.register(LineItem) }
    assert_equal "PbtSorbet.register needs a block returning a Pbt arbitrary", e.message
  end

  def test_scope_without_registry_or_types_overrides_nothing
    assert_nil PbtSorbet::Scope.new.override_for(T::Utils.coerce(Integer))
    assert_nil PbtSorbet::Scope.new(types: {}).override_for(T::Utils.coerce(Integer))
  end

  def test_arbitrary_needs_every_arbitrary_method
    %i[map filter bind generate].each do |missing|
      partial = Object.new
      (%i[map filter bind generate] - [missing]).each { |m| partial.define_singleton_method(m) { |*| nil } }
      refute PbtSorbet::Registry.arbitrary?(partial), "accepted an object without #{missing}"
    end
    assert PbtSorbet::Registry.arbitrary?(Pbt.integer)
  end

  def test_register_block_runs_lazily_and_once_per_compile
    calls = 0
    PbtSorbet.register(LineItem) { (calls += 1) && SKU_ITEM.call }
    assert_equal 0, calls
    PbtSorbet.from(Cart)
    assert_equal 1, calls
    PbtSorbet.from(Cart)
    assert_equal 2, calls
    PbtSorbet.from(T::Array[T.any(LineItem, Cart)])
    assert_equal 3, calls
  end

  def test_reset_clears_registry
    PbtSorbet.register(Integer) { Pbt.constant(1) }
    PbtSorbet.reset!
    values = []
    each_value(PbtSorbet.from(Integer)) { |v| values << v }
    refute_equal [1], values.uniq
  end
end
