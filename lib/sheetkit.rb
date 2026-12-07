# frozen_string_literal: true

require_relative "sheetkit/version"
require_relative "sheetkit/error"
require_relative "sheetkit/limits"
require_relative "sheetkit/clock"
require_relative "sheetkit/reference"
require_relative "sheetkit/cell"
require_relative "sheetkit/row"
require_relative "sheetkit/sheet"
require_relative "sheetkit/source"
require_relative "sheetkit/detector"
require_relative "sheetkit/xml/prolog"
require_relative "sheetkit/xml/parser"
require_relative "sheetkit/package"
require_relative "sheetkit/text/decoder"
require_relative "sheetkit/text/dialect"
require_relative "sheetkit/text/column_guard"
require_relative "sheetkit/text/table"
require_relative "sheetkit/reader"

# A read-only, streaming reader for CSV, TSV, .xlsx and .xlsm files.
# See SPECIFICATION.md. Milestone M1 reads delimited text and recognises
# workbooks; their sheets and rows arrive in M2.
module SheetKit
end
