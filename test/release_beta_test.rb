# frozen_string_literal: true

require "test_helper"
require "yaml"
require "open3"
require "tmpdir"
require_relative "release_workflow_test"

# Beta (non-main) side of release.yml, bin/release-tag and the build/verify scripts.
class ReleaseBetaTest < Minitest::Test
  ROOT = ReleaseWorkflowTest::ROOT
  JOBS = ReleaseWorkflowTest::JOBS

  def steps(job) = JOBS.fetch(job).fetch("steps")

  def test_beta_version_override_is_build_time_only_and_beta_only
    build = steps("publish").find { _1["run"].to_s.include?("gem build") }
    assert_equal "${{ needs.check.outputs.version }}", build.dig("env", "PBT_SORBET_GEM_VERSION")
    assert_includes File.read(File.join(ROOT, "pbt-sorbet.gemspec")), "PBT_SORBET_GEM_VERSION"
    refute_match(/PBT_SORBET_GEM_VERSION/, Dir[File.join(ROOT, "lib/**/*.rb")].map { File.read(_1) }.join)
  end

  def test_gemspec_honours_version_override
    load_version = lambda do |env|
      out, = Open3.capture2(env, "ruby", "-e", "puts Gem::Specification.load('pbt-sorbet.gemspec').version",
                            chdir: ROOT)
      out.strip
    end
    assert_equal PbtSorbet::VERSION, load_version.call({ "PBT_SORBET_GEM_VERSION" => nil })
    assert_equal "9.9.9.beta.4", load_version.call({ "PBT_SORBET_GEM_VERSION" => "9.9.9.beta.4" })
  end

  def test_beta_github_release_is_prerelease_and_main_is_not
    run = steps("release").map { _1["run"] }.join("\n")
    assert_match(/\[ "\$MODE" = beta \].*--prerelease|--prerelease.*MODE/m, run)
    release_line = run.lines.find { _1.include?("gh release create") }
    refute_includes release_line, "--prerelease" # added only through the beta branch
    assert_includes run, "--prerelease"
  end

  def test_verify_script_checks_installed_spec_version
    sh = File.read(File.join(ROOT, "examples/verify.sh"))
    assert_includes sh, "Gem::Specification.find_by_name"
  end

  def test_verify_script_rejects_wrong_installed_version
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "gem"), "#!/bin/sh\nexit 0\n")
      File.chmod(0o755, File.join(dir, "gem"))
      _, _, st = Open3.capture3({ "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "VERIFY_TRIES" => "1" },
                                File.join(ROOT, "examples/verify.sh"), "9.9.9")
      refute_predicate st, :success?
    end
  end
end
