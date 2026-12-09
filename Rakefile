# frozen_string_literal: true

require "bundler/gem_tasks"
require "rake/testtask"

Rake::TestTask.new(:test) do |t|
  t.libs << "test" << "lib"
  t.test_files = FileList["test/**/*_test.rb"].exclude("test/boundary_test.rb")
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

task default: %i[boundary test lint typecheck]
