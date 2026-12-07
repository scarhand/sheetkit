# frozen_string_literal: true

module SheetKit
  module Text
    # Turns the bytes of delimited text into UTF-8 as it is read
    # (SPECIFICATION.md, section 6.6), for Ruby's CSV library, which reads it
    # through #gets, #read and #eof?.
    #
    # - A byte-order mark decides: UTF-8, or UTF-16 LE or BE. The mark is
    #   not part of the text.
    # - Without one, the text is ASCII until the first other byte. If that
    #   part of the text is valid UTF-8 the whole file is read as UTF-8,
    #   otherwise as Windows-1252. A later byte that is not valid in the
    #   chosen encoding raises InvalidFileError.
    # - encoding: decides instead; only that encoding's mark is removed.
    #
    # Lines are counted, so an error can say which line. Internal API.
    class Decoder
      CHUNK_BYTES = 64 * 1024
      BOMS = {
        "\xEF\xBB\xBF".b => Encoding::UTF_8,
        "\xFF\xFE".b => Encoding::UTF_16LE,
        "\xFE\xFF".b => Encoding::UTF_16BE
      }.freeze
      FALLBACK = Encoding::Windows_1252

      attr_reader :encoding

      def initialize(stream, encoding: nil, source_label: nil)
        @stream = stream
        @source_label = source_label
        @buffer = +""
        @raw = "".b
        @eof = false
        @lines = 0
        @started = false
        @encoding = encoding && Encoding.find(encoding.to_s)
        @converter = nil
      end

      # The next line, up to and including separator, or up to limit
      # characters; nil at the end of the text.
      def gets(separator = $/, limit = nil)
        if separator.is_a?(Integer)
          limit = separator
          separator = $/
        end
        loop do
          if separator && !separator.empty? && (at = @buffer.index(separator))
            return take(limit ? [at + separator.size, limit].min : at + separator.size)
          end
          return take(limit) if limit && @buffer.size >= limit
          break unless fill
        end
        @buffer.empty? ? nil : take(@buffer.size)
      end

      def read(length = nil, _buffer = nil)
        if length
          fill while @buffer.size < length && !@eof
          return nil if @buffer.empty? && length.positive?

          take([length, @buffer.size].min)
        else
          fill until @eof
          take(@buffer.size)
        end
      end

      # Up to length characters from the start of what is left, without
      # consuming them.
      def peek(length)
        fill while @buffer.size < length && !@eof
        @buffer[0, length]
      end

      def eof?
        fill if @buffer.empty?
        @buffer.empty? && @eof
      end

      def each_line(separator = $/)
        return enum_for(__method__, separator) unless block_given?

        while (line = gets(separator))
          yield line
        end
      end

      def external_encoding = Encoding::UTF_8
      def internal_encoding = nil

      # Sees all text from here on, and what is decoded but not yet handed
      # on: a ColumnGuard.
      def guard=(guard)
        @guard = guard
        guard.scan(@buffer.dup) unless @buffer.empty?
      end

      # The 1-based line of the next character handed on.
      def line
        @lines + 1
      end

      private

      def append(text)
        @buffer << text
        @guard&.scan(text) unless text.empty?
      end

      def take(length)
        text = @buffer.slice!(0, length)
        @lines += text.count("\n")
        text
      end

      # Reads and decodes the next chunk; false at the end of the input.
      def fill
        return false if @eof

        chunk = @stream.read(CHUNK_BYTES)
        if chunk.nil?
          @eof = true
          finish
          return !@buffer.empty?
        end

        chunk = strip_bom(chunk) unless @started
        @started = true
        append(decode(@raw + chunk))
        true
      end

      # A byte-order mark decides the encoding and is removed. With encoding:
      # given, only that encoding's mark is removed; other leading bytes are
      # text.
      def strip_bom(chunk)
        BOMS.each do |bom, encoding|
          next unless chunk.start_with?(bom)
          next if @encoding && @encoding != encoding

          @encoding = encoding
          return chunk.byteslice(bom.bytesize..)
        end
        chunk
      end

      def decode(bytes)
        @raw = "".b
        return decide(bytes) unless @encoding
        return utf8(bytes) if @encoding == Encoding::UTF_8

        convert(bytes)
      end

      # ASCII so far: keep going until the first other character decides the
      # encoding, UTF-8 if it is a valid UTF-8 sequence.
      def decide(bytes)
        complete, rest = split_utf8(bytes)
        at = complete.index(/[\x80-\xFF]/n)
        unless at
          @raw = rest
          return complete.force_encoding(Encoding::UTF_8)
        end

        @encoding = utf8_sequence_at?(complete, at) ? Encoding::UTF_8 : FALLBACK
        decode(bytes)
      end

      def utf8_sequence_at?(bytes, at)
        lead = bytes.getbyte(at)
        length = if lead >= 0xF0 then 4 elsif lead >= 0xE0 then 3 elsif lead >= 0xC2 then 2 else 0 end
        return false if length.zero?

        sequence = bytes.byteslice(at, length)
        sequence.bytesize == length && sequence.force_encoding(Encoding::UTF_8).valid_encoding?
      end

      def utf8(bytes)
        complete, rest = split_utf8(bytes)
        @raw = rest
        text = complete.force_encoding(Encoding::UTF_8)
        unless text.valid_encoding?
          bad = text.each_char.find_index { |char| !char.valid_encoding? }
          invalid(line_at_end + text.each_char.first(bad).count("\n"))
        end
        text
      end

      def convert(bytes)
        @converter ||= Encoding::Converter.new(@encoding, Encoding::UTF_8)
        output = +""
        result = @converter.primitive_convert(bytes.dup, output, nil, nil, partial_input: true)
        invalid(@lines + @buffer.count("\n") + output.count("\n") + 1) unless %i[source_buffer_empty].include?(result)
        output.force_encoding(Encoding::UTF_8)
      rescue Encoding::ConverterNotFoundError
        raise ArgumentError, "No converter from #{@encoding} to UTF-8"
      end

      def finish
        if @encoding.nil? && !@raw.empty?
          # The text ends in the middle of what could only have been a UTF-8
          # sequence: it is not UTF-8.
          @encoding = FALLBACK
          append(decode(@raw))
        end

        if @encoding == Encoding::UTF_8 || @encoding.nil?
          invalid(line_at_end) unless @raw.empty?
        elsif @converter
          output = +""
          result = @converter.primitive_convert("".b, output, nil, nil)
          invalid(line_at_end) unless result == :finished
          append(output.force_encoding(Encoding::UTF_8))
        end
      end

      def line_at_end
        @lines + @buffer.count("\n") + 1
      end

      # Splits bytes before an incomplete UTF-8 sequence at the end, which
      # continues in the next chunk.
      def split_utf8(bytes)
        cut = bytes.bytesize
        [3, bytes.bytesize].min.times do |back|
          byte = bytes.getbyte(bytes.bytesize - 1 - back)
          next if byte & 0xC0 == 0x80 # continuation byte

          needed = if byte >= 0xF0 then 4 elsif byte >= 0xE0 then 3 elsif byte >= 0xC0 then 2 else 1 end
          cut = bytes.bytesize - 1 - back if needed > back + 1
          break
        end
        [bytes.byteslice(0, cut), bytes.byteslice(cut..)]
      end

      def invalid(line)
        raise InvalidFileError.new("The text is not valid #{@encoding}", source: @source_label, row: line)
      end
    end
  end
end
