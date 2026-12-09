# SheetKit — Project Specification

**Status:** Approved by the maintainer on 2026-12-07, and amended the same day after a review (findings on PR #1). Amended for 0.2.0 (`shows_date?`, #6) and for 0.3.0 (the opt-in formula evaluator, section 6.7, #8)
**Project type:** Read-only Ruby library for spreadsheet files: CSV, TSV, `.xlsx` and `.xlsm`
**Gem name:** `sheetkit` (free on RubyGems on 2026-12-07)
**Ruby namespace / require path:** `SheetKit` / `require "sheetkit"`
**Ruby support:** 3.1 and newer
**Licence:** MIT

Sister projects: [`fitkit`](https://github.com/scarhand/fitkit) (FIT), [`tcxkit`](https://github.com/scarhand/tcxkit) (TCX) and [`gpxkit`](https://github.com/scarhand/gpxkit) (GPX). SheetKit follows their reader contract (a source, `close_io:`, `source_label:`, `limits:`, a streaming method that returns an Enumerator without a block) and their error hierarchy, so an application can handle all four the same way.

## 1. Purpose

Build a reliable, read-only reader for the spreadsheets people keep their training logs in, and for exports from other apps.

The library exposes:

1. A `Reader` that lists a workbook's sheets and streams the rows of one sheet.
2. `Cell`s that keep the value exactly as stored next to a typed value, the cell's number format, its formula and whether the file holds a saved result for it.
3. A canonical text for every cell that never shows less than the file stores: dates in ISO 8601, times and durations with their seconds.
4. From 0.3.0, on request, values for formulas the file stores without a result, computed from an allow-list of functions and marked as computed (section 6.7).

The library must not create, modify, rewrite, repair or recalculate spreadsheets. It calculates only what section 6.7 allows, and only when asked.

## 2. Goals

- Read CSV and TSV, and Office Open XML workbooks (`.xlsx`, `.xlsm`, and their templates `.xltx`, `.xltm`).
- Stream: memory use must not grow with the number of rows unless the caller keeps them. A workbook's shared-string table is held in memory, within limits. Nothing is allocated from what a file claims about its own size (a `<dimension>` element, a directory's sizes).
- Treat every file as untrusted input: no network access, no files written except one temporary copy (section 6.1), no macros or external content read, no DTDs, and enforced limits on size, compression ratio, rows, columns, cells, text and time.
- Keep the value exactly as stored next to every typed value.
- Never compute, estimate or fill in a value the file does not hold, unless the caller asks for formula evaluation (section 6.7); a computed value is always marked as computed. A formula's saved result is used as stored; without evaluation, a formula without one has no value.
- Never lose what the file stores through formatting: a time stored to the second keeps its seconds, and a date stored with a time keeps the time, whatever the number format shows.
- Raise useful, explicit exceptions that say which part of the file and which row or cell.
- Few runtime dependencies: Nokogiri (SAX), rubyzip and csv. Only `SheetKit::Error` subclasses escape, plus `ArgumentError` for bad arguments (section 9).

## 3. Non-goals

- Writing or editing spreadsheets.
- Evaluating formulas by default, recalculating formulas that have a saved result, or evaluating anything beyond the allow-list and rules of section 6.7 (decision 5, section 13).
- Reproducing Excel's display exactly, including locale-dependent formats (section 6.5).
- Legacy `.xls` (BIFF), binary `.xlsb`, OpenDocument `.ods`, Apple Numbers, add-ins (`.xlam`). They are recognised and refused with a reason (section 7).
- Password-protected (encrypted) workbooks: recognised and refused.
- Charts, pivot tables, images, comments and notes, data validation, conditional formatting, styles other than number formats, hyperlinks, defined names.
- Guessing the meaning of CSV text: dates, decimal commas and units in a CSV stay text.
- Copying a merged range's value into the cells it covers. Merged ranges are reported (section 6.2), never filled in.

## 4. Reference material

- ECMA-376 Office Open XML File Formats, Part 1 (SpreadsheetML) and Part 2 (Open Packaging Conventions), 5th edition, free from Ecma International. Equivalent to ISO/IEC 29500. Both its transitional and strict namespaces are read.
- RFC 4180 for CSV, with the deviations real exporters make (section 6.6).
- The ZIP application note (APPNOTE.TXT) for the container.

Every element, attribute and built-in number format this gem relies on must be checked against ECMA-376, not taken from memory or inferred from sample files. Do not copy the standard's schemas into this repository.

## 5. Architecture

Four layers, each usable on its own.

### 5.1 Source and format detection

- Reads the first 8 KB of the source and checks, in this order (section 7):
  1. ZIP and OLE compound-file signatures;
  2. other known binary signatures (PDF, gzip, PNG, JPEG, GIF, FIT), which are refused;
  3. byte-order marks: UTF-8, UTF-16 LE and BE are text; UTF-32 is refused;
  4. NUL bytes, which mark binary data and are refused;
  5. anything else is text.
- The file name is never trusted. `format:` chooses how a source is read, but never makes SheetKit read a file as something it is not (section 6.1).

### 5.2 Package layer (workbooks)

- Reads the entry count from the end-of-central-directory record (and its ZIP64 form) before rubyzip builds its list of entries, then opens the ZIP container from its central directory. Entry names are never used as file-system paths; nothing is extracted to disk.
- Reads only the parts it needs, found through the package relationships: `[Content_Types].xml`, `_rels/.rels`, the workbook part and its relationships, the shared-string table, the styles part and the requested worksheet (section 8).
- Inflates each part as a stream, counting the bytes actually produced, whatever the directory claims.
- rubyzip is kept for reading the directory and inflating; its global settings (`Zip.*`) are never changed.

### 5.3 SpreadsheetML layer

- Nokogiri SAX over each part, by local element name, so the transitional and strict namespaces read the same.
- Workbook: sheets in workbook order (name, state, relationship), and the date system (`workbookPr/@date1904`).
- Shared strings: the text of each item, joining rich-text runs and leaving out phonetic runs (`rPh`).
- Styles: each cell format's number format id, and the custom number formats.
- Worksheet: rows and cells streamed in order, with hidden rows and columns and the merged ranges.

### 5.4 Delimited-text layer

- Ruby's `csv` library over the decoded text, with the delimiter and encoding decided as in section 6.6.

## 6. Public API

### 6.1 Reader

```ruby
reader = SheetKit::Reader.new("log.xlsx")

reader.format                 # :xlsx, :xlsm, :csv or :tsv
reader.sheets                 # [#<SheetKit::Sheet name="Log" index=0 state=:visible>, ...]

reader.each_row("Log") do |row|
  row.number                  # 1-based, as in the file
  row.cells.map(&:to_s)       # ["2026-11-16", "Back squat", "5", "100", "1:32"]
end
reader.close
```

- `Reader.new(source, format: nil, close_io: false, source_label: nil, limits: Limits::DEFAULT, csv: {}, evaluate: false)`.
  - `evaluate:` is `false`, `true` or `{ functions: [...] }` (section 6.7, since 0.3.0); anything else raises `ArgumentError`.
  - `source` is a path, a `Pathname` or an IO-like object that responds to `read`.
  - `limits:` is a `Limits` or a Hash of its keywords (missing keys keep their defaults).
  - `csv:` takes `encoding:`, `col_sep:` and `row_sep:` (section 6.6); any other key raises `ArgumentError`.
  - `format:` is `:xlsx`, `:xlsm`, `:csv`, `:tsv` or `nil`. With `nil` the format is detected (section 5.1). `:csv` and `:tsv` read text and choose how it is split, but a source with a ZIP, OLE or known binary signature, or NUL bytes, is still refused as section 7 says. `:xlsx` and `:xlsm` require a ZIP workbook; another source, or a workbook of the other kind, raises `UnsupportedFormatError`.
- `format` is `:xlsx` or `:xlsm` for workbooks by their content type, `:tsv` when it was passed, and `:csv` for all other text, whatever its delimiter.
- `sheets` lists the worksheets in workbook order, hidden ones included (`state` is `:visible`, `:hidden` or `:very_hidden`). Chart sheets, dialog sheets and macro sheets are not listed. A CSV or TSV source has one sheet, named by `source_label` or `nil`.
- `each_row(sheet = 0)` takes a `Sheet`, its index in `sheets`, or its name, streams that sheet's rows, and returns an Enumerator without a block. A name matches exactly first, then without regard to case, as Excel compares sheet names. An unknown sheet raises `SheetNotFoundError`.
- Every source can be read again. A path is opened and closed by each pass. A seekable IO is read from its position at construction on every pass. A non-seekable IO is copied to a `Tempfile` on first use (counted against `max_bytes`), because a ZIP is read from its central directory at the end and `format`, `sheets` and `each_row` each read the source.
- `close` removes that copy and, with `close_io: true`, closes the caller's IO; caller-owned IO is never closed otherwise (a non-seekable one is closed once copied, with `close_io: true`).
- A pass closes what it opened when its block returns, raises or breaks, including when an internal enumerator stops early (`each_row.first`). An external enumerator (`each_row.next`) that is abandoned keeps its pass open until it is garbage-collected; call `close` to clean up.
- Time spent in the caller's block does not count towards `max_seconds`.

### 6.2 Sheets

```ruby
sheet = reader.sheets.first
sheet.name             # "Log"
sheet.index            # 0, position in reader.sheets
sheet.state            # :visible, :hidden or :very_hidden
sheet.hidden?          # state != :visible
sheet.merged_ranges    # ["A2:A6", ...], read on first use (a second pass over the sheet)
sheet.hidden_columns   # [3, 4], 0-based and sorted
```

A CSV or TSV sheet has no merged ranges and no hidden columns (`[]`).

### 6.3 Rows

```ruby
row.number             # 7, the row number the file gives (records for CSV)
row.hidden?            # true when the file hides the row
row.cells              # the cells the file stores, in column order
row.width              # last stored column + 1, or 0
row[2]                 # the cell in column C: a stored cell, or an empty Cell
row["C"]               # the same, by column letters
row.dense              # cells from column A to the last stored one, gaps as empty Cells
row.dense(5)           # the first 5 columns, gaps as empty Cells
row.values             # dense.map(&:value)
row.empty?             # no cell holds a value or a formula
```

- `row.cells` is sparse: a stored cell at column XFD gives one `Cell`, not 16,384. Gap cells are made only when asked for through `row[]`, `dense` or `values`, and only up to the width asked for.
- Cells are yielded sorted by column. A column stored twice in one row raises `InvalidFileError`.
- Rows are yielded in file order. A row number that does not increase raises `InvalidFileError`. Rows the file leaves out are not yielded: `row.number` shows the gap. A row the file writes without any cell is yielded with no cells.
- A missing `r` attribute continues from the previous row or cell, as ECMA-376 allows.

### 6.4 Cells

```ruby
cell.reference              # "E7"
cell.row                    # 7
cell.column                 # 4, 0-based
cell.kind                   # :string, :number, :boolean, :date, :time, :date_time, :error or :empty
cell.value                  # typed value, nil when there is none
cell.raw_value              # "0.00106481481481481", the value as stored; nil when there is none
cell.number_format          # "m:ss", the format code, or nil
cell.formula?               # true when the cell belongs to a formula (normal, shared, array or data table)
cell.formula_type           # :normal, :shared, :array, :data_table, or nil
cell.formula                # "SUM(B2:B6)" when the cell stores formula text, else nil
cell.shared_formula_index   # the si of a shared formula, else nil
cell.shared_formula         # the shared formula's text as its master cell stores it, else nil
cell.shared_formula_master  # "B2", the master cell of a shared formula, else nil
cell.array_formula_range    # "C2:C9" for every cell of an array formula's range, else nil
cell.cached?                # true when the file stores a value for the cell
cell.missing_result?        # formula? && !cached?
cell.elapsed?               # true for a :time with an elapsed format ([h], [m], [s])
cell.shows_date?            # false for a :date or :date_time whose format shows a time and no date (since 0.2.0)
cell.computed?              # true when SheetKit evaluated the formula (section 6.7, since 0.3.0)
cell.not_evaluated_reason   # :function, :external, :name, :unsupported, :circular, :dependency, :limit or nil
cell.to_s                   # canonical text (section 6.5)
```

**Values as stored.** `raw_value` is the text after XML decoding and after decoding `_xHHHH_` escapes (`_x000D_` is a carriage return; `_x005F_` is a literal underscore, so `_x005F_x0041_` stays `_x0041_`). For shared strings it is the item's text; for inline strings the joined runs. Every string and formula is held to `max_cell_bytes`.

**Typing:**

- **Strings** (`t="s"`, `t="inlineStr"`, `t="str"`): a `String` in UTF-8, as stored; whitespace is kept. A formula whose saved result is the empty string (`t="str"` with an empty `<v>`) is `:string` with value `""` and `cached?` true.
- **Numbers**: `Integer` when the stored text is an integer, else `Float`. Callers that need exact decimals use `BigDecimal(cell.raw_value)`. A number whose digits are all zero is 0 whatever its exponent (`0E99999`). Otherwise a number whose decimal point the exponent would move more than 400 places beyond its digits (`1E-402`, `12E401`) raises `InvalidFileError`: no double needs more, and the work and text it would take grow with the exponent.
- **Booleans** (`t="b"`): `true` or `false`.
- **Errors** (`t="e"`): `kind` `:error`, `value` the error text (`"#DIV/0!"`).
- **ISO 8601 values** (`t="d"`): the text decides the kind, whatever the number format: a date (`2026-11-16`) is `:date`, a date and time without a zone is `:date_time`, a time without a date is `:time`. Fractions of a second have 1 to 9 digits. A value with a zone (`Z`, `+01:00`), with more fraction digits, or that is not valid ISO 8601 is kept as a `:string` with its text, so no zone is ever applied.
- **Numbers shown as dates and times**: a number whose number format is a date or time format (section 6.5):
  - The serial is computed exactly from the stored text: `Rational(raw_value)`, never through a `Float`.
  - **Epochs.** In the 1900 date system, serials from 1 to below 60 count from 1899-12-31 (serial 1 is 1900-01-01), and serials from 61 count from 1899-12-30 (serial 61 is 1900-03-01). Serials from 60 to below 61 are the non-existent 29 February 1900. In the 1904 system, serial 0 is 1904-01-01.
  - **Valid range for a date.** 1900 system: at least 1, below 60 or from 61, and below 2,958,466 (after 9999-12-31). 1904 system: at least 0 and below 2,957,004. A serial outside the range under a format that shows a date is `:number`, with its number and no guessed date; so is a serial whose time rounds up past 9999-12-31.
  - `:date`: a `Date`, when the format shows a date and no time and the serial has no fraction.
  - `:date_time`: a `SheetKit::WallTime`, when the format shows a date and a time, when it shows only a date but the serial has a fraction (as `NOW()` saved under `yyyy-mm-dd`), and when a non-elapsed time format holds a serial of 1 or more (a date with a time, shown only as its time). A spreadsheet stores no time zone, so no `Time` is made (decision 3).
  - `:time`: a `Rational` number of seconds, for a time format without a date: an elapsed format (`[h]:mm`, `[mm]:ss`, `[s]`) with any serial of 0 or more, or a non-elapsed format (`h:mm`, `m:ss`) with a serial from 0 to below 1. `elapsed?` is true for the elapsed formats only. A negative serial under a time or date format is `:number`.
  - **Seconds.** `seconds = serial * 86_400`, rounded to the nearest millisecond with ties to even (`Rational#round(3, half: :even)`), to remove the binary noise of a stored double (0.00106481481481481 is 92 s). Nothing coarser is ever rounded away.
  - **Roll-over.** A `:date_time` whose seconds round to 86,400 moves to 0 s on the next day. A non-elapsed `:time` whose seconds round to 86,400 keeps 86,400 s and is shown `24:00:00`; it never wraps to 0.
- **`shows_date?`** (since 0.2.0) is true for a `:date` or `:date_time` cell, unless its number format shows a time and no date (`h:mm:ss`, `h:mm AM/PM`, `[$-F400]h:mm:ss`), and false for every other kind. It says what a spreadsheet shows, and changes neither `kind`, `value` nor `to_s`. Apple Numbers saves a time typed as `0:04:18` with the day it was typed (serial `46364.00298…` under `h:mm:ss`), and when it re-saves a time stored without a day it writes serial 1 (`1.00298…`); both are a `:date_time` whose `to_s` shows that day, and a caller that wants what the sheet shows keeps `value.seconds` when `shows_date?` is false. A `t="d"` value is held to its number format the same way; without one it shows its date.
- **`SheetKit::WallTime`**: an immutable value with `date` (a `Date`) and `seconds` (a `Rational` from 0 to below 86,400); `to_s` is ISO 8601 without a zone (`2026-11-16T07:30:00`, with `.250` when there are milliseconds); `==`, `eql?`, `hash` and `<=>` compare the date, then the seconds.
- **Formulas**:
  - `formula` is the text the cell stores in `<f>`, without a leading `=`, after the decoding above.
  - A shared formula's master stores the text; its other cells store only the index. Every cell of a shared formula gets `formula_type` `:shared`, `shared_formula_index` and, once the master has been read (Excel writes it first), `shared_formula` and `shared_formula_master`. References in `shared_formula` are as the master wrote them; translating them is left to the caller (decision 6).
  - An array formula's anchor stores the text and the range (`ref`). Every cell of the range gets `formula_type` `:array` and `array_formula_range`; only the anchor has `formula`.
  - The range of an array formula or data table starts at its anchor cell, and ranges never overlap, as in Excel; otherwise `InvalidFileError`. So a cell is matched to its range with one lookup.
  - A data table (`t="dataTable"`) gives `formula_type` `:data_table` and no `formula`.
  - A formula's typed value is its saved result. Without one, `value` and `raw_value` are nil and `kind` is `:empty`, unless the caller asked for evaluation and SheetKit computed it (section 6.7).
- **`cached?`** is true when the file stores a value for the cell, with or without a formula; false for empty cells and formulas without a saved result, also when SheetKit computed one (section 6.7).
- **`computed?`** is true only for a formula SheetKit evaluated (section 6.7); `not_evaluated_reason` says why one was not. Both are false and nil without `evaluate:`.
- **Empty**: a cell the file lists without a value or formula, and a gap cell from `row[]` or `dense`.

### 6.5 Number formats and canonical text

The number format decides only whether a number is a date, a time or both, whether it is a percentage, and how `to_s` shows it. It never changes `value`. A code longer than 255 characters, which Excel never writes, is read as `General`; `cell.number_format` is still the code.

**Built-in formats** (ECMA-376 Part 1, 18.8.30, the "All Languages" table: 0 `General`, 1 `0`, 2 `0.00`, 3 `#,##0`, 4 `#,##0.00`, 9 `0%`, 10 `0.00%`, 11 `0.00E+00`, 12 `# ?/?`, 13 `# ??/??`, 14 `mm-dd-yy`, 15 `d-mmm-yy`, 16 `d-mmm`, 17 `mmm-yy`, 18 `h:mm AM/PM`, 19 `h:mm:ss AM/PM`, 20 `h:mm`, 21 `h:mm:ss`, 22 `m/d/yy h:mm`, 37 `#,##0 ;(#,##0)`, 38 `#,##0 ;[Red](#,##0)`, 39 `#,##0.00;(#,##0.00)`, 40 `#,##0.00;[Red](#,##0.00)`, 45 `mm:ss`, 46 `[h]:mm:ss`, 47 `mmss.0`, 48 `##0.0E+0`, 49 `@`; checked in M3, with a test for each id. `cell.number_format` is the code. Ids the standard leaves to the application's language, such as 27 to 36 and 50 to 81, have no code unless the styles part gives one):

| Ids | Meaning |
|---|---|
| 0 | General |
| 1–4, 11–13, 37–40, 48 | numbers |
| 9, 10 | percentages |
| 14–17 | dates |
| 18–21 | times |
| 22 | date and time |
| 45, 47 | times (`mm:ss`, `mmss.0`) |
| 46 | elapsed time (`[h]:mm:ss`) |
| 49 | text (`@`) |
| any other id without a format code in the styles part (5–8, 23–36, 41–44, 50 and up are left to applications and locales) | numbers, never guessed to be dates |

A custom format in the styles part (`numFmt`) wins over the built-in meaning of its id.

**Custom formats** are tokenised before they are read:

- Sections are split on `;` outside quotes and escapes; only the first section decides the kind.
- Literals are skipped: quoted text (`"kg"`), an escaped character (`\x`), a padding code with its character (`_x`), and a fill code with its character (`*x`).
- Brackets: `[h]`, `[hh]`, `[m]`, `[mm]`, `[s]` and `[ss]` are elapsed time codes. `[$-F800]` (the system's long date) is a date and `[$-F400]` (the system's time) a time. Other brackets (colours, conditions, currencies and locales such as `[$€-413]`, `[DBNum1]`) are skipped.
- `General` (any case) is the general format, and its letters are not codes. `E+`, `E-`, `e+` and `e-` are scientific notation, not dates.
- Date codes: `y`, `e` (year), `g`, `gg`, `ggg` (era), `b`, `bb`, `bbbb` (Buddhist year), `d`, and `m` when it is a month.
- Time codes: `h`, `s`, an elapsed code, `AM/PM`, `A/P`, and `m` when it is a minute.
- `m` and `mm` are minutes when the nearest preceding date or time code is `h`, `hh` or an elapsed hour, or the next one is `s`, `ss` or an elapsed second, skipping separators, literals and `AM/PM` (`h AM/PM mm` shows minutes); otherwise months. `mmm` and longer are always months.
- A section with a date code shows a date; with a time code, a time; with both, both.
- A percentage: ids 9 and 10, or a `%` in the first section outside quotes, escapes and brackets.

**`to_s`** is canonical, never locale-dependent, and never shows less than the file stores:

- Strings as stored. Booleans `TRUE` and `FALSE`. Errors as stored.
- Numbers: the stored text as a plain decimal, computed exactly from the text, as `BigDecimal(raw_value)` would be: no exponent, no thousands separators, no trailing zeros after the point and no trailing point, `-0` as `0` (`57.5`, `100`, `0.30000000000000004`, `1.5E-5` as `0.000015`).
- Percentages: the stored value times 100, computed in decimal from the stored text, then `%` (`0.85` is `85%`, `0.075` is `7.5%`).
- Dates `2026-11-16`. Date-times as `WallTime#to_s`.
- Times, by the format's largest unit:
  - hours (`h`, `[h]`), or no unit larger than minutes but a value of an hour or more: `h:mm:ss`, with every elapsed hour (`26:15:00`);
  - elapsed minutes (`[m]`, `[mm]`): total minutes, `m:ss` (`75:00`);
  - elapsed seconds (`[s]`, `[ss]`): total seconds (`4500`);
  - otherwise `m:ss` (`1:32`, `0:45`).
- Fractions of a second: as many digits as the format shows after the seconds, up to 3 (`ss.00` shows `0:45.30`, `ss.0000` shows `0:45.300`), or more when the value has them, with trailing zeros beyond the format's digits trimmed (`m:ss` with 45.3 s is `0:45.3`). A serial's time is held to the millisecond; a `t="d"` time shows every digit it stores (`00:00:45.9996` is `0:45.9996`), as `WallTime#to_s` does.
- Empty cells, and formulas without a saved result that SheetKit did not compute, are `""`.

### 6.6 CSV and TSV

- **Encoding**:
  - A UTF-8 byte-order mark means UTF-8; a UTF-16 mark means UTF-16 LE or BE (spreadsheet apps write "Unicode text" this way). The mark is not part of the text. UTF-32 is refused (section 5.1).
  - Without a mark, the first byte that is not ASCII decides, wherever it is: a valid UTF-8 sequence there means UTF-8, anything else Windows-1252. The decision never needs the whole file in memory.
  - `csv: { encoding: "ISO-8859-1" }` decides instead. A byte-order mark of that encoding is removed; any other leading bytes are text.
  - Text is returned in UTF-8. A byte that is not valid in the chosen encoding, including the five bytes Windows-1252 leaves undefined (0x81, 0x8D, 0x8F, 0x90, 0x9D), raises `InvalidFileError` with its line.
- **Separator line**: a first line of `sep=` and one character (`sep=;`), which Excel reads and writes, names the delimiter unless `csv: { col_sep: }` or `:tsv` decides, and is not a row: `row.number` 1 is the line after it, and errors count rows from there. The line must be exactly `sep=` and one character other than a quote or line end, any case, at the very start of the text (after a byte-order mark); anything else is a row. So a single-column file whose first value is `sep=` and one character loses that row.
- **Row separator**: the first line end in the first 64 KB of text, CRLF, LF or CR; LF when there is none. `csv: { row_sep: "\r\n" }` decides instead.
- **Delimiter**: tabs for `:tsv`. Otherwise the candidates are comma, semicolon, tab and vertical bar, tried on the first 20 non-empty physical lines of the first 64 KB of text (a quoted line end may split a record across lines; the sample does not join them). For each candidate, each line's field count is counted outside double quotes; the candidate's modal count must be at least 2, and its score is the share of lines with that count. The highest score wins; a tie goes to semicolon, then tab, comma and bar. A higher field count does not break ties, because a semicolon file with decimal commas (`57,5;60,0`) splits more often on commas. Comma when no candidate qualifies, as for a single column. `csv: { col_sep: ";" }` decides instead (decision 2).
- **Quotes**: Ruby's `csv` with `quote_char: '"'` and `liberal_parsing: true`, and `max_field_size` set to `max_cell_bytes`. Quotes follow RFC 4180; a quote inside an unquoted field (`5" box`) is kept as text. A quoted field that is never closed raises `InvalidFileError` with the row where it starts, or `LimitExceededError` (`:max_cell_bytes`) as soon as it grows past that limit.
- **Records**: `row.number` counts records, from 1, so a quoted line end does not advance it. A blank line is a row with no cells. An empty field and a quoted empty string (`""`) are both `:empty` cells.
- **Values**: every other field is a `:string` with its text. Nothing is converted.
- **Limits**: `max_rows`, `max_columns`, `max_cells` and `max_cell_bytes` apply to delimited text as to sheets.

### 6.7 Formula evaluation (opt-in, since 0.3.0)

By default SheetKit computes nothing: a formula without a saved result has no value (section 6.4). A caller can ask SheetKit to evaluate such formulas, within the rules below (decision 5, section 13).

```ruby
reader = SheetKit::Reader.new("log.xlsx", evaluate: true)          # the whole allow-list
reader = SheetKit::Reader.new("log.xlsx", evaluate: { functions: %w[SUM IF] })

cell = reader.each_row("Log").first.cells.last  # =SUM(B1:D1), stored without a result
cell.computed?              # true: SheetKit computed the value
cell.cached?                # false: the file stores no value
cell.value                  # 175.0
cell.raw_value              # nil: nothing was stored
cell.to_s                   # "175"
```

**Scope:**

- `evaluate:` is `false` (the default), `true`, or `{ functions: [...] }`. A list narrows the allow-list to the names given (any case); a name not on the allow-list raises `ArgumentError`. The operators are always allowed. `evaluate:` has no effect on CSV and TSV, whose text is never a formula.
- Only formulas without a saved result are evaluated. A saved result is always used as stored, never recomputed, also when another formula refers to it.
- Only normal and shared formulas. Array formulas and data tables are not evaluated.
- Only the same workbook. SheetKit never follows or evaluates references to other workbooks (`[1]Log!A1`, `'[Book.xlsx]Log'!A1`), DDE or RTD links (`App|Topic!Item`), external or defined names, structured references (`Table1[Distance]`), data connections or queries.
- Deterministic: the same file and options always give the same values. No volatile function (`NOW`, `TODAY`, `RAND`, `RANDBETWEEN`, `OFFSET`, `INDIRECT`, `CELL`, `INFO`) and no web function (`WEBSERVICE`, `FILTERXML`) is on the allow-list.

**Formulas read.** The formula text of section 6.4 (without a leading `=`), in A1 style, with:

- numbers (`57.5`, `1E3`; the nearest double to the decimal; a number beyond the largest double is not evaluated, and one smaller in magnitude than Excel's smallest, 2.2250738585072014E-308, is 0, as Excel makes it), strings in double quotes (`""` is a quote), `TRUE`, `FALSE` and the error literals (`#DIV/0!`, `#N/A`, `#NAME?`, `#NULL!`, `#NUM!`, `#REF!`, `#VALUE!`);
- cell references, relative or absolute (`B2`, `$B$2`); ranges (`B2:D9`); whole columns (`B:B`, `B:D`) and whole rows (`2:2`); each optionally on another sheet of the same workbook (`Log!B2`, `'Week 1'!B:B`, quotes doubled inside a quoted name);
- the operators, by Excel's precedence from high to low: the reference range `:`; negation and unary plus; percent `%`; `^`; `*` and `/`; `+` and `-`; the comparisons `=`, `<>`, `<`, `>`, `<=`, `>=`. Operators of the same level go left to right, so `-2^2` is 4 and `2^3^2` is 64, as in Excel;
- parentheses, and calls of the allow-listed functions with their arguments separated by commas.

Anything else is not evaluated, with a reason (below): other functions, names, the `&` operator, array constants (`{1,2}`), the union, intersection and spill operators, R1C1 references, and a reference to a sheet the workbook does not list as a worksheet. Neither is formula text longer than 8,192 characters or nested more than 64 levels deep in parentheses and function calls (Excel's own limits), nor one whose operators chain or nest more than 1,000 deep (1,000 are read), so reading a formula never recurses deeper than that.

**The allow-list:** `SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT`, `ROUND` and `IF`. A new release may add functions; it never changes what a listed function gives.

**Values.** An evaluated expression is a number (a `Float`, an IEEE 754 double as in Excel), a string, a boolean, an error, or empty:

- A referenced cell gives its value as SheetKit reads it: a number is its stored number (a serial under a date or time format, never the date), a string its text, a boolean, an error, or a formula's saved result. An empty cell, or a cell the file does not store, is empty. A referenced formula without a saved result is evaluated first (a dependency). A `t="d"` value that SheetKit reads as a date, time or date-time is not converted to a serial: a formula that uses one is not evaluated (`:unsupported`). One whose text is not valid ISO 8601 is read as a string (section 6.4), and formulas see that text. Hidden rows, columns and sheets are read like any other. A sheet name in a reference matches without regard to case (full Unicode case folding, as in `each_row`); a name that matches more than one sheet of the workbook (Excel does not allow such names) is not evaluated (`:unsupported`). A range where one value is expected (`A1:A3+1`, Excel's implicit intersection) is not evaluated (`:unsupported`). A formula whose result is an empty cell (`=A1`, with A1 empty) gives 0, as in Excel.
- Arithmetic and `^`: an empty value is 0, `TRUE` 1 and `FALSE` 0. A string that is a plain decimal number (optional sign, digits, an optional point and digits, an optional exponent, nothing else after trimming spaces) is that number. Any other string is not evaluated (`:unsupported`), because Excel would convert it by the locale (dates, times, percentages, currencies, decimal commas) and SheetKit never guesses a locale.
- Division by zero, and 0 to a negative power, give `#DIV/0!`. A result that is not finite, `0^0`, and a negative number to a fractional power give `#NUM!`. `-0.0` is 0, and so is any number smaller in magnitude than Excel's smallest (2.2250738585072014E-308), whether a literal, a value read from a cell or a result. Unary plus gives its operand unchanged, as in Excel (`=+"a"` is `"a"`).
- Comparisons: numbers sort before strings, and strings before booleans, as in Excel. Strings compare without regard to case; a comparison of two strings by `<`, `>`, `<=` or `>=` is evaluated only when both hold nothing but ASCII letters, digits and spaces (`:unsupported` otherwise: Excel's collation skips hyphens and apostrophes, and orders other characters by the locale). Two different numbers that agree to 15 significant digits are not compared (`:unsupported`): Excel compares numbers to 15 digits, so `0.1+0.2=0.3` is `TRUE` there. An empty value compares as 0 with a number, `""` with a string and `FALSE` with a boolean.
- An error in an operand is the result: the first one, left to right.
- `SUM`, `AVERAGE`, `MIN`, `MAX` and `COUNT` take numbers, references and ranges. In a reference or range only numbers count; strings, booleans and empty cells are skipped. A direct argument counts as the arithmetic rules convert it; an empty argument (`SUM(1,)`) is not evaluated (`:unsupported`), since SheetKit cannot confirm what Excel makes of it. Numbers are added left to right, ranges row by row, one addition at a time, as Excel adds. An error in an argument or a range is the result, except in `COUNT`, which counts only numbers and skips errors. `AVERAGE` without numbers gives `#DIV/0!`; `MIN` and `MAX` without numbers give 0.
- `ROUND(number, digits)` rounds half away from zero on the shortest decimal that gives back the double (`ROUND(2.675, 2)` is 2.68, as in Excel); `digits` is truncated towards zero and may be negative. An empty argument is not evaluated (`:unsupported`).
- `IF(condition, then, else)`: a number is true unless 0, and an empty value or an empty argument is false. A string is not evaluated (`:unsupported`): Excel reads `"TRUE"` and `"FALSE"` in the language of the spreadsheet. Only the branch chosen is evaluated, so a formula in the other branch is never a dependency. Without an `else`, a false condition gives `FALSE`; an empty `then` or `else` (`IF(A1,,1)`) gives 0.
- Arguments in the wrong number for the function are not evaluated (`:unsupported`).

**Shared formulas.** A cell of a shared formula is evaluated from the master's text with its references moved by the cell's offset from the master; `$` parts do not move (decision 6). A reference moved off the sheet is `#REF!`, as in Excel.

**Results.** A computed value is typed like a stored one, by the cell's number format (sections 6.4 and 6.5): a number is `:number` (its `value` always a `Float`, also when whole, where a stored whole number is an `Integer`), `:date`, `:time` or `:date_time`, from the exact value of the shortest decimal that gives back the double; a string is `:string`, a boolean `:boolean`, an error `:error`. For each evaluated cell:

- `computed?` is true, `cached?` false and `missing_result?` true; `raw_value` is nil, because the file stores nothing;
- `to_s` of a number is that shortest decimal as a plain decimal (`0.30000000000000004`), with the rules of section 6.5 for percentages, dates and times. It may differ from Excel's saved result in the last binary digit, because Excel applies corrections of its own; SheetKit applies none.

A formula that is not evaluated keeps no value (`kind` `:empty`), as without `evaluate:`, and `cell.not_evaluated_reason` says why:

| Reason | When |
|---|---|
| `:function` | a function that is not on the allow-list, or not on the caller's narrowed list |
| `:external` | a reference to another workbook, or a DDE or RTD link |
| `:name` | a defined, external or structured name |
| `:unsupported` | anything else the rules above do not evaluate: the `&`, union, intersection or spill operators, array constants, R1C1, text over the length, nesting or depth bounds, an unknown sheet, an array formula or data table, a `t="d"` value, a string Excel would convert by locale, a string ordered with `<` or `>` that holds more than letters, digits and spaces, numbers equal to 15 digits but not exactly, a string as the condition of `IF`, a range where one value is expected, an empty argument to `SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT` or `ROUND`, a wrong number of arguments, text that is not a formula |
| `:circular` | the cell is part of a circular reference |
| `:dependency` | a cell it needs was not evaluated |
| `:limit` | an evaluation limit (section 8) was reached |

`not_evaluated_reason` is nil for every other cell, and for every cell when `evaluate:` is off. A computed error (`#DIV/0!`) is a result, not a failure: the cell is `:error`, `computed?` true, with no reason.

**How references are found.** Rows stay streamed. With `evaluate:` on, `each_row` first reads the sheet once to find its formulas without a saved result. When there are none, it streams the rows as without `evaluate:`. Otherwise, before the first row is yielded:

1. The references of those formulas are collected, and the sheets they point into are read again, keeping only the cells inside the referenced ranges (a whole column or row keeps only the cells the sheet stores in it). Referenced formulas without a saved result add their own references, and their sheets are read again, until nothing new is needed; each round is one level of dependency.
2. The formulas are evaluated as they are needed, so only the branch `IF` takes is read, and a loop through a branch not taken is not a circular reference. A range is read whole: every formula in it is evaluated before the range is used. Once every cell of a range has its value, the range cannot change, so what `SUM`, `AVERAGE`, `MIN`, `MAX` and `COUNT` take from it (the sum of its numbers added left to right, their count, the smallest and largest, its first error, or the reason it cannot be read) is kept for one `each_row` and used by every formula that reads the same range, with the same results as reading it again. `SUM` and `AVERAGE` add a kept sum only as their first argument, since adding numbers in another grouping can round differently; a range after another argument is read again. A formula that needs one still waiting for it closes a loop: each formula of the loop is `:circular`, and the cells that need them `:dependency`. A formula may need others up to `max_evaluation_depth` levels below the formula being evaluated; one that needs a formula deeper than that is `:dependency`, as are those waiting for it, and the deeper formula is evaluated when the rows reach it. Under this limit results depend on the order formulas are evaluated in: `each_row` evaluates them in the order of the rows, left to right, so one file always gives the same values. Evaluating one formula never holds another on Ruby's stack: a formula that needs others without a result (every one in a range it reads, or the first of its other references) stops, and starts again once those have their results (its values read count again towards `max_evaluation_steps`).
3. The sheet is streamed with the computed values in place.

The shared strings and styles are read once for all the passes of one `each_row`. A pass to find references stops once its rows are past the last row its ranges reach. Every pass counts towards `max_seconds`, and towards the other reading limits as a pass of its own. Only cells referenced are held, within `max_evaluation_cells`, and the formulas held within `max_evaluation_terms`; the passes are bounded by `max_evaluation_passes`. Reaching one of these leaves every formula of the sheet `:limit`. A sheet whose formulas all have saved results costs one extra pass. `max_seconds` is the one bound on the time of all passes together: set it when evaluating untrusted files.

## 7. Recognised formats and refusals

| Input | Result |
|---|---|
| ZIP whose main part is a SpreadsheetML workbook (`.xlsx`, `.xltx`) | `:xlsx` |
| The same, macro-enabled (`.xlsm`, `.xltm`) | `:xlsm`; the macros are never read |
| ZIP with a binary workbook (`.xlsb`) | `UnsupportedFormatError`, `reason: :xlsb` |
| ZIP with an add-in (`.xlam`), or another OOXML document (`.docx`, `.pptx`) | `UnsupportedFormatError`, `reason: :not_a_spreadsheet` |
| ZIP with an OpenDocument spreadsheet (`mimetype` entry) | `UnsupportedFormatError`, `reason: :ods` |
| ZIP with an Apple Numbers document (`Index/Document.iwa` or `Index.zip`) | `UnsupportedFormatError`, `reason: :numbers` |
| Any other ZIP | `UnsupportedFormatError`, `reason: :not_a_spreadsheet` |
| OLE compound file holding an encrypted OOXML package | `UnsupportedFormatError`, `reason: :encrypted` |
| Other OLE compound files (`.xls`) | `UnsupportedFormatError`, `reason: :xls` |
| PDF, gzip, PNG, JPEG, GIF and FIT signatures, a UTF-32 byte-order mark, or NUL bytes in the first 8 KB without a UTF-16 mark | `UnsupportedFormatError`, `reason: :not_a_spreadsheet` |
| Other text | `:csv` (or `:tsv` when passed) |

The main part is found through the package's `officeDocument` relationship (transitional or strict) and told apart by its content type in `[Content_Types].xml`:

| Content type | Result |
|---|---|
| `application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml`, `…spreadsheetml.template.main+xml` | `:xlsx` |
| `application/vnd.ms-excel.sheet.macroEnabled.main+xml`, `…template.macroEnabled.main+xml` | `:xlsm` |
| `application/vnd.ms-excel.sheet.binary.macroEnabled.main` | `:xlsb` refusal |
| `application/vnd.ms-excel.addin.macroEnabled.main+xml` and anything else | `:not_a_spreadsheet` refusal |

Workbooks: strict (raise) on a damaged or truncated ZIP, a missing workbook part, XML that is not well-formed in a part that is read, an unsafe construct (section 8), a duplicate cell or a row out of order (section 6.3), or a crossed limit. Lenient (keep reading) on unknown elements and attributes, a missing shared-string or styles part (cells that refer to them raise `InvalidFileError` with their reference only if they are read, as does a cell that refers to a shared string or style the part does not have), a worksheet part that is missing (the sheet is listed, and `each_row` on it raises `InvalidFileError`), cells out of column order within a row (they are sorted), and a missing `r` attribute.

## 8. Security

Files come from users and third parties. The reader must:

- Never access the network, never write files except the `Tempfile` of section 6.1 (removed by `close`, or when garbage-collected), and never use a ZIP entry name as a path.
- Read only the parts listed in section 5.2. Never open VBA projects (`vbaProject.bin`), macro sheets, external links, data connections, query tables, custom XML, embedded objects, ActiveX controls or printer settings.
- Resolve relationship targets as OPC does: relative to the source part's folder, or from the package root when they start with `/`; percent-encoded characters are decoded; `.` and `..` segments are applied. A target that leaves the package, has a URI scheme without `TargetMode="External"`, or is external, is never followed.
- Compare part names without regard to case (OPC part names are case-insensitive) and refuse a directory that lists a name twice, in any case.
- Read a part only when its central-directory entry and its local header agree on the name, compression method and encryption flag; when it uses the stored or deflate method; and when it is not encrypted. The parts read must not overlap in the file.
- Raise `UnsafeContentError` on a DTD in any part read, found in the raw bytes before libxml2 sees them, in UTF-8 and UTF-16 parts alike. SpreadsheetML never needs one. Entities are never replaced.
- Enforce `Limits` while reading:
  - `max_bytes` (default 100 MB): bytes read from the source; a seekable source of a larger size is refused before reading.
  - `max_entries` (default 10,000): entries in the ZIP directory, from the end-of-central-directory record before the directory is read; also the relationships of one `.rels` part, and the `Default` and `Override` entries of `[Content_Types].xml`, kept while they are read. A workbook lists at most `max_entries` sheets; a styles part with more than 65,536 cell formats or number formats (Excel allows 64,000) is invalid.
  - `max_part_bytes` (default 512 MB): bytes inflated from one part, counted as they are produced.
  - `max_total_bytes` (default 1 GB): bytes inflated in one pass over a workbook, all parts together (a second pass, such as `merged_ranges`, counts on its own).
  - `max_compression_ratio` (default 1,000): bytes inflated from a part so far, divided by the part's compressed size from the central directory (at least 1), checked as it inflates once the part is over 1 MB.
  - `max_depth` (default 64): XML element nesting in a part.
  - `max_elements` (default 100,000,000): XML elements opened in one part.
  - `max_shared_strings` (default 10,000,000): items in the shared-string table.
  - `max_shared_strings_bytes` (default 256 MB): text held from the shared-string table.
  - `max_rows` (default 1,048,576) and `max_columns` (default 16,384): the largest row number and column, by reference, as Excel's own limits; for delimited text, records and fields.
  - `max_cells` (default 20,000,000): cells stored in one sheet, or fields of delimited text, read in one pass. Gap cells made by `row[]` and `dense` are made only on request and are not counted.
  - `max_cell_bytes` (default 128 KB): text of one cell value, inline string, shared-string item (as it is read, referenced or not), formula, sheet name or CSV field. Excel allows 32,767 characters.
  - `max_seconds` (default none): reading time on a monotonic clock, excluding the caller's block; checked for each CSV record; every 4,096 XML elements, after each XML element that ends at depth 3 or less (a row, a column range, a number format) and when a part ends; and after each number format is read.
  - With `evaluate:` on (section 6.7), for one `each_row`:
    - `max_evaluation_cells` (default 1,000,000): cells held for references, over all rounds (about 0.7 KB each);
    - `max_evaluation_terms` (default 1,000,000): terms of the formulas held, over all rounds: references, numbers, strings, booleans, errors, empty arguments, operators and calls, each shared formula counted for every cell it fills (about 0.3 KB each);
    - `max_evaluation_passes` (default 200): passes over sheets to find references, for one `each_row`;
    - `max_evaluation_depth` (default 64): levels of formulas below the formula being evaluated, which also bounds the rounds of passes;
    - `max_evaluation_steps` (default 10,000,000): values read while evaluating, counting each cell of a range when it is first read whole (all of it, past an error), each row or column of a range walked without a cell in it, and one step each time a kept range is used;
    - `max_evaluated_formulas` (default 100,000): formulas evaluated, dependencies included.

    Reaching one of these does not raise: the formulas not yet evaluated are `:limit`, the others keep their values, and the rows are read as usual.
  - `nil` switches a limit off; `Limits.none` switches all off. Applications set tighter values for their own needs.
- Never include cell content in exception messages; positions, part names and limits only.

## 9. Errors

```
SheetKit::Error                base; source, part, line, column, row, reference
├── InvalidFileError           damaged ZIP, missing workbook part, malformed XML or CSV, bad encoding,
│                              duplicate cells, rows out of order
├── TruncatedFileError         a ZIP without its end-of-central-directory record, or a part that ends early
├── UnsupportedFormatError     a recognised format this gem does not read; `reason`
├── UnsafeContentError         a DTD, an encrypted ZIP entry, an unsupported compression method,
│                              a local header that disagrees with its directory entry, overlapping parts
├── LimitExceededError         `limit` names the bound crossed
└── SheetNotFoundError         no sheet with that index or name
```

- `source` is the source label; `part` the workbook part (`xl/worksheets/sheet1.xml`); `line` and `column` the 1-based position in that part's XML, as in tcxkit and gpxkit; `row` the sheet row or CSV record; `reference` the cell (`E7`). Each is nil when unknown.
- `UnsupportedFormatError#reason` is one of `:xls`, `:xlsb`, `:ods`, `:numbers`, `:encrypted` and `:not_a_spreadsheet`.
- "Encrypted" means two things. A password-protected workbook is an OLE file around an encrypted package: a whole format SheetKit does not read (`UnsupportedFormatError`, `:encrypted`). An encrypted entry inside a ZIP is something no spreadsheet application writes: it is refused as unsafe (`UnsafeContentError`).
- Errors of the libraries SheetKit uses never escape: `Zip::Error`, `Zlib::Error`, `Nokogiri::XML::SyntaxError`, `CSV::MalformedCSVError`, `EncodingError` and their subclasses become `InvalidFileError` (or `TruncatedFileError` where the input ended early). Only `ArgumentError` is raised for bad arguments.

Names match fitkit, tcxkit and gpxkit where the meaning matches.

## 10. Testing

- Minitest, no other development dependencies beyond rake.
- Fixtures are synthetic and built in code (`test/support`): ZIP files are written byte by byte, so a test controls what the directory claims, and each test shows the XML it reads. Never commit real spreadsheets; they hold names, dates and health data. Any checked-in binary fixture is documented in `test/fixtures/README.md`.
- Cover each cell type; every built-in format id; representative custom formats, including each token rule of section 6.5; both date systems, both epochs of the 1900 system, the 29 February 1900 serials, and serials at and past each end of the valid range; dates with fractions, non-elapsed times of a day or more, rounding to the next day, and negative serials; shared strings with rich text, phonetic runs and `_xHHHH_` escapes; shared, array and data-table formulas, formulas without saved results and empty saved strings; `t="d"` values with and without zones; hidden rows, columns and sheets; merged ranges; strict-namespace workbooks; sparse rows, gaps, cells out of order, duplicate cells, rows out of order and missing `r` attributes.
- CSV and TSV: each encoding and byte-order mark, the first non-ASCII byte far into the file, characters split across reads, each delimiter and the ties of section 6.6, quoted delimiters and line ends, quotes in unquoted fields, unclosed quotes, blank lines and empty fields, and each limit.
- Hostile inputs: ZIP bombs (high ratio, false directory sizes, many entries, many large parts), duplicate names in any case, local headers that disagree, overlapping parts, encrypted entries, unknown compression methods, entry names with `..`, relationship targets that leave the package, DTDs and entity expansion in UTF-8 and UTF-16 parts, deep nesting, external relationships, a workbook whose relationships point at a VBA project, huge rows and columns by reference, huge cells and shared strings, truncated files, and FIT, PDF or image files passed by mistake.
- Every error raised by rubyzip, Zlib, Nokogiri, csv or Ruby's encodings on a bad file arrives as a `SheetKit::Error`.
- Assert values, kinds, canonical text and error classes, not merely that reading succeeds.
- Each bug fix gets a regression test.
- Fuzzing: a seeded mutator flips, cuts, repeats and inserts bytes in synthetic workbooks and delimited text, and replaces attribute values and text in well-formed parts. Every case must read or raise a `SheetKit::Error` within the time limit; 300 cases run with the suite, `rake fuzz` runs more, and a failure names its seed.
- Formula evaluation (section 6.7): each rule, operator and function, its errors and edge cases (empty values, booleans, numeric text, `ROUND` halves, `IF` branches not taken, the precedence of `-` and `^`), each reason for not evaluating, shared formulas moved off the sheet, forward and cross-sheet references, whole columns and rows, a narrowed allow-list, and hostile cases: long dependency chains, circular references of one and many cells, wide ranges read by many formulas, external references and DDE links, and each evaluation limit. Without `evaluate:`, nothing changes.
- `rake bench` times a synthetic 100,000-row sheet as `.xlsx` and CSV, next to a bare Nokogiri SAX pass. The README examples are run as tests.

## 11. Compatibility and packaging

- Ruby 3.1+, CI on 3.1, 3.2, 3.3, 3.4 and 4.0, with read-only permissions, no persisted credentials and actions pinned to commits.
- Runtime dependencies: `nokogiri ~> 1.18` (1.19 needs Ruby 3.2; Bundler picks it there), `rubyzip ~> 3.0` and `csv >= 3.2.3, < 4` (a bundled gem since Ruby 3.4; 3.2.3 added `max_field_size`).
- Semantic versioning. Publish to RubyGems only after the maintainer approves a release.

## 12. Milestones

- **M0 — Foundation** (this PR): specification, gem skeleton, CI.
- **M1 — Safe sources and delimited text:** format detection and refusals, `Limits`, errors, the package layer's ZIP checks, CSV and TSV with encodings and delimiters.
- **M2 — Workbooks:** sheets, shared strings, styles, rows and cells with their types, formulas and saved results, both date systems, hidden rows, columns and sheets, merged ranges.
- **M3 — Number formats:** the built-in table checked against ECMA-376, the tokeniser, date and time detection, `WallTime`, percentages and `to_s`.
- **M4 — Hardening and release:** quirks of real exporters (Excel, LibreOffice, Google Sheets, Numbers, and libraries such as openpyxl), reproduced synthetically; fuzz tests; a benchmark on a 100,000-row sheet; README examples verified; first release on approval.
- **M5 — Formula evaluation (0.3.0):** the opt-in evaluator of section 6.7 with its limits: the formula parser, the allow-list, index passes for references, shared formulas, results and reasons; fuzz cases for formulas; released as 0.3.0 on approval.

## 13. Decisions (approved 2026-12-07)

1. **CSV in the gem.** Decided: yes, so an application reads every spreadsheet through one interface, with the same limits, errors and cell API.
2. **Delimiter and encoding detection.** Decided as in section 6.6: detection by default, overridable, with comma and Windows-1252 as the fallbacks.
3. **Date-times without a time zone.** Decided: `SheetKit::WallTime` (date and seconds of the day), never a `Time`, so the gem never guesses a zone.
4. **Canonical text instead of Excel's display.** Decided as in section 6.5: unambiguous and lossless, rather than locale-dependent and rounded.
5. **Formula evaluation.** Decided: not in 0.1. A later opt-in evaluator may compute a formula without a saved result from an allow-list of functions over cells in the same workbook, never following external references, with limits; its results would be marked as computed by SheetKit, never as stored. Amended 2026-12-08 (#8): specified in section 6.7 for 0.3.0 (M5). References are found by extra passes that hold only the cells referenced, within limits, so rows stay streamed. The allow-list is fixed in the gem; a caller may narrow it, never widen it. Whole-column and whole-row references are evaluated over the cells the sheet stores. A computed error is a result. Reaching an evaluation limit leaves the formulas unevaluated rather than raising.
6. **Shared formulas.** Decided: report the shared index, the master cell and the master's text; translating references is left to the caller, or to the evaluator of decision 5.
7. **OpenDocument (`.ods`).** Decided: refused in 0.1, possibly added later in the same API.
