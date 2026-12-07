# SheetKit

A read-only, streaming Ruby reader for CSV, TSV, `.xlsx` and `.xlsm` files.

**Status: milestone M2.** CSV, TSV, `.xlsx` and `.xlsm` are read: sheets, rows and cells with their types, formulas and saved results. Number formats (dates and times from serials, percentages and canonical `to_s`) arrive in M3; until then numbers are `:number` and shown as stored. `.xls`, `.xlsb`, `.ods`, Numbers and password-protected workbooks are refused with a reason. The full API is in [`SPECIFICATION.md`](SPECIFICATION.md).

```ruby
require "sheetkit"

reader = SheetKit::Reader.new("log.csv")   # a path, a Pathname or an IO
reader.format                              # => :csv, from the bytes, never the name

reader.each_row do |row|
  row.number                               # => 2
  row.cells.map(&:to_s)                    # => ["16-11", "Back squat", "57,5"]
end
reader.close
```

Delimited text is decoded from UTF-8, UTF-16 (with a byte-order mark) or Windows-1252, split on the comma, semicolon, tab or bar it uses, and kept as text: nothing is converted. Both can be given: `csv: { encoding: "ISO-8859-1", col_sep: ";" }`.

SheetKit is a sister project of [fitkit](https://github.com/scarhand/fitkit) (FIT), [tcxkit](https://github.com/scarhand/tcxkit) (TCX) and [gpxkit](https://github.com/scarhand/gpxkit) (GPX), and shares their reader contract. Workbooks (the date and time typing below arrives in M3):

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

## Principles

- Read-only: never writes, repairs or recalculates files.
- Untrusted input: no network access, no macros, external links or connections, no DTDs, and enforced limits on size, inflation, ZIP entries, XML depth, rows, columns, cells and time.
- Values exactly as stored next to typed values; a formula's saved result is used, and a formula without one has no value.
- Nothing rounded away: times keep their seconds, whatever the number format shows.

## Development

```sh
bundle install
bundle exec rake test
```

Requires Ruby 3.1 or newer. Runtime dependencies: Nokogiri, rubyzip and csv.

Test fixtures must be synthetic. Never commit real spreadsheets: they hold names, dates and health data.

## Licence

MIT, see [`LICENSE`](LICENSE).
