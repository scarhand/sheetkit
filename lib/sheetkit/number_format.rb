# frozen_string_literal: true

module SheetKit
  # What a number format code says about a number (SPECIFICATION.md,
  # section 6.5): whether it shows a date, a time or both, whether the time
  # is elapsed, its largest unit, the digits it shows after the seconds, and
  # whether it is a percentage. Only the first section decides. It never
  # changes a value.
  #
  # A code longer than MAX_LENGTH characters, which Excel never writes, is
  # read as General. Reading is linear in the code's length. The styles part
  # makes one NumberFormat per code; there is no process-wide cache.
  # Internal API.
  class NumberFormat
    MAX_LENGTH = 255
    ELAPSED = /\A(?:h+|m+|s+)\z/i
    SYSTEM_DATE = "$-F800"
    SYSTEM_TIME = "$-F400"
    LETTERS = { "y" => :year, "e" => :year, "g" => :era, "b" => :year, "d" => :day, "m" => :month_or_minute,
                "h" => :hour, "s" => :second }.freeze
    HOURS = %i[hour elapsed_h].freeze
    SECONDS = %i[second elapsed_s].freeze
    ELAPSED_UNITS = { elapsed_h: :hours, elapsed_m: :minutes, elapsed_s: :seconds }.freeze
    private_constant :LETTERS, :HOURS, :SECONDS, :ELAPSED_UNITS

    # largest_unit is :hours, :minutes or :seconds for a time, nil otherwise;
    # elapsed is the unit of an elapsed code ([h], [m], [s]), or nil.
    attr_reader :code, :largest_unit, :elapsed, :fraction_digits

    # A NumberFormat for code (a String, a NumberFormat or nil).
    def self.wrap(code)
      return code if code.nil? || code.is_a?(NumberFormat)

      new(code)
    end

    def initialize(code)
      @code = code.to_s.dup.freeze
      @date = false
      @time = false
      @percent = false
      @elapsed = nil
      @fraction_digits = 0
      read(tokens) if @code.size <= MAX_LENGTH
      freeze
    end

    def date?
      @date
    end

    def time?
      @time
    end

    def percent?
      @percent
    end

    def elapsed?
      !@elapsed.nil?
    end

    def inspect
      "#<#{self.class.name} #{@code[0, 40].inspect}>"
    end

    private

    # The codes of the first section, in order: [kind, length] with kind
    # :year, :era, :day, :month_or_minute, :hour, :second, :ampm or
    # :elapsed_h/m/s. Literals, separators and brackets are skipped.
    def tokens
      chars = @code.chars
      tokens = []
      at = 0
      while at < chars.size
        char = chars[at]
        case char
        when ";" then break
        when '"'
          closing = find(chars, '"', at + 1) or break
          at = closing + 1
          next
        when "\\", "_", "*"
          at += 2
          next
        when "["
          closing = find(chars, "]", at + 1) or break
          bracket(chars[(at + 1)...closing].join, tokens)
          at = closing + 1
          next
        when "%"
          @percent = true
        when "."
          if tokens.last && SECONDS.include?(tokens.last[0]) && chars[at + 1] == "0"
            zeros = run(chars, at + 1) { |next_char| next_char == "0" }
            @fraction_digits = zeros
            at += 1 + zeros
            next
          end
        else
          if word?(chars, at, "General")
            at += 7
            next
          end
          if "Ee".include?(char) && ["+", "-"].include?(chars[at + 1])
            at += 2
            next
          end
          if word?(chars, at, "AM/PM")
            tokens << [:ampm, 5]
            at += 5
            next
          end
          if word?(chars, at, "A/P")
            tokens << [:ampm, 3]
            at += 3
            next
          end
          lower = char.downcase
          if (kind = LETTERS[lower])
            length = run(chars, at) { |next_char| next_char.downcase == lower }
            tokens << [kind, length]
            at += length
            next
          end
        end
        at += 1
      end
      tokens
    end

    def find(chars, char, from)
      (from...chars.size).find { |index| chars[index] == char }
    end

    # The number of characters from at that match.
    def run(chars, at)
      length = 0
      length += 1 while at + length < chars.size && yield(chars[at + length])
      length
    end

    def word?(chars, at, word)
      chars[at, word.size].join.casecmp?(word)
    end

    def bracket(content, tokens)
      if ELAPSED.match?(content)
        tokens << [:"elapsed_#{content[0].downcase}", content.size]
      elsif content.casecmp?(SYSTEM_DATE)
        @date = true
      elsif content.casecmp?(SYSTEM_TIME)
        @time = true
      end
    end

    def read(tokens)
      before, after = neighbours(tokens)
      units = []
      tokens.each_with_index do |(kind, length), index|
        case kind
        when :year, :era, :day then @date = true
        when :month_or_minute
          if length <= 2 && (HOURS.include?(before[index]) || SECONDS.include?(after[index]))
            @time = true
            units << :minutes
          else
            @date = true
          end
        when :hour then (@time = true) && units << :hours
        when :second then (@time = true) && units << :seconds
        when :ampm then @time = true
        else
          @time = true
          unit = ELAPSED_UNITS.fetch(kind)
          @elapsed ||= unit
          units << unit
        end
      end
      @largest_unit = %i[hours minutes seconds].find { |unit| units.include?(unit) } if @time
    end

    # For each token, the kind of the nearest code before it and after it,
    # skipping AM/PM: m and mm are minutes after an hour code or before a
    # seconds code. One pass each way.
    def neighbours(tokens)
      before = []
      last = nil
      tokens.each do |kind, _|
        before << last
        last = kind unless kind == :ampm
      end
      after = []
      last = nil
      tokens.reverse_each do |kind, _|
        after << last
        last = kind unless kind == :ampm
      end
      [before, after.reverse!]
    end
  end
end
