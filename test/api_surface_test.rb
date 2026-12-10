# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

class ApiSurfaceTest < Minitest::Test
  BIN = File.expand_path("../bin/api-surface", __dir__)
  SNAPSHOT = File.read(File.expand_path("../api_surface.txt", __dir__))

  def run_bin(*) = Open3.capture3(RbConfig.ruby, BIN, *)

  def diff_status(old, new, bump)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/old", old)
      File.write("#{dir}/new", new)
      run_bin("--diff", "#{dir}/old", "#{dir}/new", "--bump", bump).last.exitstatus
    end
  end

  def test_snapshot_matches_lib
    _, err, status = run_bin("--check")
    assert_predicate status, :success?, err
  end

  def test_snapshot_lists_public_api
    %w[from args valid_return? register json configure reset!].each do |m|
      assert_match(/^PbtSorbet\.#{Regexp.escape(m)}\(/, SNAPSHOT)
    end
    %w[Args Config Error NoSigError UnsupportedTypeError UntypedError].each do |c|
      assert_match(/^class PbtSorbet::#{c}\b/, SNAPSHOT)
    end
  end

  def test_testing_is_marked_and_internals_are_absent
    assert_match(/^module PbtSorbet::Testing \(testing\)$/, SNAPSHOT)
    %w[Compiler SigReader Scope Registry SorbetAdapter Omit].each { |c| refute_match(/PbtSorbet::#{c}\b/, SNAPSHOT) }
  end

  def test_removal_with_patch_bump_fails
    refute_equal 0, diff_status("a\nb\n", "a\n", "patch")
  end

  def test_changed_sig_counts_as_removal
    refute_equal 0, diff_status("f(x: Integer)\n", "f(x: String)\n", "patch")
  end

  def test_addition_passes_any_bump
    assert_equal 0, diff_status("a\n", "a\nb\n", "patch")
  end

  def test_removal_with_minor_bump_passes_before_one
    assert_operator Gem::Version.new(PbtSorbet::VERSION), :<, Gem::Version.new("1.0")
    assert_equal 0, diff_status("a\nb\n", "a\n", "minor")
  end

  def test_removal_with_major_bump_passes
    assert_equal 0, diff_status("a\nb\n", "a\n", "major")
  end
end
