# frozen_string_literal: true

module SheetKit
  # One row of a sheet (SPECIFICATION.md, section 6.3).
  #
  # cells holds the cells the file stores, sorted by column: it is sparse, so
  # a cell at column XFD is one Cell, not 16,384. Gap cells are made only when
  # asked for, through #[], #dense and #values, and only as far as asked.
  class Row
    attr_reader :number, :cells, :width

    def initialize(number:, cells:, hidden: false)
      @number = number
      @cells = cells.sort_by(&:column).freeze
      @by_column = @cells.to_h { |cell| [cell.column, cell] }
      raise ArgumentError, "a column is stored twice in row #{number}" if @by_column.size != @cells.size

      @width = @cells.empty? ? 0 : @cells.last.column + 1
      @hidden = hidden
      freeze
    end

    def hidden?
      @hidden
    end

    # The cell at a 0-based column index or column letters ("C"): the stored
    # cell, or an empty Cell. nil for a negative index.
    def [](index_or_column)
      index = index_or_column.is_a?(Integer) ? index_or_column : Reference.column_index(index_or_column)
      return nil if index.negative?

      @by_column[index] || Cell.empty(row: number, column: index)
    end

    # Cells from column A, gaps as empty Cells: up to the last stored cell,
    # or the first count columns.
    def dense(count = width)
      Array.new(count) { |index| self[index] }
    end

    def values
      dense.map(&:value)
    end

    # No cell holds a value or a formula.
    def empty?
      cells.all? { |cell| cell.empty? && !cell.formula? }
    end

    def inspect
      "#<#{self.class.name} #{number} cells=#{cells.size} width=#{width}>"
    end
  end
end
