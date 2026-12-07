# frozen_string_literal: true

require_relative "test_helper"

# Regression tests for the review of the M3 pull request.
class ReviewM3Test < Minitest::Test
  # A clock past its deadline from the second time it is read.
  class Late
    def initialize
      @calls = 0
    end

    def call
      @calls += 1
      @calls == 1 ? 0.0 : 100.0
    end
  end

  # 1. The tokeniser is linear and long codes are General.

  def test_a_long_format_code_is_read_quickly
    assert_faster_than(1) { SheetKit::NumberFormat.new("hm" * 65_536) }
    assert_faster_than(1) { SheetKit::NumberFormat.new("#{'h-m' * 85}\"#{'m' * 200}") }
  end

  def test_a_format_code_over_255_characters_is_general
    at_limit = "yyyy-mm-dd#{'#' * 245}"
    over = "yyyy-mm-dd#{'#' * 246}"

    assert_equal 255, at_limit.size
    assert_equal [:date, "2026-11-16"], typed("46342", at_limit)
    assert_equal [:number, "46342"], typed("46342", over)
    refute_predicate SheetKit::NumberFormat.new(over), :date?
  end

  def test_styles_check_the_clock_after_each_format
    handler = SheetKit::Workbook::Styles.new(part: "xl/styles.xml", limits: SheetKit::Limits::DEFAULT, source_label: nil)
    SheetKit::XML::Parser.parse(StringIO.new(WorkbookBuilder.styles([164, 165], 164 => "h:mm", 165 => "m:ss")), handler,
                                part: "xl/styles.xml", source_label: nil)

    error = assert_raises(SheetKit::LimitExceededError) { handler.result(SheetKit::Clock.new(10, now: Late.new)) }
    assert_equal :max_seconds, error.limit
  end

  def test_number_format_keeps_no_process_wide_cache
    typed("0.5", "h:mm")

    refute SheetKit::NumberFormat.instance_variable_defined?(:@cache)
    refute_respond_to SheetKit::NumberFormat, :for
  end

  # 7. The clock is checked in small parts too.

  def test_a_small_part_checks_the_clock
    xml = "<a>#{'<b/>' * 9}</a>"
    clock = SheetKit::Clock.new(10, now: Late.new)

    error = assert_raises(SheetKit::LimitExceededError) do
      SheetKit::XML::Parser.parse(StringIO.new(xml), SheetKit::XML::Parser::Handler.new, part: "x.xml", source_label: nil,
                                                                                          clock: clock)
    end
    assert_equal :max_seconds, error.limit
  end

  # 2. Exponents are bounded.

  def test_a_zero_with_a_huge_exponent_is_zero
    assert_equal [:number, "0"], typed("0E99999999999999999999", "0")
    assert_equal [:number, "0"], typed("0E900000000", "0")
    assert_equal [:number, "0"], typed("0E5", "0")
    assert_equal "0", SheetKit::Decimal.plain("-0E99999999999999999999")
  end

  def test_a_number_moved_more_than_400_places_is_refused
    ["1E-99999999999999999999", "1E-100000000", "1E-402", "1E402", "12E401"].each do |text|
      error = assert_raises(SheetKit::InvalidFileError, text) { typed(text, "0") }
      assert_match(/out of range/, error.message)
    end
    assert_raises(SheetKit::InvalidFileError) { typed("1E-10000000", "yyyy-mm-dd") }
  end

  def test_a_number_at_the_bound_is_read
    kind, text = typed("1E-401", "0")

    assert_equal :number, kind
    assert_equal "0.#{'0' * 400}1", text
  end

  def test_decimal_plain_never_builds_huge_text
    assert_equal "1E-99999999999999999999", SheetKit::Decimal.plain("1E-99999999999999999999")
    assert_equal "1E900000000", SheetKit::Decimal.plain("1E900000000")
    assert_nil SheetKit::Decimal.rational("1E-900000000")
    assert_equal Rational(15, 1_000_000), SheetKit::Decimal.rational("1.5E-5")
  end

  # 3 and 8. Fractions of a second.

  def test_iso_times_show_every_stored_digit
    assert_equal "0:45.9996", iso("00:00:45.9996")
    assert_equal "1:00:59.9999", iso("01:00:59.9999")
    assert_equal "0:45.123456", iso("00:00:45.123456")
    assert_equal "0:45.123456789", iso("00:00:45.123456789")
    assert_equal "0:45", iso("00:00:45")
  end

  def test_an_iso_time_with_more_than_9_fraction_digits_stays_text
    data = %(<row r="1"><c r="A1" t="d"><v>00:00:45.1234567891</v></c></row>)
    cell = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row.first.cells.first

    assert_equal [:string, "00:00:45.1234567891"], [cell.kind, cell.to_s]
  end

  def test_duration_text_carries_into_the_next_second
    assert_equal "0:45.9996", SheetKit::Duration.text(Rational(459_996, 10_000), nil)
    assert_equal "1:00", SheetKit::Duration.text(Rational(599_999_999_999, 10_000_000_000), nil)
    assert_equal "0:00.333333333", SheetKit::Duration.text(Rational(1, 3), nil)
  end

  def test_a_format_pads_at_most_3_fraction_digits
    assert_equal "0:45.300", SheetKit::Duration.text(Rational(453, 10), SheetKit::NumberFormat.new("mm:ss.0000"))
    assert_equal "0:45.30", SheetKit::Duration.text(Rational(453, 10), SheetKit::NumberFormat.new("mm:ss.00"))
    assert_equal "0:45.3", SheetKit::Duration.text(Rational(453, 10), SheetKit::NumberFormat.new("mm:ss"))
  end

  # 9. No year 10000.

  def test_rounding_past_the_last_day_stays_a_number
    assert_equal [:number, "2958465.9999999999"], typed("2958465.9999999999", "yyyy-mm-dd hh:mm")
    assert_equal [:number, "2957003.9999999999"], typed("2957003.9999999999", "yyyy-mm-dd hh:mm", date1904: true)
    assert_equal [:date_time, "9999-12-31T23:59:59.999"], typed("2958465.99999998843", "yyyy-mm-dd hh:mm")
  end

  # 10. AM/PM is skipped by the minute rule.

  def test_the_minute_rule_skips_am_pm
    format = SheetKit::NumberFormat.new("h AM/PM mm")

    assert_predicate format, :time?
    refute_predicate format, :date?
    assert_equal :hours, format.largest_unit
  end

  # 4. Formula ranges are indexed.

  def test_many_tall_array_ranges_are_cheap
    anchors = (0...2_000).map do |column|
      top = SheetKit::Reference.cell(1, column)
      %(<c r="#{top}"><f t="array" ref="#{top}:#{SheetKit::Reference.cell(1_048_576, column)}">1</f><v>1</v></c>)
    end
    rows = (2..3_001).map do |number|
      cells = (2_000...2_010).map { |column| %(<c r="#{SheetKit::Reference.cell(number, column)}"><v>1</v></c>) }.join
      %(<row r="#{number}">#{cells}</row>)
    end
    file = WorkbookBuilder.build({ "Log" => %(<row r="1">#{anchors.join}</row>#{rows.join}) })

    assert_faster_than(5) { SheetKit::Reader.new(io(file)).each_row { |_row| nil } }
    covered = SheetKit::Reader.new(io(file)).each_row.find { |row| row.number == 9 }[0]
    assert_nil covered.formula_type
  end

  def test_array_ranges_still_cover_their_cells
    data = %(<row r="1"><c r="B1"><f t="array" ref="B1:C2">1</f><v>1</v></c><c r="E1"><f t="array" ref="E1:E3">2</f><v>2</v></c></row>) +
           %(<row r="2"><c r="A2"><v>0</v></c><c r="C2"><v>1</v></c><c r="D2"><v>0</v></c><c r="E2"><v>2</v></c></row>) +
           %(<row r="3"><c r="C3"><v>0</v></c><c r="E3"><v>2</v></c></row>)
    rows = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row.to_a

    assert_equal [nil, "B1:C2", nil, "E1:E3"], rows[1].cells.map(&:array_formula_range)
    assert_equal [nil, "E1:E3"], rows[2].cells.map(&:array_formula_range)
  end

  def test_overlapping_formula_ranges_are_refused
    data = %(<row r="1"><c r="A1"><f t="array" ref="A1:B2">1</f><v>1</v></c><c r="B1"><f t="array" ref="B1:B1">2</f><v>2</v></c></row>) +
           %(<row r="2"><c r="C2"><f t="array" ref="C2:D3">1</f><v>1</v></c><c r="D2"><f t="array" ref="D2:E2">1</f><v>1</v></c></row>)
    error = assert_raises(SheetKit::InvalidFileError) do
      SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row { |_row| nil }
    end

    assert_match(/overlap/, error.message)
    assert_equal "D2", error.reference
  end

  def test_a_formula_range_starts_at_its_cell
    data = %(<row r="1"><c r="A1"><f t="array" ref="B1:B2">1</f><v>1</v></c></row>)
    error = assert_raises(SheetKit::InvalidFileError) do
      SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row { |_row| nil }
    end

    assert_match(/does not start at its cell/, error.message)
  end

  # 5. Hidden columns are merged once.

  def test_many_hidden_column_ranges_are_cheap
    cols = %(<col min="1" max="16384" hidden="1"/>) * 20_000
    file = WorkbookBuilder.build({ "Log" => { data: "", before: "<cols>#{cols}</cols>" } })

    hidden = nil
    assert_faster_than(1) { hidden = SheetKit::Reader.new(io(file)).sheets.first.hidden_columns }
    assert_equal (0...16_384).to_a, hidden
  end

  def test_hidden_column_ranges_are_merged_in_order
    cols = %(<col min="5" max="6" hidden="1"/><col min="1" max="2" hidden="1"/><col min="2" max="5" hidden="true"/>) +
           %(<col min="9" max="9" hidden="0"/><col min="12" hidden="1"/>)
    file = WorkbookBuilder.build({ "Log" => { data: "", before: "<cols>#{cols}</cols>" } })

    assert_equal [0, 1, 2, 3, 4, 5, 11], SheetKit::Reader.new(io(file)).sheets.first.hidden_columns
  end

  private

  # [kind, to_s] of one cell holding text under a custom format code.
  def typed(text, code, date1904: false)
    styles = WorkbookBuilder.styles([0, 164], 164 => code)
    data = %(<row r="1"><c r="A1" s="1"><v>#{text}</v></c></row>)
    cell = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }, styles: styles, date1904: date1904)))
                           .each_row.first.cells.first
    [cell.kind, cell.to_s]
  end

  def iso(text)
    data = %(<row r="1"><c r="A1" t="d"><v>#{text}</v></c></row>)
    cell = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row.first.cells.first
    assert_equal :time, cell.kind
    cell.to_s
  end

  def assert_faster_than(seconds)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    assert_operator elapsed, :<, seconds, "took #{elapsed.round(2)} s"
  end
end
