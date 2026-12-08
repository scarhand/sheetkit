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
    # Lines are counted, so an error can say which line. The text before a
    # byte that is not valid is handed on first; the error is raised when
    # reading reaches the byte, so its line counts only what was handed on
    # (and not what #skip dropped).
    #
    # Decoded text is kept as bytes with a read position, so handing on a
    # line costs its own length, not the buffer's: lengths are in bytes, as
    # for an IO, and never split a character. Internal API.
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
        @buffer = "".b
        @position = 0
        @raw = "".b
        @eof = false
        @lines = 0
        @started = false
        @encoding = encoding && Encoding.find(encoding.to_s)
        @converter = nil
        @failed = false
      end

      # The next line, up to and including separator, or up to about limit
      # bytes (whole characters); nil at the end of the text.
      def gets(separator = $/, limit = nil)
        if separator.is_a?(Integer)
          limit = separator
          separator = $/
        end
        separator = separator&.b
        separator = nil if separator&.empty?
        from = @position
        loop do
          if separator && (at = @buffer.index(separator, from))
            length = at + separator.bytesize - @position
            return take(limit ? [length, limit].min : length)
          end
          return take(limit) if limit && left >= limit

          # A separator can only end in what is read next.
          from = [@position, @buffer.bytesize - (separator&.bytesize || 1) + 1].max
          break unless fill
        end
        left.zero? ? nil : take(left)
      end

      def read(length = nil, _buffer = nil)
        if length
          fill while left < length && !@eof
          return nil if left.zero? && length.positive?

          take([length, left].min)
        else
          fill until @eof
          take(left)
        end
      end

      # About length bytes of what is left (whole characters), without
      # consuming them.
      def peek(length)
        fill while left < length && !@eof && !@failed
        text(@position, whole(@position, [length, left].min, forward: false))
      end

      def eof?
        fill if left.zero?
        left.zero? && @eof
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
        guard.scan(@buffer.byteslice(@position..)) unless left.zero?
      end

      # The 1-based line of the next character handed on.
      def line
        @lines + 1
      end

      # Drops length bytes of text without counting its lines, so rows are
      # numbered as if it were not there (Excel's sep= line).
      def skip(length)
        fill while left < length && !@eof
        dropped = take([length, left].min)
        @lines -= dropped.count("\n")
        nil
      end

      private

      def append(text)
        return if text.empty?

        @buffer << text.b
        @guard&.scan(text)
      end

      # Bytes decoded but not yet handed on.
      def left
        @buffer.bytesize - @position
      end

      # Hands on length bytes, extended to the end of a character.
      def take(length)
        length = whole(@position, length, forward: true)
        result = text(@position, length)
        @position += length
        @lines += result.count("\n")
        compact
        result
      end

      def text(from, length)
        @buffer.byteslice(from, length).force_encoding(Encoding::UTF_8)
      end

      # length, moved to a character boundary: forward to the end of the
      # character it cuts, or back to its start.
      def whole(from, length, forward:)
        limit = @buffer.bytesize - from
        while length.positive? && length < limit && @buffer.getbyte(from + length) & 0xC0 == 0x80
          length += forward ? 1 : -1
        end
        length
      end

      # Drops what was handed on once it is most of the buffer.
      def compact
        return unless @position > CHUNK_BYTES && @position * 2 > @buffer.bytesize

        @buffer = @buffer.byteslice(@position..)
        @position = 0
      end

      # Reads and decodes the next chunk; false at the end of the input.
      def fill
        invalid(line_at_end) if @failed
        return false if @eof

        chunk = @stream.read(CHUNK_BYTES)
        if chunk.nil?
          @eof = true
          finish
          return !left.zero?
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
        return text if text.valid_encoding?

        @failed = true
        @raw = "".b
        text.each_char.take_while(&:valid_encoding?).join
      end

      def convert(bytes)
        @converter ||= Encoding::Converter.new(@encoding, Encoding::UTF_8)
        output = +""
        result = @converter.primitive_convert(bytes.dup, output, nil, nil, partial_input: true)
        @failed = true unless result == :source_buffer_empty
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
          @failed = true unless @raw.empty?
        elsif @converter
          output = +""
          result = @converter.primitive_convert("".b, output, nil, nil)
          @failed = true unless result == :finished
          append(output.force_encoding(Encoding::UTF_8))
        end
      end

      def line_at_end
        @lines + @buffer.byteslice(@position..).count("\n") + 1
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
