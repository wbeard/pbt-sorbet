# frozen_string_literal: true

require "test_helper"
require "rubocop"
require_relative "../../.rubocop/no_randomness"
require_relative "../../.rubocop/no_pbt_metaprogramming"

class CopsTest < Minitest::Test
  def offenses(cop_class, src)
    cop = cop_class.new(RuboCop::Config.new)
    source = RuboCop::ProcessedSource.new(src, 3.3, "lib/x.rb")
    RuboCop::Cop::Commissioner.new([cop]).investigate(source).offenses
  end

  def test_no_randomness_flags
    ["rand", "rand(3)", "Random.new", "::Random.rand", "SecureRandom.hex", "Time.now"].each do |src|
      refute_empty offenses(RuboCop::Cop::PbtSorbet::NoRandomness, src), src
    end
  end

  def test_no_randomness_allows
    ["Time.at(0)", "x.rand", "Pbt.integer", "Randomly"].each do |src|
      assert_empty offenses(RuboCop::Cop::PbtSorbet::NoRandomness, src), src
    end
  end

  def test_no_pbt_metaprogramming_flags
    ["Pbt.send(:x)", "Pbt::Foo.const_get(:A)", "Pbt.integer.instance_variable_get(:@a)",
     "Pbt.integer.map { _1 }.send(:y)"].each do |src|
      refute_empty offenses(RuboCop::Cop::PbtSorbet::NoPbtMetaprogramming, src), src
    end
  end

  def test_no_pbt_metaprogramming_allows
    ["Other.send(:x)", "Pbt.integer", "foo.send(:x)", "self.send(:x)"].each do |src|
      assert_empty offenses(RuboCop::Cop::PbtSorbet::NoPbtMetaprogramming, src), src
    end
  end
end
