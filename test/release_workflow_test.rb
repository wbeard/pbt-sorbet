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
    assert_equal %w[version publish], check.fetch("outputs").keys
    refute(JOBS.values.flat_map { _1.fetch("steps") }.any? { _1["run"].to_s.include?("git tag") })
  end

  def test_publish_only_when_not_on_rubygems
    assert_equal "needs.check.outputs.publish == 'true'", JOBS.fetch("publish").fetch("if")
  end

  def test_publish_job_uses_oidc_release_environment_and_sees_tags
    pub = JOBS.fetch("publish")
    assert_equal "check", pub.fetch("needs")
    assert_equal "release", pub.fetch("environment")
    assert_equal({ "id-token" => "write", "contents" => "write" }, pub.fetch("permissions"))
    uses = steps("publish").map { _1["uses"].to_s.sub(/@.*/, "") }
    assert_equal %w[actions/checkout ruby/setup-ruby rubygems/release-gem], uses
    assert_equal({ "fetch-depth" => 0, "fetch-tags" => true }, steps("publish")[0].fetch("with"))
    assert_equal({ "bundler-cache" => true, "ruby-version" => "3.3" }, steps("publish")[1].fetch("with"))
  end

  def test_github_release_created_only_after_publish
    rel = JOBS.fetch("release")
    assert_equal %w[check publish], rel.fetch("needs")
    assert_equal({ "contents" => "write" }, rel.fetch("permissions"))
    run = steps("release").map { _1["run"] }.join("\n")
    assert_includes run, 'gh release create "v${VERSION}" --verify-tag'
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

class ReleaseTagTest < Minitest::Test
  ROOT = ReleaseWorkflowTest::ROOT

  def release_tag(version, tags: [], published: [], homepage: nil)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/version.rb", "VERSION = \"#{version}\"\n")
      File.write("#{dir}/x.gemspec", "spec.homepage = \"#{homepage}\"\n") if homepage
      git = "cd #{dir} && git init -q && git -c user.email=a@b -c user.name=a commit -q --allow-empty -m x"
      tag_cmds = tags.map { |t| "git tag v#{t}" }.join(" && ")
      system([git, tag_cmds].reject(&:empty?).join(" && "), exception: true)
      out, err, st = Open3.capture3({ "RELEASE_TAG_PUBLISHED" => published.join(",") },
                                    File.join(ROOT, "bin/release-tag"), "#{dir}/version.rb", "#{dir}/x.gemspec",
                                    chdir: dir)
      [st.success?, out, err]
    end
  end

  def test_release_tag_upgrade_publishes
    ok, out, = release_tag("0.2.0", tags: %w[0.1.0 0.1.5], published: %w[0.1.0 0.1.5])
    assert ok
    assert_equal "version=0.2.0\npublish=true\n", out
  end

  def test_release_tag_first_release_publishes
    assert_equal [true, "version=0.1.0\npublish=true\n"], release_tag("0.1.0").first(2)
  end

  def test_release_tag_published_version_skips
    ok, out, = release_tag("0.1.0", tags: %w[0.1.0], published: %w[0.1.0])
    assert ok
    assert_equal "version=0.1.0\npublish=false\n", out
  end

  def test_release_tag_existing_tag_but_not_published_retries
    ok, out, = release_tag("0.1.0", tags: %w[0.1.0])
    assert ok
    assert_equal "version=0.1.0\npublish=true\n", out
  end

  def test_release_tag_rejects_downgrade
    ok, out, err = release_tag("0.1.1", published: %w[0.2.0])
    refute ok
    assert_empty out
    assert_includes err, "not above"
  end

  def test_release_tag_rejects_empty_and_malformed
    ["", "1.2", "v1.0.0", "1.0.0; rm", "1.0.0 "].each do |v|
      ok, out, err = release_tag(v)
      refute ok, v.inspect
      assert_empty out
      assert_includes err, "bad version"
    end
  end

  def test_release_tag_aborts_while_homepage_has_org_placeholder
    ok, out, err = release_tag("0.2.0", homepage: "https://github.com/ORG/pbt-sorbet")
    refute ok
    assert_empty out
    assert_includes err, "/ORG/ placeholder"
  end

  def test_release_tag_accepts_a_real_homepage
    assert_equal [true, "version=0.2.0\npublish=true\n"],
                 release_tag("0.2.0", homepage: "https://github.com/wbeard/pbt-sorbet").first(2)
  end

  def test_release_tag_reads_real_version_file
    Dir.mktmpdir do |dir|
      File.write("#{dir}/x.gemspec", "spec.homepage = \"https://example.com/real\"\n")
      out, = Open3.capture2(File.join(ROOT, "bin/release-tag"), "lib/pbt-sorbet/version.rb", "#{dir}/x.gemspec",
                            chdir: ROOT)
      assert_includes out, "version=#{PbtSorbet::VERSION}"
    end
  end
end
