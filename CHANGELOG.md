# Changelog

## Unreleased

- M1: `Reader` with `format`, `sheets`, `each_row` and `close`; `Limits`; errors. CSV and TSV are read with encoding and delimiter detection. Workbooks are recognised through their package relationships and content types, with the ZIP checks of section 8; `.xls`, `.xlsb`, `.ods`, encrypted workbooks and other files are refused with a reason. Sheets and rows of workbooks arrive in M2.
- M0: specification, gem skeleton and CI.
