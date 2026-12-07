# frozen_string_literal: true

require_relative "test_helper"

class SmokeTest < Minitest::Test
  def test_version
    assert_match(/\A\d+\.\d+\.\d+\z/, SheetKit::VERSION)
  end

  def test_errors_carry_their_position
    error = SheetKit::InvalidFileError.new("Unexpected end tag", source: "log.xlsx", part: "xl/worksheets/sheet1.xml",
                                                                 line: 3, column: 7, row: 7, reference: "E7")

    assert_equal "Unexpected end tag (log.xlsx, xl/worksheets/sheet1.xml, line 3, column 7, cell E7)", error.message
    assert_equal [3, 7, 7, "E7"], [error.line, error.column, error.row, error.reference]
    assert_kind_of SheetKit::Error, error
  end

  def test_a_row_without_a_cell
    assert_equal "Unclosed quote (log.csv, row 4)", SheetKit::InvalidFileError.new("Unclosed quote", source: "log.csv", row: 4).message
  end

  def test_limit_errors_name_the_limit
    error = SheetKit::LimitExceededError.new("Too many rows", limit: :max_rows, row: 1_048_577)

    assert_equal :max_rows, error.limit
    assert_equal "Too many rows (row 1048577)", error.message
  end

  def test_unsupported_formats_give_a_known_reason
    error = SheetKit::UnsupportedFormatError.new("Legacy Excel workbook", reason: :xls, source: "old.xls")

    assert_equal :xls, error.reason
    assert_equal "Legacy Excel workbook (old.xls)", error.message
    assert_raises(ArgumentError) { SheetKit::UnsupportedFormatError.new("?", reason: :pdf) }
  end

  def test_truncated_files_have_their_own_error
    assert_kind_of SheetKit::Error, SheetKit::TruncatedFileError.new("The ZIP ends early")
  end
end
