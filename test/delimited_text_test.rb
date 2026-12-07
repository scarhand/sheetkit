# frozen_string_literal: true

require_relative "test_helper"

# CSV and TSV (SPECIFICATION.md, section 6.6), with made-up training logs.
class DelimitedTextTest < Minitest::Test
  def test_comma_separated_text_is_read_as_strings_without_conversion
    rows = rows_of(io("Date,Exercise,Reps,Load\n2026-11-16,Back squat,5,100\n16/11/2026,Row,,57.5\n"))

    assert_equal [%w[Date Exercise Reps Load], %w[2026-11-16 Back\ squat 5 100], ["16/11/2026", "Row", "", "57.5"]], rows
  end

  def test_semicolons_win_over_decimal_commas
    rows = rows_of(io("Datum;Oefening;Kg\n16-11;Squat;57,5\n17-11;Bench;62,5\n"))

    assert_equal [%w[Datum Oefening Kg], %w[16-11 Squat 57,5], %w[17-11 Bench 62,5]], rows
  end

  def test_semicolon_rows_that_split_evenly_on_commas_too_are_read_on_semicolons
    assert_equal [%w[57,5 60,0], %w[62,5 65,0]], rows_of(io("57,5;60,0\n62,5;65,0\n"))
  end

  def test_tabs_and_bars_are_detected
    assert_equal [%w[a b], %w[1 2]], rows_of(io("a\tb\n1\t2\n"))
    assert_equal [%w[a b], %w[1 2]], rows_of(io("a|b\n1|2\n"))
  end

  def test_a_single_column_uses_commas
    reader = SheetKit::Reader.new(io("Squat\nBench\n"))

    assert_equal [["Squat"], ["Bench"]], reader.each_row.map { |row| row.cells.map(&:to_s) }
  end

  def test_delimiters_inside_quotes_do_not_count
    rows = rows_of(io(%(Exercise,Notes\n"Squat, back","slow, deep"\nRow,"a ""quoted"" word"\n)))

    assert_equal [%w[Exercise Notes], ["Squat, back", "slow, deep"], ["Row", 'a "quoted" word']], rows
  end

  def test_a_quote_inside_an_unquoted_field_is_kept
    assert_equal [%w[a b], ['5" box', "x"]], rows_of(io(%(a,b\n5" box,x\n)))
  end

  def test_an_unclosed_quote_is_invalid_with_its_row
    error = assert_raises(SheetKit::InvalidFileError) { rows_of(io(%(a,b\n1,"open\n2,3\n))) }

    assert_equal 2, error.row
    refute_includes error.message, "open"
  end

  def test_line_ends_crlf_cr_and_a_quoted_newline
    assert_equal [%w[a b], %w[1 2]], rows_of(io("a,b\r\n1,2\r\n"))
    assert_equal [%w[a b], %w[1 2]], rows_of(io("a,b\r1,2\r"))
    assert_equal [%w[note n], ["two\nlines", "1"]], rows_of(io(%(note,n\n"two\nlines",1\n)))
  end

  def test_tsv_uses_tabs_even_when_commas_split_more
    rows = rows_of(io("a,b\tc\n1,2\t3\n"), format: :tsv)

    assert_equal [%w[a,b c], %w[1,2 3]], rows
  end

  def test_the_delimiter_and_row_separator_can_be_given
    assert_equal [%w[a;b c], %w[1;2 3]], rows_of(io("a;b,c\n1;2,3\n"), csv: { col_sep: "," })
  end

  def test_empty_fields_and_blank_lines
    reader = SheetKit::Reader.new(io("a,,c\n\n\"\",x,\n"))
    rows = reader.each_row.to_a

    assert_equal [1, 2, 3], rows.map(&:number)
    assert_equal %i[string empty string], rows[0].cells.map(&:kind)
    assert_empty rows[1].cells
    assert rows[1].empty?
    assert_equal %i[empty string empty], rows[2].cells.map(&:kind)
  end

  def test_cells_know_their_position_and_have_no_formula
    cell = SheetKit::Reader.new(io("a,b\n1,2\n")).each_row.to_a[1]["B"]

    assert_equal ["B2", 2, 1, :string, "2", "2"], [cell.reference, cell.row, cell.column, cell.kind, cell.value, cell.raw_value]
    assert_nil cell.number_format
    refute cell.formula?
    assert cell.cached?
    refute cell.missing_result?
  end

  def test_utf8_with_and_without_a_byte_order_mark
    assert_equal [%w[Oefening Kg], %w[Kniebuiging 57,5]], rows_of(io("\xEF\xBB\xBFOefening;Kg\nKniebuiging;57,5\n"))
    assert_equal [["Café", "Ø"]], rows_of(io("Café,Ø\n"))
  end

  def test_utf16_with_a_byte_order_mark
    text = "Exercise\tKg\nCafé\t57,5\n"

    assert_equal [%w[Exercise Kg], %w[Café 57,5]], rows_of(io("\xFF\xFE".b + text.encode("UTF-16LE").b))
    assert_equal [%w[Exercise Kg], %w[Café 57,5]], rows_of(io("\xFE\xFF".b + text.encode("UTF-16BE").b))
  end

  def test_text_that_is_not_utf8_is_windows_1252
    assert_equal [["Café", "€5"]], rows_of(io("Caf\xE9,\x805\n"))
    assert_equal [["Café"]], rows_of(io("Caf\xE9")), "a lone byte at the very end"
  end

  def test_the_encoding_is_decided_by_the_first_byte_that_is_not_ascii_even_far_in
    ascii = "x,y\n" * 40_000

    assert_equal ["Café", "1"], rows_of(io("#{ascii}Caf\xE9,1\n")).last
  end

  def test_a_utf8_character_split_across_chunks_is_read_whole
    padding = "a" * (SheetKit::Text::Decoder::CHUNK_BYTES - 1)

    assert_equal ["#{padding}é", "1"], rows_of(io("#{padding}é,1\n")).first
  end

  def test_bytes_invalid_in_utf8_after_utf8_was_decided_are_refused_with_their_line
    error = assert_raises(SheetKit::InvalidFileError) { rows_of(io("Café,1\nok,2\nbad\xE9,3\n")) }

    assert_equal 3, error.row
  end

  def test_undefined_windows_1252_bytes_are_refused
    assert_raises(SheetKit::InvalidFileError) { rows_of(io("Caf\xE9,\x81\n")) }
  end

  def test_an_encoding_can_be_given
    assert_equal [["Café"]], rows_of(io("Caf\xE9\n"), csv: { encoding: "ISO-8859-1" })
    assert_raises(ArgumentError) { SheetKit::Reader.new(io("a"), csv: { separator: ";" }) }
  end

  def test_an_empty_file_has_no_rows
    assert_empty rows_of(io(""))
  end

  def test_the_one_sheet_is_named_by_the_source_label
    reader = SheetKit::Reader.new(io("a\n"), source_label: "log.csv")

    assert_equal ["log.csv"], reader.sheets.map(&:name)
    assert_equal [["a"]], reader.each_row("log.csv").map { |row| row.cells.map(&:to_s) }
    assert_equal [["a"]], reader.each_row(reader.sheets.first).map { |row| row.cells.map(&:to_s) }
    assert_raises(SheetKit::SheetNotFoundError) { reader.each_row(1) { nil } }
    assert_raises(SheetKit::SheetNotFoundError) { reader.each_row("Other") { nil } }
  end

  def test_rows_by_index_letter_and_values
    row = SheetKit::Reader.new(io("a,b,c\n")).each_row.first

    assert_equal "c", row[2].value
    assert_equal "b", row["b"].value
    assert_predicate row["Z"], :empty?
    assert_equal 3, row.width
    assert_equal %w[a b c], row.values
    refute row.hidden?
  end

  def test_sheet_names_match_exactly_then_without_case
    reader = SheetKit::Reader.new(io("a\n"), source_label: "Log.csv")

    assert_equal [["a"]], reader.each_row("log.CSV").map { |row| row.cells.map(&:to_s) }
  end

  def test_an_encoding_given_removes_only_its_own_mark
    latin1 = "\xEF\xBB\xBFcaf\xE9\n".b
    assert_equal [["\u00EF\u00BB\u00BFcaf\u00E9"]], rows_of(io(latin1), csv: { encoding: "ISO-8859-1" })
    assert_equal [["caf\u00E9"]], rows_of(io("\xEF\xBB\xBFcaf\xC3\xA9\n".b), csv: { encoding: "UTF-8" })
  end

  def test_a_field_over_the_limit_gives_its_cell
    error = assert_raises(SheetKit::LimitExceededError) do
      rows_of(io("a,b\nc,#{'d' * 20}\n"), limits: { max_cell_bytes: 10 })
    end

    assert_equal :max_cell_bytes, error.limit
    assert_equal 2, error.row
  end
end
