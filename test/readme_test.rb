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
    readme = File.read(File.join(ROOT, "README.md"))
    %w[from args valid_return? register json configure].each { assert_includes readme, "Flurry.#{_1}" }
  end
end
