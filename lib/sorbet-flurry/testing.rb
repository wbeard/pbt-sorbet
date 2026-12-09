# typed: strict
# frozen_string_literal: true

require "digest"
require "sorbet-flurry"
require_relative "testing/fixtures"

module Flurry
  # Generators for testing Flurry itself. Required explicitly: `require "sorbet-flurry/testing"`.
  module Testing
    extend T::Sig

    LEAVES = T.let(
      [Integer, String, Float, Symbol, T::Boolean, Fixtures::LineItem, Fixtures::Cart, Fixtures::Color,
       Fixtures::WithDefault, Fixtures::WithNilable, Fixtures::WithPropAndConst, Fixtures::Empty].freeze,
      T::Array[T.untyped]
    )

    # {seed:, num_runs:} for Pbt.assert. FLURRY_TEST_SEED may be an Integer or any string (e.g. a git SHA);
    # unset omits the seed so pbt picks and prints its own.
    T::Sig::WithoutRuntime.sig { params(env: T::Hash[String, String]).returns(T::Hash[Symbol, Integer]) }
    def self.run_options(env = ENV.to_h)
      opts = { num_runs: Integer(env.fetch("FLURRY_TEST_RUNS", "100")) }
      seed = env["FLURRY_TEST_SEED"]
      return opts if seed.nil? || seed.empty?

      opts.merge(seed: seed.match?(/\A\d+\z/) ? Integer(seed, 10) : Integer(Digest::SHA256.hexdigest(seed)[0, 15], 16))
    end

    # Arbitrary of Sorbet types Flurry supports. To support a new type kind, add its arbitrary to `wrappers`
    # (composite, built from `inner`) or to LEAVES (no children).
    T::Sig::WithoutRuntime.sig { params(max_depth: Integer).returns(T.untyped) }
    def self.sorbet_type(max_depth: 3) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity -- one list of kinds
      leaf = Pbt.constant_from(*T.unsafe(LEAVES))
      return leaf if max_depth <= 0

      inner = sorbet_type(max_depth: max_depth - 1)
      wrappers = [
        inner.map { |t| T::Array[t] },
        inner.map { |t| T::Hash[Symbol, t] },
        inner.map { |t| T.nilable(t) },
        inner.map { |t| T::Set[t] },
        inner.bind { |a| inner.map { |b| [a, b] } },
        inner.map { |t| { a: t, b: T.nilable(t) } },
        inner.bind { |a| inner.map { |b| T.any(a, b) } }
      ]
      Pbt.one_of(leaf, *wrappers)
    end

    # A generated type wrapped in T.nilable.
    T::Sig::WithoutRuntime.sig { params(max_depth: Integer).returns(T.untyped) }
    def self.sorbet_type_with_nilable(max_depth: 2)
      sorbet_type(max_depth: max_depth).map { |t| T.nilable(t) }
    end
  end
end
