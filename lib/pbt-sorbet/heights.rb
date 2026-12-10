# typed: strict
# frozen_string_literal: true

module PbtSorbet
  # Fewest struct levels a value of a type needs: a struct adds one on top of its required props, a union takes its
  # cheapest branch, a tuple/shape its tallest member, and nil, collections (empty) and leaves need none. Infinity
  # means no finite value exists (every way out recurses through required props). All heights start at infinity and
  # relax downward, so a cycle stays infinite until some branch outside it proves it can end.
  class Heights
    extend T::Sig

    INFINITY = Float::INFINITY

    T::Sig::WithoutRuntime.sig { params(scope: Scope).void }
    def initialize(scope)
      @scope = scope
      @memo = T.let({}.compare_by_identity, T::Hash[T.untyped, Float])
    end

    T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(Float) }
    def of(type)
      node = node_of(type)
      compute(node) unless @memo.key?(node)
      @memo.fetch(node)
    end

    T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(T::Boolean) }
    def finite?(type) = of(type).finite?

    private

    # Structs and classes are one node per class; every other type is its own node.
    T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(T.untyped) }
    def node_of(type)
      coerced = SorbetAdapter.coerce(type)
      kind = SorbetAdapter.kind(coerced)
      %i[struct class].include?(kind[0]) ? kind[1] : coerced
    end

    # [how children combine, child types]: :level (1 + tallest), :max, :min, :never (cannot be built: infinity).
    T::Sig::WithoutRuntime.sig { params(node: T.untyped).returns(T::Array[T.untyped]) }
    def shape(node)
      coerced = SorbetAdapter.coerce(node)
      return [:max, []] if @scope.override_for(coerced)

      case SorbetAdapter.kind(coerced)
      in [:struct, klass] then [:level, required_props(klass)]
      in [:class, klass] then class_shape(klass)
      in [:tuple, types] then [:max, types]
      in [:shape, types] then [:max, types.values]
      in [:union, branches] then [:min, branches]
      else [:max, []]
      end
    end

    T::Sig::WithoutRuntime.sig { params(klass: T.untyped).returns(T::Array[T.untyped]) }
    def class_shape(klass)
      SorbetAdapter.buildable?(klass) ? [:level, SorbetAdapter.required_init_types(klass)] : [:never, []]
    end

    # Props with a default or nilable can be omitted, so they never force recursion.
    T::Sig::WithoutRuntime.sig { params(klass: T.untyped).returns(T::Array[T.untyped]) }
    def required_props(klass)
      SorbetAdapter.props(klass).values.reject { |info| info[:optional] }.map { |info| info[:type] }
    end

    T::Sig::WithoutRuntime.sig { params(root: T.untyped).void }
    def compute(root) # rubocop:disable Metrics/AbcSize -- one relaxation loop
      shapes = collect(root)
      heights = T.let({}.compare_by_identity, T::Hash[T.untyped, Float])
      shapes.each_key { |n| heights[n] = INFINITY }
      loop do
        changed = T.let(false, T::Boolean)
        shapes.each do |node, (mode, children)|
          value = combine(mode, children.map { |c| lookup(node_of(c), heights) })
          next unless value < heights.fetch(node)

          heights[node] = value
          changed = true
        end
        break unless changed
      end
      @memo.merge!(heights)
    end

    T::Sig::WithoutRuntime.sig { params(node: T.untyped, heights: T::Hash[T.untyped, Float]).returns(Float) }
    def lookup(node, heights) = @memo.fetch(node) { heights.fetch(node) }

    T::Sig::WithoutRuntime.sig { params(mode: Symbol, values: T::Array[Float]).returns(Float) }
    def combine(mode, values)
      case mode
      when :level then 1.0 + (values.max || 0.0)
      when :min then values.min || 0.0
      when :never then INFINITY
      else values.max || 0.0
      end
    end

    # Every node reachable through struct props, class params, tuples, shapes and unions (collections end the walk).
    T::Sig::WithoutRuntime.sig { params(root: T.untyped).returns(T::Hash[T.untyped, T.untyped]) }
    def collect(root) # rubocop:disable Metrics/AbcSize -- one worklist walk
      shapes = T.let({}.compare_by_identity, T::Hash[T.untyped, T.untyped])
      todo = [root]
      until todo.empty?
        node = todo.pop
        next if shapes.key?(node) || @memo.key?(node)

        shapes[node] = shape(node)
        todo.concat(shapes.fetch(node).last.map { |c| node_of(c) })
      end
      shapes
    end
  end
end
