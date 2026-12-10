# frozen_string_literal: true

require "test_helper"
require "json"
require "open3"
require "tmpdir"

class NightlyReportTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def run_report(needs)
    Dir.mktmpdir do |dir|
      log = File.join(dir, "log")
      env = { "PATH" => "#{File.join(ROOT, "test/fake_gh")}:#{ENV.fetch("PATH")}", "FAKE_GH_LOG" => log,
              "NEEDS_JSON" => JSON.generate(needs), "GITHUB_RUN_ID" => "555",
              "GITHUB_SERVER_URL" => "https://github.com", "GITHUB_REPOSITORY" => "o/r" }
      _, err, st = Open3.capture3(env, File.join(ROOT, "bin/nightly-report"))
      [err, st, File.exist?(log) ? File.readlines(log, chomp: true) : []]
    end
  end

  def test_creates_labelled_issue_with_seed_and_replay_command
    _, st, log = run_report("random_seeds" => { "result" => "failure" }, "mutant_full" => { "result" => "success" })
    assert_predicate st, :success?
    call = log.join("\n") # the body spans lines
    assert_match(/\Aissue create /, call)
    assert_equal 1, call.scan("issue create").size
    assert_includes call, "--label nightly-failure"
    assert_includes call, "random_seeds"
    refute_includes call, "mutant_full"
    assert_includes call, "PBT_SORBET_TEST_SEED=555-<shard> PBT_SORBET_TEST_RUNS=1000 bundle exec rake properties"
    assert_includes call, "555-0 555-1"
    assert_includes call, "555-19"
    assert_includes call, "https://github.com/o/r/actions/runs/555"
  end

  def test_upstream_outcome_failure_is_reported_even_when_job_succeeded
    _, st, log = run_report("random_seeds" => { "result" => "success" },
                            "upstream_head" => { "result" => "success", "outputs" => { "outcome" => "failure" } })
    assert_predicate st, :success?
    assert_includes log.join("\n"), "failed: upstream_head."
  end
end
