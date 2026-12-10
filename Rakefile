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

desc "Run RuboCop"
task(:lint) { sh "bundle exec rubocop" }

desc "Run Sorbet"
task(:typecheck) { sh "bundle exec srb tc" }

task default: %i[boundary test lint typecheck]
