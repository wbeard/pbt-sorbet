# frozen_string_literal: true

require "test_helper"
require "yaml"

class CiWorkflowTest < Minitest::Test
  WF = YAML.safe_load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true)
  JOBS = WF.fetch("jobs")
  CI_OK = JOBS.fetch("ci-ok")

  def test_ci_ok_needs_cover_every_job
    assert_equal (JOBS.keys - ["ci-ok"]).sort, CI_OK.fetch("needs").sort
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
    assert_equal "${{ matrix.pbt }}", env.fetch("FLURRY_PBT")
  end

  def test_gemfiles_exist_for_each_sorbet_runtime_axis
    %w[min latest].each { |v| assert File.exist?(File.expand_path("../gemfiles/#{v}.gemfile", __dir__)) }
  end

  def test_properties_and_package_jobs
    assert_equal "${{ github.sha }}", JOBS.fetch("properties").dig("env", "FLURRY_TEST_SEED")
    assert_includes JOBS.fetch("properties").fetch("steps").last.fetch("run"), "rake properties"
    run = JOBS.fetch("package").fetch("steps").map { |s| s["run"] }.join("\n")
    assert_includes run, "gem build"
    assert_includes run, "gem install"
    assert_includes run, "Flurry.from(Integer)"
  end

  def test_gemspec_floor_matches_min_gemfile_pin
    root = File.expand_path("..", __dir__)
    pin = File.read(File.join(root, "gemfiles/min.gemfile"))[/sorbet-runtime", "= ([\d.]+)"/, 1]
    dep = Gem::Specification.load(File.join(root, "sorbet-flurry.gemspec")).runtime_dependencies
                            .find { _1.name == "sorbet-runtime" }
    assert_equal ">= #{pin}", dep.requirement.requirements.map { |op, v| "#{op} #{v}" }.join(", ")
  end
end
