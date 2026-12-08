# frozen_string_literal: true

require_relative "test_helper"

# Number formats, serials and canonical text (SPECIFICATION.md, 6.4, 6.5).
class NumberFormatTest < Minitest::Test
  BUILT_IN = SheetKit::Workbook::Styles::BUILT_IN

  # ECMA-376 Part 1, 18.8.30, "All Languages".
  def test_every_built_in_id
    expected = {
      0 => "General", 1 => "0", 2 => "0.00", 3 => "#,##0", 4 => "#,##0.00", 9 => "0%", 10 => "0.00%",
      11 => "0.00E+00", 12 => "# ?/?", 13 => "# ??/??", 14 => "mm-dd-yy", 15 => "d-mmm-yy", 16 => "d-mmm",
      17 => "mmm-yy", 18 => "h:mm AM/PM", 19 => "h:mm:ss AM/PM", 20 => "h:mm", 21 => "h:mm:ss",
      22 => "m/d/yy h:mm", 37 => "#,##0 ;(#,##0)", 38 => "#,##0 ;[Red](#,##0)", 39 => "#,##0.00;(#,##0.00)",
      40 => "#,##0.00;[Red](#,##0.00)", 45 => "mm:ss", 46 => "[h]:mm:ss", 47 => "mmss.0", 48 => "##0.0E+0", 49 => "@"
    }
    assert_equal expected, BUILT_IN

    kinds = BUILT_IN.transform_values { |code| kind_of(code) }
    assert_equal(%i[number] * 5 + %i[percent percent] + %i[number] * 3, kinds.values_at(0, 1, 2, 3, 4, 9, 10, 11, 12, 13))
    assert_equal %i[date date date date], kinds.values_at(14, 15, 16, 17)
    assert_equal %i[time time time time date_time], kinds.values_at(18, 19, 20, 21, 22)
    assert_equal %i[number number number number], kinds.values_at(37, 38, 39, 40)
    assert_equal %i[time elapsed time number number], kinds.values_at(45, 46, 47, 48, 49)
  end

  def test_ids_without_a_code_are_never_dates
    styles = WorkbookBuilder.styles([5, 27, 30, 50, 164])
    data = %(<row r="1">#{(0..4).map { |s| %(<c r="#{SheetKit::Reference.cell(1, s)}" s="#{s}"><v>46342</v></c>) }.join}</row>)

    cells = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }, styles: styles))).each_row.first.cells
    assert_equal [nil] * 5, cells.map(&:number_format)
    assert_equal [:number] * 5, cells.map(&:kind)
  end

  def test_a_custom_format_wins_over_the_built_in_meaning
    assert_equal ["yyyy-mm-dd", :date], typed("46342", "yyyy-mm-dd", id: 14).values_at(0, 1)
    assert_equal ["0.0", :number], typed("46342", "0.0", id: 14).values_at(0, 1)
    assert_equal ["0.0", :number], typed("46342", "0.0", id: 22).values_at(0, 1)
  end

  def test_the_tokeniser
    {
      "yyyy-mm-dd" => :date, "d-mmm" => :date, "mmmm" => :date, "m" => :date, "ge.m.d" => :date, "bbbb" => :date,
      "e" => :date, "[$-F800]dddd, mmmm dd" => :date, "[$-411]ge.m.d" => :date,
      "h:mm" => :time, "m:ss" => :time, "mm:ss" => :time, "h \"h\" mm" => :time, "hh:mm AM/PM" => :time,
      "h A/P" => :time, "[$-F400]h:mm:ss" => :time, "mm\\:ss" => :time, "mm\"'\"ss" => :time,
      "[h]:mm" => :elapsed, "[hh]:mm:ss" => :elapsed, "[m]:ss" => :elapsed, "[mm]:ss" => :elapsed, "[s]" => :elapsed,
      "[ss].00" => :elapsed,
      "m/d/yy h:mm" => :date_time, "yyyy-mm-dd hh:mm:ss" => :date_time, "d/m/yyyy h:mm:ss" => :date_time,
      "General" => :number, "general" => :number, "0.00E+00" => :number, "0.0e-0" => :number, "#,##0.00" => :number,
      "\"days\" 0" => :number, "0 \"mm\"" => :number, "0\\d" => :number, "_(0_)" => :number, "0* " => :number,
      "[Red]0.0" => :number, "[$€-413] #,##0.00" => :number, "[DBNum1]0" => :number, "@" => :number,
      "0;[Red]yyyy" => :number, "0%" => :percent, "0.0%;-0.0%" => :percent, "\"%\"0" => :number, "[%]0" => :number,
      "0\\%" => :number
    }.each { |code, kind| assert_equal kind, kind_of(code), code }
  end

  def test_minutes_or_months
    assert_equal :hours, SheetKit::NumberFormat.new("h:mm").largest_unit
    assert_equal :minutes, SheetKit::NumberFormat.new("mm:ss").largest_unit
    assert_equal :minutes, SheetKit::NumberFormat.new("mm\" min \"ss").largest_unit
    assert_equal :hours, SheetKit::NumberFormat.new("[h]\"h\"mm").largest_unit
    refute_predicate SheetKit::NumberFormat.new("yyyy-mm"), :time?
    assert_predicate SheetKit::NumberFormat.new("mmm:ss"), :date?
  end

  def test_fraction_digits
    assert_equal 2, SheetKit::NumberFormat.new("m:ss.00").fraction_digits
    assert_equal 1, SheetKit::NumberFormat.new("[s].0").fraction_digits
    assert_equal 0, SheetKit::NumberFormat.new("m:ss").fraction_digits
  end

  def test_both_epochs_of_the_1900_system_and_29_february
    assert_equal Date.new(1900, 1, 1), typed("1")[2]
    assert_equal Date.new(1900, 2, 28), typed("59")[2]
    assert_equal [:number, 60], typed("60")[1..2]
    assert_equal [:number, 60.5], typed("60.5")[1..2]
    assert_equal Date.new(1900, 3, 1), typed("61")[2]
    assert_equal Date.new(2026, 11, 16), typed("46342")[2]
  end

  def test_the_ends_of_the_valid_range
    assert_equal [:number, 0], typed("0")[1..2]
    assert_equal Date.new(9999, 12, 31), typed("2958465")[2]
    assert_equal [:number, 2_958_466], typed("2958466")[1..2]
    assert_equal [:number, -1], typed("-1")[1..2]
    assert_equal [:number, -0.5], typed("-0.5", "h:mm")[1..2]
  end

  def test_the_1904_system
    assert_equal Date.new(1904, 1, 1), typed("0", date1904: true)[2]
    assert_equal Date.new(2026, 11, 16), typed("44880", date1904: true)[2]
    assert_equal Date.new(9999, 12, 31), typed("2957003", date1904: true)[2]
    assert_equal :number, typed("2957004", date1904: true)[1]
  end

  def test_dates_with_fractions_and_times_of_a_day_or_more
    assert_equal [:date_time, "2026-11-16T07:30:00"], typed("46342.3125").values_at(1, 3)
    assert_equal [:date_time, "2026-11-16T07:30:00"], typed("46342.3125", "h:mm").values_at(1, 3)
    assert_equal [:time, 108_000, "30:00:00"], typed("1.25", "[h]:mm").values_at(1, 2, 3)
  end

  def test_rounding_to_the_millisecond_and_to_the_next_day
    assert_equal [:time, 92, "1:32"], typed("0.00106481481481481", "m:ss").values_at(1, 2, 3)
    assert_equal [86_400, "24:00:00"], typed("0.99999999999", "h:mm:ss").values_at(2, 3)
    assert_equal "2026-11-17T00:00:00", typed("46342.9999999999", "yyyy-mm-dd h:mm").last
    assert_equal Rational(1, 2), typed("0.00000578703703703704", "[s].0")[2] # 0.5 s
    assert_equal Rational(1, 1000), typed("0.0000000115740740740741", "[s].000")[2] # 1 ms
    # Ties go to the even millisecond.
    assert_equal 0, SheetKit::Serial.seconds(Rational(5, 10_000) / 86_400)
    assert_equal Rational(2, 1000), SheetKit::Serial.seconds(Rational(15, 10_000) / 86_400)
    assert_equal Rational(2, 1000), SheetKit::Serial.seconds(Rational(25, 10_000) / 86_400)
  end

  def test_canonical_time_text
    {
      ["0.00106481481481481", "m:ss"] => "1:32", ["0.000520833333333333", "m:ss"] => "0:45",
      ["1.09375", "[h]:mm:ss"] => "26:15:00", ["0.0520833333333333", "[mm]:ss"] => "75:00",
      ["0.0520833333333333", "[s]"] => "4500", ["0.000524305555555556", "ss.00"] => "0:45.30",
      ["0.000524305555555556", "m:ss"] => "0:45.3", ["0.0423611111111111", "m:ss"] => "1:01:00",
      ["0.0423611111111111", "mm:ss"] => "1:01:00", ["0.3125", "h:mm"] => "7:30:00",
      ["0.000524305555555556", "[s].00"] => "45.30", ["0.0000057870370370", "m:ss.000"] => "0:00.500"
    }.each { |(value, code), text| assert_equal text, typed(value, code).last, "#{value} #{code}" }
  end

  def test_canonical_number_and_percentage_text
    assert_equal "57.5", typed("57.5", "0.00").last
    assert_equal "100", typed("100", "#,##0").last
    assert_equal "0.000015", typed("1.5E-5", "0.00E+00").last
    assert_equal "0", typed("-0", "0").last
    assert_equal "0.30000000000000004", typed("0.30000000000000004", "0.0").last
    assert_equal "85%", typed("0.85", "0%").last
    assert_equal "7.5%", typed("0.075", "0.0%").last
    assert_equal "-120%", typed("-1.2", "0%").last
  end

  # Regressions from the comparison with xsv and roo that led to this gem.
  def test_what_other_readers_got_wrong
    assert_equal "1:32", typed("0.00106481481481481", "m:ss").last
    assert_equal "57.5", typed("57.5", "0").last
    assert_equal "31:40:00", typed("1.31944444444444", "[h]:mm:ss").last
  end

  def test_iso_times_without_a_format
    data = %(<row r="1"><c r="A1" t="d"><v>00:01:32</v></c><c r="B1" t="d"><v>07:30:00</v></c></row>)
    cells = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row.first.cells

    assert_equal ["1:32", "7:30:00"], cells.map(&:to_s)
  end

  # Numbers saves a time typed as 0:04:18 with the day it was typed, under a
  # time-only format; re-saving a time stored without a day gives serial 1.
  def test_shows_date
    {
      ["46364.002986111111", "h:mm:ss"] => [:date_time, false], ["1.002986111111111", "h:mm:ss"] => [:date_time, false],
      ["46364.3125", "h:mm AM/PM"] => [:date_time, false], ["46364.3125", "[$-F400]h:mm:ss"] => [:date_time, false],
      ["46364.3125", "yyyy-m-d h:mm"] => [:date_time, true], ["46364.3125", "yyyy-mm-dd"] => [:date_time, true],
      ["46364", "yyyy-mm-dd"] => [:date, true], ["0.002986111111111111", "h:mm:ss"] => [:time, false],
      ["1.09375", "[h]&quot;h&quot; m&quot;m&quot;"] => [:time, false], ["46364", "0.00"] => [:number, false]
    }.each do |(value, code), (kind, shows)|
      cell = typed_cell(value, code)
      assert_equal [kind, shows], [cell.kind, cell.shows_date?], "#{value} #{code}"
    end

    cell = typed_cell("46364.002986111111", "h:mm:ss")
    assert_equal "2026-12-08T00:04:18", cell.to_s
    assert_equal 258, cell.value.seconds
  end

  def test_shows_date_of_iso_values_and_cells_without_a_format
    data = %(<row r="1"><c r="A1" t="d"><v>2026-12-08T07:30:00</v></c><c r="B1" t="d" s="1"><v>2026-12-08T07:30:00</v></c>) +
           %(<c r="C1" t="d"><v>2026-12-08</v></c><c r="D1" t="s"><v>0</v></c><c r="E1"/></row>)
    styles = WorkbookBuilder.styles([0, 20])
    cells = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }, styles: styles, shared: ["x"])))
                            .each_row.first.cells
    assert_equal [true, false, true, false, false], cells.map(&:shows_date?)

    csv = SheetKit::Reader.new(io("2026-12-08,7:30\n")).each_row.first.cells
    assert_equal [false, false], csv.map(&:shows_date?)
  end

  private

  def typed_cell(text, code)
    styles = WorkbookBuilder.styles([0, 164], 164 => code)
    data = %(<row r="1"><c r="A1" s="1"><v>#{text}</v></c></row>)
    SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }, styles: styles))).each_row.first.cells.first
  end

  # [number_format, kind, value, to_s] of one cell holding text under a
  # custom format code with id (yyyy-mm-dd by default).
  def typed(text, code = "yyyy-mm-dd", id: 164, date1904: false)
    styles = WorkbookBuilder.styles([0, id], id => code)
    data = %(<row r="1"><c r="A1" s="1"><v>#{text}</v></c></row>)
    cell = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }, styles: styles, date1904: date1904)))
                           .each_row.first.cells.first
    [cell.number_format, cell.kind, cell.value, cell.to_s]
  end

  def kind_of(code)
    format = SheetKit::NumberFormat.new(code)
    return :percent if format.percent?
    return :elapsed if format.elapsed?
    return :date_time if format.date? && format.time?
    return :date if format.date?
    return :time if format.time?

    :number
  end
end
