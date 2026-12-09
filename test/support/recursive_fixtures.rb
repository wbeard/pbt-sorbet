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
