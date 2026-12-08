# frozen_string_literal: true

require_relative "test_helper"

# What real exporters write, rebuilt in code (SPECIFICATION.md, section 12,
# M4). Each test names the quirk; the writers named are where it is seen.
class QuirksTest < Minitest::Test
  MAIN = WorkbookBuilder::MAIN
  RELS = WorkbookBuilder::RELATIONSHIPS

  # Excel: markup compatibility, extension namespaces, spans, empty rows.
  def test_excel_markup_compatibility_and_extensions
    workbook = <<~XML
      <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
      <workbook xmlns="#{MAIN}" xmlns:r="#{RELS}" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"
                xmlns:x15="http://schemas.microsoft.com/office/spreadsheetml/2010/11/main" mc:Ignorable="x15 xr xr6 xr10 xr2"
                xmlns:xr="http://schemas.microsoft.com/office/spreadsheetml/2014/revision">
        <fileVersion appName="xl" lastEdited="7" lowestEdited="7" rupBuild="27425"/>
        <workbookPr defaultThemeVersion="202300"/>
        <mc:AlternateContent xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006">
          <mc:Choice Requires="x15"><x15ac:absPath xmlns:x15ac="http://schemas.microsoft.com/office/spreadsheetml/2010/11/ac" url="C:\\Users\\"/></mc:Choice>
        </mc:AlternateContent>
        <xr:revisionPtr revIDLastSave="0" documentId="8_{00000000-0000-0000-0000-000000000000}" xr6:coauthVersionLast="47" xmlns:xr6="http://schemas.microsoft.com/office/spreadsheetml/2016/revision6"/>
        <bookViews><workbookView xWindow="0" yWindow="0" windowWidth="28800" windowHeight="12300"/></bookViews>
        <sheets><sheet name="Log" sheetId="1" r:id="rId1"/></sheets>
        <calcPr calcId="191029"/>
        <extLst><ext uri="{140A7094-0E35-4892-8432-C4D2E57EDEB5}" xmlns:x15="http://schemas.microsoft.com/office/spreadsheetml/2010/11/main"><x15:workbookPr chartTrackingRefBase="1"/></ext></extLst>
      </workbook>
    XML
    sheet = {
      before: %(<dimension ref="A1:B3"/><sheetViews><sheetView tabSelected="1" workbookViewId="0"/></sheetViews><sheetFormatPr defaultRowHeight="15" x14ac:dyDescent="0.25" xmlns:x14ac="http://schemas.microsoft.com/office/spreadsheetml/2009/9/ac"/>),
      data: %(<row r="1" spans="1:2" x14ac:dyDescent="0.25" xmlns:x14ac="http://schemas.microsoft.com/office/spreadsheetml/2009/9/ac"><c r="A1" t="s"><v>0</v></c><c r="B1" s="1"><v>46342</v></c></row>) +
            %(<row r="2" spans="1:2" ht="20" customHeight="1"/>) +
            %(<row r="3" spans="1:2"><c r="A3" t="s"><v>1</v></c><c r="B3" s="2"><v>1.0648148148148149E-3</v></c></row>),
      after: %(<pageMargins left="0.7" right="0.7" top="0.75" bottom="0.75" header="0.3" footer="0.3"/>)
    }
    styles = <<~XML
      <styleSheet xmlns="#{MAIN}" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" mc:Ignorable="x14ac x16r2">
        <numFmts count="1"><numFmt numFmtId="164" formatCode="m:ss"/></numFmts>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0"/></cellStyleXfs>
        <cellXfs count="3"><xf numFmtId="0" fontId="0" xfId="0"/><xf numFmtId="14" fontId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="164" fontId="0" xfId="0" applyNumberFormat="1"/></cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        <dxfs count="1"><dxf><numFmt numFmtId="164" formatCode="0.00"/></dxf></dxfs>
        <extLst><ext uri="{EB79DEF2-80B8-43e5-95BD-54CBDDF9020C}" xmlns:x14="http://schemas.microsoft.com/office/spreadsheetml/2009/9/main"><x14:slicerStyles defaultSlicerStyle="SlicerStyleLight1"/></ext></extLst>
      </styleSheet>
    XML
    file = WorkbookBuilder.build({ "Log" => sheet }, shared: ["Date", "Split"], styles: styles,
                                                     extra_parts: { "xl/workbook.xml" => workbook })
    rows = SheetKit::Reader.new(io(file)).each_row.to_a

    assert_equal [1, 2, 3], rows.map(&:number)
    assert_equal [["Date", "2026-11-16"], [], ["Split", "1:32"]], rows.map { |row| row.cells.map(&:to_s) }
    assert_equal %i[string time], rows[2].cells.map(&:kind)
  end

  # A differential format (conditional formatting) reuses a number format
  # id; only numFmts defines the cell formats' codes.
  def test_a_differential_format_does_not_replace_a_number_format
    styles = %(<styleSheet xmlns="#{MAIN}"><numFmts><numFmt numFmtId="164" formatCode="yyyy-mm-dd"/></numFmts>) +
             %(<cellXfs><xf numFmtId="0"/><xf numFmtId="164"/></cellXfs>) +
             %(<dxfs><dxf><numFmt numFmtId="164" formatCode="0.00"/></dxf></dxfs></styleSheet>)
    file = WorkbookBuilder.build({ "Log" => %(<row r="1"><c r="A1" s="1"><v>46342</v></c></row>) }, styles: styles)
    cell = SheetKit::Reader.new(io(file)).each_row.first.cells.first

    assert_equal [:date, "yyyy-mm-dd"], [cell.kind, cell.number_format]
  end

  # The .NET Open XML SDK writes every SpreadsheetML element with a prefix.
  def test_prefixed_spreadsheetml_elements
    parts = WorkbookParts.parts.merge(
      "xl/workbook.xml" => %(<x:workbook xmlns:x="#{MAIN}" xmlns:r="#{RELS}"><x:sheets><x:sheet name="Log" sheetId="1" r:id="rId1"/></x:sheets></x:workbook>),
      "xl/_rels/workbook.xml.rels" => %(<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="#{RELS}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="#{RELS}/sharedStrings" Target="sharedStrings.xml"/></Relationships>),
      "xl/sharedStrings.xml" => %(<x:sst xmlns:x="#{MAIN}"><x:si><x:t>Run</x:t></x:si></x:sst>),
      "xl/worksheets/sheet1.xml" => %(<x:worksheet xmlns:x="#{MAIN}"><x:sheetData><x:row r="1"><x:c r="A1" t="s"><x:v>0</x:v></x:c><x:c r="B1"><x:v>5</x:v></x:c></x:row></x:sheetData></x:worksheet>)
    )

    assert_equal [["Run", "5"]], rows_of(io(WorkbookParts.zip(parts)))
  end

  # openpyxl: absolute relationship targets, inline strings, explicit
  # t="n", a styles part without numFmts, ISO dates (iso_dates=True).
  def test_openpyxl_style_workbook
    styles = %(<styleSheet xmlns="#{MAIN}"><cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" pivotButton="0" quotePrefix="0" xfId="0"/>) +
             %(<xf numFmtId="14" fontId="0" fillId="0" borderId="0" applyNumberFormat="1" pivotButton="0" quotePrefix="0" xfId="0"/>) +
             %(<xf numFmtId="22" fontId="0" fillId="0" borderId="0" applyNumberFormat="1" pivotButton="0" quotePrefix="0" xfId="0"/></cellXfs></styleSheet>)
    data = %(<row r="1"><c r="A1" t="inlineStr"><is><t>Squat</t></is></c><c r="B1" t="n"><v>100</v></c><c r="C1" s="1" t="n"><v>46342</v></c>) +
           %(<c r="D1" s="2" t="n"><v>46342.3125</v></c><c r="E1" t="d"><v>2026-11-16T07:30:00</v></c></row>)
    rels = %(<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="#{RELS}/worksheet" Target="/xl/worksheets/sheet1.xml"/>) +
           %(<Relationship Id="rId2" Type="#{RELS}/styles" Target="/xl/styles.xml"/></Relationships>)
    file = WorkbookBuilder.build({ "Log" => data }, extra_parts: { "xl/_rels/workbook.xml.rels" => rels, "xl/styles.xml" => styles,
                                                                   "docProps/app.xml" => "<Properties/>" })

    assert_equal [["Squat", "100", "2026-11-16", "2026-11-16T07:30:00", "2026-11-16T07:30:00"]], rows_of(io(file))
  end

  # LibreOffice: formula results as t="str", flags on <f>, booleans and
  # errors, explicit t="n".
  def test_libreoffice_style_cells
    data = %(<row r="1" customFormat="false" ht="12.8" hidden="false" customHeight="false" outlineLevel="0" collapsed="false">) +
           %(<c r="A1" s="0" t="n"><v>2</v></c><c r="B1" s="0" t="str"><f aca="false">A1&amp;"x"</f><v>2x</v></c>) +
           %(<c r="C1" s="0" t="b"><f aca="false">A1&gt;1</f><v>1</v></c><c r="D1" s="0" t="e"><f aca="false">1/0</f><v>#DIV/0!</v></c></row>)
    cells = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row.first.cells

    assert_equal %w[2 2x TRUE #DIV/0!], cells.map(&:to_s)
    assert_equal [nil, 'A1&"x"', "A1>1", "1/0"], cells.map(&:formula)
    refute_predicate cells.first, :formula?
  end

  # xlsxwriter and others save a formula with a 0 result until a
  # spreadsheet application recalculates it.
  def test_a_formula_saved_with_a_zero_result
    data = %(<row r="1"><c r="A1"><v>1</v></c><c r="B1"><f>SUM(A1:A1)</f><v>0</v></c></row>)
    cell = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row.first.cells.last

    assert_equal ["SUM(A1:A1)", 0, true], [cell.formula, cell.value, cell.cached?]
  end

  # Streaming writers put sizes and CRC in a data descriptor after the data.
  def test_zip_entries_with_data_descriptors
    sheet = %(<worksheet xmlns="#{MAIN}"><sheetData><row r="1"><c r="A1"><v>7</v></c></row></sheetData></worksheet>)
    parts = WorkbookParts.parts.merge(
      "xl/_rels/workbook.xml.rels" => %(<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="#{RELS}/worksheet" Target="worksheets/sheet1.xml"/></Relationships>),
      "xl/worksheets/sheet1.xml" => sheet
    )
    entries = parts.map { |name, data| ZipBuilder::Entry.new(name: name, data: data, descriptor: true) }

    assert_equal [["7"]], rows_of(io(ZipBuilder.build(entries)))
  end

  # Pretty-printed parts: whitespace between elements is not text.
  def test_pretty_printed_parts
    data = <<~XML
      <row r="1">
        <c r="A1" t="inlineStr">
          <is>
            <t xml:space="preserve"> Back squat </t>
          </is>
        </c>
        <c r="B1">
          <v>100</v>
        </c>
      </row>
    XML
    cells = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row.first.cells

    assert_equal [" Back squat ", "100"], cells.map(&:to_s)
  end

  # Google Sheets and Numbers: durations under [h]:mm:ss, dates under
  # locale-free custom codes, shared strings that keep their spaces.
  def test_durations_and_dates_from_web_and_mac_apps
    styles = WorkbookBuilder.styles([0, 164, 165, 166], 164 => "[h]:mm:ss", 165 => "d/m/yyyy", 166 => "m/d/yyyy h:mm:ss")
    data = %(<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" s="1"><v>0.0219907407407407</v></c>) +
           %(<c r="C1" s="2"><v>46342</v></c><c r="D1" s="3"><v>46342.75</v></c></row>)
    file = WorkbookBuilder.build({ "Log" => data }, shared: [%(<si><t xml:space="preserve">5 km </t></si>)], styles: styles)
    cells = SheetKit::Reader.new(io(file)).each_row.first.cells

    assert_equal ["5 km ", "0:31:40", "2026-11-16", "2026-11-16T18:00:00"], cells.map(&:to_s)
    assert_predicate cells[1], :elapsed?
  end

  # Google Sheets: a typed time has no day; a date-time shown as a time gets
  # an upper-case H; a whole date keeps ".0"; text it did not read as a time
  # stays a string under a time format.
  def test_times_from_google_sheets
    styles = WorkbookBuilder.styles([0, 164, 165, 166, 167],
                                    164 => "H:mm:ss", 165 => "yyyy-mm-dd", 166 => "[m]:ss.000", 167 => "h:mm:ss")
    data = %(<row r="1"><c r="A1" s="4"><v>0.0029861111111111113</v></c><c r="B1" s="1"><v>46364.3125</v></c>) +
           %(<c r="C1" s="2"><v>46364.0</v></c><c r="D1" s="3" t="s"><v>0</v></c></row>)
    cells = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }, shared: ["0:04:18.5"], styles: styles)))
                            .each_row.first.cells

    assert_equal %i[time date_time date string], cells.map(&:kind)
    assert_equal ["0:04:18", "2026-12-08T07:30:00", "2026-12-08", "0:04:18.5"], cells.map(&:to_s)
    assert_equal [false, false, true, false], cells.map(&:shows_date?)
  end

  # Excel's CSV in a decimal-comma locale.
  def test_excel_semicolon_csv_with_decimal_commas
    text = "Datum;Gewicht;Herh\r\n16-11-2026;57,5;5\r\n17-11-2026;60,0;3\r\n"

    assert_equal [%w[Datum Gewicht Herh], %w[16-11-2026 57,5 5], %w[17-11-2026 60,0 3]], rows_of(io(text))
  end

  # Excel's "Unicode text": UTF-16 LE with a mark, tabs, CRLF.
  def test_excel_unicode_text
    text = "\uFEFFOefening\tKg\r\nSquat\t57,5\r\nBankdrukken\t40\r\n".encode("UTF-16LE")

    assert_equal [%w[Oefening Kg], %w[Squat 57,5], %w[Bankdrukken 40]], rows_of(io(text))
  end

  # Google Sheets' CSV: no mark, CRLF, quotes doubled, no final line end.
  def test_google_sheets_csv
    text = "Note,Time\r\n\"Easy, then \"\"fast\"\"\",1:32\r\nTempo,7:30"

    assert_equal [["Note", "Time"], ["Easy, then \"fast\"", "1:32"], %w[Tempo 7:30]], rows_of(io(text))
  end

  # Excel's separator line names the delimiter and is not a row.
  def test_a_separator_line
    assert_equal [%w[Datum Kg], %w[16-11-2026 57,5]], rows_of(io("sep=;\r\nDatum;Kg\r\n16-11-2026;57,5\r\n"))
    assert_equal [%w[a b], %w[1 2]], rows_of(io("\uFEFFSEP=|\na|b\n1|2\n"))
    assert_equal [["a|b"]], rows_of(io("sep=|\na|b\n"), csv: { col_sep: "," })
    assert_empty rows_of(io("sep=;"))
    assert_equal [1, 2], SheetKit::Reader.new(io("sep=,\na,b\nc,d\n")).each_row.map(&:number)
    assert_equal [%w[sep=ab c]], rows_of(io("sep=ab,c\n"))
  end

  # The separator line with other line ends, marks and formats.
  def test_a_separator_line_with_other_line_ends_and_formats
    assert_equal [%w[a b], %w[1 2]], rows_of(io("sep=;\ra;b\r1;2\r"))
    assert_equal [%w[a b], %w[1 2]], rows_of(io("﻿sep=;\r\na;b\r\n1;2\r\n".encode("UTF-16LE")))
    assert_equal [["a;b", "c"]], rows_of(io("sep=;\na;b\tc\n"), format: :tsv)
  end

  # Only an exact separator line is one; anything else is a row.
  def test_lines_that_are_not_a_separator_line
    assert_equal [[" sep=;"], ["a"]], rows_of(io(" sep=;\na\n"), csv: { col_sep: "," })
    assert_equal [["sep=; "], ["a"]], rows_of(io("sep=; \na\n"), csv: { col_sep: "," })
    assert_equal [["sep="], ["a"]], rows_of(io("sep=\na\n"))
    assert_equal [["sep=;"], ["a"]], rows_of(io("\"sep=;\"\na\n"), csv: { col_sep: "," })
  end

  # Rows after a separator line are numbered from 1 by every check.
  def test_errors_after_a_separator_line_give_the_data_row
    error = assert_raises(SheetKit::InvalidFileError) { rows_of(io("sep=;\r\na;b\r\nc;\x81\r\n".b)) }
    assert_equal 2, error.row

    error = assert_raises(SheetKit::LimitExceededError) { rows_of(io("sep=;\na;b\nc;d;e\n"), limits: { max_columns: 2 }) }
    assert_equal 2, error.row
  end

  # A number whose digits are all zero is 0.0, with or without an exponent.
  def test_negative_zero_is_zero
    ["-0.0", "-.0", "-0.000", "-00.0", "-0e0", "-0.0e5"].each do |text|
      data = %(<row r="1"><c r="A1"><v>#{text}</v></c></row>)
      cell = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row.first.cells.first

      assert_equal ["0.0", "0"], [cell.value.to_s, cell.to_s], text
    end
  end

  # References in any form a writer uses: upper case, lower case, absolute.
  def test_cell_references_in_every_form
    data = %(<row r="7"><c r="A7"><v>1</v></c><c r="c7"><v>2</v></c><c r="$E$7"><v>3</v></c><c r="AA7"><v>4</v></c></row>)
    row = SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row.first

    assert_equal [0, 2, 4, 26], row.cells.map(&:column)
    ["A17", "A07", "7", "AAAA7", "A-7"].each do |reference|
      data = %(<row r="7"><c r="#{reference}"><v>1</v></c></row>)
      assert_raises(SheetKit::InvalidFileError, reference) do
        SheetKit::Reader.new(io(WorkbookBuilder.build({ "Log" => data }))).each_row.to_a
      end
    end
  end

  # Classic Mac line ends.
  def test_carriage_return_line_ends
    assert_equal [%w[a b], %w[1 2]], rows_of(io("a,b\r1,2\r"))
  end
end
