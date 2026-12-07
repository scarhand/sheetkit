# frozen_string_literal: true

require_relative "test_helper"

# Formats are told from the bytes, never the name (SPECIFICATION.md, 7).
class DetectionTest < Minitest::Test
  OLE = "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1".b

  def test_workbooks_by_their_main_content_type
    assert_equal :xlsx, format_of(WorkbookParts.zip(WorkbookParts.parts))
    assert_equal :xlsm, format_of(WorkbookParts.zip(WorkbookParts.parts(WorkbookParts::MACRO_TYPE)))
    template = "application/vnd.openxmlformats-officedocument.spreadsheetml.template.main+xml"
    assert_equal :xlsx, format_of(WorkbookParts.zip(WorkbookParts.parts(template)))
  end

  def test_the_name_is_never_trusted
    assert_equal :xlsx, SheetKit::Reader.new(io(WorkbookParts.zip(WorkbookParts.parts)), source_label: "log.csv").format
    assert_equal :csv, SheetKit::Reader.new(io("a,b\n"), source_label: "log.xlsx").format
  end

  def test_strict_workbooks_and_main_parts_found_through_relationships
    parts = {
      "[Content_Types].xml" => WorkbookParts.content_types(main_part: "/Book/main.xml"),
      "_rels/.rels" => WorkbookParts.root_relationships("/Book/main.xml", type: WorkbookParts::STRICT_OFFICE_DOCUMENT),
      "Book/main.xml" => WorkbookParts.workbook
    }

    assert_equal :xlsx, format_of(WorkbookParts.zip(parts))
  end

  def test_part_names_compare_without_case
    parts = WorkbookParts.parts
    parts["XL/Workbook.XML"] = parts.delete("xl/workbook.xml")

    assert_equal :xlsx, format_of(WorkbookParts.zip(parts))
  end

  def test_refusals_with_reasons
    xlsb = WorkbookParts.parts("application/vnd.ms-excel.sheet.binary.macroEnabled.main")
    docx = WorkbookParts.parts("application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml")

    assert_equal :xlsb, refusal(WorkbookParts.zip(xlsb))
    assert_equal :not_a_spreadsheet, refusal(WorkbookParts.zip(docx))
    assert_equal :ods, refusal(ZipBuilder.build([["mimetype", "application/vnd.oasis.opendocument.spreadsheet"]]))
    assert_equal :not_a_spreadsheet, refusal(ZipBuilder.build([["readme.txt", "hello"]]))
    assert_equal :xls, refusal(OLE + ("\x00".b * 600) + "Workbook".encode("UTF-16LE").b)
    assert_equal :encrypted, refusal(OLE + ("\x00".b * 70_000) + "EncryptedPackage".encode("UTF-16LE").b)
    assert_equal :not_a_spreadsheet, refusal(".FIT\x0E\x10\x00\x00\x00\x00".b)
    assert_equal :not_a_spreadsheet, refusal("\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b)
    assert_equal :numbers, refusal(ZipBuilder.build([["Index/Document.iwa", "x"], ["Metadata/Properties.plist", "x"]]))
    assert_equal :numbers, refusal(ZipBuilder.build([["Index.zip", "x"]]))
    addin = WorkbookParts.parts("application/vnd.ms-excel.addin.macroEnabled.main+xml")
    assert_equal :not_a_spreadsheet, refusal(WorkbookParts.zip(addin))
  end

  # Signatures that would pass the NUL check, because the bytes after them
  # are text.
  def test_binary_signatures_are_refused_before_text
    fit = "\x0E\x20\x5C\x08\x41\x41\x41\x41.FIT" + "a,b\n" * 10
    ["%PDF-1.7\na,b\n", "\x1F\x8Ba,b\n", "\xFF\xD8\xFF\xE0a,b\n", "GIF89aa,b\n", fit].each do |bytes|
      assert_equal :not_a_spreadsheet, refusal(bytes.b), bytes.inspect
    end
  end

  def test_utf32_is_refused_and_utf16_is_text
    assert_equal :not_a_spreadsheet, refusal("\xFF\xFE\x00\x00".b + "a,b\n".encode("UTF-32LE").b)
    assert_equal :not_a_spreadsheet, refusal("\x00\x00\xFE\xFF".b + "a,b\n".encode("UTF-32BE").b)
    assert_equal :csv, format_of("\xFF\xFE".b + "a,b\n".encode("UTF-16LE").b)
    assert_equal :csv, format_of("\xFE\xFF".b + "a,b\n".encode("UTF-16BE").b)
  end

  def test_format_never_reads_a_file_as_something_it_is_not
    workbook = WorkbookParts.zip(WorkbookParts.parts)

    assert_equal :tsv, SheetKit::Reader.new(io("a,b\n"), format: :tsv).format
    assert_equal :xlsx, SheetKit::Reader.new(io(workbook), format: :xlsx).format
    [[workbook, :csv], [workbook, :xlsm], ["a,b\n", :xlsx], ["a\x00b".b, :csv]].each do |bytes, format|
      assert_raises(SheetKit::UnsupportedFormatError, format.to_s) do
        SheetKit::Reader.new(io(bytes), format: format).format
      end
    end
    assert_equal :xls, assert_raises(SheetKit::UnsupportedFormatError) {
      SheetKit::Reader.new(io(OLE + ("\x00".b * 600)), format: :csv).each_row.first
    }.reason
  end

  def test_a_main_part_that_is_missing_or_external
    parts = WorkbookParts.parts
    parts.delete("xl/workbook.xml")
    assert_equal :not_a_spreadsheet, refusal(WorkbookParts.zip(parts))

    parts = WorkbookParts.parts
    parts["_rels/.rels"] = WorkbookParts.root_relationships("https://example.com/workbook.xml", mode: "External")
    assert_equal :not_a_spreadsheet, refusal(WorkbookParts.zip(parts))
  end

  def test_a_relationship_outside_the_package_is_invalid
    parts = WorkbookParts.parts
    parts["_rels/.rels"] = WorkbookParts.root_relationships("../../workbook.xml")

    assert_raises(SheetKit::InvalidFileError) { format_of(WorkbookParts.zip(parts)) }
  end

  def test_workbook_sheets_arrive_in_m2
    reader = SheetKit::Reader.new(io(WorkbookParts.zip(WorkbookParts.parts)))

    error = assert_raises(SheetKit::Error) { reader.sheets }
    assert_instance_of SheetKit::Error, error
  end

  def test_a_forward_only_workbook_is_copied_and_recognised
    assert_equal :xlsx, SheetKit::Reader.new(ForwardOnly.new(WorkbookParts.zip(WorkbookParts.parts))).format
  end

  private

  def format_of(bytes)
    SheetKit::Reader.new(io(bytes)).format
  end

  def refusal(bytes)
    assert_raises(SheetKit::UnsupportedFormatError) { format_of(bytes) }.reason
  end
end
