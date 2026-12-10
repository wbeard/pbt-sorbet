# frozen_string_literal: true

require_relative "lib/pbt-sorbet/version"

Gem::Specification.new do |spec|
  spec.name = "pbt-sorbet"
  # Build-time only: the release workflow sets this for betas (never read in lib/; PbtSorbet::VERSION stays the base).
  spec.version = ENV.fetch("PBT_SORBET_GEM_VERSION", PbtSorbet::VERSION)
  spec.authors = ["pbt-sorbet contributors"]
  spec.summary = "Compile Sorbet types into pbt arbitraries."
  spec.homepage = "https://github.com/wbeard/pbt-sorbet"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir["lib/**/*.rb", "README.md", "CHANGELOG.md", "LICENSE.txt"]
  spec.require_paths = ["lib"]
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.add_dependency "pbt", ">= 1.0", "< 2"
  spec.add_dependency "sorbet-runtime", ">= 0.5.9767"

  spec.add_development_dependency "minitest"
  spec.add_development_dependency "mutant"
  spec.add_development_dependency "mutant-minitest"
  spec.add_development_dependency "prism", ">= 1.0"
  spec.add_development_dependency "rake"
  spec.add_development_dependency "rubocop"
  spec.add_development_dependency "rubocop-performance"
  spec.add_development_dependency "rubocop-sorbet"
  spec.add_development_dependency "simplecov"
  spec.add_development_dependency "sorbet"
  spec.add_development_dependency "tapioca"
end
