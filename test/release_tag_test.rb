# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require_relative "release_workflow_test"

class ReleaseTagTest < Minitest::Test # rubocop:disable Metrics/ClassLength
  ROOT = ReleaseWorkflowTest::ROOT

  def release_tag(version, tags: [], published: [], homepage: nil, **opts)
    ref = opts.fetch(:ref, "refs/heads/main")
    run = opts.fetch(:run, "17")
    Dir.mktmpdir do |dir|
      File.write("#{dir}/version.rb", "VERSION = \"#{version}\"\n")
      File.write("#{dir}/x.gemspec", "spec.homepage = \"#{homepage}\"\n") if homepage
      git = "cd #{dir} && git init -q && git -c user.email=a@b -c user.name=a commit -q --allow-empty -m x"
      tag_cmds = tags.map { |t| "git tag v#{t}" }.join(" && ")
      system([git, tag_cmds].reject(&:empty?).join(" && "), exception: true)
      out, err, st = Open3.capture3({ "RELEASE_TAG_PUBLISHED" => published.join(","), "RELEASE_REF" => ref,
                                      "RUN_NUMBER" => run },
                                    File.join(ROOT, "bin/release-tag"), "#{dir}/version.rb", "#{dir}/x.gemspec",
                                    chdir: dir)
      [st.success?, out, err]
    end
  end

  def test_release_tag_upgrade_publishes
    ok, out, = release_tag("0.2.0", tags: %w[0.1.0 0.1.5], published: %w[0.1.0 0.1.5])
    assert ok
    assert_equal "mode=main\nversion=0.2.0\npublish=true\n", out
  end

  def test_release_tag_first_release_publishes
    assert_equal [true, "mode=main\nversion=0.1.0\npublish=true\n"], release_tag("0.1.0").first(2)
  end

  def test_release_tag_published_version_skips
    ok, out, = release_tag("0.1.0", tags: %w[0.1.0], published: %w[0.1.0])
    assert ok
    assert_equal "mode=main\nversion=0.1.0\npublish=false\n", out
  end

  def test_release_tag_existing_tag_but_not_published_retries
    ok, out, = release_tag("0.1.0", tags: %w[0.1.0])
    assert ok
    assert_equal "mode=main\nversion=0.1.0\npublish=true\n", out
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
    assert_equal [true, "mode=main\nversion=0.2.0\npublish=true\n"],
                 release_tag("0.2.0", homepage: "https://github.com/wbeard/pbt-sorbet").first(2)
  end

  def test_beta_from_branch_gets_run_number_version
    ok, out, = release_tag("0.2.0", published: %w[0.1.0], ref: "refs/heads/release-betas", run: "17")
    assert ok
    assert_equal "mode=beta\nversion=0.2.0.beta.17\npublish=true\n", out
  end

  def test_only_exact_main_ref_is_main_mode
    ["refs/heads/main2", "refs/heads/feature/main", "refs/tags/v1.0.0", "main", ""].each do |ref|
      _, out, = release_tag("0.2.0", ref: ref)
      assert_includes out, "mode=beta", ref.inspect
    end
  end

  def test_beta_guard_refuses_when_base_version_already_published
    ok, out, err = release_tag("0.1.0", published: %w[0.1.0], ref: "refs/heads/x")
    refute ok
    assert_empty out
    assert_includes err, "already published"
    assert_includes err, "lib/pbt-sorbet/version.rb"
  end

  def test_main_mode_with_published_version_still_skips
    ok, out, = release_tag("0.1.0", published: %w[0.1.0], ref: "refs/heads/main")
    assert ok
    assert_equal "mode=main\nversion=0.1.0\npublish=false\n", out
  end

  def test_beta_already_published_is_not_republished
    ok, out, = release_tag("0.2.0", published: %w[0.2.0.beta.17], ref: "refs/heads/x", run: "17")
    assert ok
    assert_equal "mode=beta\nversion=0.2.0.beta.17\npublish=false\n", out
  end

  def test_beta_rejects_bad_run_number
    ["", "x", "1.2", "-3", "0"].each do |n|
      ok, out, err = release_tag("0.2.0", ref: "refs/heads/x", run: n)
      refute ok, n.inspect
      assert_empty out
      assert_includes err, "run number"
    end
  end

  def test_beta_property_over_run_numbers_and_base_versions
    version = Pbt.tuple(Pbt.integer(min: 0, max: 30), Pbt.integer(min: 0, max: 30), Pbt.integer(min: 0, max: 30))
    runs = Pbt.integer(min: 1, max: 1_000_000)
    seed = ENV.fetch("PBT_SORBET_TEST_SEED", nil)&.to_i
    Pbt.assert(num_runs: 25, **(seed ? { seed: seed } : {})) do
      Pbt.property(version, runs) do |parts, run|
        base = parts.join(".")
        ok, out, = release_tag(base, ref: "refs/heads/b", run: run.to_s)
        assert ok
        beta = out[/^version=(.*)$/, 1]
        v = Gem::Version.new(beta)
        assert_predicate v, :prerelease?
        assert_operator v, :<, Gem::Version.new(base)
        assert_equal run, beta[/\.beta\.(\d+)\z/, 1].to_i
      end
    end
  end

  def test_release_tag_reads_real_version_file
    Dir.mktmpdir do |dir|
      File.write("#{dir}/x.gemspec", "spec.homepage = \"https://example.com/real\"\n")
      out, = Open3.capture2({ "RELEASE_REF" => "refs/heads/main", "RELEASE_TAG_PUBLISHED" => "" },
                            File.join(ROOT, "bin/release-tag"), "lib/pbt-sorbet/version.rb", "#{dir}/x.gemspec",
                            chdir: ROOT)
      assert_includes out, "version=#{PbtSorbet::VERSION}"
    end
  end
end
