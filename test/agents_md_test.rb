# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "open3"

class AgentsMdTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/check-agents-md", __dir__)

  def run_check(body)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/AGENTS.md", "# T\n\n## Commands\n\n#{body}\n## Next\n\n```sh\nfalse\n```\n")
      Dir.chdir(dir) { Open3.capture2e(SCRIPT, "#{dir}/AGENTS.md") }
    end
  end

  def test_runs_each_command_and_ignores_other_sections
    out, status = run_check("```sh\ntouch ran_a   # note\necho hi > ran_b\n```\n")
    assert status.success?, out
    assert_includes out, "$ echo hi > ran_b"
  end

  def test_failing_command_fails
    _, status = run_check("```bash\ntrue\nfalse\n```\n")
    refute status.success?
  end

  def test_no_ci_block_and_line_are_skipped
    out, status = run_check("```sh\n# no-ci\nfalse\n```\n\n```sh\nfalse   # no-ci\ntrue\n```\n")
    assert status.success?, out
    refute_includes out, "$ false"
  end

  def test_repo_agents_md_has_commands
    assert_includes File.read(File.expand_path("../AGENTS.md", __dir__)), "rake bench:shrink"
  end
end
