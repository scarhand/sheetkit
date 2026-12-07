# frozen_string_literal: true

module SheetKit
  # Tells what a source holds from its first bytes, never from its name
  # (SPECIFICATION.md, sections 5.1 and 7). Internal API.
  module Detector
    ZIP_SIGNATURES = ["PK\x03\x04".b, "PK\x05\x06".b, "PK\x07\x08".b].freeze
    OLE_SIGNATURE = "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1".b
    UTF16_BOMS = ["\xFF\xFE".b, "\xFE\xFF".b].freeze
    # The name of the stream an encrypted OOXML package is kept in, as an
    # OLE directory entry stores it (UTF-16LE).
    ENCRYPTED_PACKAGE = "EncryptedPackage".encode(Encoding::UTF_16LE).b

    module_function

    # :zip, :ole, :text or :binary.
    def kind(head)
      return :zip if ZIP_SIGNATURES.any? { |signature| head.start_with?(signature) }
      return :ole if head.start_with?(OLE_SIGNATURE)
      return :text if UTF16_BOMS.any? { |bom| head.start_with?(bom) }
      return :binary if head.include?("\x00".b)

      :text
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
