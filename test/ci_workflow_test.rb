# frozen_string_literal: true

require "test_helper"
require "yaml"

class CiWorkflowTest < Minitest::Test # rubocop:disable Metrics/ClassLength
  WF = YAML.safe_load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true)
  JOBS = WF.fetch("jobs")
  CI_OK = JOBS.fetch("ci-ok")
  SKIP_BASE_REF = %w[api_surface properties_deep mutant_changed].freeze

  def test_ci_ok_needs_cover_every_gating_job
    assert_equal (JOBS.keys - %w[ci-ok mutant_changed]).sort, CI_OK.fetch("needs").sort
  end

  def test_ci_ok_runs_always
    assert_equal "always()", CI_OK.fetch("if")
  end

  def test_ci_ok_does_not_inline_needs_json
    step = CI_OK.fetch("steps").last
    refute_includes step.fetch("run"), "${{"
    assert_equal "${{ toJSON(needs) }}", step.dig("env", "NEEDS_JSON")
  end

  def test_triggers
    # YAML 1.1 parses the bare key `on` as true
    on = WF.fetch("on") { WF.fetch(true) }
    assert_includes on.keys, "pull_request"
    assert_includes on.keys, "merge_group"
    assert_equal({ "branches" => ["main"] }, on.fetch("push"))
  end

  def test_push_to_main_is_safe
    # cancel only superseded PR runs; main/merge_group runs always finish
    assert_equal "${{ github.event_name == 'pull_request' }}", WF.dig("concurrency", "cancel-in-progress")
    # PR-base comparison step must stay pull_request-only (no base_ref on push)
    step = JOBS.fetch("api_surface").fetch("steps").find { _1.dig("env", "BASE_REF") }
    assert_equal "github.event_name == 'pull_request'", step.fetch("if")
    JOBS.each do |name, job|
      next if SKIP_BASE_REF.include?(name)

      refute_includes job.to_yaml, "base_ref", name
    end
  end

  def test_permissions_read_only
    assert_equal({ "contents" => "read" }, WF.fetch("permissions"))
  end

  def test_actions_pinned_to_sha
    uses = JOBS.values.flat_map { |j| j.fetch("steps", []).filter_map { |s| s["uses"] } }
    refute_empty uses
    uses.each { |u| assert_match(/@[0-9a-f]{40}\z/, u) }
  end

  def test_unit_matrix_axes
    m = JOBS.fetch("unit").dig("strategy", "matrix")
    assert_equal %w[3.3 3.4 4.0], m.fetch("ruby")
    assert_equal %w[min latest], m.fetch("sorbet_runtime")
    assert_equal %w[min latest], m.fetch("pbt")
    assert_equal false, JOBS.fetch("unit").dig("strategy", "fail-fast")
    env = JOBS.fetch("unit").fetch("env")
    assert_includes env.fetch("BUNDLE_GEMFILE"), "matrix.sorbet_runtime"
    assert_equal "${{ matrix.pbt }}", env.fetch("PBT_SORBET_PBT")
    shrink = JOBS.fetch("shrink_quality").fetch("env")
    assert_equal "${{ matrix.pbt }}", shrink.fetch("PBT_SORBET_PBT")
    assert_match(%r{/gemfiles/\w+\.gemfile\z}, shrink.fetch("BUNDLE_GEMFILE"))
  end

  def test_typecheck_job_verifies_committed_rbis
    runs = JOBS.fetch("typecheck").fetch("steps").filter_map { |s| s["run"] }
    verify = runs.index { |r| r.start_with?("bundle exec tapioca gem --verify") }
    refute_nil verify
    assert_operator verify, :<, runs.index("bundle exec rake typecheck")
  end

  def test_root_lockfile_committed_and_matrix_lockfiles_float
    root = File.expand_path("..", __dir__)
    ignored = File.read(File.join(root, ".gitignore")).lines.map(&:strip)
    refute_includes ignored, "Gemfile.lock"
    assert_includes ignored, "gemfiles/*.lock"
    assert File.exist?(File.join(root, "Gemfile.lock"))
  end

  def test_gemfiles_exist_for_each_sorbet_runtime_axis
    %w[min latest].each { |v| assert File.exist?(File.expand_path("../gemfiles/#{v}.gemfile", __dir__)) }
  end

  def test_properties_and_package_jobs
    assert_equal "${{ github.sha }}", JOBS.fetch("properties").dig("env", "PBT_SORBET_TEST_SEED")
    assert_includes JOBS.fetch("properties").fetch("steps").last.fetch("run"), "rake properties"
    run = JOBS.fetch("package").fetch("steps").map { |s| s["run"] }.join("\n")
    assert_includes run, "gem build"
    assert_includes run, "gem install"
    assert_includes run, "PbtSorbet.from(Integer)"
  end

  def test_gemspec_floor_matches_min_gemfile_pin
    root = File.expand_path("..", __dir__)
    pin = File.read(File.join(root, "gemfiles/min.gemfile"))[/sorbet-runtime", "= ([\d.]+)"/, 1]
    dep = Gem::Specification.load(File.join(root, "pbt-sorbet.gemspec")).runtime_dependencies
                            .find { _1.name == "sorbet-runtime" }
    assert_equal ">= #{pin}", dep.requirement.requirements.map { |op, v| "#{op} #{v}" }.join(", ")
  end

  def test_ci_has_properties_deep_only_on_merge_group
    job = JOBS.fetch("properties_deep")
    assert_equal "github.event_name == 'merge_group'", job.fetch("if")
    assert_equal "1000", job.dig("env", "PBT_SORBET_TEST_RUNS")
    assert_equal "${{ github.sha }}", job.dig("env", "PBT_SORBET_TEST_SEED")
    assert_includes job.fetch("steps").last.fetch("run"), "rake properties"
  end

  def test_mutant_changed_is_pr_only_non_gating_and_lib_guarded
    job = JOBS.fetch("mutant_changed")
    assert_equal "github.event_name == 'pull_request'", job.fetch("if")
    assert_equal [true, 20], job.values_at("continue-on-error", "timeout-minutes")
    refute_includes CI_OK.fetch("needs"), "mutant_changed"
    assert_equal 0, job.fetch("steps").first.dig("with", "fetch-depth")
    runs = job.fetch("steps").filter_map { _1["run"] }.join("\n")
    assert_includes runs, 'git diff --quiet "origin/$BASE_REF" -- lib/'
    assert_includes runs, 'bundle exec mutant run --since "origin/$BASE_REF"'
    assert_equal "${{ github.base_ref }}", job.fetch("steps").find { _1["run"] }.dig("env", "BASE_REF")
  end

  def test_ci_ok_needs_include_new_jobs
    assert_includes CI_OK.fetch("needs"), "properties_deep"
  end

  def test_mutant_config_is_opensource
    cfg = YAML.safe_load_file(File.expand_path("../.mutant.yml", __dir__))
    assert_equal "opensource", cfg.fetch("usage")
    assert_includes cfg.dig("matcher", "subjects"), "PbtSorbet::Compiler*"
  end
end

class NightlyWorkflowTest < Minitest::Test
  WF = YAML.safe_load_file(File.expand_path("../.github/workflows/nightly.yml", __dir__), aliases: true)
  JOBS = WF.fetch("jobs")

  def test_triggers_schedule_and_dispatch
    on = WF.fetch("on") { WF.fetch(true) }
    assert_includes on.keys, "schedule"
    assert_includes on.keys, "workflow_dispatch"
  end

  def test_nightly_jobs
    seeds = JOBS.fetch("random_seeds")
    assert_equal (0...20).to_a, seeds.dig("strategy", "matrix", "shard")
    assert_equal "${{ github.run_id }}-${{ matrix.shard }}", seeds.dig("env", "PBT_SORBET_TEST_SEED")
    assert_equal "1000", seeds.dig("env", "PBT_SORBET_TEST_RUNS")

    up = JOBS.fetch("upstream_head")
    assert_nil up["continue-on-error"] # job-level would hide the failure from `needs.*.result`
    steps = up.fetch("steps")
    step = steps.find { _1["id"] == "upstream" }
    assert_equal true, step.fetch("continue-on-error")
    assert_equal "${{ steps.upstream.outcome }}", up.dig("outputs", "outcome")
    assert_equal "head", steps.find { _1["uses"]&.start_with?("ruby/setup-ruby") }.dig("with", "ruby-version")
    run = steps.filter_map { _1["run"] }.join("\n")
    assert_includes run, 'github: "ohbarye/pbt", branch: "main"'

    mutant = JOBS.fetch("mutant_full")
    assert_includes mutant.fetch("steps").last.fetch("run"), "mutant run"

    report = JOBS.fetch("report")
    assert_equal %w[random_seeds upstream_head], report.fetch("needs").sort # mutant_full is non-gating
    assert_equal [true, 60], mutant.values_at("continue-on-error", "timeout-minutes")
    assert_equal "failure() || needs.upstream_head.outputs.outcome == 'failure'", report.fetch("if")
    assert_includes report.fetch("steps").last.fetch("run"), "bin/nightly-report"
  end

  def test_nightly_permissions_and_pins
    assert_equal({ "contents" => "read" }, WF.fetch("permissions"))
    JOBS.each { |n, j| assert_nil j["permissions"], n unless n == "report" }
    assert_equal({ "contents" => "read", "issues" => "write" }, JOBS.fetch("report").fetch("permissions"))
    uses = JOBS.values.flat_map { |j| j.fetch("steps").filter_map { |s| s["uses"] } }
    refute_empty uses
    uses.each { |u| assert_match(/@[0-9a-f]{40}\z/, u) }
  end
end
