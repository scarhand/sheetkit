# frozen_string_literal: true

require_relative "sheetkit/version"
require_relative "sheetkit/error"
require_relative "sheetkit/limits"
require_relative "sheetkit/clock"
require_relative "sheetkit/reference"
require_relative "sheetkit/escapes"
require_relative "sheetkit/wall_time"
require_relative "sheetkit/decimal"
require_relative "sheetkit/number_format"
require_relative "sheetkit/serial"
require_relative "sheetkit/duration"
require_relative "sheetkit/formula"
require_relative "sheetkit/formula/parser"
require_relative "sheetkit/formula/store"
require_relative "sheetkit/formula/ranges"
require_relative "sheetkit/formula/evaluator"
require_relative "sheetkit/cell"
require_relative "sheetkit/row"
require_relative "sheetkit/sheet"
require_relative "sheetkit/source"
require_relative "sheetkit/detector"
require_relative "sheetkit/xml/prolog"
require_relative "sheetkit/xml/parser"
require_relative "sheetkit/package"
require_relative "sheetkit/workbook/parts"
require_relative "sheetkit/workbook/shared_strings"
require_relative "sheetkit/workbook/styles"
require_relative "sheetkit/workbook/worksheet"
require_relative "sheetkit/workbook/evaluation"
require_relative "sheetkit/text/decoder"
require_relative "sheetkit/text/dialect"
require_relative "sheetkit/text/column_guard"
require_relative "sheetkit/text/table"
require_relative "sheetkit/reader"

# A read-only, streaming reader for CSV, TSV, .xlsx and .xlsm files.
# See SPECIFICATION.md. Milestone M2 reads delimited text and the sheets,
# rows and cells of workbooks; number formats arrive in M3.
module SheetKit
end
