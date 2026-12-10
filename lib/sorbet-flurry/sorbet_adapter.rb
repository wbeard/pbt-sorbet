# typed: strict
# frozen_string_literal: true

module Flurry
  # The only file that touches sorbet-runtime type internals.
  module SorbetAdapter
    extend T::Sig

    T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(T.untyped) }
    def self.coerce(type)
      T::Utils.coerce(type)
    rescue StandardError => e
      raise UnsupportedTypeError, "can't compile #{type.inspect}: #{e.message.lines.first&.strip}"
    end

    # Classes are never pattern-matched as constants (`Integer === Integer` is false); callers compare with `==`.
    T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(T::Array[T.untyped]) }
    def self.kind(type) # rubocop:disable Metrics/CyclomaticComplexity -- flat dispatch table
      case type
      when T::Private::Types::TypeAlias then kind(type.aliased_type)
      when T::Types::Untyped then [:untyped]
      when T::Types::Union then union_kind(type)
      when T::Types::TypedArray then [:array, type.type]
      when T::Types::TypedHash then [:hash, type.keys, type.values]
      when T::Types::TypedSet then [:set, type.type]
      when T::Types::FixedArray then [:tuple, type.types]
      when T::Types::FixedHash then [:shape, type.types]
      when T::Types::Simple then simple_kind(type)
      else [:unsupported, type]
      end
    end

    T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(T::Boolean) }
    def self.nil_type?(type)
      return false unless type.is_a?(T::Types::Simple)

      type.raw_type == NilClass
    end

    T::Sig::WithoutRuntime.sig { params(klass: T.untyped).returns(T::Hash[Symbol, T.untyped]) }
    def self.props(klass)
      # `rules[:_tnilable]` is a private sorbet-runtime key, verified back to 0.5.6539.
      klass.props.to_h do |name, rules|
        [name, { type: rules[:type_object], optional: rules.key?(:default) || rules[:_tnilable] ? true : false,
                 default: rules[:default] }]
      end
    end

    T::Sig::WithoutRuntime.sig { params(type: T.untyped, value: T.untyped).returns(T::Boolean) }
    def self.recursively_valid?(type, value)
      type.recursively_valid?(value)
    end

    T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(T::Array[T.untyped]) }
    def self.union_kind(type)
      raws = type.types.filter_map { |t| t.raw_type if t.respond_to?(:raw_type) }
      return [:boolean] if type.types.size == 2 && raws.to_set == Set[TrueClass, FalseClass]

      [:union, type.types]
    end
    private_class_method :union_kind

    T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(T::Array[T.untyped]) }
    def self.simple_kind(type)
      klass = type.raw_type
      if klass < T::Enum then [:enum, klass]
      elsif klass < T::Struct then [:struct, klass]
      else [:simple, klass]
      end
    end
    private_class_method :simple_kind
  end
end
