# frozen_string_literal: true

module SheetKit
  # Base for every error the reader raises. `source` labels the input, `part`
  # names the part of a workbook (such as "xl/worksheets/sheet1.xml"), and
  # `row` and `column` point at the cell, when known. Messages never include
  # cell content.
  class Error < StandardError
    attr_reader :source, :part, :row, :column

    def initialize(message, source: nil, part: nil, row: nil, column: nil)
      @source = source
      @part = part
      @row = row
      @column = column

      context = []
      context << source if source
      context << part if part
      context << "row #{row}" if row
      context << "column #{column}" if column
      super(context.empty? ? message : "#{message} (#{context.join(', ')})")
    end
  end

  # A damaged ZIP, a missing workbook part, malformed XML or CSV, or text
  # that is not valid in its encoding.
  class InvalidFileError < Error; end
  # A construct refused for safety: a DTD, an encrypted ZIP entry, or a
  # compression method other than stored and deflate.
  class UnsafeContentError < Error; end
  # No sheet with the index or name asked for.
  class SheetNotFoundError < Error; end

  # A recognised format this gem does not read; `reason` names it
  # (:xls, :xlsb, :ods, :encrypted or :not_a_spreadsheet).
  class UnsupportedFormatError < Error
    attr_reader :reason

    def initialize(message, reason:, **context)
      @reason = reason
      super(message, **context)
    end
  end

  # A Limits bound was crossed; `limit` names it.
  class LimitExceededError < Error
    attr_reader :limit

    def initialize(message, limit:, **context)
      @limit = limit
      super(message, **context)
    end
  end
end
