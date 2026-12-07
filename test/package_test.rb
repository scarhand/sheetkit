# frozen_string_literal: true

require_relative "test_helper"

# The ZIP container and its parts as untrusted input (SPECIFICATION.md, 8).
class PackageTest < Minitest::Test
  def test_parts_that_are_not_needed_are_never_read
    parts = WorkbookParts.parts(WorkbookParts::MACRO_TYPE).to_a
    broken = ZipBuilder::Entry.new(name: "xl/vbaProject.bin", data: "macro", raw: "\xFF\xFF not deflate".b)

    assert_equal :xlsm, format_of(ZipBuilder.build(parts + [broken]))
  end

  def test_a_name_listed_twice_is_refused
    parts = WorkbookParts.parts.to_a + [["XL/workbook.xml", WorkbookParts.workbook]]

    assert_raises(SheetKit::InvalidFileError) { format_of(ZipBuilder.build(parts)) }
  end

  def test_too_many_entries_is_refused_before_they_are_read
    parts = WorkbookParts.parts.to_a + (1..20).map { |n| ["extra/#{n}.xml", "<x/>"] }
    error = assert_raises(SheetKit::LimitExceededError) do
      SheetKit::Reader.new(io(ZipBuilder.build(parts)), limits: { max_entries: 10 }).format
    end

    assert_equal :max_entries, error.limit
  end

  def test_a_part_that_inflates_too_far_is_stopped_whatever_the_directory_claims
    bomb = %(<?xml version="1.0"?><Types xmlns="x">#{' ' * (4 * 1024 * 1024)}</Types>)
    parts = WorkbookParts.parts.to_a
    parts[0] = ZipBuilder::Entry.new(name: "[Content_Types].xml", data: bomb, declared_size: 100)
    bytes = ZipBuilder.build(parts)

    ratio = assert_raises(SheetKit::LimitExceededError) { format_of(bytes) }
    assert_equal :max_compression_ratio, ratio.limit
    assert_equal "[Content_Types].xml", ratio.part

    size = assert_raises(SheetKit::LimitExceededError) do
      SheetKit::Reader.new(io(bytes), limits: { max_part_bytes: 2 * 1024 * 1024, max_compression_ratio: nil }).format
    end
    assert_equal :max_part_bytes, size.limit
  end

  def test_encrypted_entries_and_other_compression_methods_are_refused
    encrypted = WorkbookParts.parts.to_a
    encrypted[0] = ZipBuilder::Entry.new(name: "[Content_Types].xml", data: encrypted[0][1], flags: 1)
    assert_raises(SheetKit::UnsafeContentError) { format_of(ZipBuilder.build(encrypted)) }

    bzip2 = WorkbookParts.parts.to_a
    bzip2[0] = ZipBuilder::Entry.new(name: "[Content_Types].xml", data: bzip2[0][1], method: 12)
    assert_raises(SheetKit::UnsafeContentError) { format_of(ZipBuilder.build(bzip2)) }
  end

  def test_stored_parts_are_read
    stored = WorkbookParts.parts.map { |name, data| ZipBuilder::Entry.new(name: name, data: data, method: 0) }

    assert_equal :xlsx, format_of(ZipBuilder.build(stored))
  end

  def test_a_dtd_or_entity_in_a_part_is_refused
    entities = <<~XML
      <?xml version="1.0"?>
      <!DOCTYPE Types [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;">]>
      <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">&b;</Types>
    XML
    external = <<~XML
      <?xml version="1.0"?>
      <!DOCTYPE Types SYSTEM "https://example.com/types.dtd">
      <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>
    XML

    [entities, external].each do |content_types|
      parts = WorkbookParts.parts.merge("[Content_Types].xml" => content_types)
      error = assert_raises(SheetKit::UnsafeContentError) { format_of(WorkbookParts.zip(parts)) }
      assert_equal "[Content_Types].xml", error.part
    end
  end

  def test_malformed_xml_and_damaged_zips_are_invalid
    parts = WorkbookParts.parts.merge("_rels/.rels" => "<Relationships><Relationship Id=")
    assert_raises(SheetKit::InvalidFileError) { format_of(WorkbookParts.zip(parts)) }

    bytes = WorkbookParts.zip(WorkbookParts.parts)
    damaged = bytes.sub("PK\x01\x02".b, "PK\x09\x09".b)
    assert_raises(SheetKit::InvalidFileError) { format_of(damaged) }
  end

  def test_a_zip_without_its_end_record_is_truncated
    bytes = WorkbookParts.zip(WorkbookParts.parts)

    assert_raises(SheetKit::TruncatedFileError) { format_of(bytes.byteslice(0, bytes.bytesize - 30)) }
    assert_raises(SheetKit::TruncatedFileError) { format_of(bytes.byteslice(0, 200)) }
  end

  def test_a_part_whose_deflate_stream_ends_early
    parts = WorkbookParts.parts.to_a
    data = parts[1][1]
    cut = ZipBuilder.deflate(data).byteslice(0, 40)
    parts[1] = ZipBuilder::Entry.new(name: "_rels/.rels", data: data, raw: cut)

    error = assert_raises(SheetKit::Error) { format_of(ZipBuilder.build(parts)) }
    assert_includes [SheetKit::TruncatedFileError, SheetKit::InvalidFileError], error.class
    assert_equal "_rels/.rels", error.part
  end

  def test_a_local_header_that_disagrees_with_the_directory_is_refused
    { local_name: "_rels/other.rels", local_method: 0, local_flags: 1 }.each do |field, value|
      parts = WorkbookParts.parts.to_a
      parts[1] = ZipBuilder::Entry.new(name: "_rels/.rels", data: parts[1][1], field => value)

      error = assert_raises(SheetKit::UnsafeContentError, field.to_s) { format_of(ZipBuilder.build(parts)) }
      assert_equal "_rels/.rels", error.part
    end
  end

  def test_overlapping_parts_are_refused
    parts = WorkbookParts.parts.to_a
    rels = parts.delete_at(1)
    deflated = ZipBuilder.deflate(rels[1])
    # The directory claims the first part runs on into the next one.
    overlapping = ZipBuilder::Entry.new(name: rels[0], data: rels[1], declared_compressed_size: deflated.bytesize + 200)

    error = assert_raises(SheetKit::UnsafeContentError) { format_of(ZipBuilder.build([overlapping] + parts)) }
    assert_equal "[Content_Types].xml", error.part
  end

  def test_the_total_inflated_in_one_pass_is_limited
    error = assert_raises(SheetKit::LimitExceededError) do
      SheetKit::Reader.new(io(WorkbookParts.zip(WorkbookParts.parts)), limits: { max_total_bytes: 500 }).format
    end

    assert_equal :max_total_bytes, error.limit
  end

  def test_xml_depth_and_element_count_are_limited
    deep = %(<?xml version="1.0"?><Types xmlns="x">#{'<a>' * 70}#{'</a>' * 70}</Types>)
    parts = WorkbookParts.parts.merge("[Content_Types].xml" => deep)
    depth = assert_raises(SheetKit::LimitExceededError) { format_of(WorkbookParts.zip(parts)) }
    assert_equal :max_depth, depth.limit
    assert_equal "[Content_Types].xml", depth.part

    elements = assert_raises(SheetKit::LimitExceededError) do
      SheetKit::Reader.new(io(WorkbookParts.zip(WorkbookParts.parts)), limits: { max_elements: 2 }).format
    end
    assert_equal :max_elements, elements.limit
  end

  def test_malformed_xml_gives_its_line
    rels = %(<?xml version="1.0"?>\n<Relationships>\n<Relationship Id="rId1"></Wrong>\n</Relationships>)
    error = assert_raises(SheetKit::InvalidFileError) do
      format_of(WorkbookParts.zip(WorkbookParts.parts.merge("_rels/.rels" => rels)))
    end

    assert_equal "_rels/.rels", error.part
    assert_equal 3, error.line
  end

  def test_relationship_targets_resolve_as_opc_does
    parts = WorkbookParts.parts
    parts["_rels/.rels"] = WorkbookParts.root_relationships("./xl/sub/../work%62ook.xml")
    assert_equal :xlsx, format_of(WorkbookParts.zip(parts))

    ["file:///etc/passwd", "https://example.com/workbook.xml", "../../workbook.xml"].each do |target|
      parts["_rels/.rels"] = WorkbookParts.root_relationships(target)
      assert_raises(SheetKit::InvalidFileError, target) { format_of(WorkbookParts.zip(parts)) }
    end
  end

  def test_a_utf16_part_is_read
    parts = WorkbookParts.parts
    rels = parts["_rels/.rels"].sub('encoding="UTF-8"', 'encoding="UTF-16"')
    parts["_rels/.rels"] = "\xFF\xFE".b + rels.encode("UTF-16LE").b

    assert_equal :xlsx, format_of(WorkbookParts.zip(parts))
  end

  private

  def format_of(bytes)
    SheetKit::Reader.new(io(bytes)).format
  end
end
