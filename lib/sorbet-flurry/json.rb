# typed: strict
# frozen_string_literal: true

module Flurry
  extend T::Sig

  # JSON-shaped values: nil, booleans, Integers, finite Floats, Strings, Arrays and String-keyed Hashes.
  # Kind index first (nil at 0) drawn with `bind`, so shrinking reaches nil; containers build lazily per level.
  sig { params(max_depth: T.nilable(Integer)).returns(T.untyped) }
  def self.json(max_depth: nil)
    json_value(@config.dup.freeze, max_depth || @config.max_depth)
  end

  sig { params(config: Config, depth: Integer).returns(T.untyped) }
  def self.json_value(config, depth)
    builders = json_leaves(config)
    builders += json_containers(config, depth) if depth.positive?
    Pbt.integer(min: 0, max: builders.size - 1).bind { |kind| builders.fetch(kind).call }
  end

  sig { params(config: Config).returns(T::Array[T.untyped]) }
  def self.json_leaves(config)
    [-> { Pbt.constant(nil) }, -> { Pbt.boolean }, -> { Pbt.integer }, -> { Pbt.float },
     -> { Pbt.string(max: config.string_max) }]
  end

  sig { params(config: Config, depth: Integer).returns(T::Array[T.untyped]) }
  def self.json_containers(config, depth)
    [-> { Pbt.array(json_value(config, depth - 1), max: config.array_max) },
     -> { Pbt.hash(Pbt.string(max: config.string_max), json_value(config, depth - 1), max: config.array_max) }]
  end
  private_class_method :json_value, :json_leaves, :json_containers
end
