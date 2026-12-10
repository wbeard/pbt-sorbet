# typed: strict
# frozen_string_literal: true

module PbtSorbet
  # The only file that touches sorbet-runtime type internals.
  module SorbetAdapter
    extend T::Sig

    # Classes not built through `initialize` (primitives; Object has nothing to generate); others go through it.
    PRIMITIVES = T.let([Integer, String, Float, Symbol, NilClass, TrueClass, FalseClass, Object, BasicObject].freeze, T::Array[T.untyped])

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
      # `rules[:_tnilable]` is a private sorbet-runtime key, verified back to 0.5.9767.
      klass.props.to_h do |name, rules|
        [name, { type: rules[:type_object], optional: rules.key?(:default) || rules[:_tnilable] ? true : false,
                 default: rules[:default] }]
      end
    end

    # A method's sig, forcing a lazy sig block. `parameters` is the original method's (a sig-wrapped method reports
    # rest/keyrest/block), `rest_type`/`keyrest_type` are per element/value. Nil when the method has no sig.
    class Signature < T::Struct
      const :arg_types, T::Array[T.untyped]
      const :kwarg_types, T::Hash[Symbol, T.untyped]
      const :req_kwarg_names, T::Array[Symbol]
      const :rest_type, T.untyped # rubocop:disable Sorbet/ForbidUntypedStructProps -- sorbet-runtime type object
      const :keyrest_type, T.untyped # rubocop:disable Sorbet/ForbidUntypedStructProps -- sorbet-runtime type object
      const :block_type, T.untyped # rubocop:disable Sorbet/ForbidUntypedStructProps -- sorbet-runtime type object
      const :return_type, T.untyped # rubocop:disable Sorbet/ForbidUntypedStructProps -- sorbet-runtime type object
      const :parameters, T::Array[T.untyped]
    end

    T::Sig::WithoutRuntime.sig { params(method: T.untyped).returns(T.nilable(Signature)) }
    def self.signature(method)
      sig = T::Utils.signature_for_method(method)
      return nil unless sig

      Signature.new(arg_types: sig.arg_types, kwarg_types: sig.kwarg_types, req_kwarg_names: sig.req_kwarg_names,
                    rest_type: sig.rest_type, keyrest_type: sig.keyrest_type, block_type: sig.block_type,
                    return_type: sig.return_type, parameters: sig.parameters)
    end

    # A block parameter whose type is not nilable: every call must pass a block, which pbt-sorbet cannot generate.
    T::Sig::WithoutRuntime.sig { params(sig: Signature).returns(T::Boolean) }
    def self.required_block?(sig)
      type = sig.block_type
      return false unless type

      !(type.is_a?(T::Types::Union) && type.types.any? { |t| nil_type?(t) })
    end

    # Types mentioned by a class's `initialize` sig (none without a sig).
    T::Sig::WithoutRuntime.sig { params(klass: T.untyped).returns(T::Array[T.untyped]) }
    def self.init_types(klass)
      sig = signature(klass.instance_method(:initialize))
      return [] unless sig

      [*sig.arg_types.map(&:last), *sig.kwarg_types.values, sig.rest_type, sig.keyrest_type].compact
    end

    # Types of the `initialize` params every construction must supply (required positionals and keywords).
    T::Sig::WithoutRuntime.sig { params(klass: T.untyped).returns(T::Array[T.untyped]) }
    def self.required_init_types(klass) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity -- positional + keyword filters
      sig = signature(klass.instance_method(:initialize))
      return [] unless sig

      required = sig.parameters.filter_map { |kind, name| name if kind == :req }
      positional = sig.arg_types.filter_map { |name, type| type if required.include?(name) }
      keywords = sig.kwarg_types.filter_map { |name, type| type if sig.req_kwarg_names.include?(name) }
      positional + keywords
    end

    # A class the compiler can construct: concrete, and `initialize` has a sig or takes nothing.
    T::Sig::WithoutRuntime.sig { params(klass: T.untyped).returns(T::Boolean) }
    def self.buildable?(klass)
      return false if abstract?(klass)

      init = klass.instance_method(:initialize)
      !signature(init).nil? || init.arity.zero?
    end

    # An abstract class (`abstract!`) cannot be instantiated.
    T::Sig::WithoutRuntime.sig { params(klass: T.untyped).returns(T::Boolean) }
    def self.abstract?(klass)
      T::AbstractUtils.abstract_module?(klass)
    end

    T::Sig::WithoutRuntime.sig { params(type: T.untyped, value: T.untyped).returns(T::Boolean) }
    def self.recursively_valid?(type, value)
      type.recursively_valid?(value)
    end

    T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(T::Boolean) }
    def self.void?(type)
      type.is_a?(T::Private::Types::Void)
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
      elsif klass.is_a?(Class) && !PRIMITIVES.include?(klass) then [:class, klass]
      else [:simple, klass]
      end
    end
    private_class_method :simple_kind
  end
end
