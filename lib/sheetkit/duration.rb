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
  # Fractions of a second: as many digits as the format shows, or more when
  # the value has them, at most 3 (the value is held to the millisecond).
  # Internal API.
  module Duration
    module_function

    def text(seconds, number_format)
      seconds = Rational(seconds)
      whole = seconds.floor
      fraction = fraction(seconds - whole, number_format&.fraction_digits.to_i)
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

    def fraction(fraction, shown)
      millis = format("%03d", (fraction * 1000).round)
      needed = millis.sub(/0+\z/, "").size
      digits = [shown, needed].max
      return "" if digits.zero?

      ".#{(millis + ('0' * digits))[0, digits]}"
    end
  end
end
