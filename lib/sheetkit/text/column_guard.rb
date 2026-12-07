# frozen_string_literal: true

module SheetKit
  module Text
    # Counts the fields of each record as the decoder produces text, ahead of
    # Ruby's csv, and raises LimitExceededError (:max_columns) as soon as a
    # record has more than max_columns fields. Ruby's csv builds a whole
    # record before SheetKit sees it, so without this one line of
    # delimiters could take gigabytes (SPECIFICATION.md, sections 6.6 and 8).
    #
    # Quotes are read as Dialect reads them. The error can come before the
    # rows read just ahead of the record are yielded. Internal API.
    class ColumnGuard
      QUOTE = Dialect::QUOTE

      def initialize(col_sep:, row_sep:, max_columns:, source_label:)
        @col_sep = col_sep
        @row_sep = row_sep
        tokens = [QUOTE, col_sep, row_sep].uniq.sort_by { |token| -token.size }
        @pattern = Regexp.union(tokens)
        @partial = tokens.select { |token| token.size > 1 }
        @max = max_columns
        @source_label = source_label
        @record = 1
        @fields = 1
        @quoted = false
        @closing = false
        @field_start = true
        @carry = +""
      end

      def scan(text)
        text = @carry + text
        hold = held(text)
        limit = text.size - hold
        @carry = text[limit..]
        position = 0
        while (at = text.index(@pattern, position)) && at < limit
          token = Regexp.last_match(0)
          plain if at > position
          token(token)
          position = at + token.size
        end
        plain if position < limit
      end

      private

      # The end of text that may be the start of a token of several
      # characters (CR of CRLF), kept for the next text.
      def held(text)
        @partial.map do |token|
          (token.size - 1).downto(1).find { |length| text.end_with?(token[0, length]) } || 0
        end.max || 0
      end

      # Characters that are neither a quote nor a separator.
      def plain
        if @quoted
          return unless @closing

          @quoted = false
          @closing = false
        end
        @field_start = false
      end

      def token(token)
        if token == QUOTE
          quote
          return
        end
        return if @quoted && !@closing

        @quoted = false
        @closing = false
        @field_start = true
        if token == @row_sep
          @record += 1
          @fields = 1
        else
          @fields += 1
          exceeded if @max && @fields > @max
        end
      end

      def quote
        if @quoted
          @closing = !@closing
        elsif @field_start
          @quoted = true
          @field_start = false
        end
      end

      def exceeded
        raise LimitExceededError.new("More than #{@max} columns", limit: :max_columns, source: @source_label,
                                                                     row: @record)
      end
    end
  end
end
