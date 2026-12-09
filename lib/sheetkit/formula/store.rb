# frozen_string_literal: true

module SheetKit
  module Formula
    # The cells the evaluator may read (SPECIFICATION.md, section 6.7):
    # values as the file stores them, and formulas without a saved result.
    # Rows are kept sparse and sorted, so a range is read by the cells it
    # holds, never by its size. Internal API.
    #
    # A value is a Float, a String, true or false, an ErrorValue,
    # UNSUPPORTED, or a Pending formula.
    class Store
      # A formula without a saved result: its tree, or the reason it will
      # not be evaluated.
      Pending = Struct.new(:formula)
      # A value the evaluator does not read: a t="d" date or time, which is
      # not converted to a serial, or a number beyond a double.
      UNSUPPORTED = Object.new.freeze

      def initialize(sheets)
        @sheets = sheets.to_h { |name| [key(name), {}] }
        @sorted = {}
      end

      # The store's key for a sheet name, matched without regard to case as
      # Excel matches them, or nil when the workbook has no such worksheet.
      def sheet(name)
        name = key(name)
        @sheets.include?(name) ? name : nil
      end

      def add(sheet, row, column, value)
        rows = @sheets.fetch(key(sheet))
        cells = rows[row] ||= {}
        cells[column] = value
        @sorted.delete(key(sheet))
        self
      end

      def add_formula(sheet, row, column, formula)
        add(sheet, row, column, Pending.new(formula))
      end

      # The value at a cell, or nil when none is stored.
      def get(sheet, row, column)
        @sheets.fetch(sheet)[row]&.[](column)
      end

      # Yields row, column and value of each stored cell from first to last
      # ([row, column] each; nil rows or columns are whole columns or rows),
      # row by row, left to right.
      def each_in(sheet, first, last)
        top = first[0] || 1
        bottom = last[0] || LAST_ROW
        left = first[1] || 0
        right = last[1] || LAST_COLUMN
        rows, columns = sorted(sheet)
        start = rows.bsearch_index { |row| row >= top } or return
        rows[start..].each do |row|
          break if row > bottom

          cells = @sheets.fetch(sheet)[row]
          columns.fetch(row).each do |column|
            next if column < left
            break if column > right

            yield row, column, cells[column]
          end
        end
      end

      private

      def key(name)
        name.to_s.downcase
      end

      def sorted(sheet)
        @sorted[sheet] ||= begin
          rows = @sheets.fetch(sheet)
          [rows.keys.sort, rows.transform_values { |cells| cells.keys.sort }]
        end
      end
    end
  end
end
