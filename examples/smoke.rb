# frozen_string_literal: true

# No test framework: pbt-sorbet alone generates a valid Cart.
require "pbt-sorbet"
require "pbt"
require_relative "support/pricing"

Pbt.assert(num_runs: 5) do
  Pbt.property(PbtSorbet.from(Cart)) { |cart| raise "invalid #{cart.inspect}" unless cart.is_a?(Cart) }
end
abort "test framework loaded" if defined?(RSpec) || defined?(Minitest)
puts "ok"
