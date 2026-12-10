# frozen_string_literal: true

require "test_helper"

class BoundaryTest < Minitest::Test
  PrismRefs = Flurry::Testing::PrismRefs
  PBT_PUBLIC = %w[Pbt.integer Pbt.string Pbt.array Pbt.tuple Pbt.fixed_hash Pbt.hash Pbt.one_of
                  Pbt.constant Pbt.constant_from Pbt.float Pbt.symbol Pbt.boolean].freeze
  ROOT = File.expand_path("..", __dir__)

  def test_lib_respects_boundaries
    Dir[File.join(ROOT, "lib/sorbet-flurry/**/*.rb")].each do |file|
      refs = PrismRefs.constant_references(Prism.parse_file(file))
      assert_empty PrismRefs.pbt_refs(refs) - PBT_PUBLIC, "#{file} uses pbt internals"
      assert_empty refs.grep(/\A(RSpec|Minitest)\b/), "#{file} depends on a test framework"
      next if file.end_with?("sorbet_adapter.rb")

      assert_empty refs.grep(/\AT::(Types|Private)/), "#{file} bypasses sorbet_adapter"
    end
  end

  def test_lib_never_requires_a_test_framework
    Dir[File.join(ROOT, "lib/**/*.rb")].each do |file|
      refute_match(/^\s*require(_relative)?\s+["'](rspec|minitest)/, File.read(file), "#{file} requires a framework")
    end
  end

  def test_instruction_files_exist
    %w[AGENTS.md CLAUDE.md REVIEW.md].each { |f| assert File.exist?(File.join(ROOT, f)), "#{f} missing" }
    assert_equal "@AGENTS.md", File.read(File.join(ROOT, "CLAUDE.md")).strip
    review = File.readlines(File.join(ROOT, "REVIEW.md"))
    refute(review.any? { |l| l.start_with?("@") || l.include?("](") }, "REVIEW.md has imports or links")
    assert_operator review.size, :<=, 60
    assert_operator File.readlines(File.join(ROOT, "AGENTS.md")).size, :<=, 80
  end

  def test_detects_violations
    refs = ->(src) { PrismRefs.constant_references(Prism.parse(src)) }
    assert_includes refs.call("RSpec.describe(1)").grep(/\A(RSpec|Minitest)\b/), "RSpec"
    assert_includes refs.call("T::Types::Simple").grep(/\AT::(Types|Private)/), "T::Types::Simple"
    assert_equal ["Pbt.integer"], PrismRefs.pbt_refs(refs.call("Pbt.integer")) & PBT_PUBLIC
    assert_equal [], PrismRefs.pbt_refs(refs.call("Pbt.integer.map { _1 }")) - PBT_PUBLIC
    assert_includes PrismRefs.pbt_refs(refs.call("Pbt::Sample.new")) - PBT_PUBLIC, "Pbt::Sample.new"
    assert_includes PrismRefs.pbt_refs(refs.call("x = Pbt::Sample")) - PBT_PUBLIC, "Pbt::Sample"
  end
end
