# frozen_string_literal: true

require_relative "fixtures"

class Bad < T::Struct
  const :next, Bad
end

class B < T::Struct; end

class A < T::Struct
  const :b, T.nilable(B)
end

class B < T::Struct
  const :a, T.nilable(A)
end

class Tree < T::Struct
  const :children, T::Hash[Symbol, Tree]
end

class SetNode < T::Struct
  const :kids, T::Set[SetNode]
end

class B2 < T::Struct; end

class A2 < T::Struct
  const :b, T.nilable(B2)
end

class B2 < T::Struct
  const :a, T.nilable(A2)
  const :x, T.untyped # rubocop:disable Sorbet/ForbidUntypedStructProps
end

# Mutual recursion that terminates, entered from either side.
class NestB < T::Struct; end

class NestA < T::Struct
  const :b, T.nilable(NestB)
end

class NestB < T::Struct
  const :a, NestA
end

class MutItem < T::Struct; end

class MutOrder < T::Struct
  const :items, T::Array[MutItem]
end

class MutItem < T::Struct
  const :order, MutOrder
end

# Required self-recursion through a tuple: no value exists.
class TupBad < T::Struct
  const :x, [Integer, TupBad]
end

# Non-terminating pair reached through a union whose other branch is fine.
class NoTermB < T::Struct; end

class NoTermA < T::Struct
  const :x, T.any(NoTermA, NoTermB)
end

class NoTermB < T::Struct
  const :y, NoTermA
end
