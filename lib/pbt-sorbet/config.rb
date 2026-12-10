# typed: strict
# frozen_string_literal: true

module PbtSorbet
  class Config
    extend T::Sig

    sig { returns(Integer) }
    attr_reader :string_max

    sig { returns(Integer) }
    attr_reader :array_max

    sig { returns(Integer) }
    attr_reader :max_depth

    sig { void }
    def initialize
      @string_max = T.let(20, Integer)
      @array_max = T.let(10, Integer)
      @max_depth = T.let(4, Integer)
    end

    sig { params(value: T.untyped).void }
    def string_max=(value)
      @string_max = check(value, 1, :string_max)
    end

    sig { params(value: T.untyped).void }
    def array_max=(value)
      @array_max = check(value, 1, :array_max)
    end

    sig { params(value: T.untyped).void }
    def max_depth=(value)
      @max_depth = check(value, 0, :max_depth)
    end

    private

    sig { params(value: T.untyped, min: Integer, name: Symbol).returns(Integer) }
    def check(value, min, name)
      unless value.is_a?(Integer) && value >= min
        raise ArgumentError,
              "#{name} must be an Integer >= #{min}, got #{value.inspect}"
      end

      value
    end
  end
end
