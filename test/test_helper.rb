# frozen_string_literal: true

require "simplecov"
SimpleCov.start { skip "/test/" }

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "pbt-sorbet"
require "minitest/autorun"
require "pbt"
# `cover` tells mutant which subjects a test class exercises; a no-op outside mutant.
Minitest::Test.define_singleton_method(:cover) { |_expression| nil } unless Minitest::Test.respond_to?(:cover)
require "pbt-sorbet/testing"
require_relative "support/prism_refs"

# Registry and config never leak between tests.
module PbtSorbetReset
  def setup
    super
    PbtSorbet.reset!
  end
end
Minitest::Test.prepend(PbtSorbetReset)
