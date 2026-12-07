# frozen_string_literal: true

# Builds whole workbooks in code: each test shows the XML it reads.
module WorkbookBuilder
  MAIN = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
  STRICT_MAIN = "http://purl.oclc.org/ooxml/spreadsheetml/main"
  RELATIONSHIPS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  STRICT_RELATIONSHIPS = "http://purl.oclc.org/ooxml/officeDocument/relationships"

  module_function

  # sheets: name => sheetData XML (or a Hash with :data, :state, :before,
  # :after for elements around sheetData). shared: shared-string items as
  # XML (<si>...</si>) or plain text. styles: a styles part, or nil.
  def build(sheets, shared: nil, styles: nil, date1904: false, strict: false, extra_parts: {}, extra_relationships: "",
            extra_sheets: "")
    main = strict ? STRICT_MAIN : MAIN
    rels = strict ? STRICT_RELATIONSHIPS : RELATIONSHIPS
    sheet_entries = +""
    workbook_rels = +""
    parts = {}
    sheets.each_with_index do |(name, sheet), index|
      sheet = { data: sheet } unless sheet.is_a?(Hash)
      state = sheet[:state] ? %( state="#{sheet[:state]}") : ""
      sheet_entries << %(<sheet name="#{name}" sheetId="#{index + 1}"#{state} r:id="rId#{index + 1}"/>)
      workbook_rels << %(<Relationship Id="rId#{index + 1}" Type="#{rels}/worksheet" Target="worksheets/sheet#{index + 1}.xml"/>)
      parts["xl/worksheets/sheet#{index + 1}.xml"] = <<~XML
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="#{main}" xmlns:r="#{rels}">#{sheet[:before]}<sheetData>#{sheet[:data]}</sheetData>#{sheet[:after]}</worksheet>
      XML
    end
    if shared
      items = shared.map { |item| item.start_with?("<si>") ? item : "<si><t>#{item}</t></si>" }.join
      parts["xl/sharedStrings.xml"] = %(<sst xmlns="#{main}" count="#{shared.size}">#{items}</sst>)
      workbook_rels << %(<Relationship Id="rIdS" Type="#{rels}/sharedStrings" Target="sharedStrings.xml"/>)
    end
    if styles
      parts["xl/styles.xml"] = styles
      workbook_rels << %(<Relationship Id="rIdT" Type="#{rels}/styles" Target="styles.xml"/>)
    end
    workbook_pr = date1904 ? %(<workbookPr date1904="1"/>) : ""
    parts["xl/workbook.xml"] = <<~XML
      <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
      <workbook xmlns="#{main}" xmlns:r="#{rels}">#{workbook_pr}<sheets>#{sheet_entries}#{extra_sheets}</sheets></workbook>
    XML
    parts["xl/_rels/workbook.xml.rels"] = <<~XML
      <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
      <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">#{workbook_rels}#{extra_relationships}</Relationships>
    XML
    parts["[Content_Types].xml"] = WorkbookParts.content_types
    parts["_rels/.rels"] = WorkbookParts.root_relationships(type: strict ? WorkbookParts::STRICT_OFFICE_DOCUMENT : WorkbookParts::OFFICE_DOCUMENT)
    WorkbookParts.zip(parts.merge(extra_parts))
  end

  # A styles part whose cell formats use the given number format ids, with
  # custom codes by id.
  def styles(format_ids, custom = {})
    formats = custom.map { |id, code| %(<numFmt numFmtId="#{id}" formatCode="#{code}"/>) }.join
    xfs = format_ids.map { |id| %(<xf numFmtId="#{id}" fontId="0"/>) }.join
    %(<styleSheet xmlns="#{MAIN}"><numFmts>#{formats}</numFmts><cellXfs>#{xfs}</cellXfs></styleSheet>)
  end
end
