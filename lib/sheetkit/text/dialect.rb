# frozen_string_literal: true

module SheetKit
  module Text
    # Decides how delimited text is split (SPECIFICATION.md, section 6.6).
    # Internal API.
    #
    # Delimiter: the candidate that splits the first SAMPLE_LINES non-empty
    # lines, outside quotes, into the most consistent number of fields, at
    # least two. The share of lines with the most common count decides; on a
    # tie the candidate earlier in CANDIDATES wins. Semicolons and tabs come
    # before commas, because a text that splits as consistently on either is
    # rarely a comma file with a semicolon or tab in every line, while a
    # semicolon file with decimal commas often splits on commas too. Comma
    # when no candidate splits the lines.
    #
    # Row separator: the first line end in the sample, CRLF, LF or CR; LF
    # when there is none.
    module Dialect
      CANDIDATES = [";", "\t", ",", "|"].freeze
      DEFAULT = ","
      SAMPLE_LINES = 20
      QUOTE = '"'

      module_function

      def row_separator(sample)
        at = sample.index(/[\r\n]/) or return "\n"
        return "\r\n" if sample[at, 2] == "\r\n"
        # A CR at the very end of the sample may be followed by LF.
        return "\n" if sample[at] == "\n"

        "\r"
      end

      def delimiter(sample, row_separator)
        lines = sample.split(row_separator).reject { |line| line.strip.empty? }
        # The last line of a sample may be cut short.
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

      # The fields a line splits into on candidate, outside double quotes.
      def fields(line, candidate)
        count = 1
        quoted = false
        line.each_char do |char|
          if char == QUOTE
            quoted = !quoted
          elsif char == candidate && !quoted
            count += 1
          end
        end
        count
      end
    end
  end
end
