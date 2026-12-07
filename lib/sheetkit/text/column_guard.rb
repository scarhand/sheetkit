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
      # Delimiters String#count can count: one byte, not special to it.
      COUNTABLE = [",", ";", "\t", "|"].freeze

      def initialize(col_sep:, row_sep:, max_columns:, source_label:)
        # Bytes, so finding the next token never counts characters.
        @col_sep = col_sep.b
        @row_sep = row_sep.b
        tokens = [QUOTE.b, @col_sep, @row_sep].uniq.sort_by { |token| -token.bytesize }
        @pattern = Regexp.union(tokens)
        @partial = tokens.select { |token| token.bytesize > 1 }
        @max = max_columns
        @source_label = source_label
        @record = 1
        @fields = 1
        @quoted = false
        @closing = false
        @field_start = true
        @carry = "".b
        @countable = COUNTABLE.include?(col_sep)
        return unless @countable

        # A record whose fields are each quote-free or quoted from start to
        # end, with doubled quotes inside, as csv writes them.
        separator = Regexp.escape(col_sep)
        field = %{(?:"(?:[^"]|"")*"|[^"#{separator}]*)}
        @simple = Regexp.new("\\A#{field}(?:#{separator}#{field})*\\z".b, Regexp::NOENCODING)
        @quoted_field = Regexp.new('"(?:[^"]|"")*"'.b, Regexp::NOENCODING)
      end

      def scan(text)
        text = @carry + text.b
        hold = held(text)
        limit = text.bytesize - hold
        @carry = text[limit..]
        position = 0
        slow_until = 0
        while position < limit
          if position >= slow_until && (record_end = whole_record(text, position, limit))
            unless record_end.is_a?(Integer)
              slow_until = record_end.end
              next
            end

            position = record_end
            next
          end

          at = text.index(@pattern, position)
          unless at && at < limit
            plain
            break
          end

          token = Regexp.last_match(0)
          plain if at > position
          token(token)
          position = at + token.bytesize
        end
      end

      private

      # Counts a whole record from position at once when the guard is
      # outside quotes and the record's fields are quote-free or wholly
      # quoted, and returns where the next record starts. Returns a Range to
      # the record's end when it must be read token by token, and nil when
      # it does not end before limit.
      def whole_record(text, position, limit)
        return nil if @quoted || !@countable

        ending = text.index(@row_sep, position)
        return nil unless ending && ending < limit

        record = text.byteslice(position, ending - position)
        if record.include?(QUOTE)
          return position...ending unless @simple.match?(record)

          record = record.gsub(@quoted_field, "")
        end

        @fields += record.count(@col_sep)
        exceeded if @max && @fields > @max
        @record += 1
        @fields = 1
        @field_start = true
        ending + @row_sep.bytesize
      end

      # The end of text that may be the start of a token of several
      # characters (CR of CRLF), kept for the next text.
      def held(text)
        @partial.map do |token|
          (token.bytesize - 1).downto(1).find { |length| text.end_with?(token.byteslice(0, length)) } || 0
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
