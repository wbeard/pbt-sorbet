# typed: strict
# frozen_string_literal: true

module PbtSorbet
  extend T::Sig

  # JSON-shaped values: nil, booleans, Integers, finite Floats, Strings, Arrays and String-keyed Hashes.
  # Kind index first (nil at 0) drawn with `bind`, so shrinking reaches nil; containers build lazily per level.
  # `root: :object` always yields a Hash (depth at least 1) and shrinks to `{}`; use it for T::Hash[String, T.untyped].
  sig { params(max_depth: T.nilable(Integer), root: Symbol).returns(T.untyped) }
  def self.json(max_depth: nil, root: :any)
    config = @config.dup.freeze
    depth = max_depth || config.max_depth
    case root
    when :any then json_value(config, depth)
    when :object then json_object(config, [depth, 1].max)
    else raise ArgumentError, "root must be :any or :object, got #{root.inspect}"
    end
  end

  sig { params(config: Config, depth: Integer).returns(T.untyped) }
  def self.json_object(config, depth)
    Pbt.hash(Pbt.string(max: config.string_max), json_value(config, depth - 1), max: config.array_max)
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
     -> { json_object(config, depth) }]
  end
  private_class_method :json_value, :json_leaves, :json_containers, :json_object
end
