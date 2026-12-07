# frozen_string_literal: true

require "date"

module SheetKit
  # Turns a stored number under a date or time format into a date, a time or
  # a date-time (SPECIFICATION.md, section 6.4), exactly from its text.
  # Internal API.
  module Serial
    SECONDS_PER_DAY = WallTime::SECONDS_PER_DAY
    # The 1900 system: serial 1 is 1900-01-01 counted from 1899-12-31, and
    # from serial 61 (1900-03-01) days count from 1899-12-30, because serial
    # 60 is 29 February 1900, which never was.
    EPOCH_1900_EARLY = Date.new(1899, 12, 31)
    EPOCH_1900 = Date.new(1899, 12, 30)
    EPOCH_1904 = Date.new(1904, 1, 1)
    # The first serial after 9999-12-31.
    END_1900 = 2_958_466
    END_1904 = 2_957_004
    LAST_DATE = Date.new(9999, 12, 31)

    module_function

    # [kind, value] for serial (a Rational, exact from the stored text)
    # under format, or nil when it stays a :number: a negative serial, or a
    # date outside the valid range.
    def type(serial, format, date1904:)
      return nil if serial.negative?

      if format.date?
        date_value(serial, date1904, time: format.time?)
      elsif format.elapsed? || serial < 1
        [:time, seconds(serial)]
      else
        # A date with a time, shown only as its time.
        date_value(serial, date1904, time: true)
      end
    end

    def date_value(serial, date1904, time:)
      return nil unless valid?(serial, date1904)

      day = serial.floor
      date = date_of(day, date1904)
      fraction = serial - day
      return [:date, date] unless time || !fraction.zero?

      seconds = seconds(fraction)
      if seconds >= SECONDS_PER_DAY
        date += 1
        seconds -= SECONDS_PER_DAY
        # Rounding up past 9999-12-31 leaves the valid range.
        return nil if date > LAST_DATE
      end
      [:date_time, WallTime.new(date, seconds)]
    end

    def valid?(serial, date1904)
      return serial < END_1904 if date1904

      serial >= 1 && serial < END_1900 && !(serial >= 60 && serial < 61)
    end

    def date_of(day, date1904)
      return EPOCH_1904 + day if date1904

      day < 60 ? EPOCH_1900_EARLY + day : EPOCH_1900 + day
    end

    # Seconds, rounded to the millisecond with ties to even, to remove the
    # binary noise of a stored double.
    def seconds(days)
      (days * SECONDS_PER_DAY).round(3, half: :even)
    end
  end
end
