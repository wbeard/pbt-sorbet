# frozen_string_literal: true

require "test_helper"
require "open3"

class ReadmeTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_readme_blocks_run
    out, status = Open3.capture2e(RbConfig.ruby, File.join(ROOT, "bin/check-readme"), chdir: ROOT)
    assert status.success?, out
  end

  def test_readme_mentions_every_public_function
    headings = File.read(File.join(ROOT, "README.md")).scan(/^## (.+)$/).flatten
    %w[from args valid_return? register json].each { assert_includes headings, "PbtSorbet.#{_1}" }
    assert_includes headings, "Configuration"
  end
end
