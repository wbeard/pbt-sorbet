# frozen_string_literal: true

# Pure merge-gate decision: no I/O. Returns :ok or the abort reason for the first failed rule.
module MergeGate
  module_function

  def verdict(pull, statuses, reviewer_login:)
    head = pull.fetch("headRefOid")
    labels = pull.fetch("labels").map { _1["name"] }
    return "draft PR" if pull["isDraft"]
    return "needs-human label is set" if labels.include?("needs-human")
    return "ci-ok is not green" unless ci_ok?(pull.fetch("statusCheckRollup"))

    # statuses are newest first; only the newest agent-review counts
    review = statuses.find { _1["context"] == "agent-review" }
    return "no clean agent review for #{head[0, 7]}" unless review && review["state"] == "success"
    return "agent-review was not posted by #{reviewer_login}" unless review.dig("creator", "login") == reviewer_login

    :ok
  end

  def ci_ok?(rollup)
    rollup.any? { _1["name"] == "ci-ok" && _1["conclusion"] == "SUCCESS" }
  end
end
