# frozen_string_literal: true

# rubocop:disable Naming/MethodParameterName, Sorbet/BlockMethodDefinition -- terse fixtures

require "test_helper"
require_relative "support/sig_fixtures"

class ArgsTest < Minitest::Test
  cover "PbtSorbet::Args*"

  def test_inspect_reads_like_the_call
    receiver = Pricing.new(tax_rate: 0.5)
    args = PbtSorbet::Args.new(receiver: receiver, positional: [1, "a"], keywords: { x: 2 })
    assert_equal "#{receiver.inspect}.(1, \"a\", x: 2)", args.inspect
  end

  def test_inspect_without_receiver
    assert_equal ".(1)", PbtSorbet::Args.new(receiver: nil, positional: [1], keywords: {}).inspect
  end

  def test_call_bound_method_and_unbound_method
    klass = Class.new { def m(a, k:) = [a, k] }
    obj = klass.new
    args = PbtSorbet::Args.new(receiver: obj, positional: [1], keywords: { k: 2 })
    assert_equal [1, 2], args.call(obj.method(:m))
    assert_equal [1, 2], args.call(klass.instance_method(:m))
  end
end
# rubocop:enable Naming/MethodParameterName, Sorbet/BlockMethodDefinition
