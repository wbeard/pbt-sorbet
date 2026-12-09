# typed: strict
# frozen_string_literal: true

require "digest"
require "sorbet-flurry"
require_relative "testing/fixtures"
require_relative "testing/signed_method"

module Flurry
  # Generators for testing Flurry itself. Required explicitly: `require "sorbet-flurry/testing"`.
  module Testing
    extend T::Sig

    LEAVES = T.let(
      [Integer, String, Float, Symbol, T::Boolean, Fixtures::LineItem, Fixtures::Cart, Fixtures::Color,
       Fixtures::WithDefault, Fixtures::WithNilable, Fixtures::WithPropAndConst, Fixtures::Empty, Fixtures::Node,
       Fixtures::Rose].freeze,
      T::Array[T.untyped]
    )

    SELF_WRAPPERS = T.let(
      [->(k) { T.nilable(k) }, ->(k) { T::Array[k] }, ->(k) { T::Set[k] }, ->(k) { T::Hash[Symbol, k] }].freeze,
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

    # Arbitrary of UnboundMethods with a sig over `sorbet_type`s; see SignedMethod.
    T::Sig::WithoutRuntime.sig { params(defaults: T::Boolean, max_params: Integer).returns(T.untyped) }
    def self.signed_method(defaults: false, max_params: 4)
      SignedMethod.arbitrary(sorbet_type(max_depth: 2), defaults: defaults, max_params: max_params)
    end

    # True when `args` could legally call `meth` per its sig: positional count, keyword names, and each value valid
    # for its declared type (`recursively_valid?`).
    T::Sig::WithoutRuntime.sig { params(meth: T.untyped, args: T.untyped).returns(T::Boolean) }
    def self.args_match_sig?(meth, args) = SignedMethod.args_match?(meth, args)

    # A generated type wrapped in T.nilable.
    T::Sig::WithoutRuntime.sig { params(max_depth: Integer).returns(T.untyped) }
    def self.sorbet_type_with_nilable(max_depth: 2)
      sorbet_type(max_depth: max_depth).map { |t| T.nilable(t) }
    end

    # Throwaway T::Struct classes with a leaf prop plus up to `max_fields` props that refer back to the class:
    # T.nilable(Self), T::Array[Self], T::Set[Self] or T::Hash[Symbol, Self].
    T::Sig::WithoutRuntime.sig { params(max_fields: Integer).returns(T.untyped) }
    def self.recursive_struct(max_fields: 3)
      Pbt.array(Pbt.integer(min: 0, max: SELF_WRAPPERS.size - 1), min: 0, max: max_fields).map do |picks|
        klass = T.unsafe(Class.new(T::Struct))
        klass.const :leaf, Integer
        picks.each_with_index { |w, i| klass.const :"f#{i}", SELF_WRAPPERS.fetch(w).call(klass) }
        klass
      end
    end

    # [type, path]: `type_arb`'s type with one random leaf replaced by T.untyped, and the path segments the
    # compiler reports for it (element, keys/values, tuple index, shape key, branch).
    T::Sig::WithoutRuntime.sig { params(type_arb: T.untyped).returns(T.untyped) }
    def self.with_untyped(type_arb)
      type_arb.bind do |type|
        leaves = leaves_of(type)
        Pbt.integer(min: 0, max: leaves.size - 1).map do |i|
          segments, build = leaves.fetch(i)
          [build.call(T.untyped), segments]
        end
      end
    end

    # [[segments, builder]] for every leaf; builder(replacement) rebuilds the whole type with that leaf swapped.
    T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(T::Array[T.untyped]) }
    def self.leaves_of(type) # rubocop:disable Metrics/AbcSize
      case SorbetAdapter.kind(SorbetAdapter.coerce(type))
      in [:array, elem] then under(leaves_of(elem), :element, ->(t) { T::Array[t] })
      in [:set, elem] then under(leaves_of(elem), :element, ->(t) { T::Set[t] })
      in [:hash, keys, vals] then under(leaves_of(vals), :values, ->(t) { T::Hash[keys, t] })
      in [:tuple, types] then many(types, ->(i) { i }, ->(ts) { ts })
      in [:shape, types] then many(types.values, ->(i) { types.keys.fetch(i) }, ->(ts) { types.keys.zip(ts).to_h })
      in [:union, branches] if branches.size > 1 then many(branches, ->(_) { :branch }, ->(ts) { T.unsafe(T).any(*ts) })
      else [[[], ->(r) { r }]]
      end
    end

    T::Sig::WithoutRuntime.sig { params(leaves: T::Array[T.untyped], segment: T.untyped, blk: T.untyped).returns(T.untyped) }
    def self.under(leaves, segment, blk)
      leaves.map { |segments, build| [[segment, *segments], ->(r) { blk.call(build.call(r)) }] }
    end

    # Leaves of each child type; `rebuild` receives the children with the chosen one replaced.
    T::Sig::WithoutRuntime.sig { params(children: T::Array[T.untyped], seg: T.untyped, blk: T.untyped).returns(T.untyped) }
    def self.many(children, seg, blk)
      children.each_with_index.flat_map do |child, i|
        under(leaves_of(child), seg.call(i), ->(t) { blk.call(children.dup.tap { |c| c[i] = t }) })
      end
    end

    private_class_method :leaves_of, :under, :many
  end
end
