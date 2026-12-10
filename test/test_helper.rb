# frozen_string_literal: true

require "simplecov"
SimpleCov.start { skip "/test/" }

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "sorbet-flurry"
require "minitest/autorun"
require "pbt"
require "sorbet-flurry/testing"
require_relative "support/prism_refs"
