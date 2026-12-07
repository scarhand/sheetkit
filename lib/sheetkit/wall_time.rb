# frozen_string_literal: true

require "date"

module SheetKit
  # A date and a time of day without a time zone (SPECIFICATION.md, section
  # 6.4, decision 3). A spreadsheet stores no zone, so SheetKit never makes a
  # Time and never guesses one.
  class WallTime
    include Comparable

    SECONDS_PER_DAY = 86_400

    attr_reader :date, :seconds

    def initialize(date, seconds)
      raise ArgumentError, "date must be a Date" unless date.is_a?(Date)

      seconds = Rational(seconds)
      raise ArgumentError, "seconds must be from 0 to below 86,400" unless seconds >= 0 && seconds < SECONDS_PER_DAY

      @date = date
      @seconds = seconds
      freeze
    end

    # ISO 8601 without a zone: 2026-11-16T07:30:00, with .250 when there are
    # milliseconds, and more digits when there are more.
    def to_s
      whole = seconds.floor
      hours, rest = whole.divmod(3600)
      minutes, secs = rest.divmod(60)
      text = format("%sT%02d:%02d:%02d", date.iso8601, hours, minutes, secs)
      fraction = seconds - whole
      return text if fraction.zero?

      digits = fraction.denominator.to_s =~ /\A10*\z/ ? [Math.log10(fraction.denominator).round, 3].max : 9
      text + format(".%0#{digits}d", (fraction * (10**digits)).round).sub(/(\d{3,}?)0+\z/, '\1')
    end
    alias iso8601 to_s

    def <=>(other)
      return nil unless other.is_a?(WallTime)

      [date, seconds] <=> [other.date, other.seconds]
    end

    def ==(other)
      other.is_a?(WallTime) && date == other.date && seconds == other.seconds
    end
    alias eql? ==

    def hash
      [self.class, date, seconds].hash
    end

    def inspect
      "#<#{self.class.name} #{self}>"
    end
  end
end
