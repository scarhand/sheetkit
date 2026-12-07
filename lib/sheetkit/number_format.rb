# frozen_string_literal: true

module SheetKit
  # What a number format code says about a number (SPECIFICATION.md,
  # section 6.5): whether it shows a date, a time or both, whether the time
  # is elapsed, its largest unit, the digits it shows after the seconds, and
  # whether it is a percentage. Only the first section decides. It never
  # changes a value. Internal API.
  class NumberFormat
    ELAPSED = /\A(?:h+|m+|s+)\z/i
    SYSTEM_DATE = "$-F800"
    SYSTEM_TIME = "$-F400"
    CACHE_SIZE = 4096

    # largest_unit is :hours, :minutes or :seconds for a time, nil otherwise;
    # elapsed is the unit of an elapsed code ([h], [m], [s]), or nil.
    attr_reader :code, :largest_unit, :elapsed, :fraction_digits

    def self.for(code)
      return nil if code.nil?

      @cache ||= {}
      @cache.clear if @cache.size >= CACHE_SIZE
      @cache[code] ||= new(code)
    end

    def initialize(code)
      @code = code.to_s
      @date = false
      @time = false
      @percent = false
      @elapsed = nil
      @fraction_digits = 0
      read(tokens)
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

    private

    # The codes of the first section, in order: [kind, length] with kind
    # :year, :era, :day, :month_or_minute, :hour, :second, :ampm or
    # :elapsed_h/m/s. Literals, separators and brackets are skipped.
    def tokens
      text = @code
      tokens = []
      at = 0
      while at < text.size
        char = text[at]
        case char
        when ";" then break
        when '"'
          closing = text.index('"', at + 1) or break
          at = closing + 1
          next
        when "\\", "_", "*"
          at += 2
          next
        when "["
          closing = text.index("]", at + 1) or break
          bracket(text[(at + 1)...closing], tokens)
          at = closing + 1
          next
        when "%"
          @percent = true
        when "."
          if tokens.last && %i[second elapsed_s].include?(tokens.last[0]) && text[at + 1] == "0"
            zeros = text[(at + 1)..][/\A0+/]
            @fraction_digits = zeros.size
            at += 1 + zeros.size
            next
          end
        else
          if text[at, 7].casecmp?("General")
            at += 7
            next
          end
          if "Ee".include?(char) && ["+", "-"].include?(text[at + 1])
            at += 2
            next
          end
          if text[at, 5].casecmp?("AM/PM")
            tokens << [:ampm, 5]
            at += 5
            next
          end
          if text[at, 3].casecmp?("A/P")
            tokens << [:ampm, 3]
            at += 3
            next
          end
          kind = LETTERS[char.downcase]
          if kind
            run = text[at..][/\A#{Regexp.escape(char)}+/i].size
            tokens << [kind, run]
            at += run
            next
          end
        end
        at += 1
      end
      tokens
    end

    LETTERS = { "y" => :year, "e" => :year, "g" => :era, "b" => :year, "d" => :day, "m" => :month_or_minute,
                "h" => :hour, "s" => :second }.freeze
    private_constant :LETTERS

    def bracket(content, tokens)
      if ELAPSED.match?(content)
        tokens << [:"elapsed_#{content[0].downcase}", content.size]
      elsif content.casecmp?(SYSTEM_DATE)
        @date = true
      elsif content.casecmp?(SYSTEM_TIME)
        @time = true
      end
    end

    HOURS = %i[hour elapsed_h].freeze
    SECONDS = %i[second elapsed_s].freeze
    private_constant :HOURS, :SECONDS

    def read(tokens)
      units = []
      tokens.each_with_index do |(kind, length), index|
        case kind
        when :year, :era, :day then @date = true
        when :month_or_minute
          if length <= 2 && minute?(tokens, index)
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
          unit = { elapsed_h: :hours, elapsed_m: :minutes, elapsed_s: :seconds }.fetch(kind)
          @elapsed ||= unit
          units << unit
        end
      end
      @largest_unit = %i[hours minutes seconds].find { |unit| units.include?(unit) } if @time
    end

    # m and mm are minutes after an hour code or before a seconds code,
    # counting only codes, so separators and literals between do not matter.
    def minute?(tokens, index)
      before = tokens[0...index].reverse.find { |kind, _| kind != :ampm }
      after = tokens[(index + 1)..].find { |kind, _| kind != :ampm }
      (before && HOURS.include?(before[0])) || (after && SECONDS.include?(after[0])) ? true : false
    end
  end
end
