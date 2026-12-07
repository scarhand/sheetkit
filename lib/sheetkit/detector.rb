# frozen_string_literal: true

module SheetKit
  # Tells what a source holds from its first bytes, never from its name
  # (SPECIFICATION.md, sections 5.1 and 7). Internal API.
  #
  # The checks run in this order: ZIP and OLE signatures, other known binary
  # signatures, byte-order marks, NUL bytes. So UTF-16 text, which is full of
  # NUL bytes, is text, while a FIT file or an image is refused whatever
  # bytes follow its signature.
  module Detector
    ZIP_SIGNATURES = ["PK\x03\x04".b, "PK\x05\x06".b, "PK\x07\x08".b].freeze
    OLE_SIGNATURE = "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1".b
    BINARY_SIGNATURES = [
      "%PDF-".b,                      # PDF
      "\x1F\x8B".b,                   # gzip
      "\x89PNG\r\n\x1A\n".b,          # PNG
      "\xFF\xD8\xFF".b,               # JPEG
      "GIF87a".b, "GIF89a".b          # GIF
    ].freeze
    # A FIT file: a header of 12 or 14 bytes, with ".FIT" at offset 8.
    FIT_HEADER_SIZES = [12, 14].freeze
    FIT_TAG = ".FIT".b
    # UTF-32 marks first: the UTF-32 LE mark starts with the UTF-16 LE one.
    UTF32_BOMS = ["\xFF\xFE\x00\x00".b, "\x00\x00\xFE\xFF".b].freeze
    TEXT_BOMS = ["\xEF\xBB\xBF".b, "\xFF\xFE".b, "\xFE\xFF".b].freeze
    # The name of the stream an encrypted OOXML package is kept in, as an
    # OLE directory entry stores it (UTF-16LE).
    ENCRYPTED_PACKAGE = "EncryptedPackage".encode(Encoding::UTF_16LE).b

    module_function

    # :zip, :ole, :text or :binary (refused as :not_a_spreadsheet).
    def kind(head)
      return :zip if ZIP_SIGNATURES.any? { |signature| head.start_with?(signature) }
      return :ole if head.start_with?(OLE_SIGNATURE)
      return :binary if binary_signature?(head)
      return :binary if UTF32_BOMS.any? { |bom| head.start_with?(bom) }
      return :text if TEXT_BOMS.any? { |bom| head.start_with?(bom) }
      return :binary if head.include?("\x00".b)

      :text
    end

    def binary_signature?(head)
      return true if BINARY_SIGNATURES.any? { |signature| head.start_with?(signature) }

      FIT_HEADER_SIZES.include?(head.getbyte(0)) && head.byteslice(8, 4) == FIT_TAG
    end

    # An OLE compound file is a legacy workbook (:xls) or, when it holds an
    # EncryptedPackage stream, a password-protected OOXML workbook
    # (:encrypted). Either is refused, so a name found by chance in a legacy
    # workbook's data only changes the reason given.
    def ole_reason(stream)
      tail = "".b
      while (chunk = stream.read)
        window = tail + chunk
        return :encrypted if window.include?(ENCRYPTED_PACKAGE)

        tail = window.byteslice(-(ENCRYPTED_PACKAGE.bytesize - 1)..) || window
      end
      :xls
    end
  end
end
