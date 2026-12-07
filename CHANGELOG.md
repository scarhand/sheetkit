# Changelog

## Unreleased

- M1: `Reader` with `format`, `sheets`, `each_row` and `close`; `Limits`; errors; sparse rows (`width`, `dense`, `row[]`). CSV and TSV are read with encoding and delimiter detection. Workbooks are recognised through their package relationships and content types, with the ZIP checks of section 8 (end record, entry count, duplicate names, local headers, overlapping parts, OPC targets, inflation and XML limits); `.xls`, `.xlsb`, `.ods`, Numbers, encrypted workbooks, add-ins and other files are refused with a reason. `format:` never makes SheetKit read a file as something it is not. Sheets and rows of workbooks arrive in M2.
- M0: specification, gem skeleton and CI.
