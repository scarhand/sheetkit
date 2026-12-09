# frozen_string_literal: true

require_relative "test_helper"

# Reader.new(evaluate:) over whole workbooks (SPECIFICATION.md, section
# 6.7): the passes, typed results, reasons and limits.
class EvaluationTest < Minitest::Test
  def row(number, cells)
    %(<row r="#{number}">#{cells}</row>)
  end

  def cell(reference, formula = nil, value: nil, type: nil, style: nil, extra: "")
    attributes = +%( r="#{reference}")
    attributes << %( t="#{type}") if type
    attributes << %( s="#{style}") if style
    inner = +""
    if formula
      inner << "<f#{extra}>#{formula.encode(xml: :text)}</f>"
    elsif !extra.empty?
      inner << "<f#{extra}/>"
    end
    inner << "<v>#{value}</v>" if value
    "<c#{attributes}>#{inner}</c>"
  end

  def reader(sheets, evaluate: true, styles: nil, limits: SheetKit::Limits::DEFAULT, **options)
    SheetKit::Reader.new(StringIO.new(WorkbookBuilder.build(sheets, styles: styles, **options)), evaluate: evaluate,
                                                                                               limits: limits)
  end

  # reference => cell of a sheet's rows.
  def cells(reader, sheet = 0)
    reader.each_row(sheet).flat_map(&:cells).to_h { |found| [found.reference, found] }
  end

  # reference => to_s, or the reason in parentheses.
  def shown(reader, sheet = 0)
    cells(reader, sheet).transform_values { |found| found.not_evaluated_reason ? "(#{found.not_evaluated_reason})" : found.to_s }
  end

  def log
    row(1, cell("A1", value: 2) + cell("B1", value: 3) + cell("C1", "SUM(A1:B1)") + cell("D1", "C1*2", value: 99)) +
      row(2, cell("A2", "D1+1") + cell("B2", "NOW()"))
  end

  def test_off_by_default
    found = cells(reader({ "Log" => log }, evaluate: false))

    assert_equal :empty, found["C1"].kind
    refute found["C1"].computed?
    assert_nil found["C1"].not_evaluated_reason
    assert_nil found["B2"].not_evaluated_reason
    assert_equal 99, found["D1"].value
  end

  def test_computed_cells
    found = cells(reader({ "Log" => log }))
    sum = found["C1"]

    assert_equal [:number, 5.0, nil, "5"], [sum.kind, sum.value, sum.raw_value, sum.to_s]
    assert sum.computed?
    refute sum.cached?
    assert sum.missing_result?
    assert_nil sum.not_evaluated_reason
    assert_equal "SUM(A1:B1)", sum.formula
    assert_equal 100.0, found["A2"].value, "a saved result is used, not recomputed"
    refute found["D1"].computed?
    refute found["A1"].computed?
    assert_equal [:empty, :function, false], [found["B2"].kind, found["B2"].not_evaluated_reason, found["B2"].computed?]
  end

  def test_results_are_typed_by_their_format
    styles = WorkbookBuilder.styles([0, 9, 14, 164, 165, 166], 164 => "[h]:mm", 165 => "h:mm", 166 => "yyyy-mm-dd hh:mm")
    data = row(1, cell("A1", value: "46365") + cell("B1", "0.1+0.2") + cell("C1", "1/8", style: 1) +
                  cell("D1", "A1+1", style: 2) + cell("E1", "25/24", style: 3) + cell("F1", "1/4", style: 4) +
                  cell("G1", "A1+0.5", style: 5) + cell("H1", "1E20") + cell("I1", "-A1", style: 2))
    found = cells(reader({ "Log" => data }, styles: styles))

    assert_equal "0.30000000000000004", found["B1"].to_s
    assert_equal "12.5%", found["C1"].to_s
    assert_equal [:date, Date.new(2026, 12, 10)], [found["D1"].kind, found["D1"].value]
    assert_equal [:time, 90_000, true, "25:00:00"], [found["E1"].kind, found["E1"].value, found["E1"].elapsed?, found["E1"].to_s]
    assert_equal [:time, 21_600], [found["F1"].kind, found["F1"].value]
    assert_equal [:date_time, "2026-12-09T12:00:00"], [found["G1"].kind, found["G1"].to_s]
    assert_equal "100000000000000000000", found["H1"].to_s
    assert_equal [:number, "-46365"], [found["I1"].kind, found["I1"].to_s], "a negative serial is a number"
    assert(found.values_at("B1", "C1", "D1", "E1", "F1", "G1", "H1").all?(&:computed?))
  end

  def test_text_booleans_and_errors
    data = row(1, cell("A1", value: "0", type: "s") + cell("B1", "+A1") + cell("C1", "A1=\"squat\"") +
                  cell("D1", "1/0") + cell("E1", "IF(D1,1,2)") + cell("F1", "#N/A"))
    found = cells(reader({ "Log" => data }, shared: ["Squat"]))

    assert_equal [:string, "Squat"], [found["B1"].kind, found["B1"].value]
    assert_equal [:boolean, true, "TRUE"], [found["C1"].kind, found["C1"].value, found["C1"].to_s]
    assert_equal [:error, "#DIV/0!"], [found["D1"].kind, found["D1"].value]
    assert found["D1"].computed?
    assert_nil found["D1"].not_evaluated_reason, "a computed error is a result"
    assert_equal "#DIV/0!", found["E1"].to_s
    assert_equal "#N/A", found["F1"].to_s
  end

  def test_referenced_values
    styles = WorkbookBuilder.styles([0, 14])
    data = row(1, cell("A1", value: "46365", style: 1) + cell("B1", value: "TRUE", type: "b") +
                  cell("C1", value: "1", type: "b") + cell("D1", value: "#N/A", type: "e") +
                  cell("E1", value: "2026-12-09", type: "d") + cell("F1", value: "-0") + cell("G1", value: " 1.5E1 ")) +
           row(2, cell("A2", "A1+1") + cell("B2", "C1+1") + cell("C2", "D1") + cell("D2", "E1") + cell("E2", "F1") +
                  cell("F2", "G1*2") + cell("G2", "Z9"))
    found = shown(reader({ "Log" => data }, styles: styles))

    assert_equal ["46366", "2", "#N/A", "(unsupported)", "0", "30", "0"], found.values_at(*%w[A2 B2 C2 D2 E2 F2 G2])
  end

  def test_shared_formulas
    data = row(1, cell("A1", value: 1)) +
           row(2, cell("A2", "A1+1", extra: %( t="shared" ref="A2:A4" si="0")) +
                  cell("B2", "$A$1+A2", extra: %( t="shared" ref="B2:C2" si="1")) + cell("C2", extra: %( t="shared" si="1"))) +
           row(3, cell("A3", extra: %( t="shared" si="0"))) +
           row(4, cell("A4", extra: %( t="shared" si="0")) + cell("B4", extra: %( t="shared" si="7"))) +
           row(5, cell("A5", "A1048576", extra: %( t="shared" ref="A5:A6" si="2"))) + row(6, cell("A6", extra: %( t="shared" si="2")))
    found = shown(reader({ "Log" => data }))

    assert_equal %w[2 3 4], found.values_at("A2", "A3", "A4")
    assert_equal %w[3 4], found.values_at("B2", "C2"), "$A$1 does not move"
    assert_equal "(unsupported)", found["B4"], "a shared formula whose master is unknown"
    assert_equal ["0", "#REF!"], found.values_at("A5", "A6"), "a reference moved off the sheet"
  end

  def test_other_sheets
    sheets = { "Log" => row(1, cell("A1", "'Week 1'!B2*2") + cell("B1", "'week 1'!B2") + cell("C1", "Nope!A1") +
                               cell("D1", "SUM(Notes!A:A)") + cell("E1", "[1]Week!A1") + cell("F1", "Distance")),
               "Week 1" => row(2, cell("B2", "Notes!A2+1")),
               "Notes" => { data: row(1, cell("A1", value: 10)) + row(2, cell("A2", "A1*3")), state: "hidden" } }
    found = shown(reader(sheets))

    assert_equal ["62", "31", "(unsupported)", "40", "(external)", "(name)"],
                 found.values_at(*%w[A1 B1 C1 D1 E1 F1])
    assert_equal({ "B2" => "31" }, shown(reader(sheets), "Week 1"))
  end

  def test_a_sheet_without_its_part_is_unknown
    sheets = { "Log" => row(1, cell("A1", "Ghost!A1+1") + cell("B1", "1+1")) }
    extra = %(<sheet name="Ghost" sheetId="9" r:id="rId9"/>)
    found = shown(reader(sheets, extra_sheets: extra))

    assert_equal ["(unsupported)", "2"], found.values_at("A1", "B1")
  end

  def test_whole_columns_and_rows_read_the_cells_stored
    data = row(1, cell("A1", value: 1) + cell("B1", "SUM(A:A)") + cell("C1", "SUM(3:3)")) +
           row(3, cell("A3", value: 2) + cell("XFD3", value: 5)) + row(1_048_576, cell("A1048576", value: 4))
    found = shown(reader({ "Log" => data }))

    assert_equal %w[7 7], found.values_at("B1", "C1")
  end

  def test_array_formulas_and_data_tables_are_not_evaluated
    data = row(1, cell("A1", "1+1", extra: %( t="array" ref="A1:A2")) + cell("B1", "A1+1") + cell("C1", "B1")) +
           row(2, cell("A2")) + row(3, cell("A3", extra: %( t="dataTable" ref="A3:A3" dt2D="0" dtr="0" r1="B1")))
    found = shown(reader({ "Log" => data }))

    assert_equal ["(unsupported)", "(dependency)", "(dependency)", "(unsupported)"], found.values_at("A1", "B1", "C1", "A3")
    assert_equal "(unsupported)", found["A2"], "a cell the array formula covers"
  end

  def test_circular_references_and_branches_not_taken
    data = row(1, cell("A1", "B1+1") + cell("B1", "A1+1") + cell("C1", "A1") + cell("D1", "IF(1,5,D1)") +
                  cell("E1", "IF(0,E1,6)"))
    found = shown(reader({ "Log" => data }))

    assert_equal ["(circular)", "(circular)", "(dependency)", "5", "6"], found.values_at(*%w[A1 B1 C1 D1 E1])
  end

  def test_narrowed_functions
    data = row(1, cell("A1", "SUM(1,2)") + cell("B1", "IF(1,2,3)") + cell("C1", "1+2"))

    assert_equal ["(function)", "2", "3"], shown(reader({ "Log" => data }, evaluate: { functions: %w[if] })).values_at("A1", "B1", "C1")
    assert_equal ["(function)", "(function)", "3"], shown(reader({ "Log" => data }, evaluate: { functions: [] })).values_at("A1", "B1", "C1")
    assert_equal "3", shown(reader({ "Log" => data }, evaluate: { functions: [:Sum] }))["A1"]
  end

  def test_evaluate_options_are_checked
    [nil, 1, "true", {}, { functions: "SUM" }, { functions: %w[SUM], extra: 1 }, { functions: %w[NOW] },
     { functions: [nil] }].each do |option|
      assert_raises(ArgumentError, option.inspect) { SheetKit::Reader.new(StringIO.new("a,b\n"), evaluate: option) }
    end
  end

  def test_delimited_text_is_never_evaluated
    rows = SheetKit::Reader.new(StringIO.new("=1+1,2\n"), evaluate: true).each_row.to_a

    assert_equal ["=1+1", "2"], rows.first.cells.map(&:to_s)
    refute rows.first.cells.first.computed?
  end

  # Rows read the same with evaluate: on, apart from the formulas computed.
  def test_rows_are_otherwise_unchanged
    plain = cells(reader({ "Log" => log }, evaluate: false))
    evaluated = cells(reader({ "Log" => log }))

    (plain.keys - %w[C1 A2 B2]).each do |reference|
      a = plain[reference]
      b = evaluated[reference]
      assert_equal [a.kind, a.value, a.raw_value, a.to_s, a.cached?], [b.kind, b.value, b.raw_value, b.to_s, b.cached?]
    end
  end

  # A chain down the rows, one level of dependency per row.
  def chain(length)
    rows = (1..length).map { |number| row(number, cell("A#{number}", "A#{number + 1}+1")) }
    rows.join + row(length + 1, cell("A#{length + 1}", value: 0))
  end

  def test_depth_limit
    # A10 is 9 levels below A1.
    found = shown(reader({ "Log" => chain(10) }, limits: { max_evaluation_depth: 9 }))
    assert_equal "10", found["A1"]

    found = shown(reader({ "Log" => chain(10) }, limits: { max_evaluation_depth: 8 }))
    assert_equal ["(dependency)"] * 9, found.values_at(*(1..9).map { "A#{_1}" }), "A9 needs A10, too deep below A1"
    assert_equal "1", found["A10"], "evaluated when the rows reach it"
  end

  # Formulas on other sheets are found one round of passes per level.
  def test_depth_across_sheets
    sheets = { "Log" => row(1, cell("A1", "Week!A1+1")), "Week" => row(1, cell("A1", "Week!A2+1")) +
               row(2, cell("A2", "Week!A3+1")) + row(3, cell("A3", value: 0)) }

    assert_equal "3", shown(reader(sheets, limits: { max_evaluation_depth: 2 }))["A1"]
    assert_equal "(dependency)", shown(reader(sheets, limits: { max_evaluation_depth: 1 }))["A1"]
  end

  def test_a_long_chain_without_limits
    found = shown(reader({ "Log" => chain(3_000) }, limits: SheetKit::Limits.none))

    assert_equal "3000", found["A1"]
  end

  def test_cells_limit
    data = row(1, cell("A1", value: 1) + cell("B1", value: 2) + cell("C1", "A1+B1") + cell("D1", value: 7))

    assert_equal "3", shown(reader({ "Log" => data }, limits: { max_evaluation_cells: 3 }))["C1"]
    found = shown(reader({ "Log" => data }, limits: { max_evaluation_cells: 2 }))
    assert_equal ["(limit)", "7"], found.values_at("C1", "D1"), "the rows are still read"
  end

  def test_steps_and_formula_limits
    data = row(1, cell("A1", value: 1) + cell("B1", value: 2) + cell("C1", "SUM(A1:B1)") + cell("D1", "1+1"))

    assert_equal %w[3 2], shown(reader({ "Log" => data }, limits: { max_evaluation_steps: 2 })).values_at("C1", "D1")
    assert_equal ["(limit)", "(limit)"], shown(reader({ "Log" => data }, limits: { max_evaluation_steps: 1 })).values_at("C1", "D1")
    assert_equal ["3", "(limit)"], shown(reader({ "Log" => data }, limits: { max_evaluated_formulas: 1 })).values_at("C1", "D1")
  end

  # The other reading limits hold for each pass, and raise as usual.
  def test_reading_limits_hold_in_each_pass
    sheets = { "Log" => row(1, cell("A1", "Week!A1")), "Week" => row(1, cell("A1", value: 1) + cell("B1", value: 2)) }

    assert_equal "1", shown(reader(sheets, limits: { max_cells: 2 }))["A1"]
    error = assert_raises(SheetKit::LimitExceededError) { shown(reader(sheets, limits: { max_cells: 1 })) }
    assert_equal :max_cells, error.limit, "the pass over Week holds two cells"
  end

  # Many formulas reading the same wide range read it once: each row's
  # share of the total, as in a training log.
  def test_wide_ranges_read_by_many_formulas
    rows = (1..5_000).map { |number| row(number, cell("A#{number}", value: number) + cell("B#{number}", "A#{number}/SUM(A:A)")) }
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    found = shown(reader({ "Log" => rows.join }, limits: { max_evaluation_steps: 20_000 }))

    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 5
    assert_equal [], found.values.grep(/\(/), "every formula computed"
    assert_equal (5_000.0 / 12_502_500).to_s, found["B5000"]
  end

  # Different ranges are each read whole, so they stay bounded by the step
  # limit.
  def test_many_different_ranges_are_bounded
    rows = (1..2_000).map { |number| row(number, cell("A#{number}", value: number) + cell("B#{number}", "SUM(A1:A#{number})")) }
    found = shown(reader({ "Log" => rows.join }, limits: { max_evaluation_steps: 100_000 }))

    assert_equal "3", found["B2"]
    assert_includes found.values, "(limit)"
  end

  # Counts shared-string reads and rows parsed while counting is on, for
  # the tests of passes below.
  module Counting
    def self.counts
      Thread.current[:sheetkit_counts]
    end

    def self.during
      Thread.current[:sheetkit_counts] = Hash.new(0)
      yield
      counts
    ensure
      Thread.current[:sheetkit_counts] = nil
    end

    module Strings
      def read(...)
        Counting.counts[:strings] += 1 if Counting.counts
        super
      end
    end

    module Rows
      def finish_row
        Counting.counts[:rows] += 1 if Counting.counts
        super
      end
    end
  end
  SheetKit::Workbook::SharedStrings.singleton_class.prepend(Counting::Strings)
  SheetKit::Workbook::Worksheet::RowsHandler.prepend(Counting::Rows)

  # Review of PR #12, finding 1: the terms of formulas held are counted,
  # so a shared formula copied down many rows cannot hold a tree per row
  # without bound.
  def test_terms_of_formulas_are_bounded
    master = (1..300).map { |column| "#{SheetKit::Reference.column_name(column)}1" }.join("+")
    rows = (1..2_000).map do |number|
      extra = number == 1 ? %( t="shared" ref="A1:A2000" si="0") : %( t="shared" si="0")
      row(number, cell("A#{number}", number == 1 ? master : nil, extra: extra))
    end
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    found = shown(reader({ "Log" => rows.join }, limits: { max_evaluation_terms: 10_000 }))

    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2
    assert_equal ["(limit)"], found.values.uniq
    assert_equal "0", shown(reader({ "Log" => rows.first(10).join }, limits: { max_evaluation_terms: 10_000 }))["A10"]
  end

  # Finding 2: the shared strings are read once for all passes, a pass
  # stops past the last row it needs, and the passes are bounded.
  def test_shared_strings_are_read_once
    sheets = { "Log" => row(1, (1..50).map { |n| cell("#{SheetKit::Reference.column_name(n - 1)}1", "S#{n}!A1") }.join) }
    (1..50).each { |n| sheets["S#{n}"] = row(1, cell("A1", value: "0", type: "s")) }
    counts = Counting.during { assert_equal ["Squat"], shown(reader(sheets, shared: ["Squat"])).values.uniq }

    assert_equal 1, counts[:strings]
  end

  def test_a_pass_stops_past_the_rows_it_needs
    filler = (2..2_000).map { |number| row(number, cell("A#{number}", value: number)) }.join
    sheets = { "Log" => row(1, cell("A1", "Other!B1")), "Other" => row(1, cell("B1", value: 5)) + filler }
    counts = Counting.during { assert_equal "5", shown(reader(sheets))["A1"] }

    assert_operator counts[:rows], :<, 10, "Log twice and one row of Other, not 2,000"
  end

  def test_passes_are_bounded
    sheets = { "Log" => row(1, cell("A1", "One!A1")), "One" => row(1, cell("A1", "Two!A1")),
               "Two" => row(1, cell("A1", "Three!A1")), "Three" => row(1, cell("A1", value: 7)) }

    assert_equal "7", shown(reader(sheets, limits: { max_evaluation_passes: 4 }))["A1"]
    assert_equal "(limit)", shown(reader(sheets, limits: { max_evaluation_passes: 3 }))["A1"]
  end

  # Finding 3: sheets whose names match without regard to case each
  # evaluate their own formulas, and a reference by that name is
  # :unsupported.
  def test_sheet_names_that_collide
    sheets = { "Log" => row(1, cell("A1", value: 7) + cell("B1", "LOG!A1") + cell("C1", "1+1")),
               "LOG" => row(1, cell("A1", value: 8) + cell("B1", "Log!A1") + cell("C1", "A1*2")) }

    assert_equal %w[7 (unsupported) 2], shown(reader(sheets), 0).values_at("A1", "B1", "C1")
    assert_equal %w[8 (unsupported) 16], shown(reader(sheets), 1).values_at("A1", "B1", "C1")
    assert_equal "3", shown(reader({ "Log" => row(1, cell("A1", "'STRASSE'!A1")), "Straße" => row(1, cell("A1", value: 3)) }))["A1"]
  end
end
