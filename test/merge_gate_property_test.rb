# frozen_string_literal: true

require "test_helper"
require_relative "../bin/lib/merge_gate"

class MergeGatePropertyTest < Minitest::Test
  REVIEWER = "flurry-reviewer[bot]"
  SEED = ENV.fetch("FLURRY_TEST_SEED", nil)&.to_i
  OPTS = SEED ? { seed: SEED } : {}.freeze

  LABELS = ["needs-human", "bug", "ready", "needs-human "].freeze
  CHECKS = %w[ci-ok lint test ci-ok2 Ci-Ok].freeze
  CONCLUSIONS = %w[SUCCESS FAILURE CANCELLED SKIPPED].freeze
  CONTEXTS = %w[agent-review ci/other agent-review2].freeze
  STATES = %w[success failure pending error].freeze
  LOGINS = [REVIEWER, "williambeard", "someone", "flurry-reviewer"].freeze

  def pr_arb
    Pbt.tuple(Pbt.boolean, Pbt.array(Pbt.constant_from(*LABELS), max: 3),
              Pbt.array(Pbt.tuple(Pbt.constant_from(*CHECKS), Pbt.constant_from(*CONCLUSIONS)), max: 5))
       .map do |draft, labels, rollup|
      { "isDraft" => draft, "headRefOid" => "abc1234def", "labels" => labels.map { { "name" => _1 } },
        "statusCheckRollup" => rollup.map { |n, c| { "name" => n, "conclusion" => c } } }
    end
  end

  def statuses_arb
    one = Pbt.tuple(Pbt.constant_from(*CONTEXTS), Pbt.constant_from(*STATES), Pbt.constant_from(*LOGINS))
    Pbt.array(one, max: 5).map do |a|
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

  def test_ok_is_reachable
    pr = { "isDraft" => false, "headRefOid" => "abc1234def", "labels" => [],
           "statusCheckRollup" => [{ "name" => "ci-ok", "conclusion" => "SUCCESS" }] }
    st = [{ "context" => "agent-review", "state" => "success", "creator" => { "login" => REVIEWER } }]
    assert_equal :ok, MergeGate.verdict(pr, st, reviewer_login: REVIEWER)
  end
end
