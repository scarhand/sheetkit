# frozen_string_literal: true

require_relative "lib/sheetkit/version"

Gem::Specification.new do |spec|
  spec.name = "sheetkit"
  spec.version = SheetKit::VERSION
  spec.authors = ["The sheetkit contributors"]
  spec.summary = "A read-only, streaming Ruby reader for CSV, TSV, .xlsx and .xlsm files"
  spec.description = "Reads spreadsheets safely and lazily, keeping every value as stored next to a typed value, " \
                     "with times kept to the second and macros, external links and formulas never run."
  spec.homepage = "https://github.com/scarhand/sheetkit"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.1"
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }
  spec.files = Dir.chdir(__dir__) do
    Dir["lib/**/*.rb", "README.md", "SPECIFICATION.md", "CHANGELOG.md", "LICENSE"]
  end
  spec.require_paths = ["lib"]

  spec.add_dependency "csv", ">= 3.2.3", "< 4"
  spec.add_dependency "nokogiri", "~> 1.18"
  spec.add_dependency "rubyzip", "~> 3.0"
  spec.add_development_dependency "minitest", ">= 5.0", "< 7.0"
  spec.add_development_dependency "rake", "~> 13.0"
end
