# frozen_string_literal: true

module SheetKit
  module Formula
    # Which cells of a sheet fall inside any of a set of ranges, asked row
    # by row in increasing order, as the rows are streamed. Ranges are
    # [top, bottom, left, right]. Each range is added when the rows reach
    # its top and taken away after its bottom, on a Fenwick tree over the
    # columns, so a cell is checked in O(log columns) whatever the number
    # of ranges. Internal API.
    class Ranges
      def initialize(ranges)
        @starts = ranges.sort_by(&:first)
        @ends = ranges.sort_by { |range| range[1] }
        @started = 0
        @ended = 0
        @tree = Array.new(LAST_COLUMN + 3, 0)
      end

      # The last row any range reaches.
      def last_row
        @ends.last&.[](1) || 0
      end

      # Moves to row number, which must be above the row before; whether
      # any range covers part of it.
      def row(number)
        while (range = @starts[@started]) && range[0] <= number
          change(range[2], range[3], 1)
          @started += 1
        end
        while (range = @ends[@ended]) && range[1] < number
          change(range[2], range[3], -1)
          @ended += 1
        end
        @started > @ended
      end

      # Whether a range covers column in the current row.
      def cover?(column)
        index = column + 1
        total = 0
        while index.positive?
          total += @tree[index]
          index -= index & -index
        end
        total.positive?
      end

      private

      def change(left, right, amount)
        add(left + 1, amount)
        add(right + 2, -amount)
      end

      def add(index, amount)
        while index < @tree.size
          @tree[index] += amount
          index += index & -index
        end
      end
    end
  end
end
