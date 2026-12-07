# frozen_string_literal: true

module SheetKit
  # Decodes the _xHHHH_ escapes SpreadsheetML uses for characters XML cannot
  # hold (SPECIFICATION.md, section 6.4): _x000D_ is a carriage return, and
  # _x005F_ a literal underscore, so _x005F_x0041_ stays _x0041_. A UTF-16
  # surrogate pair in two escapes is one character; a lone surrogate is kept
  # as written. Internal API.
  module Escapes
    PATTERN = /_x([0-9A-Fa-f]{4})_/
    PAIR = /_x([Dd][89ABab][0-9A-Fa-f]{2})__x([Dd][C-Fc-f][0-9A-Fa-f]{2})_/

    module_function

    def decode(text)
      return text unless text.include?("_x")

      text = text.gsub(PAIR) do
        high = Regexp.last_match(1).hex
        low = Regexp.last_match(2).hex
        (0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)).chr(Encoding::UTF_8)
      end
      text.gsub(PATTERN) do |escape|
        code = Regexp.last_match(1).hex
        code.between?(0xD800, 0xDFFF) ? escape : code.chr(Encoding::UTF_8)
      end
    end
  end
end
