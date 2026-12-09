# frozen_string_literal: true

require "zip"

# Mutated ZIP timestamps make rubyzip print a warning for each entry.
Zip.warn_invalid_date = false

# Seeded mutation fuzzing (SPECIFICATION.md, sections 10 and 12): every
# mutated input is read in full and must either read or raise a
# SheetKit::Error, within the time limit. The same seed and case number
# give the same input, so a failure is reproduced with FUZZ_SEED.
module Fuzzer
  LIMITS = SheetKit::Limits.new(max_seconds: 5)
  # Small evaluation limits, so that their paths are fuzzed too.
  SMALL = SheetKit::Limits.new(max_seconds: 5, max_evaluation_cells: 3, max_evaluation_terms: 8,
                               max_evaluation_depth: 1, max_evaluation_passes: 2, max_evaluation_steps: 4,
                               max_evaluated_formulas: 2)
  # Text that tends to matter to a parser.
  TOKENS = [
    "<", ">", "&", "&amp;", "&#0;", "&#xD800;", "\"", "'", "]]>", "<![CDATA[x]]>", "<!DOCTYPE x>", "<!ENTITY e \"e\">",
    "&e;", "\u0000", "￾", "\xFF".b, "\xC3".b, "_x0000_", "_xD800_", "r=\"XFD1048577\"", "r=\"A0\"", "r=\"\"",
    "t=\"s\"", "t=\"d\"", "t=\"b\"", "t=\"e\"", "t=\"inlineStr\"", "t=\"x\"", "s=\"99\"", "s=\"-1\"", "1E999999",
    "1E-999", "0E99999999999999999999", "-0", ".5", "NaN", "Infinity", "60", "2958466", "1:30", "2026-02-30",
    "00:00:45.9996", "<f t=\"shared\" si=\"0\"/>", "<f t=\"array\" ref=\"A1:XFD1048576\">1</f>",
    "<f t=\"array\" ref=\"Z9:A1\">1</f>", "numFmtId=\"164\"", "formatCode=\"[h]:mm:ss.000\"", "formatCode=\"\\\"",
    "hidden=\"1\"", "min=\"0\"", "max=\"99999999\"", "<row/>", "<c/>", "<v/>", "<is/>", "<rPh><t>x</t></rPh>",
    "Target=\"../../x\"", "Target=\"/\"", "Target=\"http://x\"", "TargetMode=\"External\"", "r:id=\"rId9\"",
    "date1904=\"1\"", "state=\"veryHidden\"", "sep=;", "\r", "\n", "\r\n", ",", ";", "\t", "|", "\"\"", "﻿"
  ].map { |token| token.dup.force_encoding(Encoding::BINARY).freeze }.freeze
  # Attribute values and text that keep a part well-formed.
  VALUES = [
    "", "0", "1", "-1", "2", "9", "99", "164", "65536", "4294967296", "1E999999", "1E-401", "1E-402",
    "0E99999999999999999999", "0.5", "-0", "60", "60.5", "2958465.9999999999", "2958466", "1:30",
    "2026-11-16", "2026-02-30", "2026-11-16T07:30:00.123456789", "00:00:45.9996", "24:00", "A1", "XFD1048576",
    "XFE1", "A1048577", "A0", "A1:XFD1048576", "B2:A1", "#REF!", "s", "n", "b", "d", "e", "str",
    "inlineStr", "shared", "array", "dataTable", "hidden", "veryHidden", "true", "[h]:mm:ss.000",
    "yyyy-mm-dd hh:mm", "h AM/PM mm", "0%", "General", "hm" * 200, "_x0041_", "_xD800_", " ",
    "rId1", "rId9", "../x.xml", "/xl/worksheets/sheet1.xml", "xl/WORKSHEETS/SHEET1.XML", "%2E%2E/x", "http://x"
  ].map { |value| value.b.freeze }.freeze

  module_function

  # [description, bytes] for case number index of seed.
  def input(seed, index)
    random = Random.new((seed * 1_000_003) + index)
    base_name, base = corpus.to_a[random.rand(corpus.size)]
    kind = base.is_a?(Hash) ? %i[values values part bytes].sample(random: random) : :text
    case kind
    when :part, :values
      name = base.keys.sample(random: random)
      mutated = kind == :part ? mutate(random, base[name]) : values(random, base[name])
      ["#{base_name}: #{name} (#{kind})", WorkbookParts.zip(base.merge(name => mutated))]
    when :bytes then ["#{base_name}: bytes", mutate(random, WorkbookParts.zip(base))]
    else ["#{base_name}: text", mutate(random, base)]
    end
  end

  # Reads everything a caller can ask for, without formula evaluation,
  # with it, and with it under small evaluation limits. Returns :read, the
  # SheetKit::Error class raised, or [LimitExceededError, limit]; anything
  # else escapes.
  def exercise(bytes)
    outcome = read_all(bytes, false, LIMITS)
    outcome = read_all(bytes, true, LIMITS) if outcome == :read
    outcome == :read ? read_all(bytes, true, SMALL) : outcome
  end

  def read_all(bytes, evaluate, limits)
    reader = SheetKit::Reader.new(StringIO.new(bytes), limits: limits, evaluate: evaluate)
    reader.format
    reader.sheets.each do |sheet|
      reader.each_row(sheet) do |row|
        row.cells.each do |cell|
          [cell.to_s, cell.value, cell.raw_value, cell.kind, cell.reference, cell.number_format, cell.formula,
           cell.formula_type, cell.array_formula_range, cell.shared_formula, cell.elapsed?, cell.cached?, cell.empty?,
           cell.computed?, cell.not_evaluated_reason]
        end
        row.dense(3)
      end
      sheet.merged_ranges
      sheet.hidden_columns
    end
    :read
  rescue SheetKit::LimitExceededError => e
    [e.class, e.limit]
  rescue SheetKit::Error => e
    e.class
  end

  # One to four mutations: bit flips, cuts, repeats, inserted or replacing
  # tokens, truncation.
  def mutate(random, data)
    data = data.b
    (1 + random.rand(4)).times do
      if data.empty?
        data = TOKENS.sample(random: random).dup
        next
      end

      at = random.rand(data.bytesize)
      length = 1 + random.rand([data.bytesize - at, 64].min)
      head = data.byteslice(0, at)
      tail = data.byteslice((at + length)..)
      data = case random.rand(6)
             when 0 then flip(random, data, at)
             when 1 then head + tail
             when 2 then head + (data.byteslice(at, length) * (2 + random.rand(3))) + tail
             when 3 then head + TOKENS.sample(random: random) + data.byteslice(at..)
             when 4 then head + TOKENS.sample(random: random) + tail
             else head
             end
    end
    data
  end

  # Replaces one to four attribute values or text nodes, so the part stays
  # well-formed XML and the reader's own checks are reached.
  def values(random, xml)
    xml = xml.b
    (1 + random.rand(4)).times do
      spans = []
      xml.scan(/="([^"]*)"|>([^<]+)</) do
        match = Regexp.last_match
        spans << match.offset(match[1] ? 1 : 2)
      end
      break if spans.empty?

      first, last = spans.sample(random: random)
      xml = xml.byteslice(0, first) + VALUES.sample(random: random) + xml.byteslice(last..)
    end
    xml
  end

  def flip(random, data, at)
    data = data.dup
    data.setbyte(at, data.getbyte(at) ^ (1 << random.rand(8)))
    data
  end

  # Workbooks as Hashes of parts, delimited text as Strings.
  def corpus
    @corpus ||= {
      "workbook" => workbook_parts(
        %(<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" s="1"><v>46342.3125</v></c><c r="C1" s="2"><v>0.0010648148148148</v></c></row>) +
        %(<row r="2"><c r="A2" t="inlineStr"><is><r><t>a</t></r><r><t>b</t></r></is></c><c r="B2"><f t="shared" ref="B2:B3" si="0">A1*2</f><v>2</v></c><c r="C2" t="b"><v>1</v></c></row>) +
        %(<row r="3"><c r="B3"><f t="shared" si="0"/><v>4</v></c><c r="C3"><f t="array" ref="C3:D4">1</f><v>1</v></c><c r="E3" t="d"><v>2026-11-16T07:30:00</v></c></row>),
        before: %(<cols><col min="2" max="3" hidden="1"/></cols>), after: %(<mergeCells><mergeCell ref="A5:B6"/></mergeCells>)
      ),
      "two sheets" => workbook_parts(%(<row r="1"><c r="A1" t="str"><f>"x"</f><v>x</v></c><c r="B1" t="e"><v>#N/A</v></c></row>),
                                     second: true),
      "formulas" => workbook_parts(
        %(<row r="1"><c r="A1"><v>2</v></c><c r="B1" s="1"><f>A1+46000</f></c><c r="C1"><f>SUM(A:A,Notes!A1)/A2</f></c></row>) +
        %(<row r="2"><c r="A2"><f t="shared" ref="A2:A3" si="0">IF(A1&gt;1,ROUND(A1/3,2),"x")</f></c><c r="B2"><f>B2+C1</f></c></row>) +
        %(<row r="3"><c r="A3"><f t="shared" si="0"/></c><c r="B3"><f>MAX(A1:B2)&lt;=COUNT(1:2)</f></c></row>),
        second: true
      ),
      "shared across sheets" => workbook_parts(
        %(<row r="1"><c r="A1"><f t="shared" ref="A1:A3" si="0">Notes!A1*2+B1</f></c><c r="B1"><v>1</v></c></row>) +
        %(<row r="2"><c r="A2"><f t="shared" si="0"/></c><c r="B2"><f t="shared" ref="B2:B3" si="1">SUM(A$1:A1)</f></c></row>) +
        %(<row r="3"><c r="A3"><f t="shared" si="0"/></c><c r="B3"><f t="shared" si="1"/></c></row>),
        second: true
      ),
      "csv" => "Date,Exercise,Kg\r\n2026-11-16,\"Back squat, high bar\",100\r\n2026-11-17,Bench,57.5\r\n".b,
      "semicolon csv" => "sep=;\nDatum;Gewicht\n16-11-2026;\"57,5\"\n".b,
      "utf-16 text" => "﻿a\tb\r\n1\t2\r\n".encode("UTF-16LE").b
    }.freeze
  end

  def workbook_parts(data, before: "", after: "", second: false)
    styles = WorkbookBuilder.styles([0, 164, 165], 164 => "yyyy-mm-dd hh:mm", 165 => "m:ss")
    sheets = { "Log" => { data: data, before: before, after: after } }
    sheets["Notes"] = { data: %(<row r="1"><c r="A1"><v>1</v></c></row>), state: "hidden" } if second
    zip = WorkbookBuilder.build(sheets, shared: ["Squat"], styles: styles)
    parts = nil
    # open_buffer returns its buffer, not the block's value.
    Zip::File.open_buffer(StringIO.new(zip)) do |file|
      parts = file.entries.to_h { |entry| [entry.name, entry.get_input_stream.read.b] }
    end
    parts.freeze
  end
end
