# SheetKit

A read-only, streaming Ruby reader for CSV, TSV, `.xlsx` and `.xlsm` files.

**Status: 0.3.0.** CSV, TSV, `.xlsx` and `.xlsm` are read: sheets, rows and cells with their types, formulas and saved results, and on request formulas saved without a result; dates, times and date-times from serials in both date systems, and canonical `to_s`. `.xls`, `.xlsb`, `.ods`, Numbers and password-protected workbooks are refused with a reason. The full API is in [`SPECIFICATION.md`](SPECIFICATION.md).

```ruby
require "sheetkit"

reader = SheetKit::Reader.new("log.csv")   # a path, a Pathname or an IO
reader.format                              # => :csv, from the bytes, never the name

row = reader.each_row.to_a[1]               # rows are streamed; each_row { |row| ... } too
row.number                                 # => 2
row.cells.map(&:to_s)                      # => ["16-11", "Back squat", "57,5"]
reader.close
```

Delimited text is decoded from UTF-8, UTF-16 (with a byte-order mark) or Windows-1252, split on the comma, semicolon, tab or bar it uses (or the one an Excel `sep=` line names), and kept as text: nothing is converted. Both can be given: `csv: { encoding: "ISO-8859-1", col_sep: ";" }`.

SheetKit is a sister project of [fitkit](https://github.com/scarhand/fitkit) (FIT), [tcxkit](https://github.com/scarhand/tcxkit) (TCX) and [gpxkit](https://github.com/scarhand/gpxkit) (GPX), and shares their reader contract. Workbooks:

```ruby
require "sheetkit"

reader = SheetKit::Reader.new("log.xlsx")
reader.sheets.map(&:name)            # => ["Log", "Notes"]

reader.each_row("Log") do |row|
  row.cells.map(&:to_s)              # => ["2026-11-16", "Back squat", "5", "100", "1:32"]
end

cell = reader.each_row("Log").first.cells.last
cell.kind                            # => :time
cell.value                           # => (92/1), seconds
cell.raw_value                       # => "0.00106481481481481"
cell.number_format                   # => "m:ss"
```

A time typed into Apple Numbers is saved with the day it was typed, under a time-only format such as `h:mm:ss`, so it reads as a `:date_time` whose `to_s` shows that day. `cell.shows_date?` is false for such a cell: to show what the spreadsheet shows, keep only `cell.value.seconds`.

A formula saved without its result (some generators write none) has no value, unless you ask SheetKit to evaluate it:

```ruby
reader = SheetKit::Reader.new("log.xlsx", evaluate: true)   # or evaluate: { functions: %w[SUM] }
cell = reader.each_row("Log").first.cells.last              # =C1*D1, saved without a result
cell.computed?                       # => true
cell.value                           # => 500.0
cell.raw_value                       # => nil, nothing was stored
cell.to_s                            # => "500"
```

Only `SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT`, `ROUND` and `IF`, the arithmetic and comparison operators, and references within the workbook are evaluated, by Excel's rules, never guessing a locale. Anything else is left without a value, and `cell.not_evaluated_reason` says why (`:function`, `:external`, `:name`, `:unsupported`, `:circular`, `:dependency` or `:limit`). A saved result is never recomputed. The sheets a formula refers to are read again in passes that hold only the cells referenced, so rows stay streamed; see section 6.7 of the specification.

## Principles

- Read-only: never writes, repairs or recalculates files.
- Untrusted input: no network access, no macros, external links or connections, no DTDs, and enforced limits on size, inflation, ZIP entries, XML depth, rows, columns, cells and time.
- Values exactly as stored next to typed values; a formula's saved result is used, and a formula without one has no value unless the caller asks for evaluation, which marks every value it computes.
- Nothing rounded away: times keep their seconds, whatever the number format shows.

## Speed

`rake bench` reads a synthetic workout log of 100,000 rows of 6 cells (shared strings, dates, numbers, split times and formulas). On a laptop with Ruby 4.0, reading every row of the `.xlsx` takes about 3 times as long as a bare Nokogiri SAX pass over the same sheet, or about 2 times with YJIT (10 to 11 s, or about 8 s); the same rows as CSV take 2 to 4 s. Rows are streamed, so memory stays flat whatever the sheet's length. With `evaluate: true` and every formula saved without its result, the sheet takes about 4 times as long as a plain read, since it is read at least three times: for its formulas, for the cells they refer to (once more for each level of formulas on other sheets), and for its rows. A sheet whose formulas all have saved results costs one extra pass. The evaluation limits bound what is held and how many passes are made; on untrusted files, also set `max_seconds`, the one bound on the time of all passes together.

## Development

```sh
bundle install
bundle exec rake test    # includes 300 fuzz cases
bundle exec rake fuzz    # 20,000 more (FUZZ_RUNS, FUZZ_SEED)
bundle exec rake bench   # 100,000 rows (BENCH_ROWS)
```

Requires Ruby 3.1 or newer. Runtime dependencies: Nokogiri, rubyzip and csv.

Test fixtures must be synthetic. Never commit real spreadsheets: they hold names, dates and health data.

## Licence

MIT, see [`LICENSE`](LICENSE).
