# frozen_string_literal: true

module SheetKit
  # Writes a stored number as a plain decimal, exactly from its text
  # (SPECIFICATION.md, section 6.5): no exponent, no thousands separators,
  # no trailing zeros after the point, no trailing point, and -0 as 0.
  # Internal API.
  module Decimal
    NUMBER = /\A([+-]?)(\d*)(?:\.(\d*))?(?:[eE]([+-]?\d+))?\z/

    module_function

    # shift moves the point to the right: 2 for a percentage.
    def plain(text, shift: 0)
      match = NUMBER.match(text.to_s.strip) or return text.to_s
      sign, whole, fraction, exponent = match.captures
      digits = "#{whole}#{fraction}"
      point = whole.size + exponent.to_i + shift
      if point <= 0
        digits = ("0" * (1 - point)) + digits
        point = 1
      elsif point > digits.size
        digits += "0" * (point - digits.size)
      end
      integer = digits[0, point].sub(/\A0+(?=\d)/, "")
      integer = "0" if integer.empty?
      decimals = digits[point..].to_s.sub(/0+\z/, "")
      text = decimals.empty? ? integer : "#{integer}.#{decimals}"
      sign == "-" && text.match?(/[1-9]/) ? "-#{text}" : text
    end
  end
end
