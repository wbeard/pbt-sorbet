# typed: false
# frozen_string_literal: true

module PbtSorbet
  module Testing
    # Generated methods with sigs, and the sig-conformance check for Args.
    module SignedMethod # rubocop:disable Metrics/ModuleLength -- generator, echo source and checker share one table of kinds
      extend T::Sig

      KINDS = %i[req opt keyreq key].freeze
      ORDER = %i[req opt rest keyreq key keyrest].freeze
      OPTIONAL = %i[opt key].freeze
      POSITIONAL = %i[req opt].freeze
      KEYWORD = %i[key keyreq].freeze
      SLOT_KINDS = %i[req opt rest].freeze

      # UnboundMethods `m` on throwaway classes. Params (`p0`, `p1`, ...) are required or optional positionals
      # (trailing), at most one `*rest`, required then optional keywords and at most one `**keyrest` (the last two
      # kinds are typed per element/value), typed from `types`. `m` echoes `[positional, keywords]` as
      # received: optional params default to a marker the echo drops (so the echo is exactly the call), or with
      # `defaults: true` to a generated value the echo returns. The class has `defaults` (name => default) and
      # `optional_keywords`.
      T::Sig::WithoutRuntime.sig do
        params(types: T.untyped, defaults: T::Boolean, max_params: Integer).returns(T.untyped)
      end
      def self.arbitrary(types, defaults:, max_params:) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
        param = Pbt.tuple(Pbt.constant_from(*KINDS), types)
        # sorbet-runtime mistakes a trailing Hash positional for keywords when the sig has `**keyrest`, so rest
        # elements are non-Hash leaves and `**keyrest` is dropped when any positional is Hash-typed.
        rest_arb = Pbt.array(Pbt.constant_from(*T.unsafe(LEAVES)), min: 0, max: 1)
        keyrest_arb = Pbt.array(types, min: 0, max: 1)
        Pbt.tuple(Pbt.array(param, min: 0, max: max_params), rest_arb, keyrest_arb).bind do |drawn, rest, keyrest|
          drawn += rest.map { |t| [:rest, t] } + keyrest.map { |t| [:keyrest, t] }
          sorted = drawn.sort_by { |kind, _| ORDER.index(kind) }
          sorted = sorted.grep_v(->(param) { param.first == :keyrest }) if hash_positional?(sorted)
          params = name(sorted)
          values = params.map { |kind, _, type| default_for(kind, type, defaults) }
          tuple = values.empty? ? Pbt.constant([]) : Pbt.tuple(*T.unsafe(values))
          tuple.map { |vs| define(params, params.zip(vs).to_h { |(_, n, _), v| [n, v] }) }
        end
      end

      # Any positional can end up last (later optionals omitted), so one Hash-typed positional is enough.
      T::Sig::WithoutRuntime.sig { params(drawn: T::Array[T.untyped]).returns(T::Boolean) }
      def self.hash_positional?(drawn)
        drawn.any? { |kind, type| POSITIONAL.include?(kind) && hashy?(type) }
      end
      private_class_method :hash_positional?

      T::Sig::WithoutRuntime.sig { params(type: T.untyped).returns(T::Boolean) }
      def self.hashy?(type)
        case SorbetAdapter.kind(SorbetAdapter.coerce(type))
        in [:hash | :shape, *] then true
        in [:union, branches] then branches.any? { |b| hashy?(b) }
        else false
        end
      end
      private_class_method :hashy?

      T::Sig::WithoutRuntime.sig { params(drawn: T::Array[T.untyped]).returns(T::Array[T.untyped]) }
      def self.name(drawn) = drawn.each_with_index.map { |(kind, type), i| [kind, :"p#{i}", type] }
      private_class_method :name

      T::Sig::WithoutRuntime.sig { params(kind: Symbol, type: T.untyped, generated: T::Boolean).returns(T.untyped) }
      def self.default_for(kind, type, generated)
        return Pbt.constant(nil) unless OPTIONAL.include?(kind)

        generated ? PbtSorbet.from(type) : Pbt.constant(Omit::SENTINEL)
      end
      private_class_method :default_for

      T::Sig::WithoutRuntime.sig do
        params(params: T::Array[T.untyped], values: T::Hash[Symbol, T.untyped]).returns(UnboundMethod)
      end
      def self.define(params, values) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
        klass = T.unsafe(Class.new { extend T::Sig })
        types = params.to_h { |_, name, type| [name, type] }
        defaults = params.select { |kind, _, _| OPTIONAL.include?(kind) }.to_h { |_, n, _| [n, values.fetch(n)] }
        optional_keywords = params.filter_map { |kind, name, _| name if kind == :key }
        counts = [params.count { |kind, _, _| kind == :req }, params.count { |kind, _, _| kind == :opt }]
        optional_positionals = params.select { |kind, _, _| kind == :opt }.map { |_, n, _| values.fetch(n) }
        klass.define_singleton_method(:required_count) { counts.first }
        klass.define_singleton_method(:optional_count) { counts.last }
        klass.define_singleton_method(:optional_positionals) { optional_positionals }
        klass.define_singleton_method(:defaults) { defaults }
        klass.define_singleton_method(:optional_keywords) { optional_keywords }
        klass.sig { types.empty? ? returns(T.untyped) : params(**types).returns(T.untyped) }
        klass.class_eval(source(params), __FILE__, __LINE__)
        klass.instance_method(:m)
      end
      private_class_method :define

      T::Sig::WithoutRuntime.sig { params(params: T::Array[T.untyped]).returns(String) }
      def self.source(params) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
        pos = params.select { |kind, _, _| POSITIONAL.include?(kind) }.map { |_, name, _| name }
        kws = params.select { |kind, _, _| KEYWORD.include?(kind) }.map { |_, name, _| "#{name}: #{name}" }
        rest = params.find { |kind, _, _| kind == :rest }&.fetch(1)
        keyrest = params.find { |kind, _, _| kind == :keyrest }&.fetch(1)
        <<~RUBY
          def m(#{params.map { |kind, name, _| declaration(kind, name) }.join(", ")})
            drop = ->(h) { h.reject { |_, v| PbtSorbet::Omit::SENTINEL.equal?(v) } }
            [[#{pos.join(", ")}].reject { |v| PbtSorbet::Omit::SENTINEL.equal?(v) } + #{rest || "[]"},
             drop.({ #{kws.join(", ")} }).merge(#{keyrest || "{}"})]
          end
        RUBY
      end
      private_class_method :source

      T::Sig::WithoutRuntime.sig { params(kind: Symbol, name: Symbol).returns(String) }
      def self.declaration(kind, name)
        case kind
        when :req then name.to_s
        when :rest then "*#{name}"
        when :keyrest then "**#{name}"
        when :opt then "#{name} = self.class.defaults.fetch(:#{name})"
        when :key then "#{name}: self.class.defaults.fetch(:#{name})"
        else "#{name}:"
        end
      end
      private_class_method :declaration

      T::Sig::WithoutRuntime.sig { params(meth: T.untyped, args: T.untyped).returns(T::Boolean) }
      def self.args_match?(meth, args)
        sig = SorbetAdapter.signature(meth) or return false
        positional_match?(sig, args.positional) && keywords_match?(sig, args.keywords)
      end

      # Mirrors Ruby's binding: required params take one each, the optionals left to right, then the splat.
      T::Sig::WithoutRuntime.sig { params(sig: T.untyped, values: T::Array[T.untyped]).returns(T::Boolean) }
      def self.positional_match?(sig, values) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity -- mirrors Ruby's binding
        slots = sig.parameters.select { |kind, _| SLOT_KINDS.include?(kind) } # rubocop:disable Style/HashSlice -- pairs
        req = slots.count { |kind, _| kind == :req }
        opt = slots.count { |kind, _| kind == :opt }
        extra = values.size - req - opt
        return false if values.size < req || (extra.positive? && sig.rest_type.nil?)

        opts_left = [values.size - req, opt].min
        rest = values.dup
        slots.all? do |kind, name|
          next true if kind == :opt && (opts_left -= 1).negative?

          taken = kind == :rest ? rest.shift([extra, 0].max) : [rest.shift]
          type = kind == :rest ? sig.rest_type : sig.arg_types.to_h.fetch(name)
          taken.all? { |v| SorbetAdapter.recursively_valid?(type, v) }
        end
      end
      private_class_method :positional_match?

      T::Sig::WithoutRuntime.sig { params(sig: T.untyped, keywords: T::Hash[Symbol, T.untyped]).returns(T::Boolean) }
      def self.keywords_match?(sig, keywords)
        return false unless (sig.req_kwarg_names - keywords.keys).empty?

        keywords.all? do |name, value|
          type = sig.kwarg_types.fetch(name) { sig.keyrest_type }
          !type.nil? && SorbetAdapter.recursively_valid?(type, value)
        end
      end
      private_class_method :keywords_match?
    end
  end
end
