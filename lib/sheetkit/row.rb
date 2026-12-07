# frozen_string_literal: true

module SheetKit
  # One row of a sheet (SPECIFICATION.md, section 6.3). cells run from
  # column A to the row's last stored cell; gaps are empty cells.
  class Row
    attr_reader :number, :cells

    def initialize(number:, cells:, hidden: false)
      @number = number
      @cells = cells.freeze
      @hidden = hidden
      freeze
    end

    def hidden?
      @hidden
    end

    # A cell by 0-based index or column letters ("C"); nil past the last.
    def [](index_or_column)
      index = index_or_column.is_a?(Integer) ? index_or_column : Reference.column_index(index_or_column)
      index.negative? ? nil : cells[index]
    end

    def values
      cells.map(&:value)
    end

    # No cell holds a value or a formula.
    def empty?
      cells.all? { |cell| cell.empty? && !cell.formula? }
    end

    def inspect
      "#<#{self.class.name} #{number} cells=#{cells.size}>"
    end
  end
end
