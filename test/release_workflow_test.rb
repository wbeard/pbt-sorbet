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
    assert_includes run, "bin/release-tag"
    assert_includes run, 'git tag "v${VERSION}"'
    assert_includes run, 'gh release create "v${VERSION}"'
    assert_includes run, 'gh release view "v${VERSION}"'
    refute_includes run, "${{"
    assert_equal "release", WF.dig("concurrency", "group")
    assert_equal false, WF.dig("concurrency", "cancel-in-progress")
  end

  def test_publish_only_when_tag_created
    assert_equal "needs.tag.outputs.created == 'true'", JOBS.fetch("publish").fetch("if")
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

class ReleaseTagTest < Minitest::Test
  ROOT = ReleaseWorkflowTest::ROOT

  def release_tag(version, tags: [], homepage: nil)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/version.rb", "VERSION = \"#{version}\"\n")
      File.write("#{dir}/x.gemspec", "spec.homepage = \"#{homepage}\"\n") if homepage
      git = "cd #{dir} && git init -q && git -c user.email=a@b -c user.name=a commit -q --allow-empty -m x"
      tag_cmds = tags.map { |t| "git tag v#{t}" }.join(" && ")
      system([git, tag_cmds].reject(&:empty?).join(" && "), exception: true)
      out, err, st = Open3.capture3(File.join(ROOT, "bin/release-tag"), "#{dir}/version.rb", "#{dir}/x.gemspec",
                                    chdir: dir)
      [st.success?, out, err]
    end
  end

  def test_release_tag_upgrade_creates
    ok, out, = release_tag("0.2.0", tags: %w[0.1.0 0.1.5])
    assert ok
    assert_equal "version=0.2.0\ncreated=true\n", out
  end

  def test_release_tag_first_release_creates
    assert_equal [true, "version=0.1.0\ncreated=true\n"], release_tag("0.1.0").first(2)
  end

  def test_release_tag_existing_tag_skips
    ok, out, = release_tag("0.1.0", tags: %w[0.1.0 0.2.0])
    assert ok
    assert_equal "version=0.1.0\ncreated=false\n", out
  end

  def test_release_tag_rejects_downgrade
    ok, out, err = release_tag("0.1.1", tags: %w[0.2.0])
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
    ok, out, err = release_tag("0.2.0", homepage: "https://github.com/ORG/sorbet-flurry")
    refute ok
    assert_empty out
    assert_includes err, "/ORG/ placeholder"
  end

  def test_release_tag_accepts_a_real_homepage
    assert_equal [true, "version=0.2.0\ncreated=true\n"],
                 release_tag("0.2.0", homepage: "https://github.com/wbeard/sorbet-flurry").first(2)
  end

  def test_release_tag_reads_real_version_file
    Dir.mktmpdir do |dir|
      File.write("#{dir}/x.gemspec", "spec.homepage = \"https://example.com/real\"\n")
      out, = Open3.capture2(File.join(ROOT, "bin/release-tag"), "lib/sorbet-flurry/version.rb", "#{dir}/x.gemspec",
                            chdir: ROOT)
      assert_includes out, "version=#{Flurry::VERSION}"
    end
  end
end
