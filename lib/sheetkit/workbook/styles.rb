# frozen_string_literal: true

module SheetKit
  module Workbook
    # The number format of each cell format (cellXfs) in the styles part
    # (SPECIFICATION.md, sections 5.3 and 6.5). A custom format (numFmt in
    # numFmts) wins over the built-in code of its id; the numFmt of a
    # differential format (dxf, for conditional formatting) is not one.
    # Internal API.
    class Styles < XML::Parser::Handler
      # Built-in codes (ECMA-376 Part 1, 18.8.30). Other ids have no code:
      # applications and locales decide them, so SheetKit does not guess.
      BUILT_IN = {
        0 => "General", 1 => "0", 2 => "0.00", 3 => "#,##0", 4 => "#,##0.00",
        9 => "0%", 10 => "0.00%", 11 => "0.00E+00", 12 => "# ?/?", 13 => "# ??/??",
        14 => "mm-dd-yy", 15 => "d-mmm-yy", 16 => "d-mmm", 17 => "mmm-yy",
        18 => "h:mm AM/PM", 19 => "h:mm:ss AM/PM", 20 => "h:mm", 21 => "h:mm:ss", 22 => "m/d/yy h:mm",
        37 => "#,##0 ;(#,##0)", 38 => "#,##0 ;[Red](#,##0)", 39 => "#,##0.00;(#,##0.00)",
        40 => "#,##0.00;[Red](#,##0.00)", 45 => "mm:ss", 46 => "[h]:mm:ss", 47 => "mmss.0",
        48 => "##0.0E+0", 49 => "@"
      }.freeze

      MAX_FORMATS = 65_536

      def self.read(package, part, limits:, clock:, source_label:)
        handler = new(part: part, limits: limits, source_label: source_label)
        package.open_part(part) do |io|
          XML::Parser.parse(io, handler, part: part, source_label: source_label, limits: limits, clock: clock)
        end
        handler.result(clock)
      end

      # The number formats of a styles part, by cell format index: one
      # NumberFormat per distinct code.
      class Formats
        def initialize(formats)
          @codes = formats.freeze
          freeze
        end

        def size
          @codes.size
        end

        # The NumberFormat of cell format index, nil when it has none, and
        # false when there is no such cell format.
        def [](index)
          return false unless index.between?(0, @codes.size - 1)

          @codes[index]
        end
      end

      def initialize(part:, limits:, source_label:)
        super()
        @part = part
        @limits = limits
        @source_label = source_label
        @custom = {}
        @format_ids = []
        @in_cell_formats = false
        @in_number_formats = false
      end

      def start(name, attributes)
        case name
        when "numFmts" then @in_number_formats = true
        when "numFmt" then custom(attributes) if @in_number_formats
        when "cellXfs" then @in_cell_formats = true
        when "xf" then cell_format(attributes) if @in_cell_formats
        end
      end

      def finish(name)
        case name
        when "cellXfs" then @in_cell_formats = false
        when "numFmts" then @in_number_formats = false
        end
      end

      # Each distinct code is read once, with the clock checked after each.
      def result(clock = nil)
        formats = {}
        Formats.new(@format_ids.map do |id|
          code = id && (@custom[id] || BUILT_IN[id])
          next nil unless code

          formats[code] ||= NumberFormat.new(code).tap { clock&.check!(source: @source_label, part: @part) }
        end)
      end

      private

      def custom(attributes)
        id = integer(attributes["numFmtId"]) or return
        code = Escapes.decode(attributes["formatCode"].to_s)
        max = @limits.max_cell_bytes
        if max && code.bytesize > max
          raise LimitExceededError.new("A number format is over the #{max}-byte limit", limit: :max_cell_bytes,
                                                                                        source: @source_label,
                                                                                        part: @part)
        end
        count!(@custom.size, "number formats")
        @custom[id] = code.freeze
      end

      def cell_format(attributes)
        count!(@format_ids.size, "cell formats")
        @format_ids << integer(attributes["numFmtId"] || "0")
      end

      # Excel allows 64,000 cell formats and a few hundred number formats;
      # a styles part with more than MAX_FORMATS of either is not one a
      # spreadsheet application wrote.
      def count!(count, what)
        return if count < MAX_FORMATS

        raise InvalidFileError.new("The styles part lists more than #{MAX_FORMATS} #{what}", source: @source_label,
                                                                                            part: @part)
      end

      def integer(text)
        Integer(text, 10)
      rescue ArgumentError, TypeError
        nil
      end
    end
  end
end
