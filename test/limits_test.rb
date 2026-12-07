# frozen_string_literal: true

require_relative "test_helper"

class LimitsTest < Minitest::Test
  def test_defaults_and_none
    assert_equal 100 * 1024 * 1024, SheetKit::Limits::DEFAULT.max_bytes
    assert_equal 1_048_576, SheetKit::Limits::DEFAULT.max_rows
    assert_nil SheetKit::Limits::DEFAULT.max_seconds
    assert_equal 1024 * 1024 * 1024, SheetKit::Limits::DEFAULT.max_total_bytes
    assert_equal 64, SheetKit::Limits::DEFAULT.max_depth
    assert_equal 100_000_000, SheetKit::Limits::DEFAULT.max_elements
    assert_equal 10_000_000, SheetKit::Limits::DEFAULT.max_shared_strings
    assert(SheetKit::Limits.none.to_h.values.all?(&:nil?))
  end

  def test_coerce_and_validation
    assert_equal 5, SheetKit::Limits.coerce(max_rows: 5).max_rows
    assert_raises(ArgumentError) { SheetKit::Limits.new(max_rows: 0) }
    assert_raises(ArgumentError) { SheetKit::Limits.coerce(5) }
    assert_raises(ArgumentError) { SheetKit::Limits.new(max_lines: 5) }
  end

  def test_max_bytes_on_a_seekable_source_is_checked_before_reading
    error = assert_raises(SheetKit::LimitExceededError) { rows_of(io("a,b\n" * 10), limits: { max_bytes: 20 }) }

    assert_equal :max_bytes, error.limit
  end

  def test_max_bytes_on_a_forward_only_source
    error = assert_raises(SheetKit::LimitExceededError) do
      rows_of(ForwardOnly.new("a,b\n" * 10), limits: { max_bytes: 20 })
    end

    assert_equal :max_bytes, error.limit
  end

  def test_rows_columns_cells_and_cell_text
    assert_equal :max_rows, limit_error(io("a\nb\nc\n"), max_rows: 2)
    assert_equal :max_columns, limit_error(io("a,b,c\n"), max_columns: 2)
    assert_equal :max_cells, limit_error(io("a,b\nc,d\n"), max_cells: 3)
    assert_equal :max_cell_bytes, limit_error(io("abcdef,x\n"), max_cell_bytes: 4)
    assert_equal :max_cell_bytes, limit_error(io("ééé,x\n"), max_cell_bytes: 4)
  end

  def test_the_clock_leaves_out_the_callers_block
    now = 0.0
    clock = SheetKit::Clock.new(1, now: -> { now })

    clock.outside { now += 10 }
    refute clock.exceeded?
    now += 2
    assert clock.exceeded?
    error = assert_raises(SheetKit::LimitExceededError) { clock.check!(source: "log.csv") }
    assert_equal :max_seconds, error.limit
  end

  private

  def limit_error(source, **limits)
    assert_raises(SheetKit::LimitExceededError) { rows_of(source, limits: limits) }.limit
  end
end
