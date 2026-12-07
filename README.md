# SheetKit

A read-only, streaming Ruby reader for CSV, TSV, `.xlsx` and `.xlsm` files.

**Status: specification only.** Nothing is read yet. The planned API is in [`SPECIFICATION.md`](SPECIFICATION.md); the README will show working examples once milestone M1 lands.

SheetKit is a sister project of [fitkit](https://github.com/scarhand/fitkit) (FIT), [tcxkit](https://github.com/scarhand/tcxkit) (TCX) and [gpxkit](https://github.com/scarhand/gpxkit) (GPX), and shares their reader contract:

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
- Untrusted input: no network access, no macros, external links or connections, no DTDs, and enforced limits on size, compression ratio, rows, columns and time.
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
