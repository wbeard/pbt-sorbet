# typed: strict
# frozen_string_literal: true

module PbtSorbet
  # Overrides in force, in precedence order: scoped `types:`, then the registry, else nil (infer).
  class Scope
    extend T::Sig

    sig { params(types: T::Hash[T.untyped, T.untyped], registry: T.nilable(Registry)).void }
    def initialize(types: {}, registry: nil)
      @types = T.let(types.to_h do |type, arb|
        [SorbetAdapter.coerce(type), checked(type, arb)]
      end, T::Hash[T.untyped, T.untyped])
      @registry = registry
      @built = T.let({}, T::Hash[T.untyped, T.untyped])
    end

    # Overrides are used as given, never inspected beyond being arbitraries. Registry blocks run once per Scope.
    sig { params(type: T.untyped).returns(T.untyped) }
    def override_for(type)
      @types.fetch(type) { @built.fetch(type) { @built[type] = @registry&.fetch(type) } }
    end

    private

    sig { params(type: T.untyped, arb: T.untyped).returns(T.untyped) }
    def checked(type, arb)
      return arb if Registry.arbitrary?(arb)

      raise Error, "types: override for #{type} must be a Pbt arbitrary, got #{arb.class}"
    end
  end
end
