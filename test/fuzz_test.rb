# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/fuzzer"

# A fixed number of fuzz cases with every run; rake fuzz runs more
# (FUZZ_RUNS, FUZZ_SEED).
class FuzzTest < Minitest::Test
  RUNS = Integer(ENV.fetch("FUZZ_RUNS", "300"))
  SEED = Integer(ENV.fetch("FUZZ_SEED", "20261208"))
  MAX_SECONDS = 15

  def test_mutated_inputs_read_or_raise_a_sheetkit_error
    outcomes = Hash.new(0)
    RUNS.times do |index|
      description, bytes = Fuzzer.input(SEED, index)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      begin
        outcomes[Fuzzer.exercise(bytes)] += 1
      rescue StandardError => e
        flunk "FUZZ_SEED=#{SEED} case #{index} (#{description}): #{e.class}: #{e.message}\n#{e.backtrace.first(5).join("\n")}"
      end
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      assert_operator elapsed, :<, MAX_SECONDS, "FUZZ_SEED=#{SEED} case #{index} (#{description}) took #{elapsed.round(1)} s"
    end
    assert outcomes[:read].positive?, "no mutated input was read: #{outcomes}"
  end
end
