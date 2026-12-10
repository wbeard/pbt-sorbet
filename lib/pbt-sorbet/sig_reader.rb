# typed: strict
# frozen_string_literal: true

module PbtSorbet
  # Method -> arbitrary of PbtSorbet::Args, read from the method's sig.
  class SigReader # rubocop:disable Metrics/ClassLength -- one reader for every parameter kind
    extend T::Sig

    POSITIONAL = %i[req opt rest].freeze

    T::Sig::WithoutRuntime.sig { params(method: T.untyped).returns(String) }
    def self.label(method)
      owner = method.owner
      owner.singleton_class? ? "#{owner.attached_object}.#{method.name}" : "#{owner}##{method.name}"
    end

    # `path` and `depth` place the sig's parameters inside an enclosing type (a class built from its `initialize`).
    T::Sig::WithoutRuntime.sig do
      params(compiler: Compiler, path: T::Array[T.any(Symbol, String)], depth: Integer, overridable: T::Boolean).void
    end
    def initialize(compiler, path: [], depth: 0, overridable: true)
      @compiler = compiler
      @overridable = overridable
      @path = path
      @depth = depth
    end

    # `overrides` replace a parameter's arbitrary (for `*rest` / `**kwrest`, the whole array / hash). An unbound
    # method also gets a receiver: an instance of its owner, built by the compiler (user classes via `initialize`).
    T::Sig::WithoutRuntime.sig { params(method: T.untyped, overrides: T::Hash[Symbol, T.untyped]).returns(T.untyped) }
    def arbitrary(method, overrides)
      args = arguments(method, overrides)
      return args unless method.is_a?(UnboundMethod)

      Pbt.tuple(@compiler.compile(method.owner, path: [:receiver]), args).map { |r, a| a.with(receiver: r) }
    end

    # Arguments only (receiver nil); the compiler uses this to construct a class from its `initialize` sig.
    T::Sig::WithoutRuntime.sig { params(method: T.untyped, overrides: T::Hash[Symbol, T.untyped]).returns(T.untyped) }
    def arguments(method, overrides) # rubocop:disable Metrics/AbcSize -- one pass over the sig's parameter kinds
      sig = SorbetAdapter.signature(method)
      raise NoSigError, "no sig for #{label(method)}" unless sig

      check_overrides(method, sig, overrides)
      check_block(method, sig)
      slots = sig.parameters.select { |kind, _| POSITIONAL.include?(kind) } # rubocop:disable Style/HashSlice -- pairs, not a hash
      kinds = slots.map(&:first)
      positional = tuple(slots.map { |kind, name| slot(method, sig, kind, name, overrides) })
      keywords = Pbt.fixed_hash(keywords_of(method, sig, overrides))
      kwrest = rest_arbitrary(method, sig, :keyrest, overrides)
      Pbt.fixed_hash({ positional: positional, keywords: keywords, kwrest: kwrest }).map do |h|
        build(kinds, h.fetch(:positional), h.fetch(:keywords), h.fetch(:kwrest), sig.kwarg_types.keys)
      end
    end

    private

    T::Sig::WithoutRuntime.sig { params(method: T.untyped, sig: T.untyped, overrides: T::Hash[Symbol, T.untyped]).void }
    def check_overrides(method, sig, overrides)
      names = sig.parameters.filter_map { |kind, name| name unless kind == :block }
      overrides.each do |name, arb|
        unless names.include?(name)
          raise Error, "no parameter :#{name} on #{label(method)} (parameters: #{names.join(", ")})"
        end
        next if Registry.arbitrary?(arb)

        raise Error, "override for parameter :#{name} must be a Pbt arbitrary, got #{arb.class}"
      end
    end

    # A non-nilable block makes every generated call fail, so it is rejected at build; a nilable one gets no block.
    T::Sig::WithoutRuntime.sig { params(method: T.untyped, sig: T.untyped).void }
    def check_block(method, sig)
      return unless SorbetAdapter.required_block?(sig)

      name = sig.parameters.find { |k, _| k == :block }&.last
      raise UnsupportedTypeError.new(
        "can't generate block parameter :#{name} of #{label(method)} (T.proc is not supported)\n  " \
        "at path: #{[*@path, name].join(" → ")}\n  fix: declare it T.nilable(T.proc...) so no block is passed",
        path: [*@path, name]
      )
    end

    T::Sig::WithoutRuntime.sig { params(arbs: T::Array[T.untyped]).returns(T.untyped) }
    def tuple(arbs) = Pbt.tuple(*T.unsafe(arbs))

    T::Sig::WithoutRuntime.sig do
      params(method: T.untyped, sig: T.untyped, kind: Symbol, name: Symbol,
             overrides: T::Hash[Symbol, T.untyped]).returns(T.untyped)
    end
    def slot(method, sig, kind, name, overrides)
      return rest_arbitrary(method, sig, :rest, overrides) if kind == :rest

      type = sig.arg_types.to_h.fetch(name)
      return optional(method, name, type, overrides) if kind == :opt

      param_arbitrary(method, name, type, overrides)
    end

    T::Sig::WithoutRuntime.sig do
      params(method: T.untyped, sig: T.untyped,
             overrides: T::Hash[Symbol, T.untyped]).returns(T::Hash[Symbol, T.untyped])
    end
    def keywords_of(method, sig, overrides)
      sig.kwarg_types.to_h do |name, type|
        required = sig.req_kwarg_names.include?(name)
        [name, required ? param_arbitrary(method, name, type, overrides) : optional(method, name, type, overrides)]
      end
    end

    # An optional param whose type would recurse past max_depth is omitted, so the recursion ends.
    T::Sig::WithoutRuntime.sig do
      params(method: T.untyped, name: Symbol, type: T.untyped, overrides: T::Hash[Symbol, T.untyped]).returns(T.untyped)
    end
    def optional(method, name, type, overrides)
      return Pbt.constant(Omit::SENTINEL) if !overrides.key?(name) && @compiler.exhausted?(type, @depth)

      Omit.arbitrary(param_arbitrary(method, name, type, overrides))
    end

    # `*rest: X` means every element is an X, `**kwrest: X` every value; no `**kwrest` gives an empty hash.
    T::Sig::WithoutRuntime.sig do
      params(method: T.untyped, sig: T.untyped, kind: Symbol, overrides: T::Hash[Symbol, T.untyped]).returns(T.untyped)
    end
    def rest_arbitrary(method, sig, kind, overrides)
      name = sig.parameters.find { |k, _| k == kind }&.last
      return Pbt.constant({}) unless name

      type = kind == :rest ? T::Array[sig.rest_type] : T::Hash[Symbol, sig.keyrest_type]
      param_arbitrary(method, name, type, overrides)
    end

    T::Sig::WithoutRuntime.sig do
      params(method: T.untyped, name: Symbol, type: T.untyped, overrides: T::Hash[Symbol, T.untyped]).returns(T.untyped)
    end
    def param_arbitrary(method, name, type, overrides)
      overrides.fetch(name) { @compiler.compile(type, path: [*@path, name], depth: @depth) }
    rescue UntypedError => e
      raise UntypedError.new(e.path, label: "#{label(method)}(#{name})", param: (name if @overridable),
                                     register: (e.register || method.owner unless @overridable))
    end

    # Ruby fills optional positionals left to right, so the first omitted one drops every later optional and the
    # splat (which would otherwise land in the omitted slot).
    T::Sig::WithoutRuntime.sig do
      params(kinds: T::Array[Symbol], values: T::Array[T.untyped], keywords: T::Hash[Symbol, T.untyped],
             kwrest: T::Hash[Symbol, T.untyped], named: T::Array[Symbol]).returns(Args)
    end
    def build(kinds, values, keywords, kwrest, named)
      omitted = T.let(false, T::Boolean)
      positional = kinds.zip(values).flat_map do |kind, value|
        omitted ||= Omit::SENTINEL.equal?(value)
        next [] if omitted

        kind == :rest ? value : [value]
      end
      extra = T.unsafe(kwrest).except(*named)
      Args.new(receiver: nil, positional: positional, keywords: Omit.strip(keywords).merge(extra))
    end

    T::Sig::WithoutRuntime.sig { params(method: T.untyped).returns(String) }
    def label(method) = self.class.label(method)
  end
end
