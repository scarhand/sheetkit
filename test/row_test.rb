# frozen_string_literal: true

require_relative "test_helper"

# Rows are sparse (SPECIFICATION.md, 6.3).
class RowTest < Minitest::Test
  def test_a_cell_far_to_the_right_is_one_cell
    row = SheetKit::Row.new(number: 4, cells: [text(4, 16_383, "end"), text(4, 1, "b")])

    assert_equal [1, 16_383], row.cells.map(&:column)
    assert_equal 16_384, row.width
    assert_equal "end", row["XFD"].value
  end

  def test_gaps_are_made_only_on_request
    row = SheetKit::Row.new(number: 2, cells: [text(2, 1, "b"), text(2, 3, "d")])

    assert_equal 2, row.cells.size
    assert_predicate row[0], :empty?
    assert_equal "A2", row[0].reference
    assert_equal ["", "b", "", "d"], row.dense.map(&:to_s)
    assert_equal ["", "b"], row.dense(2).map(&:to_s)
    assert_equal 6, row.dense(6).size
    assert_equal [nil, "b", nil, "d"], row.values
    assert_nil row[-1]
  end

  def test_a_row_without_cells
    row = SheetKit::Row.new(number: 9, cells: [])

    assert_equal 0, row.width
    assert_empty row.dense
    assert_predicate row, :empty?
  end

  def test_a_column_stored_twice_is_refused
    assert_raises(ArgumentError) { SheetKit::Row.new(number: 1, cells: [text(1, 0, "a"), text(1, 0, "b")]) }
  end

  private

  def text(row, column, value)
    SheetKit::Cell.new(row: row, column: column, kind: :string, value: value, raw_value: value)
  end
end
