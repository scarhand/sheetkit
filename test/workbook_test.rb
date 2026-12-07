# frozen_string_literal: true

require_relative "test_helper"

# Sheets, rows and cells of workbooks (SPECIFICATION.md, 6.2 to 6.4).
class WorkbookTest < Minitest::Test
  CHART = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/chartsheet"
  VBA = "http://schemas.microsoft.com/office/2006/relationships/vbaProject"

  class CallerError < StandardError; end

  def test_sheets_in_workbook_order_with_their_states
    reader = reader_of({ "Log" => "", "Hidden" => { data: "", state: "hidden" },
                         "Secret" => { data: "", state: "veryHidden" } })

    assert_equal %w[Log Hidden Secret], reader.sheets.map(&:name)
    assert_equal %i[visible hidden very_hidden], reader.sheets.map(&:state)
    assert_equal [0, 1, 2], reader.sheets.map(&:index)
    assert_equal [false, true, true], reader.sheets.map(&:hidden?)
  end

  def test_chart_sheets_are_not_listed
    reader = reader_of({ "Log" => "" },
                       extra_sheets: %(<sheet name="Chart" sheetId="9" r:id="rIdC"/>),
                       extra_relationships: %(<Relationship Id="rIdC" Type="#{CHART}" Target="chartsheets/sheet1.xml"/>))

    assert_equal %w[Log], reader.sheets.map(&:name)
  end

  def test_a_sheet_without_its_part_is_listed_and_fails_when_read
    reader = reader_of({ "Log" => "" }, extra_sheets: %(<sheet name="Lost" sheetId="9" r:id="rIdX"/>))

    assert_equal %w[Log Lost], reader.sheets.map(&:name)
    assert_raises(SheetKit::InvalidFileError) { reader.each_row("Lost").to_a }
  end

  def test_sheets_by_index_name_and_name_without_case
    reader = reader_of({ "Log" => row(1, cell("A1", 1)), "log" => row(1, cell("A1", 2)), "Other" => row(1, cell("A1", 3)) })

    assert_equal [[1]], values(reader.each_row("Log"))
    assert_equal [[2]], values(reader.each_row("log"))
    assert_equal [[3]], values(reader.each_row("OTHER"))
    assert_equal [[3]], values(reader.each_row(2))
    assert_equal [[3]], values(reader.each_row(reader.sheets[2]))
    assert_raises(SheetKit::SheetNotFoundError) { reader.each_row("Missing").to_a }
    assert_raises(SheetKit::SheetNotFoundError) { reader.each_row(3).to_a }
  end

  def test_the_date_system_is_read
    refute reader_of({ "Log" => "" }).send(:workbook).date1904
    assert reader_of({ "Log" => "" }, date1904: true).send(:workbook).date1904
  end

  def test_shared_strings_join_runs_and_leave_out_phonetic_runs_and_escapes
    shared = [
      "<si><r><t>Back</t></r><r><rPr><b/></rPr><t xml:space=\"preserve\"> squat</t></r></si>",
      "<si><t>東京</t><rPh sb=\"0\" eb=\"2\"><t>トウキョウ</t></rPh></si>",
      "<si><t>a_x000D_b _x005F_x0041_</t></si>",
      "<si><t></t></si>"
    ]
    data = row(1, %(<c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c><c r="D1" t="s"><v>3</v></c>))

    cells = reader_of({ "Log" => data }, shared: shared).each_row.first.cells
    assert_equal ["Back squat", "東京", "a\rb _x0041_", ""], cells.map(&:value)
    assert_equal [:string] * 4, cells.map(&:kind)
  end

  def test_a_shared_string_that_does_not_exist
    data = row(1, %(<c r="B1" t="s"><v>5</v></c>))

    [reader_of({ "Log" => data }), reader_of({ "Log" => data }, shared: ["one"])].each do |reader|
      error = assert_raises(SheetKit::InvalidFileError) { reader.each_row.to_a }
      assert_equal "B1", error.reference
    end
  end

  def test_shared_string_limits
    shared = %w[a b c]
    data = row(1, %(<c r="A1" t="s"><v>0</v></c>))

    count = assert_raises(SheetKit::LimitExceededError) { rows({ "Log" => data }, shared: shared, limits: { max_shared_strings: 2 }) }
    assert_equal :max_shared_strings, count.limit
    bytes = assert_raises(SheetKit::LimitExceededError) do
      rows({ "Log" => data }, shared: ["x" * 10, "y" * 10], limits: { max_shared_strings_bytes: 15 })
    end
    assert_equal :max_shared_strings_bytes, bytes.limit
    item = assert_raises(SheetKit::LimitExceededError) { rows({ "Log" => data }, shared: ["x" * 50], limits: { max_cell_bytes: 20 }) }
    assert_equal :max_cell_bytes, item.limit
    assert_equal "xl/sharedStrings.xml", item.part
  end

  def test_inline_strings_and_formula_strings
    data = row(1, %(<c r="A1" t="inlineStr"><is><r><t>Note</t></r><r><t> two</t></r></is></c>) +
                  %(<c r="B1" t="str"><f>A1&amp;""</f><v></v></c>) +
                  %(<c r="C1" t="str"><f>A1</f></c>))
    a, b, c = reader_of({ "Log" => data }).each_row.first.cells

    assert_equal ["Note two", :string, true], [a.value, a.kind, a.cached?]
    assert_equal ["", :string, true, false], [b.value, b.kind, b.cached?, b.missing_result?]
    assert_equal [nil, nil, :empty, false, true], [c.value, c.raw_value, c.kind, c.cached?, c.missing_result?]
    assert_equal "A1&\"\"", b.formula
  end

  def test_numbers_booleans_and_errors
    data = row(1, cell("A1", "100") + cell("B1", "57.5") + cell("C1", "1.5E-5") + cell("D1", "-3") +
                  %(<c r="E1" t="b"><v>1</v></c><c r="F1" t="b"><v>0</v></c><c r="G1" t="e"><v>#DIV/0!</v></c>))
    cells = reader_of({ "Log" => data }).each_row.first.cells

    assert_equal [100, 57.5, 1.5e-5, -3, true, false, "#DIV/0!"], cells.map(&:value)
    assert_equal %i[number number number number boolean boolean error], cells.map(&:kind)
    assert_equal ["100", "57.5", "0.000015", "-3", "TRUE", "FALSE", "#DIV/0!"], cells.map(&:to_s)
    assert_equal "1.5E-5", cells[2].raw_value
    assert_kind_of Integer, cells[0].value
  end

  def test_numbers_that_are_not_valid
    ["0x1A", "1,5", "abc", "1e999", "Infinity"].each do |text|
      error = assert_raises(SheetKit::InvalidFileError, text) { rows({ "Log" => row(2, cell("C2", text)) }) }
      assert_equal "C2", error.reference
    end
    assert_raises(SheetKit::InvalidFileError) { rows({ "Log" => row(1, %(<c r="A1" t="b"><v>yes</v></c>)) }) }
    assert_raises(SheetKit::InvalidFileError) { rows({ "Log" => row(1, %(<c r="A1" t="q"><v>1</v></c>)) }) }
  end

  def test_iso_values_decide_their_kind_and_zones_stay_text
    values = ["2026-11-16", "2026-11-16T07:30:15.25", "00:01:32", "2026-11-16T07:30:00Z", "2026-11-16T07:30+01:00",
              "2026-02-30", "16-11-2026"]
    data = row(1, values.each_with_index.map { |text, i| %(<c r="#{SheetKit::Reference.cell(1, i)}" t="d"><v>#{text}</v></c>) }.join)
    cells = reader_of({ "Log" => data }).each_row.first.cells

    assert_equal %i[date date_time time string string string string], cells.map(&:kind)
    assert_equal Date.new(2026, 11, 16), cells[0].value
    assert_equal SheetKit::WallTime.new(Date.new(2026, 11, 16), Rational(2_701_525, 100)), cells[1].value
    assert_equal "2026-11-16T07:30:15.250", cells[1].to_s
    assert_equal 92, cells[2].value
    assert_equal values[3..], cells[3..].map(&:value)
  end

  def test_shared_formulas_carry_the_master_and_its_text
    data = row(2, %(<c r="B2"><f t="shared" ref="B2:B4" si="0">A2*2</f><v>2</v></c>)) +
           row(3, %(<c r="B3"><f t="shared" si="0"/><v>4</v></c>)) +
           row(4, %(<c r="B4"><f t="shared" si="1"/><v>6</v></c>))
    master, other, unknown = reader_of({ "Log" => data }).each_row.map { |r| r.cells.first }

    assert_equal [:shared, "A2*2", 0, "A2*2", "B2"],
                 [master.formula_type, master.formula, master.shared_formula_index, master.shared_formula,
                  master.shared_formula_master]
    assert_equal [:shared, nil, 0, "A2*2", "B2"],
                 [other.formula_type, other.formula, other.shared_formula_index, other.shared_formula,
                  other.shared_formula_master]
    assert_equal [:shared, nil, nil], [unknown.formula_type, unknown.shared_formula, unknown.shared_formula_master]
    assert other.formula?
  end

  def test_array_formulas_cover_their_range_and_data_tables
    data = row(2, %(<c r="C2"><f t="array" ref="C2:C3">A2:A3*B2:B3</f><v>1</v></c><c r="D2"><v>9</v></c>)) +
           row(3, %(<c r="C3"><v>2</v></c>)) +
           row(4, %(<c r="C4"><v>3</v></c><c r="E4"><f t="dataTable" ref="E4:E5" dt2D="0" dtr="0" r1="A1"/><v>7</v></c>)) +
           row(5, %(<c r="E5"><v>8</v></c>))
    rows = reader_of({ "Log" => data }).each_row.to_a
    anchor, beside = rows[0].cells
    inside = rows[1].cells.first
    after, table = rows[2].cells
    table_cell = rows[3].cells.first

    assert_equal [:array, "A2:A3*B2:B3", "C2:C3"], [anchor.formula_type, anchor.formula, anchor.array_formula_range]
    assert_equal [:array, nil, "C2:C3"], [inside.formula_type, inside.formula, inside.array_formula_range]
    assert_nil beside.formula_type
    assert_nil after.formula_type
    assert_equal [:data_table, nil], [table.formula_type, table.formula]
    assert_equal :data_table, table_cell.formula_type
  end

  def test_rows_with_gaps_hidden_rows_and_rows_without_cells
    data = %(<row r="2" hidden="1">#{cell('A2', 1)}</row><row r="5"/><row r="7">#{cell('B7', 2)}</row>)
    rows = reader_of({ "Log" => data }).each_row.to_a

    assert_equal [2, 5, 7], rows.map(&:number)
    assert_equal [true, false, false], rows.map(&:hidden?)
    assert_empty rows[1].cells
    assert_equal [nil, 2], rows[2].values
  end

  def test_missing_references_continue_from_the_previous_row_or_cell
    data = %(<row>#{cell(nil, 1)}#{cell(nil, 2)}</row><row><c r="C2"><v>3</v></c>#{cell(nil, 4)}</row>)
    rows = reader_of({ "Log" => data }).each_row.to_a

    assert_equal [1, 2], rows.map(&:number)
    assert_equal [%w[A1 B1], %w[C2 D2]], rows.map { |r| r.cells.map(&:reference) }
  end

  def test_cells_out_of_order_are_sorted
    cells = reader_of({ "Log" => row(1, cell("C1", 3) + cell("A1", 1)) }).each_row.first.cells

    assert_equal %w[A1 C1], cells.map(&:reference)
  end

  def test_duplicate_cells_rows_out_of_order_and_cells_outside_their_row_are_invalid
    {
      row(1, cell("A1", 1) + cell("A1", 2)) => "A1",
      row(3, cell("A3", 1)) + row(2, cell("A2", 1)) => nil,
      row(3, cell("A3", 1)) + row(3, cell("B3", 1)) => nil,
      row(1, cell("A2", 1)) => nil,
      row(1, cell("1A", 1)) => nil
    }.each do |data, reference|
      error = assert_raises(SheetKit::InvalidFileError, data) { rows({ "Log" => data }) }
      assert_equal reference, error.reference if reference
    end
  end

  def test_a_sparse_row_far_to_the_right
    row = reader_of({ "Log" => row(1, cell("A1", 1) + cell("XFD1", 2)) }).each_row.first

    assert_equal 2, row.cells.size
    assert_equal 16_384, row.width
    assert_equal 2, row["XFD"].value
  end

  def test_hidden_columns_and_merged_ranges_are_read_on_first_use
    sheet = { data: row(1, cell("A1", 1)),
              before: %(<cols><col min="2" max="3" hidden="1" width="0"/><col min="5" max="5" width="9"/></cols>),
              after: %(<mergeCells count="2"><mergeCell ref="A2:A6"/><mergeCell ref="$B$1:$C$1"/></mergeCells>) }
    reader = SheetKit::Reader.new(SheetKitTestHelpers::ForwardOnly.new(WorkbookBuilder.build({ "Log" => sheet })))
    log = reader.sheets.first

    assert_equal [1, 2], log.hidden_columns
    assert_equal %w[A2:A6 B1:C1], log.merged_ranges
    assert_equal [[1]], values(reader.each_row)
    reader.close
  end

  def test_number_formats_from_styles
    styles = WorkbookBuilder.styles([0, 14, 47, 164, 5, 9], 164 => "[h]:mm:ss", 14 => "yyyy-mm-dd")
    data = row(1, (0..5).map { |s| %(<c r="#{SheetKit::Reference.cell(1, s)}" s="#{s}"><v>1</v></c>) }.join + cell("G1", 1))
    cells = reader_of({ "Log" => data }, styles: styles).each_row.first.cells

    assert_equal ["General", "yyyy-mm-dd", "mmss.0", "[h]:mm:ss", nil, "0%", "General"], cells.map(&:number_format)
    assert_equal %i[number date date_time time number number number], cells.map(&:kind)
  end

  def test_styles_that_do_not_exist
    assert_nil reader_of({ "Log" => row(1, cell("A1", 1)) }).each_row.first.cells.first.number_format
    without = assert_raises(SheetKit::InvalidFileError) { rows({ "Log" => row(1, %(<c r="A1" s="2"><v>1</v></c>)) }) }
    assert_equal "A1", without.reference
    beyond = assert_raises(SheetKit::InvalidFileError) do
      rows({ "Log" => row(1, %(<c r="A1" s="9"><v>1</v></c>)) }, styles: WorkbookBuilder.styles([0]))
    end
    assert_equal "A1", beyond.reference
  end

  def test_strict_workbooks
    reader = reader_of({ "Log" => row(1, %(<c r="A1" t="s"><v>0</v></c>)) }, shared: ["Strict"], strict: true)

    assert_equal %w[Log], reader.sheets.map(&:name)
    assert_equal [["Strict"]], values(reader.each_row)
  end

  def test_a_vba_project_is_never_read
    broken = ZipBuilder::Entry.new(name: "xl/vbaProject.bin", data: "macro", raw: "\xFF\xFF not deflate".b)
    bytes = WorkbookBuilder.build({ "Log" => row(1, cell("A1", 1)) },
                                  extra_relationships: %(<Relationship Id="rIdV" Type="#{VBA}" Target="vbaProject.bin"/>))
    entries = ZipBuilder.build(zip_entries(bytes) + [broken])

    assert_equal [[1]], values(SheetKit::Reader.new(io(entries)).each_row)
  end

  def test_row_column_cell_and_text_limits_by_reference
    rows_limit = assert_raises(SheetKit::LimitExceededError) { rows({ "Log" => row(2_000_000, cell("A2000000", 1)) }) }
    assert_equal [:max_rows, 2_000_000], [rows_limit.limit, rows_limit.row]
    columns = assert_raises(SheetKit::LimitExceededError) { rows({ "Log" => row(1, cell("CW1", 1)) }, limits: { max_columns: 100 }) }
    assert_equal [:max_columns, "CW1"], [columns.limit, columns.reference]
    cells = assert_raises(SheetKit::LimitExceededError) do
      rows({ "Log" => row(1, cell("A1", 1) + cell("B1", 2)) + row(2, cell("A2", 3)) }, limits: { max_cells: 2 })
    end
    assert_equal :max_cells, cells.limit
    text = assert_raises(SheetKit::LimitExceededError) do
      rows({ "Log" => row(1, %(<c r="B1" t="inlineStr"><is><t>#{'x' * 50}</t></is></c>)) }, limits: { max_cell_bytes: 20 })
    end
    assert_equal [:max_cell_bytes, "B1"], [text.limit, text.reference]
    formula = assert_raises(SheetKit::LimitExceededError) do
      rows({ "Log" => row(1, %(<c r="A1"><f>#{'A1+' * 20}1</f></c>)) }, limits: { max_cell_bytes: 20 })
    end
    assert_equal :max_cell_bytes, formula.limit
  end

  def test_deep_xml_in_a_sheet
    deep = row(1, %(<c r="A1"><v>1</v>#{'<x>' * 80}#{'</x>' * 80}</c>))
    error = assert_raises(SheetKit::LimitExceededError) { rows({ "Log" => deep }) }

    assert_equal [:max_depth, "xl/worksheets/sheet1.xml"], [error.limit, error.part]
  end

  def test_the_callers_errors_and_breaks_pass_through
    reader = reader_of({ "Log" => row(1, cell("A1", 1)) + row(2, cell("A2", 2)) })

    assert_raises(CallerError) { reader.each_row { raise CallerError } }
    own = SheetKit::InvalidFileError.new("the caller's")
    assert_same own, assert_raises(SheetKit::InvalidFileError) { reader.each_row { raise own } }
    seen = []
    reader.each_row do |r|
      seen << r.number
      break
    end
    assert_equal [1], seen
    assert_equal 1, reader.each_row.first.number
    enumerator = reader.each_row
    assert_equal [1, 2], [enumerator.next.number, enumerator.next.number]
  end

  def test_sheets_of_a_csv_still_work
    assert_equal [nil], SheetKit::Reader.new(io("a\n")).sheets.map(&:name)
  end

  private

  def reader_of(sheets, **options)
    SheetKit::Reader.new(io(WorkbookBuilder.build(sheets, **options)))
  end

  def rows(sheets, limits: SheetKit::Limits::DEFAULT, **options)
    SheetKit::Reader.new(io(WorkbookBuilder.build(sheets, **options)), limits: limits).each_row.to_a
  end

  def values(enumerator)
    enumerator.map(&:values)
  end

  def row(number, cells)
    %(<row r="#{number}">#{cells}</row>)
  end

  def cell(reference, value)
    reference ? %(<c r="#{reference}"><v>#{value}</v></c>) : %(<c><v>#{value}</v></c>)
  end

  # The entries of a ZIP built by ZipBuilder, to add to.
  def zip_entries(bytes)
    entries = []
    Zip::File.open_buffer(StringIO.new(bytes)) do |zip|
      zip.each { |entry| entries << [entry.name, entry.get_input_stream.read] }
    end
    entries
  end
end
