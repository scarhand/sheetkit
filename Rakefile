# frozen_string_literal: true

require "bundler/gem_tasks"
require "rake/testtask"

Rake::TestTask.new(:test) do |task|
  task.libs << "lib"
  task.pattern = "test/**/*_test.rb"
end

desc "Run more fuzz cases (FUZZ_RUNS, default 20000; FUZZ_SEED)"
task :fuzz do
  ENV["FUZZ_RUNS"] ||= "20000"
  ruby "-Ilib", "-Itest", "test/fuzz_test.rb"
end

desc "Time reading a synthetic 100,000-row sheet (BENCH_ROWS)"
task :bench do
  ruby "-Ilib", "-Itest", "benchmark/read.rb"
end

task default: :test
