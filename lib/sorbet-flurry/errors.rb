# typed: strict
# frozen_string_literal: true

module Flurry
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

    sig { params(path: T::Array[T.any(Symbol, String)], label: String, param: T.nilable(Symbol)).void }
    def initialize(path, label: "T.untyped", param: nil)
      @path = path
      @label = label
      fix = if param
              "pass `#{param}: <arbitrary>` or tighten the sig"
            else
              "pass `types: { T.untyped => <arbitrary> }` or tighten the type"
            end
      super("can't generate #{label}\n  at path: #{[*path, "T.untyped"].join(" → ")}\n  fix: #{fix}")
    end
  end
end
