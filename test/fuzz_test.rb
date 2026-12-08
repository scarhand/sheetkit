# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/fuzzer"

# A fixed number of fuzz cases with every run; rake fuzz runs more
# (FUZZ_RUNS, FUZZ_SEED).
class FuzzTest < Minitest::Test
  RUNS = Integer(ENV.fetch("FUZZ_RUNS", "300"))
  SEED = Integer(ENV.fetch("FUZZ_SEED", "20261208"))
  # The slowest case takes a few milliseconds; Fuzzer::LIMITS allows 5 s.
  MAX_SECONDS = 1
  TIMED_OUT = [SheetKit::LimitExceededError, :max_seconds].freeze

  def test_mutated_inputs_read_or_raise_a_sheetkit_error
    outcomes = Hash.new(0)
    RUNS.times do |index|
      description, bytes = Fuzzer.input(SEED, index)
      outcomes[check_case("FUZZ_SEED=#{SEED} case #{index} (#{description})") { Fuzzer.exercise(bytes) }] += 1
    end
    assert outcomes[:read].positive?, "no mutated input was read: #{outcomes}"
  end

  def test_a_case_that_reaches_the_time_limit_fails
    assert_raises(Minitest::Assertion) { check_case("stub") { TIMED_OUT } }
  end

  def test_a_slow_case_fails
    assert_raises(Minitest::Assertion) { check_case("stub") { sleep(MAX_SECONDS + 0.1) && :read } }
  end

  def test_a_stack_overflow_names_the_case
    error = assert_raises(Minitest::Assertion) { check_case("case 7") { raise SystemStackError, "deep" } }
    assert_match(/case 7.*SystemStackError/, error.message)
  end

  private

  # The outcome of one case, which must read or raise a SheetKit::Error
  # other than the time limit, within MAX_SECONDS.
  def check_case(name)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    begin
      outcome = yield
    rescue StandardError, SystemStackError => e
      flunk "#{name}: #{e.class}: #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}"
    end
    flunk "#{name} hit max_seconds" if outcome == TIMED_OUT
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    assert_operator elapsed, :<, MAX_SECONDS, "#{name} took #{elapsed.round(1)} s"
    outcome
  end
end
