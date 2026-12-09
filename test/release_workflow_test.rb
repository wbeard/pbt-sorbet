# frozen_string_literal: true

require "test_helper"
require "yaml"
require "open3"
require "tmpdir"

class ReleaseWorkflowTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  PATH = File.join(ROOT, ".github/workflows/release.yml")
  WF = YAML.safe_load_file(PATH, aliases: true)
  JOBS = WF.fetch("jobs")

  def steps(job) = JOBS.fetch(job).fetch("steps")

  def test_triggers_push_to_main_on_version_file
    push = WF.fetch("on") { WF.fetch(true) }.fetch("push")
    assert_equal ["main"], push.fetch("branches")
    assert_equal ["lib/sorbet-flurry/version.rb"], push.fetch("paths")
    assert_equal %w[push], WF.fetch("on") { WF.fetch(true) }.keys
  end

  def test_default_permissions_read_only
    assert_equal({ "contents" => "read" }, WF.fetch("permissions"))
  end

  def test_tag_job_only_writes_contents_and_creates_release
    assert_equal({ "contents" => "write" }, JOBS.fetch("tag").fetch("permissions"))
    run = steps("tag").map { _1["run"] }.join("\n")
    assert_includes run, 'git tag "v${VERSION}"'
    assert_includes run, 'gh release create "v${VERSION}"'
    refute_includes run, "${{"
  end

  def test_tag_job_is_idempotent
    run = steps("tag").map { _1["run"] }.join("\n")
    check = run.index("git ls-remote --exit-code --tags")
    assert check, "tag existence check"
    assert_operator check, :<, run.index("git tag "), "existence check precedes tagging"
    assert_includes run, "created=false"
    assert_equal "needs.tag.outputs.created == 'true'", JOBS.fetch("publish").fetch("if")
  end

  def test_tag_step_reads_version_from_file
    line = steps("tag").find { _1["id"] == "tag" }.fetch("run").lines.find { _1.start_with?("VERSION=") }
    out, = Open3.capture2("sh", "-c", "#{line}echo \"$VERSION\"", chdir: ROOT)
    assert_equal Flurry::VERSION, out.strip
  end

  def test_publish_job_uses_oidc_and_release_environment
    pub = JOBS.fetch("publish")
    assert_equal "tag", pub.fetch("needs")
    assert_equal "release", pub.fetch("environment")
    assert_equal({ "id-token" => "write", "contents" => "write" }, pub.fetch("permissions"))
    uses = steps("publish").map { _1["uses"].to_s.sub(/@.*/, "") }
    assert_equal %w[actions/checkout ruby/setup-ruby rubygems/release-gem], uses
    assert_equal({ "bundler-cache" => true, "ruby-version" => "ruby" }, steps("publish")[1].fetch("with"))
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
    assert_equal %w[tag publish], v.fetch("needs")
    assert_equal "ruby:3.3", v.fetch("container")
    run = steps("verify").last
    assert_equal "examples/verify.sh \"$VERSION\"", run.fetch("run")
    assert_equal "${{ needs.tag.outputs.version }}", run.dig("env", "VERSION")
  end

  def test_verify_script_retries_then_runs_smoke
    sh = File.read(File.join(ROOT, "examples/verify.sh"))
    assert_includes sh, "VERIFY_TRIES:-10"
    assert_includes sh, "VERIFY_SLEEP:-30"
    assert_includes sh, 'gem install sorbet-flurry -v "$version"'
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
    heading = Flurry::VERSION == "0.0.0" ? "## [Unreleased]" : "## [#{Flurry::VERSION}]"
    assert_includes log, heading
  end

  def test_gemspec_files_allowlist_excludes_agent_files
    files = Gem::Specification.load(File.join(ROOT, "sorbet-flurry.gemspec")).files
    refute_empty files
    files.each do |f|
      refute_match(%r{\A(AGENTS\.md|CLAUDE\.md|REVIEW\.md|\.claude/|bin/|docs/|spike/|test/|examples/)}, f)
    end
  end

  def test_release_prompt_never_tags_or_publishes
    prompt = File.read(File.join(ROOT, ".claude/commands/release.md"))
    assert_includes prompt, "never tag"
    assert_includes prompt, "bin/api-surface --diff"
    assert_includes prompt, "Release vX.Y.Z"
  end
end
