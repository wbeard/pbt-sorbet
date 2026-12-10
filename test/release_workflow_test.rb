# frozen_string_literal: true

require "test_helper"
require "yaml"
require "open3"
require "tmpdir"

class ReleaseWorkflowTest < Minitest::Test # rubocop:disable Metrics/ClassLength
  ROOT = File.expand_path("..", __dir__)
  PATH = File.join(ROOT, ".github/workflows/release.yml")
  WF = YAML.safe_load_file(PATH, aliases: true)
  JOBS = WF.fetch("jobs")

  def steps(job) = JOBS.fetch(job).fetch("steps")

  def on = WF.fetch("on") { WF.fetch(true) }

  def test_triggers_only_manual_dispatch
    assert_equal %w[workflow_dispatch], on.keys
  end

  def test_default_permissions_read_only
    assert_equal({ "contents" => "read" }, WF.fetch("permissions"))
    assert_equal "release", WF.dig("concurrency", "group")
    assert_equal false, WF.dig("concurrency", "cancel-in-progress")
  end

  def test_check_job_is_read_only_and_asks_rubygems_not_tags
    check = JOBS.fetch("check")
    refute check.key?("permissions")
    assert_includes steps("check").map { _1["run"] }.join("\n"), "bin/release-tag"
    assert_equal %w[mode version publish], check.fetch("outputs").keys
    env = steps("check").last.fetch("env")
    assert_equal "${{ github.ref }}", env.fetch("RELEASE_REF")
    assert_equal "${{ github.run_number }}", env.fetch("RUN_NUMBER")
    refute(JOBS.values.flat_map { _1.fetch("steps") }.any? { _1["run"].to_s.include?("git tag") })
  end

  def test_publish_only_when_not_on_rubygems
    assert_equal "needs.check.outputs.publish == 'true'", JOBS.fetch("publish").fetch("if")
  end

  def test_publish_job_uses_oidc_release_environment_without_rake_release
    pub = JOBS.fetch("publish")
    assert_equal "check", pub.fetch("needs")
    assert_equal "release", pub.fetch("environment")
    assert_equal({ "id-token" => "write", "contents" => "read" }, pub.fetch("permissions"))
    uses = steps("publish").map { _1["uses"].to_s.sub(/@.*/, "") }
    assert_includes uses, "rubygems/configure-rubygems-credentials"
    refute_includes uses, "rubygems/release-gem"
    run = steps("publish").filter_map { _1["run"] }.join("\n")
    assert_includes run, "gem build"
    assert_includes run, "gem push"
    refute_includes run, "rake release"
  end

  def test_credentials_step_declares_gem_owner_and_is_sha_pinned
    step = steps("publish").find { _1["uses"].to_s.start_with?("rubygems/configure-rubygems-credentials@") }
    assert_match(/@[0-9a-f]{40}\z/, step.fetch("uses"))
    assert_equal "247655", step.fetch("with").fetch("owner")
  end

  def test_github_release_created_only_after_publish_and_tags_the_run_commit
    rel = JOBS.fetch("release")
    assert_equal %w[check publish], rel.fetch("needs")
    assert_equal({ "contents" => "write" }, rel.fetch("permissions"))
    env = steps("release").last.fetch("env")
    assert_equal "${{ needs.check.outputs.mode }}", env.fetch("MODE")
    assert_equal "${{ github.sha }}", env.fetch("SHA")
    run = steps("release").map { _1["run"] }.join("\n")
    assert_includes run, 'gh release create "v${VERSION}"'
    assert_includes run, '--target "$SHA"'
    assert_includes run, "--generate-notes"
    assert_includes run, 'gh release view "v${VERSION}"'
    refute_includes run, "${{"
  end

  def test_actions_pinned_to_sha_and_no_secrets
    uses = JOBS.values.flat_map { |j| j.fetch("steps").filter_map { _1["uses"] } }
    refute_empty uses
    uses.each { assert_match(/@[0-9a-f]{40}\z/, _1) }
    text = File.read(PATH)
    refute_match(/RUBYGEMS_API_KEY|secrets\./, text)
  end

  def test_verify_job_installs_from_rubygems_in_clean_container
    v = JOBS.fetch("verify")
    assert_equal %w[check publish release], v.fetch("needs")
    assert_equal "ruby:3.3", v.fetch("container")
    run = steps("verify").last
    assert_equal "examples/verify.sh \"$VERSION\"", run.fetch("run")
    assert_equal "${{ needs.check.outputs.version }}", run.dig("env", "VERSION")
  end

  def test_verify_script_retries_then_runs_smoke
    sh = File.read(File.join(ROOT, "examples/verify.sh"))
    assert_includes sh, "VERIFY_TRIES:-10"
    assert_includes sh, "VERIFY_SLEEP:-30"
    assert_includes sh, 'gem install pbt-sorbet -v "$version"'
    assert_includes sh, "ruby smoke.rb"
    refute_match(/bundle/, sh.lines.grep_v(/^#/).join)
  end

  def test_verify_script_gives_up_after_tries
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "gem"), "#!/bin/sh\necho x >> #{dir}/calls\nexit 1\n")
      File.chmod(0o755, File.join(dir, "gem"))
      _, err, st = Open3.capture3(
        { "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "VERIFY_TRIES" => "3", "VERIFY_SLEEP" => "0" },
        File.join(ROOT, "examples/verify.sh"), "9.9.9"
      )
      refute_predicate st, :success?
      assert_equal 3, File.readlines(File.join(dir, "calls")).size
      assert_includes err, "not installable"
    end
  end

  def test_changelog_has_entry_for_current_version
    log = File.read(File.join(ROOT, "CHANGELOG.md"))
    # Until the 0.1.0 release PR renames it, the pending entry is [Unreleased]
    heading = PbtSorbet::VERSION == "0.0.0" ? "## [Unreleased]" : "## [#{PbtSorbet::VERSION}]"
    assert_includes log, heading
  end

  def test_gemspec_files_allowlist_excludes_agent_files
    files = Gem::Specification.load(File.join(ROOT, "pbt-sorbet.gemspec")).files
    refute_empty files
    files.each do |f|
      refute_match(%r{\A(AGENTS\.md|CLAUDE\.md|REVIEW\.md|\.claude/|bin/|docs/|spike/|test/|examples/)}, f)
    end
  end

  def test_release_prompt_never_tags_or_publishes
    prompt = File.read(File.join(ROOT, ".claude/commands/release.md"))
    assert_includes prompt, "never tag"
    assert_includes prompt, "Run workflow"
    assert_includes prompt, "bin/api-surface --diff"
    assert_includes prompt, "Release vX.Y.Z"
  end
end
