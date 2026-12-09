# typed: strict
# frozen_string_literal: true

module Flurry
  class Compiler
    extend T::Sig

    CONSTANTS = T.let({ NilClass => nil, TrueClass => true, FalseClass => false }.freeze, T::Hash[T.untyped, T.untyped])

    T::Sig::WithoutRuntime.sig { params(config: Config, scope: Scope, label: T.nilable(String)).void }
    def initialize(config:, scope:, label: nil)
      @config = config
      @scope = scope
      @label = label
    end

    T::Sig::WithoutRuntime.sig do
      params(type: T.untyped, path: T::Array[T.any(Symbol, String)], depth: Integer).returns(T.untyped)
    end
    def compile(type, path: [], depth: 0) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity, Metrics/MethodLength
      type = SorbetAdapter.coerce(type)
      override = @scope.override_for(type)
      return override if override

      case SorbetAdapter.kind(type)
      in [:simple, klass] then simple(klass, type, path)
      in [:boolean] then Pbt.boolean
      in [:array, elem]
        Pbt.array(compile(elem, path: [*path, :element], depth: depth), max: @config.array_max)
      in [:hash, keys, values]
        Pbt.hash(compile(keys, path: [*path, :key], depth: depth),
                 compile(values, path: [*path, :value], depth: depth), max: @config.array_max)
      in [:set, elem]
        Pbt.array(compile(elem, path: [*path, :element], depth: depth), max: @config.array_max).map(&:to_set)
      in [:tuple, types]
        Pbt.tuple(*T.unsafe(types.each_with_index.map { |t, i| compile(t, path: [*path, i], depth: depth) }))
      in [:shape, types]
        Pbt.fixed_hash(types.to_h { |k, t| [k, compile(t, path: [*path, k], depth: depth)] })
      in [:enum, klass] then Pbt.constant_from(*klass.values)
      in [:struct, klass] then struct(klass, path, depth)
      in [:union, branches] then union(branches, path: path, depth: depth)
      in [:untyped] then raise UntypedError.new(path, label: @label || type.name)
      else raise UnsupportedTypeError.new("can't compile #{type.name}", path: path)
      end
    end

    private

    T::Sig::WithoutRuntime.sig do
      params(klass: T.untyped, path: T::Array[T.any(Symbol, String)], depth: Integer).returns(T.untyped)
    end
    def struct(klass, path, depth)
      props = SorbetAdapter.props(klass).to_h do |name, info|
        arb = compile(info[:type], path: [*path, name], depth: depth + 1)
        # Nilable props without a default already shrink to nil via `union`; omitting is only needed for real defaults.
        [name, info[:optional] && !info[:default].nil? ? Omit.arbitrary(arb) : arb]
      end
      Pbt.fixed_hash(props).map { |h| klass.new(**Omit.strip(h)) }
    end

    # Nil branch first, index drawn as a shrinkable integer so shrinking prefers nil. Wide unions use one_of.
    # Single place to change for recursive-union selection (Task 13).
    T::Sig::WithoutRuntime.sig do
      params(branches: T::Array[T.untyped], path: T::Array[T.any(Symbol, String)], depth: Integer).returns(T.untyped)
    end
    def union(branches, path:, depth:) # rubocop:disable Metrics/AbcSize -- one selection point
      ordered = branches.sort_by.with_index { |b, i| [SorbetAdapter.nil_type?(b) ? 0 : 1, i] }
      arbs = ordered.map { |b| compile(b, path: [*path, :branch], depth: depth) }
      return arbs.first if arbs.size == 1
      return Pbt.one_of(*arbs) if arbs.size > 4

      parts = T.unsafe([Pbt.integer(min: 0, max: arbs.size - 1)] + arbs)
      Pbt.tuple(*parts).map { |i, *vs| vs[i] }
    end

    # Classes are compared with `==`, never pattern-matched (`Integer === Integer` is false).
    T::Sig::WithoutRuntime.sig do
      params(klass: T.untyped, type: T.untyped, path: T::Array[T.any(Symbol, String)]).returns(T.untyped)
    end
    def simple(klass, type, path)
      return Pbt.constant(CONSTANTS.fetch(klass)) if CONSTANTS.key?(klass)

      if klass == Integer then Pbt.integer
      elsif klass == String then Pbt.string(max: @config.string_max)
      elsif klass == Float then Pbt.float
      elsif klass == Symbol then Pbt.symbol
      else raise UnsupportedTypeError.new("can't compile #{type.name}", path: path)
      end
    end
  end
end
