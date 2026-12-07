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
  end
end
