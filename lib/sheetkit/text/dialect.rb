# frozen_string_literal: true

module SheetKit
  module Text
    # Decides how delimited text is split (SPECIFICATION.md, section 6.6).
    # Internal API.
    #
    # Delimiter: the candidate that splits the first SAMPLE_LINES non-empty
    # records, outside quotes, into the most consistent number of fields, at
    # least two. The share of records with the most common count decides; on
    # a tie the candidate earlier in CANDIDATES wins. Semicolons and tabs
    # come before commas, because a text that splits as consistently on
    # either is rarely a comma file with a semicolon or tab in every line,
    # while a semicolon file with decimal commas often splits on commas too.
    # Comma when no candidate splits the records.
    #
    # Row separator: the first line end outside quotes in the sample, CRLF,
    # LF or CR; LF when there is none. Excel writes CRLF between rows and a
    # bare LF inside a cell, so a line end inside quotes never decides.
    #
    # Quotes are read as Ruby's csv reads them with liberal_parsing: a quote
    # opens a quoted field only at the start of a field; inside one, a
    # doubled quote is a quote and a single quote closes it.
    module Dialect
      CANDIDATES = [";", "\t", ",", "|"].freeze
      DEFAULT = ","
      SAMPLE_LINES = 20
      QUOTE = '"'
      LINE_ENDS = ["\r", "\n"].freeze

      module_function

      def row_separator(sample)
        each_unquoted(sample, CANDIDATES) do |char, at|
          next unless LINE_ENDS.include?(char)
          return "\r\n" if char == "\r" && sample[at + 1] == "\n"
          # A CR at the very end of the sample may be followed by LF.
          return "\n" if char == "\n" || at == sample.size - 1

          return "\r"
        end
        "\n"
      end

      def delimiter(sample, row_separator)
        lines = records(sample, row_separator).reject { |line| line.strip.empty? }
        # The last record of a sample may be cut short.
        lines.pop if lines.size > 1 && !sample.end_with?(row_separator)
        lines = lines.first(SAMPLE_LINES)
        return DEFAULT if lines.empty?

        best = nil
        CANDIDATES.each do |candidate|
          counts = lines.map { |line| fields(line, candidate) }
          mode, hits = counts.tally.max_by { |count, times| [times, count] }
          next if mode < 2

          share = hits.fdiv(counts.size)
          best = [candidate, share] if best.nil? || share > best[1]
        end
        best ? best[0] : DEFAULT
      end

      # The records of sample, split on row_separator outside quotes. A
      # field may start after any candidate delimiter, since the delimiter
      # is not known yet.
      def records(sample, row_separator)
        records = []
        start = 0
        each_unquoted(sample, CANDIDATES) do |_char, at|
          next unless sample[at, row_separator.size] == row_separator

          records << sample[start...at]
          start = at + row_separator.size
        end
        records << sample[start..] if start < sample.size
        records
      end

      # The fields a record splits into on candidate, outside quotes.
      def fields(line, candidate)
        count = 1
        each_unquoted(line, [candidate]) { |char, _at| count += 1 if char == candidate }
        count
      end

      # Yields each character outside quoted fields, with its index. A field
      # starts at the beginning of the text, after a line end, and after one
      # of separators.
      def each_unquoted(text, separators)
        quoted = false
        closing = false # a quote seen inside a quoted field
        field_start = true
        text.each_char.with_index do |char, at|
          if quoted
            if char == QUOTE
              closing = !closing
              next
            end
            next unless closing

            quoted = false
            closing = false
          end

          if char == QUOTE && field_start
            quoted = true
            field_start = false
            next
          end

          yield char, at
          field_start = separators.include?(char) || LINE_ENDS.include?(char)
        end
      end
    end
  end
end
