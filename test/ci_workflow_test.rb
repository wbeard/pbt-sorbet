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
end
