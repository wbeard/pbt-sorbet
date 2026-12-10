# frozen_string_literal: true

require "test_helper"
require "json"
require "open3"
require "tmpdir"

class MergePrTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SHA = "abc1234def"
  GOOD_PR = { "number" => 7, "isDraft" => false, "headRefOid" => SHA, "labels" => [],
              "statusCheckRollup" => [{ "name" => "ci-ok", "conclusion" => "SUCCESS" }] }.freeze
  BOT = "pbt-sorbet-reviewer[bot]"

  def status(state, login = BOT)
    { "context" => "agent-review", "state" => state, "creator" => { "login" => login } }
  end

  # Runs bin/merge-pr with the stub gh first on PATH; returns [stderr, exit status, gh call log].
  def run_gate(pull: GOOD_PR, statuses: [status("success")])
    Dir.mktmpdir do |dir|
      log = File.join(dir, "log")
      # Clean env (no RUBYOPT/BUNDLE_*) so bundler warnings never reach the exact-stderr assertions.
      env = { "HOME" => ENV.fetch("HOME", dir),
              "PATH" => "#{File.join(ROOT, "test/fake_gh")}:#{ENV.fetch("PATH")}", "FAKE_GH_LOG" => log,
              "FAKE_GH_PR" => JSON.generate(pull), "FAKE_GH_STATUSES" => JSON.generate(statuses) }
      _, err, st = Open3.capture3(env, File.join(ROOT, "bin/merge-pr"), "7",
                                  unsetenv_others: true)
      [err.strip, st, File.exist?(log) ? File.readlines(log, chomp: true) : []]
    end
  end

  def assert_aborts(message, **)
    err, st, log = run_gate(**)
    refute_predicate st, :success?
    assert_equal message, err
    refute(log.any? { _1.start_with?("pr merge") }, "must not merge")
  end

  def test_aborts_on_draft = assert_aborts("draft PR", pull: GOOD_PR.merge("isDraft" => true))

  def test_aborts_on_needs_human
    assert_aborts("needs-human label is set", pull: GOOD_PR.merge("labels" => [{ "name" => "needs-human" }]))
  end

  def test_aborts_when_ci_ok_not_success
    rollup = [{ "name" => "ci-ok", "conclusion" => "FAILURE" }]
    assert_aborts("ci-ok is not green", pull: GOOD_PR.merge("statusCheckRollup" => rollup))
  end

  def test_aborts_without_agent_review = assert_aborts("no clean agent review for abc1234", statuses: [])

  def test_aborts_when_agent_review_created_by_wrong_login
    assert_aborts("agent-review was not posted by #{BOT}", statuses: [status("success", "williambeard")])
  end

  def test_aborts_when_latest_agent_review_is_failure
    assert_aborts("no clean agent review for abc1234", statuses: [status("failure"), status("success")])
    assert_aborts("no clean agent review for abc1234", statuses: [status("pending"), status("success")])
  end

  def test_aborts_when_status_is_for_another_sha
    # stub only serves statuses at the PR's headRefOid; any other sha path yields none
    other = GOOD_PR.merge("headRefOid" => "ffffff0000")
    assert_aborts("no clean agent review for ffffff0", pull: other)
  end

  def test_merges_when_all_green
    err, st, log = run_gate
    assert_predicate st, :success?, err
    assert_includes log, "pr merge 7 --squash --match-head-commit #{SHA}"
  end

  def test_settings_deny_list
    perms = JSON.parse(File.read(File.join(ROOT, ".claude/settings.json"))).fetch("permissions")
    spec = ["Bash(gh pr merge*)", "Bash(git push origin main*)", "Bash(git push * main*)", "Bash(git tag*)",
            "Bash(git push --tags*)", "Bash(git push * v*)", "Bash(gh release*)", "Bash(gem push*)",
            "Bash(gh workflow run*)", "Bash(gh api *pending_deployments*)", "Bash(git push --force*)",
            "Edit(bin/merge-pr)", "Edit(.claude/settings.json)"]
    extra = ["Edit(bin/lib/merge_gate.rb)"]
    assert_empty (spec + extra) - perms.fetch("deny")
    assert_includes perms.fetch("allow"), "Bash(bin/merge-pr *)"
  end
end
