# frozen_string_literal: true

# The same prolog scan as tcxkit (MIT, the same maintainers).
module SheetKit
  module XML
    BOM = "\xEF\xBB\xBF".b.freeze

    # Scans the prolog: an optional byte order mark, whitespace, the XML
    # declaration, processing instructions, comments and a document type
    # declaration, up to the root element's start tag.
    module Prolog
      WHITESPACE = [0x20, 0x09, 0x0D, 0x0A].freeze
      PI_START = "<?".b.freeze
      PI_END = "?>".b.freeze
      COMMENT_START = "<!--".b.freeze
      COMMENT_END = "-->".b.freeze
      DOCTYPE = "<!DOCTYPE".b.freeze
      MARKUP_STARTS = [PI_START, COMMENT_START, DOCTYPE].freeze

      module_function

      # The byte position where the prolog ends (at the root element, or at
      # anything that is not prolog), :more when more input is needed to
      # decide, or :unsafe for a DTD internal subset. With complete: true
      # there is no more input, and anything unfinished is left for the XML
      # parser to report.
      def scan(buffer, complete:)
        return :more if !complete && encoding_start?(buffer)

        utf16 = utf16(buffer)
        return scan(utf16, complete: complete) if utf16

        position = buffer.start_with?(BOM) ? BOM.bytesize : 0
        loop do
          position += 1 while position < buffer.bytesize && WHITESPACE.include?(buffer.getbyte(position))
          rest = buffer.byteslice(position, DOCTYPE.bytesize) || "".b
          return complete ? position : :more if rest.empty?
          return position unless rest.getbyte(0) == 0x3C # "<"

          finish =
            if rest.start_with?(PI_START) then after(buffer, PI_END, position + 2)
            elsif rest.start_with?(COMMENT_START) then after(buffer, COMMENT_END, position + 4)
            elsif rest.start_with?(DOCTYPE) then after_doctype(buffer, position + DOCTYPE.bytesize)
            elsif !complete && MARKUP_STARTS.any? { |start| start.start_with?(rest) } then nil
            else return position
            end
          return :unsafe if finish == :unsafe
          return complete ? position : :more if finish.nil?

          position = finish
        end
      end

      UTF16_LE_BOM = "\xFF\xFE".b.freeze
      UTF16_BE_BOM = "\xFE\xFF".b.freeze
      UTF32_LE_BOM = "\xFF\xFE\x00\x00".b.freeze
      # How a document can start, decided by its first bytes: a byte order
      # mark, or "<" in UTF-16 big-endian. ("<" alone, which may begin
      # UTF-16 little-endian, is handled as unfinished markup.)
      ENCODING_STARTS = [BOM, UTF16_LE_BOM, UTF16_BE_BOM, UTF32_LE_BOM, "\x00<".b].freeze

      # True when buffer is only the start of one of ENCODING_STARTS, so an
      # input that hands over a few bytes at a time is read further before
      # deciding what it is.
      def encoding_start?(buffer)
        ENCODING_STARTS.any? { |start| start.bytesize > buffer.bytesize && start.start_with?(buffer) }
      end

      # A UTF-8 copy of a UTF-16 buffer (by its byte order mark, or by "<"
      # followed or preceded by a zero byte), so a DTD in a UTF-16 document
      # is found too; nil for any other buffer. libxml2 still reads the
      # original bytes.
      def utf16(buffer)
        encoding =
          if buffer.start_with?(UTF32_LE_BOM) then nil
          elsif buffer.start_with?(UTF16_LE_BOM) || buffer.start_with?("<\x00".b) then Encoding::UTF_16LE
          elsif buffer.start_with?(UTF16_BE_BOM) || buffer.start_with?("\x00<".b) then Encoding::UTF_16BE
          end
        return unless encoding

        units = buffer.byteslice(0, buffer.bytesize & ~1)
        units = units.byteslice(2..) if units.start_with?(UTF16_LE_BOM) || units.start_with?(UTF16_BE_BOM)
        units.dup.force_encoding(encoding).encode(Encoding::UTF_8, invalid: :replace, undef: :replace).b
      end

      def after(buffer, terminator, from)
        found = buffer.index(terminator, from)
        found && found + terminator.bytesize
      end

      # The position after the declaration's ">", nil if it is not complete,
      # or :unsafe when it has an internal subset ("[" outside quotes).
      def after_doctype(buffer, from)
        quote = nil
        (from...buffer.bytesize).each do |position|
          byte = buffer.getbyte(position)
          if quote
            quote = nil if byte == quote
          elsif byte == 0x22 || byte == 0x27 # " or '
            quote = byte
          elsif byte == 0x5B # [
            return :unsafe
          elsif byte == 0x3E # >
            return position + 1
          end
        end
        nil
      end
    end
  end
end
