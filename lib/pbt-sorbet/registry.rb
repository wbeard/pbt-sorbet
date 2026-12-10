# typed: strict
# frozen_string_literal: true

module PbtSorbet
  # Project-wide generators by type. Blocks run on `fetch` (the Scope memoizes per compile), not at registration.
  class Registry
    extend T::Sig

    # Duck-typed: pbt exposes no public arbitrary base class.
    sig { params(value: T.untyped).returns(T::Boolean) }
    def self.arbitrary?(value) = %i[map filter bind generate].all? { |m| value.respond_to?(m) }

    sig { void }
    def initialize
      @entries = T.let({}, T::Hash[T.untyped, T.untyped])
    end

    sig { params(type: T.untyped, blk: T.nilable(T.proc.returns(T.untyped))).void }
    def register(type, &blk)
      raise ArgumentError, "PbtSorbet.register needs a block returning a Pbt arbitrary" unless blk

      @entries[SorbetAdapter.coerce(type)] = blk
    end

    sig { params(type: T.untyped).returns(T.untyped) }
    def fetch(type)
      blk = @entries[type]
      return nil unless blk

      built = blk.call
      return built if Registry.arbitrary?(built)

      raise Error, "register(#{type}) block must return a Pbt arbitrary, got #{built.class}"
    end
  end
end
