# frozen_string_literal: true

require "zlib"

# Writes ZIP files byte by byte, so a test controls what the directory
# claims: sizes, flags and compression methods, true or not.
module ZipBuilder
  # local_name, local_method and local_flags write a local header that
  # disagrees with the directory. descriptor writes sizes and CRC after the
  # data (flag bit 3), as streaming writers do, with zeros in the local
  # header.
  Entry = Struct.new(:name, :data, :method, :flags, :declared_size, :declared_compressed_size,
                     :raw, :local_name, :local_method, :local_flags, :descriptor, keyword_init: true)

  module_function

  # entries: Entry, or [name, data] pairs stored deflated.
  def build(entries)
    entries = entries.map { |entry| entry.is_a?(Entry) ? entry : Entry.new(name: entry[0], data: entry[1]) }
    out = "".b
    central = "".b
    entries.each do |entry|
      data = entry.data.to_s.b
      method = entry.method || 8
      compressed = entry.raw || (method == 8 ? deflate(data) : data)
      crc = Zlib.crc32(data)
      size = entry.declared_size || data.bytesize
      compressed_size = entry.declared_compressed_size || compressed.bytesize
      flags = entry.flags || (entry.descriptor ? 0x08 : 0)
      name = entry.name.b
      offset = out.bytesize

      local_name = (entry.local_name || entry.name).b
      local = entry.descriptor ? [0, 0, 0] : [crc, compressed_size, size]
      out << ["PK\x03\x04".b, 20, entry.local_flags || flags, entry.local_method || method, 0, 0x5821, *local,
              local_name.bytesize, 0].pack("a4vvvvvVVVvv") << local_name << compressed
      out << ["PK\x07\x08".b, crc, compressed_size, size].pack("a4VVV") if entry.descriptor
      central << ["PK\x01\x02".b, 20, 20, flags, method, 0, 0x5821, crc, compressed_size, size, name.bytesize,
                  0, 0, 0, 0, 0, offset].pack("a4vvvvvvVVVvvvvvVV") << name
    end
    out << central
    out << ["PK\x05\x06".b, 0, 0, entries.size, entries.size, central.bytesize, out.bytesize - central.bytesize, 0]
           .pack("a4vvvvVVv")
  end

  def deflate(data)
    deflater = Zlib::Deflate.new(Zlib::BEST_COMPRESSION, -Zlib::MAX_WBITS)
    deflated = deflater.deflate(data, Zlib::FINISH)
    deflater.close
    deflated
  end
end

# The parts of a minimal workbook, to change or add to.
module WorkbookParts
  SHEET_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"
  MACRO_TYPE = "application/vnd.ms-excel.sheet.macroEnabled.main+xml"
  OFFICE_DOCUMENT = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"
  STRICT_OFFICE_DOCUMENT = "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument"

  module_function

  def content_types(main_type = SHEET_TYPE, main_part: "/xl/workbook.xml")
    <<~XML
      <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
      <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="#{main_part}" ContentType="#{main_type}"/>
      </Types>
    XML
  end

  def root_relationships(target = "xl/workbook.xml", type: OFFICE_DOCUMENT, mode: nil)
    mode_attribute = mode ? %( TargetMode="#{mode}") : ""
    <<~XML
      <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
      <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="#{type}" Target="#{target}"#{mode_attribute}/>
      </Relationships>
    XML
  end

  def workbook
    <<~XML
      <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
      <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"
                xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheets><sheet name="Log" sheetId="1" r:id="rId1"/></sheets>
      </workbook>
    XML
  end

  # A Hash of part name to content for a workbook of the given content type.
  def parts(main_type = SHEET_TYPE)
    {
      "[Content_Types].xml" => content_types(main_type),
      "_rels/.rels" => root_relationships,
      "xl/workbook.xml" => workbook
    }
  end

  def zip(parts)
    ZipBuilder.build(parts.to_a)
  end
end
