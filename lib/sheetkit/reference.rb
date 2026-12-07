# frozen_string_literal: true

module SheetKit
  # Column letters and cell references ("A", "AB", "C7"). Internal API.
  module Reference
    module_function

    # "A" is 0, "Z" 25, "AA" 26.
    def column_index(letters)
      letters.to_s.upcase.each_byte.inject(0) { |sum, byte| (sum * 26) + (byte - 64) } - 1
    end

    # 0 is "A", 26 "AA".
    def column_name(index)
      name = +""
      index += 1
      while index.positive?
        index, remainder = (index - 1).divmod(26)
        name.prepend((65 + remainder).chr)
      end
      name
    end

    def cell(row, column)
      "#{column_name(column)}#{row}"
    end

    DOLLAR = 36

    # [row, column] of a reference such as "C7" or "$C$7" (1-based row,
    # 0-based column): one to three letters, then a row from 1 with at most
    # seven digits. nil when it is not one. Read byte by byte: every cell of
    # a sheet has one.
    def parse(reference)
      text = reference.to_s
      size = text.bytesize
      at = text.getbyte(0) == DOLLAR ? 1 : 0
      column = 0
      letters = 0
      while at < size
        byte = text.getbyte(at) | 0x20
        break unless byte.between?(97, 122)

        column = (column * 26) + (byte - 96)
        letters += 1
        at += 1
      end
      return nil unless letters.between?(1, 3)

      at += 1 if text.getbyte(at) == DOLLAR
      return nil if at >= size || text.getbyte(at) == 48 || size - at > 7

      row = 0
      while at < size
        byte = text.getbyte(at)
        return nil unless byte.between?(48, 57)

        row = (row * 10) + (byte - 48)
        at += 1
      end
      [row, column - 1]
    end

    # [first, last] of a range such as "A2:C9", each [row, column]; a single
    # cell is a range of one. nil when it is not one.
    def parse_range(range)
      first, last, extra = range.to_s.split(":")
      return nil if extra

      first = parse(first) or return nil
      last = last ? parse(last) : first
      return nil unless last

      [[[first[0], last[0]].min, [first[1], last[1]].min], [[first[0], last[0]].max, [first[1], last[1]].max]]
    end
  end
end
