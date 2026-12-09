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
    def compile(type, path: [], depth: 0)
      type = SorbetAdapter.coerce(type)
      override = @scope.override_for(type)
      return override if override

      case SorbetAdapter.kind(type)
      in [:simple, klass] then simple(klass, type, path)
      in [:boolean] then Pbt.boolean
      in [:array, elem]
        Pbt.array(compile(elem, path: [*path, :element], depth: depth), max: @config.array_max)
      in [:untyped] then raise UntypedError.new(path, label: @label || type.name)
      else raise UnsupportedTypeError.new("can't compile #{type.name}", path: path)
      end
    end

    private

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
