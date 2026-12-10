# typed: strict
# frozen_string_literal: true

module PbtSorbet
  class Compiler # rubocop:disable Metrics/ClassLength -- recursion handling lives beside the arms it guards
    extend T::Sig

    PATH = T.type_alias { T::Array[T.any(Symbol, String)] }

    CONSTANTS = T.let({ NilClass => nil, TrueClass => true, FalseClass => false }.freeze, T::Hash[T.untyped, T.untyped])

    T::Sig::WithoutRuntime.sig { params(config: Config, scope: Scope, label: T.nilable(String)).void }
    def initialize(config:, scope:, label: nil)
      @config = config
      @scope = scope
      @label = label
      @in_progress = T.let([], T::Array[T.untyped])
      @memo = T.let({}, T::Hash[T.untyped, T.untyped])
      @pending = T.let([], T::Array[T.untyped])
      @heights = T.let(Heights.new(scope), Heights)
    end

    # `escaped`: the caller is a lazy thunk, so reaching a struct already being compiled is the recursion itself.
    T::Sig::WithoutRuntime.sig do
      params(type: T.untyped, path: T::Array[T.any(Symbol, String)], depth: Integer, escaped: T::Boolean)
        .returns(T.untyped)
    end
    def compile(type, path: [], depth: 0, escaped: false) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
      type = SorbetAdapter.coerce(type)
      override = @scope.override_for(type)
      return override if override

      kind = SorbetAdapter.kind(type)
      case kind
      in [:simple, klass] then simple(klass, type, path)
      in [:boolean] then Pbt.boolean
      in [:array | :hash | :set | :tuple | :shape, *] then collection(kind, path, depth)
      in [:enum, klass] then Pbt.constant_from(*klass.values)
      in [:struct, klass] then struct(klass, path, depth, escaped)
      in [:class, klass] then abstract_class(klass, path) || user_class(klass, path, depth, escaped)
      in [:union, branches] then union(branches, path: path, depth: depth)
      in [:untyped] then raise UntypedError.new(path, label: @label || type.name)
      else raise UnsupportedTypeError.new("can't compile #{type.name}", path: path)
      end
    end

    # True when the type's tree mentions a struct currently being compiled.
    T::Sig::WithoutRuntime.sig { params(type: T.untyped, seen: T::Set[T.untyped]).returns(T::Boolean) }
    def recursive?(type, seen = Set.new)
      kind = SorbetAdapter.kind(SorbetAdapter.coerce(type))
      return true if %i[struct class].include?(kind[0]) && @in_progress.include?(kind[1])

      parts(kind, seen).any? { |t| recursive?(t, seen) }
    end

    # A recursive element past max_depth: a collection empties, a defaulted prop or optional param is omitted.
    T::Sig::WithoutRuntime.sig { params(elem: T.untyped, depth: Integer).returns(T::Boolean) }
    def exhausted?(elem, depth) = recursive?(elem) && too_deep?(elem, depth)

    private

    T::Sig::WithoutRuntime.sig { params(kind: T::Array[T.untyped], path: PATH, depth: Integer).returns(T.untyped) }
    def collection(kind, path, depth)
      case kind
      in [:array | :set, elem] then sequence(kind.first == :set, elem, path, depth)
      in [:hash, keys, values] then dictionary(keys, values, path, depth)
      in [:tuple, types]
        Pbt.tuple(*T.unsafe(types.each_with_index.map { |t, i| item(t, [*path, i], depth) }))
      in [:shape, types]
        Pbt.fixed_hash(types.to_h { |k, t| [k, item(t, [*path, k], depth)] })
      end
    end

    T::Sig::WithoutRuntime.sig do
      params(keys: T.untyped, values: T.untyped, path: PATH, depth: Integer).returns(T.untyped)
    end
    def dictionary(keys, values, path, depth)
      return Pbt.constant({}) if exhausted?(values, depth) || exhausted?(keys, depth)

      Pbt.hash(item(keys, [*path, :keys], depth), item(values, [*path, :values], depth),
               max: @config.array_max)
    end

    T::Sig::WithoutRuntime.sig do
      params(set: T::Boolean, elem: T.untyped, path: PATH, depth: Integer).returns(T.untyped)
    end
    def sequence(set, elem, path, depth)
      return Pbt.constant(set ? Set.new : []) if exhausted?(elem, depth)

      arr = Pbt.array(item(elem, [*path, :element], depth), max: @config.array_max)
      set ? arr.map(&:to_set) : arr
    end

    # Child types to search for recursion; a struct's props only once.
    T::Sig::WithoutRuntime.sig { params(kind: T::Array[T.untyped], seen: T::Set[T.untyped]).returns(T::Array[T.untyped]) }
    def parts(kind, seen) # rubocop:disable Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity -- flat dispatch
      case kind
      in [:struct, klass] then seen.add?(klass) ? SorbetAdapter.props(klass).values.map { |i| i[:type] } : []
      in [:class, klass] then seen.add?(klass) ? SorbetAdapter.init_types(klass) : []
      in [:array | :set, elem] then [elem]
      in [:hash, keys, values] then [keys, values]
      in [:tuple, types] then types
      in [:shape, types] then types.values
      in [:union, branches] then branches
      else []
      end
    end

    # Expanding `type` at `depth` would nest past max_depth (its required props count). An unfinished type is never
    # too deep here: it must be compiled so its missing terminator is reported.
    T::Sig::WithoutRuntime.sig { params(type: T.untyped, depth: Integer).returns(T::Boolean) }
    def too_deep?(type, depth)
      height = @heights.of(type)
      height.finite? && depth + [height, 1].max > @config.max_depth
    end

    # Recursive elements compile on first use (at generation), so building never recurses forever.
    T::Sig::WithoutRuntime.sig { params(elem: T.untyped, path: PATH, depth: Integer).returns(T.untyped) }
    def item(elem, path, depth)
      return compile(elem, path: path, depth: depth) unless recursive?(elem)

      thunk = lazily(elem, path, depth)
      Pbt.constant(nil).bind { thunk.call }
    end

    # Thunk compiling `type` on demand under the struct stack as it is now, memoized per type, depth and stack.
    # Also queued so every thunk is expanded once at build, surfacing untyped/unsupported types from PbtSorbet.from.
    T::Sig::WithoutRuntime.sig { params(type: T.untyped, path: PATH, depth: Integer).returns(T.proc.returns(T.untyped)) }
    def lazily(type, path, depth)
      stack = @in_progress.dup
      key = [type, depth, stack]
      thunk = lambda do
        @memo.fetch(key) do
          saved = @in_progress
          @in_progress = stack.dup
          begin
            @memo[key] = compile(type, path: path, depth: depth, escaped: true)
          ensure
            @in_progress = saved
          end
        end
      end
      @pending << thunk # expanded once when the outermost struct finishes (shallowest error path first)
      thunk
    end

    # "\n  at path: ..." for a non-empty path; top-level errors have none to show.
    T::Sig::WithoutRuntime.sig { params(path: PATH).returns(String) }
    def at_path(path) = path.empty? ? "" : "\n  at path: #{path.join(" → ")}"

    T::Sig::WithoutRuntime.sig { params(klass: T.untyped, path: PATH).returns(T.noreturn) }
    def no_terminator(klass, path)
      name = klass.name || klass.inspect
      raise UnsupportedTypeError.new(
        "recursive type #{name} has no terminating branch (nil or empty collection)#{at_path(path)}\n  " \
        "fix: make a branch T.nilable or a collection, or give #{name} a generator with " \
        "`PbtSorbet.register(#{name})` or `types: { #{name} => <arbitrary> }`", path: path
      )
    end

    T::Sig::WithoutRuntime.sig { params(klass: T.untyped, path: PATH).returns(T.untyped) }
    def abstract_class(klass, path)
      return unless SorbetAdapter.abstract?(klass)

      raise UnsupportedTypeError.new(
        "can't generate abstract class #{klass.name || klass.inspect}#{at_path(path)}\n  " \
        "fix: register a generator with `PbtSorbet.register(#{klass.name || klass.inspect})` or pass `types:`",
        path: path
      )
    end

    # A required edge back to a struct being compiled: it ends only if the struct can, and is built on demand.
    T::Sig::WithoutRuntime.sig { params(klass: T.untyped, path: PATH, depth: Integer).returns(T.untyped) }
    def re_entered(klass, path, depth)
      no_terminator(klass, path) unless @heights.finite?(klass)

      item(klass, path, depth)
    end

    T::Sig::WithoutRuntime.sig { params(klass: T.untyped, path: PATH, depth: Integer, escaped: T::Boolean).returns(T.untyped) }
    def struct(klass, path, depth, escaped)
      return re_entered(klass, path, depth) if !escaped && @in_progress.include?(klass)

      props = constructing(klass, path) { struct_props(klass, path, depth) }
      Pbt.fixed_hash(props).map { |h| klass.new(**Omit.strip(h)) }
    end

    # A non-struct class is built from its `initialize` sig (read by SigReader), or `new` when it takes nothing.
    T::Sig::WithoutRuntime.sig { params(klass: T.untyped, path: PATH, depth: Integer, escaped: T::Boolean).returns(T.untyped) }
    def user_class(klass, path, depth, escaped) # rubocop:disable Metrics/AbcSize -- one arm per initialize shape
      return re_entered(klass, path, depth) if !escaped && @in_progress.include?(klass)

      init = klass.instance_method(:initialize)
      args = constructing(klass, path) do
        if SorbetAdapter.signature(init)
          SigReader.new(self, path: path, depth: depth + 1, overridable: false).arguments(init, {})
        elsif init.arity.zero?
          Pbt.constant(Args.new(receiver: nil, positional: [], keywords: {}))
        else
          no_initialize_sig(klass, path)
        end
      end
      args.map { |a| klass.new(*a.positional, **a.keywords) }
    end

    T::Sig::WithoutRuntime.sig { params(klass: T.untyped, path: PATH).returns(T.noreturn) }
    def no_initialize_sig(klass, path)
      raise UnsupportedTypeError.new(
        "no sig for #{klass}#initialize; register a generator with PbtSorbet.register(#{klass})#{at_path(path)}",
        path: path
      )
    end

    # Tracks `klass` as being compiled while the block builds its parts; the outermost one then expands the thunks.
    T::Sig::WithoutRuntime.sig do
      params(klass: T.untyped, path: PATH, blk: T.proc.returns(T.untyped)).returns(T.untyped)
    end
    def constructing(klass, path, &blk)
      no_terminator(klass, path) if @in_progress.include?(klass) && !@heights.finite?(klass)

      @in_progress.push(klass)
      begin
        built = blk.call # rubocop:disable Performance/RedundantBlockCall -- the sig names the block
      ensure
        @in_progress.pop
      end
      @pending.shift.call while @in_progress.empty? && !@pending.empty?
      built
    end

    T::Sig::WithoutRuntime.sig { params(klass: T.untyped, path: PATH, depth: Integer).returns(T.untyped) }
    def struct_props(klass, path, depth)
      SorbetAdapter.props(klass).to_h do |name, info|
        defaulted = info[:optional] && !info[:default].nil?
        # A recursing default is omitted once it would nest past max_depth.
        next [name, Pbt.constant(Omit::SENTINEL)] if defaulted && exhausted?(info[:type], depth + 1)

        arb = compile(info[:type], path: [*path, name], depth: depth + 1)
        # Nilable props without a default already shrink to nil via `union`; omitting is only needed for defaults.
        [name, defaulted ? Omit.arbitrary(arb) : arb]
      end
    end

    # Nil branch first, index drawn as a shrinkable integer so shrinking prefers nil. Up to four plain branches use
    # an index tuple; wider or recursive unions draw the index first and build only the chosen branch (`bind`).
    # Recursing branches that would nest past max_depth are dropped; if none remain, the cheapest branches stay.
    T::Sig::WithoutRuntime.sig { params(branches: T::Array[T.untyped], path: PATH, depth: Integer).returns(T.untyped) }
    def union(branches, path:, depth:)
      ordered = branches.sort_by.with_index { |b, i| [SorbetAdapter.nil_type?(b) ? 0 : 1, i] }
      lazy, ordered = without_recursing(ordered, path, depth)
      thunks = ordered.map do |b|
        next lazily(b, [*path, :branch], depth) if lazy.include?(b)

        arb = compile(b, path: [*path, :branch], depth: depth)
        -> { arb }
      end
      choose(thunks, !lazy.empty?)
    end

    # [recursing branches still to build lazily, branches]; past max_depth the recursing ones are dropped.
    T::Sig::WithoutRuntime.sig do
      params(ordered: T::Array[T.untyped], path: PATH, depth: Integer).returns(T::Array[T.untyped])
    end
    def without_recursing(ordered, path, depth)
      lazy = ordered.select { |b| recursive?(b) }
      deep, lazy = lazy.partition { |b| too_deep?(b, depth) }
      return [lazy, ordered] if deep.empty?

      rest = ordered - deep
      return [lazy, rest] unless rest.empty?

      cheapest(ordered, path)
    end

    # Every branch is too deep: the finite ones of least height, which end the recursion.
    T::Sig::WithoutRuntime.sig { params(branches: T::Array[T.untyped], path: PATH).returns(T::Array[T.untyped]) }
    def cheapest(branches, path)
      least = branches.map { |b| @heights.of(b) }.min
      no_terminator(@in_progress.last, path) unless least&.finite?

      [[], branches.select { |b| @heights.of(b) == least }]
    end

    T::Sig::WithoutRuntime.sig { params(thunks: T::Array[T.untyped], lazy: T::Boolean).returns(T.untyped) }
    def choose(thunks, lazy) # rubocop:disable Metrics/AbcSize
      return thunks.first.call if thunks.one? && !lazy

      index = Pbt.integer(min: 0, max: thunks.size - 1)
      return index.bind { |i| thunks.fetch(i).call } if thunks.size > 4 || lazy

      Pbt.tuple(*T.unsafe([index] + thunks.map(&:call))).map { |i, *vs| vs[i] }
    end

    # Classes are compared with `==`, never pattern-matched (`Integer === Integer` is false).
    T::Sig::WithoutRuntime.sig do
      params(klass: T.untyped, type: T.untyped, path: T::Array[T.any(Symbol, String)]).returns(T.untyped)
    end
    def simple(klass, type, path)
      return Pbt.constant(CONSTANTS.fetch(klass)) if CONSTANTS.key?(klass)

      if klass == Integer then Pbt.integer
      elsif klass == String then Pbt.string(max: @config.string_max)
      elsif klass == Float then Pbt.float
      elsif klass == Symbol then Pbt.symbol
      else raise UnsupportedTypeError.new("can't compile #{type.name}", path: path)
      end
    end
  end
end
