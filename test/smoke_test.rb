# frozen_string_literal: true

require_relative "test_helper"

class SmokeTest < Minitest::Test
  def test_version
    assert_match(/\A\d+\.\d+\.\d+\z/, SheetKit::VERSION)
  end

  def test_errors_carry_their_position
    error = SheetKit::InvalidFileError.new("Unexpected end tag", source: "log.xlsx", part: "xl/worksheets/sheet1.xml", row: 7)

    assert_equal "Unexpected end tag (log.xlsx, xl/worksheets/sheet1.xml, row 7)", error.message
    assert_equal 7, error.row
    assert_kind_of SheetKit::Error, error
  end

  def test_limit_errors_name_the_limit
    error = SheetKit::LimitExceededError.new("Too many rows", limit: :max_rows, row: 1_048_577)

    assert_equal :max_rows, error.limit
    assert_equal "Too many rows (row 1048577)", error.message
  end

  def test_unsupported_formats_give_a_reason
    error = SheetKit::UnsupportedFormatError.new("Legacy Excel workbook", reason: :xls, source: "old.xls")

    assert_equal :xls, error.reason
    assert_equal "Legacy Excel workbook (old.xls)", error.message
  end
end
