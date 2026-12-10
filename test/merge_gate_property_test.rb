# frozen_string_literal: true

require "test_helper"
require_relative "../bin/lib/merge_gate"

class MergeGatePropertyTest < Minitest::Test
  REVIEWER = "pbt-sorbet-reviewer[bot]"
  SEED = ENV.fetch("PBT_SORBET_TEST_SEED", nil)&.to_i
  OPTS = SEED ? { seed: SEED } : {}.freeze

  # Weighted by repetition so most PRs are green and most status histories are mixed agent-reviews;
  # otherwise the review rules are reached only a few percent of the time.
  LABELS = ((["bug"] * 8) + %w[needs-human ready]).freeze
  CHECKS = %w[lint test ci-ok2 Ci-Ok].freeze
  CONCLUSIONS = %w[SUCCESS FAILURE CANCELLED SKIPPED].freeze
  CONTEXTS = ((["agent-review"] * 6) + %w[ci/other agent-review2]).freeze
  STATES = ((["success"] * 4) + %w[failure pending error]).freeze
  LOGINS = (([REVIEWER] * 3) + %w[williambeard someone pbt-sorbet-reviewer]).freeze

  def pr_arb
    ci = Pbt.constant_from(*((["SUCCESS"] * 8) + %w[FAILURE SKIPPED]))
    extra = Pbt.array(Pbt.tuple(Pbt.constant_from(*CHECKS), Pbt.constant_from(*CONCLUSIONS)), max: 3)
    Pbt.tuple(Pbt.constant_from(*(([false] * 9) + [true])), Pbt.array(Pbt.constant_from(*LABELS), max: 2), ci, extra)
       .map do |draft, labels, ci_state, rollup|
      { "isDraft" => draft, "headRefOid" => "abc1234def", "labels" => labels.map { { "name" => _1 } },
        "statusCheckRollup" => ([["ci-ok", ci_state]] + rollup).map { |n, c| { "name" => n, "conclusion" => c } } }
    end
  end

  def statuses_arb
    one = Pbt.tuple(Pbt.constant_from(*CONTEXTS), Pbt.constant_from(*STATES), Pbt.constant_from(*LOGINS))
    Pbt.array(one, max: 4).map do |a|
      a.map do |c, s, l|
        { "context" => c, "state" => s, "creator" => { "login" => l } }
      end
    end
  end

  def ci_green?(pull)
    pull["statusCheckRollup"].any? { |c| c["name"] == "ci-ok" && c["conclusion"] == "SUCCESS" }
  end

  # Independent restatement of the spec rules, in the spec's order: [violated?, reason].
  def oracle(pull, statuses)
    rev = statuses.find { |s| s["context"] == "agent-review" }
    login = rev&.dig("creator", "login")
    rules = [
      [pull["isDraft"], "draft PR"],
      [pull["labels"].any? { |l| l["name"] == "needs-human" }, "needs-human label is set"],
      [!ci_green?(pull), "ci-ok is not green"],
      [rev&.fetch("state") != "success", "no clean agent review for abc1234"],
      [login != REVIEWER, "agent-review was not posted by #{REVIEWER}"]
    ]
    rules.find(&:first)&.last || :ok
  end

  def test_verdict_ok_iff_all_rules_hold_and_reasons_name_first_failure
    Pbt.assert(**OPTS) do
      Pbt.property(pr_arb, statuses_arb) do |pr, statuses|
        got = MergeGate.verdict(pr, statuses, reviewer_login: REVIEWER)
        want = oracle(pr, statuses)
        raise "expected #{want.inspect}, got #{got.inspect}" unless got == want
        raise "non-ok verdict must be a non-empty String" unless got == :ok || (got.is_a?(String) && !got.empty?)
      end
    end
  end

  def test_newest_wrong_login_beats_older_bot_success
    pull = { "isDraft" => false, "headRefOid" => "abc1234def", "labels" => [],
             "statusCheckRollup" => [{ "name" => "ci-ok", "conclusion" => "SUCCESS" }] }
    st = [{ "context" => "agent-review", "state" => "success", "creator" => { "login" => "williambeard" } },
          { "context" => "agent-review", "state" => "success", "creator" => { "login" => REVIEWER } }]
    assert_equal "agent-review was not posted by #{REVIEWER}", MergeGate.verdict(pull, st, reviewer_login: REVIEWER)
  end

  def test_ok_is_reachable
    pr = { "isDraft" => false, "headRefOid" => "abc1234def", "labels" => [],
           "statusCheckRollup" => [{ "name" => "ci-ok", "conclusion" => "SUCCESS" }] }
    st = [{ "context" => "agent-review", "state" => "success", "creator" => { "login" => REVIEWER } }]
    assert_equal :ok, MergeGate.verdict(pr, st, reviewer_login: REVIEWER)
  end
end
