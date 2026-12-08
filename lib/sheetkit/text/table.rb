# frozen_string_literal: true

require "csv"

module SheetKit
  module Text
    # Streams the rows of delimited text (SPECIFICATION.md, section 6.6).
    # Quotes follow RFC 4180; a quote inside an unquoted field is kept as
    # text. Every field is a :string cell, or :empty when it is empty;
    # nothing is converted.
    #
    # A first line of sep= and one character, as Excel reads and writes it,
    # names the delimiter (unless col_sep or :tsv decides) and is not a row.
    # Internal API.
    class Table
      SAMPLE_BYTES = 64 * 1024
      SEPARATOR_HINT = /\Asep=([^"\r\n])(?:\r\n|\n|\r|\z)/i

      attr_reader :col_sep, :row_sep

      def initialize(stream, format:, options:, limits:, clock:, source_label:)
        @limits = limits
        @clock = clock
        @source_label = source_label
        @decoder = Decoder.new(stream, encoding: options[:encoding], source_label: source_label)
        sample = @decoder.peek(SAMPLE_BYTES)
        if (hint = SEPARATOR_HINT.match(sample))
          @decoder.read(hint[0].bytesize)
          sample = @decoder.peek(SAMPLE_BYTES)
        end
        @row_sep = options[:row_sep] || Dialect.row_separator(sample)
        @col_sep = options[:col_sep] || (format == :tsv ? "\t" : hint&.[](1) || Dialect.delimiter(sample, @row_sep))
        return unless limits.max_columns

        @decoder.guard = ColumnGuard.new(col_sep: @col_sep, row_sep: @row_sep, max_columns: limits.max_columns,
                                         source_label: source_label)
      end

      def encoding
        @decoder.encoding || Encoding::UTF_8
      end

      def each_row
        csv = CSV.new(@decoder, col_sep: @col_sep, row_sep: @row_sep, quote_char: '"', liberal_parsing: true,
                                max_field_size: @limits.max_cell_bytes)
        number = 0
        cells_read = 0
        loop do
          fields = shift(csv, number + 1) or break
          number += 1
          @clock.check!(source: @source_label, row: number)
          check_row(number, fields)
          cells_read += fields.size
          check_cells(cells_read, number)
          yield Row.new(number: number, cells: cells(number, fields))
        end
      end

      private

      def shift(csv, number)
        csv.shift
      rescue CSV::MalformedCSVError => e
        if e.message.start_with?("Field size exceeded")
          raise LimitExceededError.new("A field is over the #{@limits.max_cell_bytes}-byte limit",
                                       limit: :max_cell_bytes, source: @source_label, row: number)
        end

        raise InvalidFileError.new("Malformed delimited text: #{e.message.sub(/ in line \d+\.?\z/, '')}",
                                   source: @source_label, row: number)
      rescue EncodingError => e
        raise InvalidFileError.new("The text cannot be read (#{e.class.name.split('::').last})",
                                   source: @source_label, row: number)
      end

      def cells(number, fields)
        fields.each_with_index.map do |field, column|
          if field.nil? || field.empty?
            Cell.empty(row: number, column: column)
          else
            Cell.new(row: number, column: column, kind: :string, value: field, raw_value: field)
          end
        end
      end

      def check_row(number, fields)
        max_rows = @limits.max_rows
        if max_rows && number > max_rows
          raise LimitExceededError.new("More than #{max_rows} rows", limit: :max_rows, source: @source_label,
                                                                       row: number)
        end

        max_columns = @limits.max_columns
        if max_columns && fields.size > max_columns
          raise LimitExceededError.new("More than #{max_columns} columns", limit: :max_columns,
                                                                             source: @source_label, row: number)
        end

        max_bytes = @limits.max_cell_bytes
        fields.each_with_index do |field, column|
          next unless max_bytes && field && field.bytesize > max_bytes

          raise LimitExceededError.new("A field is over the #{max_bytes}-byte limit", limit: :max_cell_bytes,
                                                                                       source: @source_label, row: number,
                                                                                       reference: Reference.cell(number, column))
        end
      end

      def check_cells(count, number)
        max = @limits.max_cells
        return unless max && count > max

        raise LimitExceededError.new("More than #{max} cells", limit: :max_cells, source: @source_label, row: number)
      end
    end
  end
end
