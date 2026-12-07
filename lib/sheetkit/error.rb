# frozen_string_literal: true

module SheetKit
  # Base for every error the reader raises (SPECIFICATION.md, section 9).
  #
  # - source:    the source label.
  # - part:      the workbook part, such as "xl/worksheets/sheet1.xml".
  # - line, column: the 1-based position in that part's XML, as in tcxkit
  #   and gpxkit.
  # - row:       the sheet row, or the record of delimited text.
  # - reference: the cell, such as "E7".
  #
  # Each is nil when unknown. Messages never include cell content.
  class Error < StandardError
    attr_reader :source, :part, :line, :column, :row, :reference

    def initialize(message, source: nil, part: nil, line: nil, column: nil, row: nil, reference: nil)
      @source = source
      @part = part
      @line = line
      @column = column
      @row = row
      @reference = reference

      context = []
      context << source if source
      context << part if part
      context << "line #{line}" if line
      context << "column #{column}" if column
      context << (reference ? "cell #{reference}" : "row #{row}") if reference || row
      super(context.empty? ? message : "#{message} (#{context.join(', ')})")
    end
  end

  # A damaged ZIP, a missing workbook part, malformed XML or delimited text,
  # text that is not valid in its encoding, a duplicate cell or a row out of
  # order.
  class InvalidFileError < Error; end
  # A ZIP without its end-of-central-directory record, or a part that ends
  # early.
  class TruncatedFileError < Error; end
  # A construct refused for safety: a DTD, an encrypted ZIP entry, a
  # compression method other than stored and deflate, a local header that
  # disagrees with its directory entry, or overlapping parts.
  class UnsafeContentError < Error; end
  # No sheet with the index or name asked for.
  class SheetNotFoundError < Error; end

  # A recognised format this gem does not read. reason is one of :xls,
  # :xlsb, :ods, :numbers, :encrypted (a password-protected workbook) and
  # :not_a_spreadsheet.
  class UnsupportedFormatError < Error
    REASONS = %i[xls xlsb ods numbers encrypted not_a_spreadsheet].freeze

    attr_reader :reason

    def initialize(message, reason:, **context)
      raise ArgumentError, "unknown reason #{reason.inspect}" unless REASONS.include?(reason)

      @reason = reason
      super(message, **context)
    end
  end

  # A Limits bound was crossed; limit names it.
  class LimitExceededError < Error
    attr_reader :limit

    def initialize(message, limit:, **context)
      @limit = limit
      super(message, **context)
    end
  end
end
