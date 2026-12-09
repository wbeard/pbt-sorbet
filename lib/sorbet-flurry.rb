# typed: strict
# frozen_string_literal: true

require "sorbet-runtime"
require "pbt"
require_relative "sorbet-flurry/version"
require_relative "sorbet-flurry/errors"
require_relative "sorbet-flurry/config"
require_relative "sorbet-flurry/sorbet_adapter"
require_relative "sorbet-flurry/omit"
require_relative "sorbet-flurry/scope"
require_relative "sorbet-flurry/compiler"
require_relative "sorbet-flurry/args"
require_relative "sorbet-flurry/sig_reader"

module Flurry
  extend T::Sig

  @config = T.let(Config.new, Config)

  sig { returns(Config) }
  def self.config = @config

  sig { params(blk: T.nilable(T.proc.params(config: Config).void)).void }
  def self.configure(&blk)
    raise ArgumentError, "Flurry.configure needs a block" unless blk

    yield(@config)
  end

  sig { void }
  def self.reset!
    @config = Config.new
  end

  # Config is snapshotted here, so later `configure` calls never change an arbitrary already built.
  sig { params(type: T.untyped, types: T::Hash[T.untyped, T.untyped]).returns(T.untyped) }
  def self.from(type, types: {})
    snapshot = @config.dup.freeze
    label = SorbetAdapter.coerce(type).name
    Compiler.new(config: snapshot, scope: Scope.new(types: types), label: label).compile(type)
  end

  # Arbitrary of Flurry::Args for a method, read from its sig. `overrides` replace a parameter's arbitrary.
  sig { params(method: T.untyped, overrides: T.untyped).returns(T.untyped) }
  def self.args(method, **overrides)
    compiler = Compiler.new(config: @config.dup.freeze, scope: Scope.new)
    SigReader.new(compiler).arbitrary(method, overrides)
  end

  # True when `value` satisfies the method's sig return type, checked recursively; any value is fine for `void`.
  sig { params(meth: T.untyped, value: T.untyped).returns(T::Boolean) }
  def self.valid_return?(meth, value)
    sig = SorbetAdapter.signature(meth)
    raise NoSigError, "no sig for #{SigReader.label(meth)}" unless sig

    SorbetAdapter.void?(sig.return_type) || SorbetAdapter.recursively_valid?(sig.return_type, value)
  end
end
