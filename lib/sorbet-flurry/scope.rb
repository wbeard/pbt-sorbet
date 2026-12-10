# typed: strict
# frozen_string_literal: true

module Flurry
  # Overrides in force: scoped `types:` (registry arrives in a later task).
  class Scope
    extend T::Sig

    sig { params(types: T::Hash[T.untyped, T.untyped], registry: T.untyped).void }
    def initialize(types: {}, registry: nil)
      @types = types
      @registry = registry
    end

    sig { params(_type: T.untyped).returns(T.untyped) }
    def override_for(_type)
      nil # stub until Task 20
    end
  end
end
