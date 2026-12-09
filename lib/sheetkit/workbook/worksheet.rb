# frozen_string_literal: true

require "date"

module SheetKit
  module Workbook
    # Streams the rows of one worksheet part, or reads its merged ranges and
    # hidden columns (SPECIFICATION.md, sections 6.2 to 6.4). Internal API.
    #
    # Rows come in file order and must increase; cells are sorted within a
    # row and a column stored twice is invalid. A missing r attribute
    # continues from the previous row or cell. A number under a date or
    # time format is a date, a time or a date-time (Serial).
    class Worksheet
      Metadata = Struct.new(:merged_ranges, :hidden_columns, keyword_init: true)

      # computed: for formula evaluation (section 6.7), a callable (row,
      # column) giving the Result of a formula without a saved result.
      def initialize(package, part, strings:, styles:, limits:, clock:, source_label:, date1904: false, computed: nil)
        @date1904 = date1904
        @computed = computed
        @package = package
        @part = part
        @strings = strings
        @styles = styles
        @limits = limits
        @clock = clock
        @source_label = source_label
      end

      # Yields each Row. Errors raised by the block are the caller's and
      # pass through unchanged.
      def each_row(&block)
        emit = lambda do |row|
          block.call(row)
        rescue Exception => e # rubocop:disable Lint/RescueException
          raise XML::Parser::Passthrough, e
        end
        parse(RowsHandler.new(strings: @strings, styles: @styles, date1904: @date1904, computed: @computed,
                            **context, emit: emit))
      end

      def metadata
        handler = MetadataHandler.new(**context)
        parse(handler)
        Metadata.new(merged_ranges: handler.merged_ranges.freeze, hidden_columns: handler.hidden_columns.freeze)
      end

      private

      def context
        { part: @part, limits: @limits, source_label: @source_label }
      end

      def parse(handler)
        @package.open_part(@part) do |io|
          XML::Parser.parse(io, handler, part: @part, source_label: @source_label, limits: @limits, clock: @clock)
        end
      end

      # Shared by both handlers: positions and errors.
      class Base < XML::Parser::Handler
        def initialize(part:, limits:, source_label:)
          super()
          @part = part
          @limits = limits
          @source_label = source_label
        end

        private

        def invalid(message, row: nil, reference: nil)
          raise InvalidFileError.new(message, source: @source_label, part: @part, row: row, reference: reference)
        end

        def limit(name, message, row: nil, reference: nil)
          raise LimitExceededError.new(message, limit: name, source: @source_label, part: @part, row: row,
                                                reference: reference)
        end
      end

      # Merged ranges and hidden columns, for Sheet#merged_ranges and
      # #hidden_columns. Cells are not read.
      class MetadataHandler < Base
        attr_reader :merged_ranges

        def initialize(**)
          super
          @merged_ranges = []
          @hidden_ranges = []
        end

        # 0-based, sorted: the hidden ranges merged once, so repeated or
        # overlapping <col> elements cost nothing more.
        def hidden_columns
          columns = []
          upto = 0
          @hidden_ranges.sort.each do |first, last|
            first = [first, upto + 1].max
            next if last < first

            columns.concat(((first - 1)..(last - 1)).to_a)
            upto = last
          end
          columns
        end

        def start(name, attributes)
          case name
          when "col" then column(attributes)
          when "mergeCell" then merge(attributes)
          end
        end

        private

        def column(attributes)
          return unless TRUE_VALUES.include?(attributes["hidden"].to_s.downcase)

          first = Integer(attributes["min"], 10)
          last = Integer(attributes["max"] || attributes["min"], 10)
          invalid("A column range is not valid") unless first.positive? && last >= first
          last = [last, @limits.max_columns || 16_384].min
          @hidden_ranges << [first, last] if last >= first
        rescue ArgumentError, TypeError
          invalid("A column range is not valid")
        end

        def merge(attributes)
          ref = attributes["ref"].to_s
          invalid("A merged range is not valid") unless Reference.parse_range(ref)

          @merged_ranges << ref.upcase.delete("$")
        end
      end

      # Rows and their cells.
      class RowsHandler < Base
        NUMBER = /\A[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?\z/
        INTEGER = /\A[+-]?\d+\z/
        ISO_DATE = /\A(\d{4})-(\d{2})-(\d{2})\z/
        ISO_TIME = /(\d{2}):(\d{2})(?::(\d{2})(\.\d{1,9})?)?/
        ISO_DATE_TIME = /\A(\d{4})-(\d{2})-(\d{2})T#{ISO_TIME}\z/
        ISO_TIME_ONLY = /\A#{ISO_TIME}\z/
        BOOLEANS = { "1" => true, "true" => true, "0" => false, "false" => false }.freeze

        # A formula that covers a range: an array formula or a data table.
        Covering = Struct.new(:first, :last, :type, :range)

        # The ranges of the array formulas and data tables that reach the
        # current row. A range starts at its anchor, and ranges may not
        # overlap, so those reaching one row hold distinct columns: one
        # lookup per cell, never more than 16,384 at once.
        class Coverings
          def initialize
            @by_column = [] # sorted by first column
            @by_end = [] # sorted by last row
          end

          def empty?
            @by_column.empty?
          end

          # Drops the ranges that end before row.
          def start_row(row)
            while (covering = @by_end.first) && covering.last[0] < row
              @by_end.shift
              @by_column.delete_at(column_index(covering.first[1]))
            end
          end

          # Adds a range that starts in the current row; false when it
          # overlaps one held.
          def add(covering)
            first_column = covering.first[1]
            index = @by_column.bsearch_index { |held| held.first[1] > first_column } || @by_column.size
            before = index.positive? && @by_column[index - 1]
            after = @by_column[index]
            return false if before && before.last[1] >= first_column
            return false if after && after.first[1] <= covering.last[1]

            @by_column.insert(index, covering)
            at = @by_end.bsearch_index { |held| held.last[0] > covering.last[0] } || @by_end.size
            @by_end.insert(at, covering)
            true
          end

          def find(column)
            index = @by_column.bsearch_index { |held| held.first[1] > column } || @by_column.size
            return nil unless index.positive?

            covering = @by_column[index - 1]
            covering if column <= covering.last[1]
          end

          private

          def column_index(column)
            @by_column.bsearch_index { |held| held.first[1] >= column }
          end
        end

        def initialize(strings:, styles:, emit:, date1904: false, computed: nil, **context)
          super(**context)
          @computed = computed
          @date1904 = date1904
          @strings = strings
          @styles = styles
          @emit = emit
          @in_data = false
          @row = nil
          @previous_row = nil
          @cell = nil
          @target = nil
          @phonetic = 0
          @cells_read = 0
          @shared = {}
          @coverings = Coverings.new
          # Column indexes of upper-case column letters seen in this sheet.
          @letters = {}
        end

        def start(name, attributes)
          if name == "sheetData"
            @in_data = true
            return
          end
          return unless @in_data

          case name
          when "row" then start_row(attributes)
          when "c" then start_cell(attributes) if @row
          else start_in_cell(name, attributes) if @cell
          end
        end

        def text(string)
          return unless @target

          @target << string
          max = @limits.max_cell_bytes
          return unless max && @target.bytesize > max

          limit(:max_cell_bytes, "A cell is over the #{max}-byte limit", row: @row[:number],
                                                                          reference: reference)
        end

        def finish(name)
          return unless @in_data

          case name
          when "sheetData" then @in_data = false
          when "row" then finish_row if @row
          when "c" then finish_cell if @cell
          when "v", "f" then @target = nil
          when "t"
            if @target && @cell && @cell[:inline]
              @cell[:inline] << @target
              @target = nil
            end
          when "rPh" then @phonetic -= 1 if @cell
          end
        end

        private

        def reference
          Reference.cell(@row[:number], @cell[:column])
        end

        def start_row(attributes)
          number = attributes["r"] ? integer(attributes["r"]) : (@previous_row || 0) + 1
          invalid("A row number is not valid", row: @previous_row) unless number&.positive?
          invalid("Row #{number} is out of order", row: number) if @previous_row && number <= @previous_row

          max = @limits.max_rows
          limit(:max_rows, "More than #{max} rows", row: number) if max && number > max

          @row = { number: number, hidden: TRUE_VALUES.include?(attributes["hidden"].to_s.downcase), cells: [],
                   columns: {}, last_column: -1, suffix: number.to_s }
          @coverings.start_row(number)
        end

        def finish_row
          row = @row
          @previous_row = row[:number]
          @row = nil
          @emit.call(Row.new(number: row[:number], cells: row[:cells], hidden: row[:hidden]))
        end

        def start_cell(attributes)
          number = @row[:number]
          if (stored = attributes["r"])
            column = column_of(stored)
          else
            column = @row[:last_column] + 1
          end

          max = @limits.max_columns
          if max && column >= max
            limit(:max_columns, "More than #{max} columns", row: number, reference: Reference.cell(number, column))
          end
          invalid("A column is stored twice", row: number, reference: Reference.cell(number, column)) if @row[:columns][column]

          @cells_read += 1
          max_cells = @limits.max_cells
          limit(:max_cells, "More than #{max_cells} cells", row: number) if max_cells && @cells_read > max_cells

          @row[:columns][column] = true
          @row[:last_column] = column
          @cell = { column: column, type: attributes["t"], style: attributes["s"], value: nil, formula: nil,
                    formula_text: nil, inline: nil }
        end

        # The column of a cell reference in the current row. A reference of
        # upper-case letters and the row number is looked up by its letters;
        # any other form is parsed in full.
        def column_of(stored)
          suffix = @row[:suffix]
          if stored.end_with?(suffix) && (length = stored.bytesize - suffix.bytesize).between?(1, 3)
            letters = stored.byteslice(0, length)
            column = @letters[letters]
            return column if column
            return @letters[letters] = Reference.column_index(letters) if letters.match?(/\A[A-Z]+\z/)
          end

          number = @row[:number]
          row, column = Reference.parse(stored)
          invalid("A cell reference is not valid", row: number) unless row
          invalid("A cell reference is outside its row", row: number) unless row == number
          column
        end

        def start_in_cell(name, attributes)
          case name
          when "v" then @target = @cell[:value] = +""
          when "f"
            @cell[:formula] = attributes
            @target = @cell[:formula_text] = +""
          when "is" then @cell[:inline] = +""
          when "rPh" then @phonetic += 1
          when "t" then @target = +"" if @cell[:inline] && @phonetic.zero?
          end
        end

        def finish_cell
          cell = @cell
          @target = nil
          @phonetic = 0
          @row[:cells] << build(cell)
          @cell = nil
        end

        # The cell's reference text is made only for errors and formulas.
        def build(cell)
          row = @row[:number]
          format = number_format(cell[:style], row)
          attributes = value(cell, row, format)
          attributes[:row] = row
          attributes[:column] = cell[:column]
          attributes[:number_format] = format
          attributes.merge!(formula(cell, row)) if cell[:formula] || !@coverings.empty?
          attributes.merge!(computed(row, format)) if @computed && attributes[:formula_type] && attributes[:kind] == :empty
          Cell.new(**attributes)
        end

        # A computed result typed as a stored value would be, or the reason
        # the formula was not evaluated.
        def computed(row, format)
          result = @computed.call(row, @cell[:column]) or return {}
          return { not_evaluated_reason: result.reason } if result.reason

          value = result.value
          case value
          when Float then computed_number(value, format)
          when String then { kind: :string, value: value, computed: true }
          when true, false then { kind: :boolean, value: value, computed: true }
          else { kind: :error, value: value.value, computed: true }
          end
        end

        # From the exact value of the shortest decimal that gives back the
        # double.
        def computed_number(value, format)
          if format && (format.date? || format.time?) &&
             (typed = Serial.type(Decimal.rational(value.to_s), format, date1904: @date1904))
            return { kind: typed[0], value: typed[1], computed: true, elapsed: typed[0] == :time && format.elapsed? }
          end

          { kind: :number, value: value, computed: true }
        end

        def number_format(style, row)
          index = style ? integer(style) : 0
          invalid("A style index is not valid", row: row, reference: reference) unless index && index >= 0
          if @styles.nil?
            return nil if index.zero?

            invalid("The cell refers to a style the workbook does not have", row: row, reference: reference)
          end
          return nil if index.zero? && @styles.size.zero?

          format = @styles[index]
          invalid("The cell refers to a style the workbook does not have", row: row, reference: reference) if format == false
          format
        end

        def formula(cell, row)
          attributes = cell[:formula]
          return covering(cell[:column]) unless attributes

          text = Escapes.decode(cell[:formula_text].to_s)
          ref = reference
          case attributes["t"]
          when "shared" then shared(attributes, text, row, ref)
          when "array", "dataTable" then anchor(attributes, text, row, ref)
          else { formula_type: :normal, formula: text }
          end
        end

        def shared(attributes, text, row, ref)
          index = integer(attributes["si"])
          invalid("A shared formula has no index", row: row, reference: ref) unless index && index >= 0
          @shared[index] = [text, ref].freeze if !text.empty? && !@shared.key?(index)
          master_text, master = @shared[index]
          { formula_type: :shared, formula: text.empty? ? nil : text, shared_formula_index: index,
            shared_formula: master_text, shared_formula_master: master }
        end

        def anchor(attributes, text, row, ref)
          stored = attributes["ref"].to_s
          first, last = Reference.parse_range(stored.empty? ? ref : stored)
          invalid("A formula range is not valid", row: row, reference: ref) unless first
          invalid("A formula range does not start at its cell", row: row, reference: ref) unless first == [row, @cell[:column]]

          type = attributes["t"] == "array" ? :array : :data_table
          range = Reference.cell(*first) + (first == last ? "" : ":#{Reference.cell(*last)}")
          if first != last && !@coverings.add(Covering.new(first, last, type, range))
            invalid("Formula ranges overlap", row: row, reference: ref)
          end
          if type == :array
            { formula_type: :array, formula: text, array_formula_range: range }
          else
            { formula_type: :data_table }
          end
        end

        def covering(column)
          found = @coverings.find(column) or return {}
          return { formula_type: :data_table } if found.type == :data_table

          { formula_type: :array, array_formula_range: found.range }
        end

        def value(cell, row, format)
          stored = cell[:value]
          case cell[:type]
          when "s" then shared_string(stored, row)
          when "inlineStr"
            text = cell[:inline] || stored
            text ? string(Escapes.decode(text)) : empty
          when "str" then stored ? string(Escapes.decode(stored)) : empty
          when "b" then boolean(stored, row)
          when "e" then stored ? { kind: :error, value: stored, raw_value: stored } : empty
          when "d" then iso(stored)
          when nil, "n" then number(stored, row, format)
          else invalid("The cell type is not valid", row: row, reference: reference)
          end
        end

        def empty
          { kind: :empty, cached: false }
        end

        def string(text)
          { kind: :string, value: text, raw_value: text }
        end

        def shared_string(stored, row)
          return empty if stored.nil?

          index = integer(stored.strip)
          invalid("A shared-string index is not valid", row: row, reference: reference) unless index && index >= 0
          unless @strings && index < @strings.size
            invalid("The cell refers to a shared string the workbook does not have", row: row, reference: reference)
          end
          string(@strings[index])
        end

        def boolean(stored, row)
          return empty if stored.nil?

          value = BOOLEANS.fetch(stored.strip.downcase) { invalid("A boolean is not valid", row: row, reference: reference) }
          { kind: :boolean, value: value, raw_value: stored }
        end

        def number(stored, row, format)
          return empty if stored.nil?

          text = stored.strip
          return empty if text.empty?

          invalid("A number is not valid", row: row, reference: reference) unless NUMBER.match?(text)
          # Only an exponent can move the point out of range (Decimal).
          exponent = text.include?("e") || text.include?("E")
          if exponent && !Decimal.parts(text).is_a?(Array)
            invalid("A number is out of range", row: row, reference: reference)
          end
          # A number whose digits are all zero is 0, never -0.0.
          mantissa = exponent ? text[/\A[^eE]*/] : text
          value = if INTEGER.match?(text) then Integer(text, 10)
                  elsif !mantissa.match?(/[1-9]/) then 0.0
                  # Float() warns on overflow and underflow; the exact value does not.
                  elsif exponent then Decimal.rational(text).to_f
                  else Float(text)
                  end
          invalid("A number is not finite", row: row, reference: reference) unless value.is_a?(Integer) || value.finite?

          if format && (format.date? || format.time?) &&
             (typed = Serial.type(Decimal.rational(text), format, date1904: @date1904))
            return { kind: typed[0], value: typed[1], raw_value: stored, elapsed: typed[0] == :time && format.elapsed? }
          end

          { kind: :number, value: value, raw_value: stored }
        end

        # ISO 8601 (t="d"): the text decides the kind. A value with a zone,
        # or one that is not valid, stays text, so no zone is applied.
        def iso(stored)
          return empty if stored.nil?

          text = stored.strip
          value = iso_value(text)
          return { kind: :string, value: stored, raw_value: stored } unless value

          { kind: value[0], value: value[1], raw_value: stored }
        end

        def iso_value(text)
          if (match = ISO_DATE.match(text))
            date = date(match[1], match[2], match[3]) or return nil
            [:date, date]
          elsif (match = ISO_DATE_TIME.match(text))
            date = date(match[1], match[2], match[3]) or return nil
            seconds = seconds(match[4], match[5], match[6], match[7]) or return nil
            [:date_time, WallTime.new(date, seconds)]
          elsif (match = ISO_TIME_ONLY.match(text))
            seconds = seconds(match[1], match[2], match[3], match[4]) or return nil
            [:time, seconds]
          end
        end

        def date(year, month, day)
          Date.new(year.to_i, month.to_i, day.to_i)
        rescue Date::Error, ArgumentError
          nil
        end

        def seconds(hours, minutes, secs, fraction)
          hours = hours.to_i
          minutes = minutes.to_i
          whole = secs.to_i
          return nil if hours > 23 || minutes > 59 || whole > 59

          (hours * 3600) + (minutes * 60) + whole + (fraction ? Rational(fraction.delete_prefix("."), 10**(fraction.size - 1)) : 0)
        end

        def integer(text)
          Integer(text.to_s, 10)
        rescue ArgumentError
          nil
        end
      end
    end
  end
end
