# SheetKit — Project Specification

**Status:** Approved by the maintainer on 2026-12-07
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

The library must not create, modify, rewrite, repair, calculate or recalculate spreadsheets.

## 2. Goals

- Read CSV and TSV, and Office Open XML workbooks (`.xlsx`, `.xlsm`, and their templates `.xltx`, `.xltm`).
- Stream: memory use must not grow with the number of rows unless the caller keeps them. (A workbook's shared-string table is held in memory, within a limit.)
- Treat every file as untrusted input: no network access, no files written, no macros or external content read, no DTD entities, and enforced limits on size, compression ratio, rows, columns, text and time.
- Keep the value exactly as stored next to every typed value.
- Never compute, estimate or fill in a value the file does not hold. A formula's saved result is used as stored; a formula without one has no value.
- Never lose precision through formatting: a time stored to the second keeps its seconds, whatever the number format shows.
- Raise useful, explicit exceptions that say which part of the file and which row or cell.
- Few runtime dependencies: Nokogiri (SAX), rubyzip and csv.

## 3. Non-goals

- Writing or editing spreadsheets.
- Evaluating formulas. A later milestone may add an opt-in, allow-listed evaluator (decision 5, section 13); it is not part of 0.1.
- Reproducing Excel's display exactly, including locale-dependent formats (section 6.5).
- Legacy `.xls` (BIFF), binary `.xlsb`, OpenDocument `.ods`, Apple Numbers. They are recognised and refused with a reason (section 7).
- Password-protected (encrypted) workbooks: recognised and refused.
- Charts, pivot tables, images, comments and notes, data validation, conditional formatting, styles other than number formats, hyperlinks, defined names.
- Guessing the meaning of CSV text: dates, decimal commas and units in a CSV stay text.

## 4. Reference material

- ECMA-376 Office Open XML File Formats, Part 1 (SpreadsheetML) and Part 2 (Open Packaging Conventions), 5th edition, free from Ecma International. Equivalent to ISO/IEC 29500. Both its transitional and strict namespaces are read.
- RFC 4180 for CSV, with the deviations real exporters make (section 6.6).
- The ZIP application note (APPNOTE.TXT) for the container.

Every element, attribute and built-in number format this gem relies on must be checked against ECMA-376, not taken from memory or inferred from sample files. Do not copy the standard's schemas into this repository.

## 5. Architecture

Four layers, each usable on its own.

### 5.1 Source and format detection

- Reads the first bytes of the source to decide its format: a ZIP container, an OLE compound file (legacy `.xls`, or an encrypted workbook), or text.
- The file name is never trusted; `format:` may be passed to skip detection (section 6.1).

### 5.2 Package layer (workbooks)

- Opens the ZIP container from its central directory. Entry names are never used as file-system paths; nothing is extracted to disk.
- Reads only the parts it needs, found through the package relationships: `[Content_Types].xml`, `_rels/.rels`, the workbook part and its relationships, the shared-string table, the styles part and the requested worksheet (section 8).
- Inflates each part as a stream, counting the bytes actually produced, whatever the directory claims.

### 5.3 SpreadsheetML layer

- Nokogiri SAX over each part.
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
```

- `Reader.new(source, format: nil, close_io: false, source_label: nil, limits: Limits::DEFAULT, csv: {})`. `source` is a path, a `Pathname` or an IO-like object that responds to `read`. `format:` is `:xlsx`, `:xlsm`, `:csv` or `:tsv`, or `nil` to detect it. `csv:` holds the delimited-text options of section 6.6.
- `sheets` lists the worksheets in workbook order, hidden ones included (`state` is `:visible`, `:hidden` or `:very_hidden`). Chart sheets, dialog sheets and macro sheets are not listed. A CSV or TSV source has one sheet, named by `source_label` or `nil`.
- `each_row(sheet = 0)` takes a `Sheet`, its index or its name, streams that sheet's rows, and returns an Enumerator without a block. An unknown sheet raises `SheetNotFoundError`.
- Rows are yielded in file order. Rows the file leaves out are not yielded: `row.number` shows the gap. A row the file writes without any cell is yielded with no cells.
- Every source can be read again. A seekable IO is read from its position at construction on every pass. A non-seekable IO is copied to a `Tempfile` on first use (counted against `max_bytes`), because a ZIP is read from its central directory at the end and `format`, `sheets` and `each_row` each read the source; `Reader#close` removes the copy. (Amended in M1: the draft let delimited text from a non-seekable IO be read once.)
- Caller-owned IO is closed only with `close_io: true`, by `Reader#close`, or as soon as a non-seekable IO has been copied.
- Time spent in the caller's block does not count towards `max_seconds`.

### 6.2 Sheets

```ruby
sheet = reader.sheets.first
sheet.name             # "Log"
sheet.index            # 0, position in the workbook
sheet.state            # :visible, :hidden or :very_hidden
sheet.hidden?          # state != :visible
sheet.merged_ranges    # ["A2:A6", ...], read on first use (a second pass over the sheet)
sheet.hidden_columns   # [3, 4], 0-based
```

### 6.3 Rows

```ruby
row.number             # 7
row.hidden?            # true when the file hides the row
row.cells              # Array of Cell, from column A to the row's last stored cell; gaps are empty cells
row[0]                 # first cell
row["C"]               # cell in column C
row.values             # cells' typed values
row.empty?             # no cell holds a value or a formula
```

### 6.4 Cells

```ruby
cell.reference         # "E7"
cell.row               # 7
cell.column            # 4, 0-based
cell.kind              # :string, :number, :boolean, :date, :time, :date_time, :error or :empty
cell.value             # typed value, nil when there is none
cell.raw_value         # "0.00106481481481481", the text the file stores; nil when there is none
cell.number_format     # "m:ss", the format code, or nil
cell.formula           # "SUM(B2:B6)" when the cell holds a formula, else nil
cell.formula?          # true when the cell holds a formula (including shared and array formulas)
cell.cached?           # true when the file holds a value for the cell
cell.missing_result?   # formula? && !cached?
cell.elapsed?          # for :time, true for an elapsed format ([h], [m], [s]) or a time of a day or more
cell.to_s              # canonical text (section 6.5)
```

Typing:

- **Strings** (`t="s"`, `t="inlineStr"`, `t="str"`): `String` in UTF-8, as stored; whitespace is kept.
- **Numbers**: `Integer` when the stored text is an integer, else `Float`. Callers that need exact decimals use `BigDecimal(cell.raw_value)`.
- **Booleans** (`t="b"`): `true` or `false`.
- **Errors** (`t="e"`): `kind` `:error`, `value` the error text (`"#DIV/0!"`).
- **Dates and times**: a number whose number format is a date or time format (section 6.5), or an ISO 8601 value (`t="d"`):
  - `:date`: a `Date`, when the format shows a date and no time.
  - `:time`: a `Rational` number of seconds, when the format shows a time and no date. It is the time of day or an elapsed time (`[h]:mm`, `m:ss` for a lap); the format says which, and `cell.elapsed?` is true for elapsed formats (`[h]`, `[m]`, `[s]`) and for times of a day or more.
  - `:date_time`: a `SheetKit::WallTime` (a `Date` and the seconds of the day as a `Rational`), when the format shows both. A spreadsheet stores no time zone, so no `Time` is made (decision 3, section 13).
  - Seconds are the stored serial multiplied by 86,400, rounded to the millisecond to remove binary floating-point noise (0.0010648148148148 is 92 s, not 91.99999999999987 s). Nothing coarser is ever rounded away.
  - The 1900 and 1904 date systems are both read. In the 1900 system, serial 60 is the non-existent 29 February 1900; such a cell has `kind` `:number` and `value` 60, never a guessed date.
- **Formulas**: `formula` is the formula text the cell stores, without the leading `=`. A cell in a shared formula range that does not store the text has `formula?` true and `formula` nil, with `cell.shared_formula_index`; translating the shared formula is left to the caller (decision 6, section 13). A formula's typed value is its saved result; without one, `value` and `raw_value` are nil and `kind` is `:empty`.
- **Empty**: a cell the file lists without a value or formula, and a gap between stored cells.

### 6.5 Number formats and canonical text

The number format decides only whether a number is a date, a time or both, and how `to_s` shows it. It never changes `value`.

- The built-in formats are taken from ECMA-376 Part 1, 18.8.30. Formats 14 to 22 and 45 to 47 are dates or times. Ids that ECMA-376 leaves to the application or locale are read as plain numbers unless the styles part defines them with a format code; such a cell keeps its number and is never guessed to be a date.
- A custom format is read from its first section, ignoring quoted text, escaped characters and bracketed colours, conditions and locales, but not the elapsed codes `[h]`, `[m]` and `[s]`. It is a date format if it has `y` or `d`, or an `m` that is not a minute; a time format if it has `h`, `s`, an elapsed code, or `AM/PM`. An `m` directly after `h` or before `s` is a minute.
- `to_s` is canonical, never locale-dependent, and never shows less than the file stores:
  - Strings as stored. Booleans `TRUE` and `FALSE`. Errors as stored.
  - Numbers in the shortest form that reads back as the same value (`57.5`, `100`, `0.1`), never in exponent form for values written with fewer than 16 digits, and without thousands separators. A percent format shows the value times 100 with `%` (`85%`), the one format whose symbol changes the meaning.
  - Dates `2026-11-16`. Date-times `2026-11-16T07:30:00`.
  - Times `h:mm:ss`, `m:ss` when the format shows no hours and the value is under an hour, and fractions of a second when the format or the value has them: `1:32`, `1:31:40`, `0:45.3`. Elapsed times keep every hour (`26:15:00`).
  - Empty cells, and formulas without a saved result, are `""`.

### 6.6 CSV and TSV

- **Encoding**: a UTF-8 byte-order mark means UTF-8; a UTF-16 mark means UTF-16 LE or BE (spreadsheet apps write "Unicode text" this way). Without a mark, the first character that is not ASCII decides: a valid UTF-8 sequence means UTF-8, anything else Windows-1252, so the whole file need not be read first. A later byte that is not valid in the chosen encoding raises `InvalidFileError` with its line. `csv: { encoding: "ISO-8859-1" }` overrides this. Text is returned in UTF-8; bytes that are not valid in the chosen encoding raise `InvalidFileError`.
- **Delimiter**: `:tsv` uses tabs. For `:csv`, or detected text, the delimiter is the one of comma, semicolon, tab and vertical bar that splits the first 20 non-empty lines (outside quotes) into the most consistent number of fields (the largest share of lines with the most common count, which must be at least two), and comma when none does. A tie goes to semicolon, then tab, comma and bar: a text that splits as consistently on semicolons is rarely a comma file with a semicolon in every line, while a semicolon file with decimal commas often splits on commas too. Spreadsheet apps in many European locales write semicolons. `csv: { col_sep: ";" }` overrides it (decision 2, section 13).
- **Quotes** follow RFC 4180; a quote inside an unquoted field is kept as text, as many exporters write it. Line ends may be CRLF, LF or CR.
- **Values**: every cell is a `:string`, or `:empty` when the field is empty. Nothing is converted.

## 7. Recognised formats and refusals

| Input | Result |
|---|---|
| ZIP with a SpreadsheetML workbook (`.xlsx`, `.xltx`) | `:xlsx` |
| The same, macro-enabled (`.xlsm`, `.xltm`) | `:xlsm`; the macros are never read |
| ZIP with a binary workbook (`.xlsb`) | `UnsupportedFormatError`, `reason: :xlsb` |
| ZIP with an OpenDocument spreadsheet | `UnsupportedFormatError`, `reason: :ods` |
| Any other ZIP | `UnsupportedFormatError`, `reason: :not_a_spreadsheet` |
| OLE compound file holding an encrypted OOXML package | `UnsupportedFormatError`, `reason: :encrypted` |
| Other OLE compound files (`.xls`) | `UnsupportedFormatError`, `reason: :xls` |
| Text | `:csv` (or `:tsv` when passed) |
| Anything else (binary, or NUL bytes in the first 8 KB) | `UnsupportedFormatError`, `reason: :not_a_spreadsheet` |

Workbooks: strict (raise) on a damaged ZIP, a missing workbook part, XML that is not well-formed in a part that is read, an unsafe construct (section 8) or a crossed limit. Lenient (keep reading) on unknown elements and attributes, a missing shared-string or styles part (cells that refer to them raise `InvalidFileError` only if they are read), cells out of column order, and a missing `r` attribute on rows or cells (positions continue from the previous one).

## 8. Security

Files come from users and third parties. The reader must:

- Never access the network, never write files except the `Tempfile` of section 6.1 (removed after reading), and never use a ZIP entry name as a path.
- Read only the parts listed in section 5.2. Never open VBA projects (`vbaProject.bin`), macro sheets, external links, data connections, query tables, custom XML, embedded objects, ActiveX controls or printer settings, and never follow a relationship whose target is external (`TargetMode="External"`) or outside the package.
- Accept only the stored and deflate compression methods, and refuse encrypted entries.
- Raise `UnsafeContentError` on a DTD in any part read. SpreadsheetML never needs one.
- Enforce `Limits` while reading:
  - `max_bytes` (default 100 MB): bytes read from the source.
  - `max_part_bytes` (default 512 MB): bytes inflated from one part, counted as they are produced.
  - `max_compression_ratio` (default 1,000): inflated bytes per compressed byte of a part, checked as it inflates.
  - `max_entries` (default 10,000): entries in the ZIP directory.
  - `max_shared_strings_bytes` (default 256 MB): text held from the shared-string table.
  - `max_rows` (default 1,048,576) and `max_columns` (default 16,384): the largest row number and column, by reference, as Excel's own limits.
  - `max_cells` (default 20,000,000): cells read from one sheet.
  - `max_cell_bytes` (default 128 KB): text of one cell or CSV field (Excel allows 32,767 characters).
  - `max_seconds` (default none): reading time on a monotonic clock, excluding the caller's block.
  - `nil` switches a limit off; `Limits.none` switches all off. Applications set tighter values for their own needs.
- Never include cell content in exception messages; positions, part names and limits only.

## 9. Errors

```
SheetKit::Error                base; source, part, row, column
├── InvalidFileError           damaged ZIP, missing workbook part, malformed XML or CSV, bad encoding
├── UnsupportedFormatError     a recognised format this gem does not read; `reason`
├── UnsafeContentError         a DTD, an encrypted entry, an unsupported compression method
├── LimitExceededError         `limit` names the bound crossed
└── SheetNotFoundError         no sheet with that index or name
```

Names match fitkit, tcxkit and gpxkit where the meaning matches.

## 10. Testing

- Minitest, no other development dependencies beyond rake.
- Fixtures are synthetic and built in code (`test/support`): workbooks are written part by part with rubyzip, so each test shows the XML it reads. Never commit real spreadsheets; they hold names, dates and health data. Any checked-in binary fixture is documented in `test/fixtures/README.md`.
- Cover each cell type, every built-in date and time format and representative custom ones, both date systems, the 29 February 1900 serial, shared strings with rich text and phonetic runs, shared and array formulas, formulas without saved results, hidden rows, columns and sheets, merged ranges, strict-namespace workbooks, and sheets with gaps and missing `r` attributes.
- CSV and TSV: each encoding and byte-order mark, each delimiter, quoted delimiters and line ends, unbalanced quotes, and the Windows-1252 fallback.
- Hostile inputs: ZIP bombs (high ratio, false directory sizes, many entries), encrypted entries, unknown compression methods, entry names with `..`, DTDs and entity expansion, external relationships, a workbook whose relationships point at a VBA project, huge rows and columns by reference, huge cells, truncated files, and FIT or image files passed by mistake.
- Assert values, kinds, canonical text and error classes, not merely that reading succeeds.
- Each bug fix gets a regression test.

## 11. Compatibility and packaging

- Ruby 3.1+, CI on 3.1, 3.2, 3.3, 3.4 and 4.0.
- Runtime dependencies: `nokogiri ~> 1.16`, `rubyzip ~> 3.0` and `csv >= 3.2.3, < 4` (a bundled gem since Ruby 3.4; 3.2.3 added `max_field_size`).
- Semantic versioning. Publish to RubyGems only after the maintainer approves a release.

## 12. Milestones

- **M0 — Foundation** (this PR): specification, gem skeleton, CI.
- **M1 — Safe sources and delimited text:** format detection and refusals, `Limits`, errors, the package layer's ZIP checks, CSV and TSV with encodings and delimiters.
- **M2 — Workbooks:** sheets, shared strings, styles, rows and cells with their types, formulas and saved results, both date systems, hidden rows, columns and sheets, merged ranges.
- **M3 — Number formats:** date and time detection, `to_s`, elapsed times.
- **M4 — Hardening and release:** quirks of real exporters (Excel, LibreOffice, Google Sheets, Numbers, and libraries such as openpyxl), reproduced synthetically; fuzz tests; a benchmark on a 100,000-row sheet; README examples verified; first release on approval.

## 13. Decisions (approved 2026-12-07)

1. **CSV in the gem.** Decided: yes, so an application reads every spreadsheet through one interface, with the same limits, errors and cell API.
2. **Delimiter and encoding detection.** Decided as in section 6.6: detection by default, overridable, with comma and Windows-1252 as the fallbacks.
3. **Date-times without a time zone.** Decided: `SheetKit::WallTime` (date and seconds of the day), never a `Time`, so the gem never guesses a zone.
4. **Canonical text instead of Excel's display.** Decided as in section 6.5: unambiguous and lossless, rather than locale-dependent and rounded.
5. **Formula evaluation.** Decided: not in 0.1. A later opt-in evaluator may compute a formula without a saved result from an allow-list of functions over cells in the same workbook, never following external references, with limits; its results would be marked as computed by SheetKit, never as stored.
6. **Shared formulas.** Decided: report the shared index and the master cell's text only; translating references is left to the caller, or to the evaluator of decision 5.
7. **OpenDocument (`.ods`).** Decided: refused in 0.1, possibly added later in the same API.
