# frozen_string_literal: true

module SheetKit
  # Reads a stored number exactly from its text (SPECIFICATION.md, sections
  # 6.4 and 6.5) and writes it as a plain decimal: no exponent, no thousands
  # separators, no trailing zeros after the point, no trailing point, and -0
  # as 0.
  #
  # A number whose decimal point would move more than MAX_SHIFT places
  # beyond its digits is out of range: no double needs more, and the work
  # and text it would take grow with the exponent. A number whose digits are
  # all zero is 0, whatever its exponent. Nothing here builds text or
  # numbers longer than the stored digits plus MAX_SHIFT. Internal API.
  module Decimal
    NUMBER = /\A([+-]?)(\d*)(?:\.(\d*))?(?:[eE]([+-]?)(\d+))?\z/
    MAX_SHIFT = 400
    # Exponents with more digits than this are out of range unread.
    EXPONENT_DIGITS = 18
    # Text that is already a plain decimal (apart from -0).
    PLAIN = /\A-?(?:0|[1-9]\d*)(?:\.\d*[1-9])?\z/

    module_function

    # [negative, digits, point] with the point after point digits (negative
    # or past the digits when the exponent moves it there); [false, "", 0]
    # for zero; :out_of_range; or nil when text is not a number.
    def parts(text)
      match = NUMBER.match(text.to_s.strip) or return nil
      sign, whole, fraction, exponent_sign, exponent = match.captures
      return nil if whole.empty? && fraction.to_s.empty?

      digits = "#{whole}#{fraction}"
      return [false, "", 0] unless digits.match?(/[1-9]/)

      shift = 0
      if exponent
        exponent = exponent.sub(/\A0+(?=\d)/, "")
        return :out_of_range if exponent.size > EXPONENT_DIGITS

        shift = exponent_sign == "-" ? -Integer(exponent, 10) : Integer(exponent, 10)
      end
      point = whole.size + shift
      return :out_of_range if point < -MAX_SHIFT || point > digits.size + MAX_SHIFT

      [sign == "-", digits, point]
    end

    # The exact value as a Rational, or nil when out of range or not a number.
    def rational(text)
      parts = parts(text)
      return nil unless parts.is_a?(Array)

      negative, digits, point = parts
      return Rational(0) if digits.empty?

      places = digits.size - point
      value = places.negative? ? Rational(digits.to_i * (10**-places)) : Rational(digits.to_i, 10**places)
      negative ? -value : value
    end

    # The plain decimal of text, with the point moved shift places to the
    # right (2 for a percentage). Text that is not a number in range is
    # returned as it is.
    def plain(text, shift: 0)
      return text.dup if shift.zero? && text.is_a?(String) && PLAIN.match?(text) && text != "-0"

      parts = parts(text)
      return text.to_s unless parts.is_a?(Array)

      negative, digits, point = parts
      return "0" if digits.empty?

      point += shift
      if point <= 0
        digits = ("0" * (1 - point)) + digits
        point = 1
      elsif point > digits.size
        digits += "0" * (point - digits.size)
      end
      integer = digits[0, point].sub(/\A0+(?=\d)/, "")
      decimals = digits[point..].to_s.sub(/0+\z/, "")
      text = decimals.empty? ? integer : "#{integer}.#{decimals}"
      negative && text.match?(/[1-9]/) ? "-#{text}" : text
    end
  end
end
