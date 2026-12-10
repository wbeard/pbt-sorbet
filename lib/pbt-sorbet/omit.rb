# typed: strict
# frozen_string_literal: true

module PbtSorbet
  # Omit-first encoding for optional values (struct props with defaults/nilable, optional kwargs): index 0 omits
  # the key, so shrinking prefers the default. Shared by Compiler#struct and the signature reader.
  module Omit
    extend T::Sig

    SENTINEL = Object.new.freeze

    T::Sig::WithoutRuntime.sig { params(arb: T.untyped).returns(T.untyped) }
    def self.arbitrary(arb)
      Pbt.tuple(Pbt.integer(min: 0, max: 1), arb).map { |i, v| i.zero? ? SENTINEL : v }
    end

    T::Sig::WithoutRuntime.sig { params(hash: T::Hash[Symbol, T.untyped]).returns(T::Hash[Symbol, T.untyped]) }
    def self.strip(hash)
      hash.reject { |_, v| SENTINEL.equal?(v) }
    end
  end
end
