# frozen_string_literal: true

require "simplecov"
SimpleCov.start { skip "/test/" }

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "sorbet-flurry"
require "minitest/autorun"
require "pbt"
# `cover` tells mutant which subjects a test class exercises; a no-op outside mutant.
Minitest::Test.define_singleton_method(:cover) { |_expression| nil } unless Minitest::Test.respond_to?(:cover)
require "sorbet-flurry/testing"
require_relative "support/prism_refs"

# Registry and config never leak between tests.
module FlurryReset
  def setup
    super
    Flurry.reset!
  end
end
Minitest::Test.prepend(FlurryReset)
