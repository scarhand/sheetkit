# frozen_string_literal: true

module SheetKit
  module Formula
    # The cells the evaluator may read (SPECIFICATION.md, section 6.7):
    # values as the file stores them, and formulas without a saved result.
    # Sheets are known by their index in the workbook. Cells are kept
    # sparse and sorted by row and by column, so a range is read by the
    # cells it holds, never by its size. Internal API.
    #
    # A value is a Float, a String, true or false, an ErrorValue,
    # UNSUPPORTED, or a Pending formula. add converts what else it is
    # given: an Integer to a Float, -0.0 and numbers below Excel's smallest
    # (Float::MIN) to 0.0, anything else to UNSUPPORTED.
    class Store
      # A formula without a saved result: its tree, or the reason it will
      # not be evaluated.
      Pending = Struct.new(:formula)
      # A value the evaluator does not read: a t="d" date or time, which is
      # not converted to a serial, or a number beyond a double.
      UNSUPPORTED = Object.new.freeze
      # The largest Integer that is not beyond the largest double.
      LARGEST = Float::MAX.to_i
      # Rows and columns, each sorted, with the stored cells by row and by
      # column, and the number of cells in the columns before each column.
      Index = Struct.new(:rows, :row_columns, :columns, :column_rows, :before)

      # names: the sheets by index, nil for one that cannot be read.
      def initialize(names)
        @cells = names.map { |name| name.nil? ? nil : {} }
        @names = {}
        names.each_with_index do |name, index|
          next if name.nil?

          key = Store.fold(name)
          @names[key] = @names.include?(key) ? :ambiguous : index
        end
        @indexes = {}
      end

      # Sheet names match as Excel matches them, without regard to case
      # (full Unicode case folding, as String#casecmp? and Reader).
      def self.fold(name)
        name.to_s.downcase(:fold)
      end

      # 0.0 for -0.0 and for numbers below Excel's smallest.
      def self.flush(number)
        number.abs < Float::MIN ? 0.0 : number
      end

      def self.normal(value)
        case value
        when Float then value.finite? ? flush(value) : UNSUPPORTED
        when Integer
          return UNSUPPORTED if value.abs > LARGEST

          # Float() of the digits is the nearest double; to_f may not be.
          flush(value.abs < (2**53) ? value.to_f : Float(value.to_s))
        when String, true, false, ErrorValue, Pending then value
        else UNSUPPORTED
        end
      end

      # The index of the sheet a reference names, or nil when no sheet, or
      # more than one, has that name.
      def sheet(name)
        found = @names[Store.fold(name)]
        found.is_a?(Integer) ? found : nil
      end

      def add(sheet, row, column, value)
        cells = sheet.is_a?(Integer) && sheet >= 0 && @cells[sheet]
        raise ArgumentError, "no sheet #{sheet.inspect} in the store" unless cells

        (cells[row] ||= {})[column] = Store.normal(value)
        @indexes.delete(sheet)
        self
      end

      def add_formula(sheet, row, column, formula)
        add(sheet, row, column, Pending.new(formula))
      end

      # The value at a cell, or nil when none is stored.
      def get(sheet, row, column)
        @cells[sheet]&.[](row)&.[](column)
      end

      # Yields row, column and value of each stored cell from first to last
      # ([row, column] each; nil rows or columns are whole columns or rows),
      # row by row, left to right. The range is walked by its rows or by
      # its columns, whichever visits fewer stored entries; idle is called
      # for each row or column visited that yields nothing, so a caller
      # can count all the work.
      def each_in(sheet, first, last, idle = nil, &block)
        top = first[0] || 1
        bottom = last[0] || LAST_ROW
        left = first[1] || 0
        right = last[1] || LAST_COLUMN
        index = index(sheet) or return
        from_row = start(index.rows, top)
        to_row = start(index.rows, bottom + 1)
        from_column = start(index.columns, left)
        to_column = start(index.columns, right + 1)
        return if from_row >= to_row || from_column >= to_column

        by_columns = (to_column - from_column) + index.before[to_column] - index.before[from_column]
        if to_row - from_row <= by_columns
          by_row(sheet, index, from_row...to_row, left, right, idle, &block)
        else
          by_column(sheet, index, from_column...to_column, top, bottom, idle, &block)
        end
      end

      private

      def by_row(sheet, index, rows, left, right, idle)
        cells = @cells[sheet]
        rows.each do |position|
          row = index.rows[position]
          columns = index.row_columns.fetch(row)
          at = start(columns, left)
          idle&.call if at == columns.size || columns[at] > right
          while at < columns.size && columns[at] <= right
            yield row, columns[at], cells[row][columns[at]]
            at += 1
          end
        end
      end

      def by_column(sheet, index, columns, top, bottom, idle)
        found = []
        columns.each do |position|
          column = index.columns[position]
          rows = index.column_rows.fetch(column)
          at = start(rows, top)
          idle&.call if at == rows.size || rows[at] > bottom
          while at < rows.size && rows[at] <= bottom
            found << [rows[at], column]
            at += 1
          end
        end
        found.sort! if columns.size > 1
        cells = @cells[sheet]
        found.each { |row, column| yield row, column, cells[row][column] }
      end

      # The position of the first entry of sorted at or above value.
      def start(sorted, value)
        sorted.bsearch_index { |entry| entry >= value } || sorted.size
      end

      def index(sheet)
        cells = @cells[sheet] or return nil
        @indexes[sheet] ||= begin
          rows = cells.keys.sort
          row_columns = {}
          column_rows = {}
          rows.each do |row|
            row_columns[row] = cells[row].keys.sort
            row_columns[row].each { |column| (column_rows[column] ||= []) << row }
          end
          columns = column_rows.keys.sort
          before = [0]
          columns.each { |column| before << (before.last + column_rows[column].size) }
          Index.new(rows, row_columns, columns, column_rows, before)
        end
      end
    end
  end
end
