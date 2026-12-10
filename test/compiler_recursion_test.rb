# frozen_string_literal: true

require "test_helper"
require "timeout"
require "support/recursive_fixtures"
require "support/shrink_bench"

class CompilerRecursionTest < Minitest::Test # rubocop:disable Metrics/ClassLength
  cover "PbtSorbet::Compiler*"

  include ShrinkBench::Assertions

  Testing = PbtSorbet::Testing

  def teardown = PbtSorbet.reset!

  # Counts Node.new calls while enabled (generation builds nodes in `map`).
  module NodeCounter
    class << self
      attr_accessor :count, :on
    end

    def new(...)
      NodeCounter.count += 1 if NodeCounter.on
      super
    end
  end
  Node.singleton_class.prepend(NodeCounter)

  # Root struct is level 1.
  def nesting(value)
    case value
    when T::Struct then 1 + value.class.props.keys.map { |k| nesting(value.public_send(k)) }.max
    when Array, Set then value.map { nesting(_1) }.max || 0
    when Hash then (value.keys + value.values).map { nesting(_1) }.max || 0
    else 0
    end
  end

  def nodes(node) = node.nil? ? 0 : 1 + nodes(node.left) + nodes(node.right)

  def draws(type, count: 100)
    arb = PbtSorbet.from(type)
    (1..count).map { |seed| arb.generate(Random.new(seed)) }
  end

  def test_generated_recursive_structs_have_depth_at_most_max_depth
    arb = Pbt.tuple(Testing.recursive_struct(max_fields: 3), Pbt.integer(min: 1, max: 5)).bind do |klass, max_depth|
      config = PbtSorbet::Config.new
      config.max_depth = max_depth
      config.array_max = 2
      compiler = PbtSorbet::Compiler.new(config: config, scope: PbtSorbet::Scope.new)
      Pbt.tuple(Pbt.constant(max_depth), Timeout.timeout(5) { compiler.compile(klass) })
    end
    Pbt.assert(**Testing.run_options) do
      Pbt.property(arb) do |max_depth, value|
        raise "nesting #{nesting(value)} > #{max_depth}" if nesting(value) > max_depth
      end
    end
  end

  def test_untyped_error_path_equals_insertion_path
    Pbt.assert(**Testing.run_options) do
      Pbt.property(Testing.with_untyped(Testing.sorbet_type(max_depth: 3))) do |type, path|
        error = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.from(type) }
        raise "path #{error.path.inspect} != #{path.inspect} for #{type}" unless error.path == path
      end
    end
  end

  def test_untyped_error_paths
    error = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.from(T::Hash[String, T.untyped]) }
    assert_includes error.message, "at path: values → T.untyped"
    error = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.from(T.nilable(T.untyped)) }
    assert_equal %i[branch], error.path
    assert_includes error.message, "branch → T.untyped"
  end

  def test_binary_tree_generation_is_bounded_at_max_depth_4 # rubocop:disable Naming/VariableNumber
    PbtSorbet.configure { |c| c.max_depth = 4 }
    arb = PbtSorbet.from(Node)
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    sizes = (1..100).map { |seed| nodes(arb.generate(Random.new(seed))) }
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
    assert_operator sizes.max, :<=, (2**4) - 1
    assert_operator elapsed, :<, 2.0
  end

  def test_binary_tree_materializes_only_chosen_branches
    arb = PbtSorbet.from(Node)
    (1..100).each do |seed|
      NodeCounter.count = 0
      NodeCounter.on = true
      tree = arb.generate(Random.new(seed))
      NodeCounter.on = false
      assert_operator NodeCounter.count, :<=, nodes(tree) * 2, "seed #{seed}"
    end
  ensure
    NodeCounter.on = false
  end

  def test_recursive_nilable_shrinks_to_nil_children
    expect_shrinks_to(Node.new(value: 0, left: nil, right: nil)) { ShrinkBench.property(Node, ->(_) { false }) }
  end

  def test_depth_zero_branch_is_constant_nil
    PbtSorbet.configure { |c| c.max_depth = 1 }
    assert(draws(Node).all? { |n| n.left.nil? && n.right.nil? })
  end

  def test_array_recursion_past_max_depth_is_empty_constant
    [Rose, SetNode, Tree].each do |type|
      PbtSorbet.configure { |c| c.max_depth = 3 }
      assert(draws(type).all? { |v| nesting(v) <= 3 }, type.name)
      PbtSorbet.configure { |c| c.max_depth = 1 }
      assert(draws(type).all? { |v| nesting(v) == 1 }, type.name)
      assert(draws(type).all? { |v| v.public_send(type.props.keys.first).empty? }, type.name) unless type == Node
    end
  end

  def test_recursive_without_terminating_branch_raises
    error = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(Bad) }
    assert error.message.start_with?("recursive type Bad has no terminating branch (nil or empty collection)")
    assert_includes error.message, "at path: next"
  end

  def test_mutual_recursion_terminates_and_is_bounded
    PbtSorbet.configure { |c| c.max_depth = 4 }
    values = draws(A)
    assert(values.all? { |v| nesting(v) <= 4 })
    assert(values.any? { |v| nesting(v) > 1 })
  end

  # Each recursive cycle has a terminating edge (nilable or collection) even though the way back is required.
  def test_mutual_recursion_through_required_edges_generates_bounded_values
    [NestA, NestB, MutOrder, MutItem, T::Array[NestA], T::Array[MutOrder]].each do |type|
      MAX_DEPTHS.each do |max|
        PbtSorbet.configure { |c| c.max_depth = max }
        values = draws(type)
        assert(values.all? { |v| nesting(v) <= max }, "#{type} max_depth #{max}")
        assert(values.all? { |v| T::Utils.coerce(type).recursively_valid?(v) }, "#{type} invalid value")
      end
      PbtSorbet.configure { |c| c.max_depth = 4 }
      assert(draws(type).any? { |v| nesting(v) >= 3 }, "#{type} never nests")
    end
  end

  MAX_DEPTHS = [2, 3, 4].freeze

  EDGE_WRAPPERS = {
    plain: ->(k) { k }, nilable: ->(k) { T.nilable(k) }, array: ->(k) { T::Array[k] },
    union: ->(k) { T.any(Integer, k) }
  }.freeze

  # 1-3 structs whose props point at each other (or themselves) through required, nilable, array and union edges.
  def struct_graph
    edge = Pbt.tuple(Pbt.integer(min: 0, max: 2), Pbt.constant_from(*EDGE_WRAPPERS.keys))
    Pbt.array(Pbt.array(edge, max: 3), min: 1, max: 3)
  end

  # Independent oracle: a struct can end iff every required (plain) edge reaches one that can (least fixpoint).
  def finishing(graph)
    done = Set.new
    nil while graph.each_index.any? do |i|
      next false if done.include?(i) || !graph[i].all? { |t, w| w != :plain || done.include?(t % graph.size) }

      done << i
    end
    done
  end

  def reachable(graph)
    seen = Set[0]
    todo = [0]
    todo.concat(graph[todo.pop].map { |t, _| t % graph.size }.select { seen.add?(_1) }) until todo.empty?
    seen
  end

  def build_graph(graph)
    # sorbet-runtime compares types by name, so anonymous classes (name nil) would all be equal.
    classes = graph.each_index.map do |i|
      T.unsafe(Class.new(T::Struct)).tap { |k| k.define_singleton_method(:name) { "Graph#{k.object_id}x#{i}" } }
    end
    graph.each_with_index do |edges, i|
      classes[i].const :leaf, Integer
      edges.each_with_index do |(t, w), j|
        classes[i].const :"f#{j}", EDGE_WRAPPERS.fetch(w).call(classes[t % graph.size])
      end
    end
    classes
  end

  def test_random_struct_graphs_raise_only_without_a_terminator_and_are_otherwise_bounded
    arb = Pbt.tuple(struct_graph, Pbt.integer(min: 3, max: 5))
    Pbt.assert(**Testing.run_options) do
      Pbt.property(arb) do |graph, max|
        PbtSorbet.configure { |c| c.max_depth = max }
        PbtSorbet.configure { |c| c.array_max = 2 }
        root = build_graph(graph).first
        if reachable(graph).subset?(finishing(graph))
          check_bounded(root, max + graph.size - 1)
        else
          raise "expected UnsupportedTypeError" unless raises_unsupported?(root)
        end
      end
    end
  end

  # Non-recursive structs attached past max_depth keep their own levels (at most one per other struct).
  def check_bounded(root, limit)
    arb = PbtSorbet.from(root)
    (1..5).each do |seed|
      v = arb.generate(Random.new(seed))
      raise "nesting #{nesting(v)} > #{limit}" if nesting(v) > limit
      raise "invalid #{v.inspect}" unless T::Utils.coerce(root).recursively_valid?(v)
    end
  end

  def raises_unsupported?(root)
    PbtSorbet.from(root)
    false
  rescue PbtSorbet::UnsupportedTypeError
    true
  end

  def test_required_cycle_through_a_tuple_has_no_terminator
    error = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(TupBad) }
    assert error.message.start_with?("recursive type TupBad has no terminating branch"), error.message
  end

  def test_no_terminator_error_names_the_fix
    error = assert_raises(PbtSorbet::UnsupportedTypeError) { PbtSorbet.from(Bad) }
    assert_includes error.message, "fix: make a branch T.nilable or a collection, or give Bad a generator with " \
                                   "`PbtSorbet.register(Bad)` or `types: { Bad => <arbitrary> }`"
  end

  def test_untyped_behind_recursion_raises_at_build_with_path
    error = assert_raises(PbtSorbet::UntypedError) { PbtSorbet.from(A2) }
    assert_equal %i[b branch x], error.path
  end

  def test_nonrecursive_wide_nilable_union_shrinks_to_nil
    type = T.nilable(T.any(Integer, String, Float, Symbol, Color))
    expect_shrinks_to(nil) { ShrinkBench.property(type, ->(_) { false }) }
  end
end
