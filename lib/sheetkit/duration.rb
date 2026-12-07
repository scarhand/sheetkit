# frozen_string_literal: true

module SheetKit
  # Writes a :time cell's seconds (SPECIFICATION.md, section 6.5), by the
  # format's largest unit:
  #
  # - hours (h, [h]), or a value of an hour or more under a format with no
  #   unit larger than minutes: h:mm:ss, with every elapsed hour (26:15:00);
  # - elapsed minutes ([m]): total minutes, m:ss (75:00);
  # - elapsed seconds ([s]): total seconds (4500);
  # - otherwise m:ss (1:32, 0:45).
  #
  # Fractions of a second: as many digits as the format shows, up to 3, or
  # more when the value has them. A serial's time is held to the
  # millisecond; a t="d" time keeps every stored digit, at most
  # MAX_DIGITS. Any other value is rounded to MAX_DIGITS first, so a
  # fraction never rounds up into the next second. Internal API.
  module Duration
    MAX_DIGITS = 9
    MAX_FORMAT_DIGITS = 3

    module_function

    def text(seconds, number_format)
      seconds = Rational(seconds)
      needed = digits(seconds)
      unless needed
        seconds = seconds.round(MAX_DIGITS, half: :even)
        needed = digits(seconds)
      end
      whole = seconds.floor
      fraction = fraction(seconds - whole, [number_format&.fraction_digits.to_i, MAX_FORMAT_DIGITS].min, needed)
      case style(number_format, whole)
      when :hours
        hours, rest = whole.divmod(3600)
        minutes, secs = rest.divmod(60)
        format("%d:%02d:%02d%s", hours, minutes, secs, fraction)
      when :seconds then "#{whole}#{fraction}"
      else
        minutes, secs = whole.divmod(60)
        format("%d:%02d%s", minutes, secs, fraction)
      end
    end

    def style(number_format, whole)
      case number_format&.elapsed
      when :minutes then return :minutes
      when :seconds then return :seconds
      end
      return :hours if number_format&.largest_unit == :hours || whole >= 3600

      :minutes
    end

    # The fewest decimal places that hold value exactly, up to MAX_DIGITS,
    # or nil.
    def digits(value)
      (0..MAX_DIGITS).find { |places| (value * (10**places)).denominator == 1 }
    end

    def fraction(fraction, shown, needed)
      digits = [shown, needed].max
      return "" if digits.zero?

      ".#{format("%0#{digits}d", (fraction * (10**digits)).to_i)}"
    end
  end
end
