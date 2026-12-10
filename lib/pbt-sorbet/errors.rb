# typed: strict
# frozen_string_literal: true

module PbtSorbet
  class Error < StandardError; end

  class NoSigError < Error; end

  class UnsupportedTypeError < Error
    extend T::Sig

    sig { returns(T::Array[T.any(Symbol, String)]) }
    attr_reader :path

    sig { params(message: String, path: T::Array[T.any(Symbol, String)]).void }
    def initialize(message, path: [])
      @path = path
      super(message)
    end
  end

  class UntypedError < Error
    extend T::Sig

    sig { returns(T::Array[T.any(Symbol, String)]) }
    attr_reader :path

    sig { returns(String) }
    attr_reader :label

    # The class to `PbtSorbet.register` when the untyped param sits in a class built from its `initialize` sig.
    sig { returns(T.untyped) }
    attr_reader :register

    # `param`: the top-level method's parameter (a per-parameter override fixes it); `register`: a class built from
    # its `initialize` sig, where only a registered generator reaches the parameter.
    sig do
      params(path: T::Array[T.any(Symbol, String)], label: String, param: T.nilable(Symbol),
             register: T.untyped).void
    end
    def initialize(path, label: "T.untyped", param: nil, register: nil)
      @path = path
      @label = label
      @register = register
      fix = if param
              "pass `#{param}: <arbitrary>` or tighten the sig"
            elsif register
              "register a generator with `PbtSorbet.register(#{register})` or tighten the sig"
            else
              "pass `types: { T.untyped => <arbitrary> }` or tighten the type"
            end
      super("can't generate #{label}\n  at path: #{[*path, "T.untyped"].join(" → ")}\n  fix: #{fix}")
    end
  end
end
