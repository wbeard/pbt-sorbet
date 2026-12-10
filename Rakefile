# frozen_string_literal: true

require "bundler/gem_tasks"
require "rake/testtask"
require "json"

$LOAD_PATH.unshift File.expand_path("test", __dir__), File.expand_path("lib", __dir__)

Rake::TestTask.new(:test) do |t|
  t.libs << "test" << "lib"
  t.test_files = FileList["test/**/*_test.rb"].exclude("test/boundary_test.rb", "test/performance_test.rb")
end

Rake::TestTask.new("test:shrink") do |t|
  t.libs << "test" << "lib"
  t.test_files = FileList["test/shrink/*_test.rb"]
end

Rake::TestTask.new(:performance) do |t|
  t.libs << "test" << "lib"
  t.test_files = FileList["test/performance_test.rb"]
end

Rake::TestTask.new(:boundary) do |t|
  t.libs << "test" << "lib"
  t.test_files = FileList["test/boundary_test.rb"]
end

desc "Run property tests (test/properties/*_test.rb); an empty set passes"
task :properties do
  files = Dir["test/properties/*_test.rb"]
  ruby "-Itest", "-Ilib", "-e", "ARGV.each { require File.expand_path(_1) }", *files unless files.empty?
end

desc "Run RuboCop"
task(:lint) { sh "bundle exec rubocop" }

desc "Run Sorbet"
task(:typecheck) { sh "bundle exec srb tc" }

namespace :bench do
  baseline = "bench/shrink_baseline.json"

  desc "Write bench/shrink_baseline.json from the current shrink numbers"
  task "shrink:record" do
    require "support/shrink_bench"
    File.write(baseline, "#{JSON.pretty_generate(ShrinkBench.results)}\n")
    puts "wrote #{baseline}"
  end

  desc "Print shrink steps and ms per case; fail if steps exceed baseline by >50%"
  task :shrink do
    require "support/shrink_bench"
    abort "shrink benchmark regressed" if ShrinkBench.regressed?(JSON.parse(File.read(baseline)))
  end
end

task default: %i[boundary test lint typecheck]
