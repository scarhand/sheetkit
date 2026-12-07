# frozen_string_literal: true

require_relative "test_helper"
require "csv"

# Regression tests for the review of the M1 pull request.
class ReviewM1Test < Minitest::Test
  # A clock that moves 100 seconds each time it is read.
  class Ticking
    def initialize
      @time = 0.0
    end

    def call
      @time += 100.0
    end
  end

  def test_a_rels_part_with_many_relationships_is_limited
    many = (1..60).map { |n| %(<Relationship Id="r#{n}" Type="t" Target="x"/>) }.join
    parts = WorkbookParts.parts.merge("_rels/.rels" => "<Relationships>#{many}</Relationships>")
    error = assert_raises(SheetKit::LimitExceededError) do
      SheetKit::Reader.new(io(WorkbookParts.zip(parts)), limits: { max_entries: 50 }).format
    end

    assert_equal :max_entries, error.limit
    assert_equal "_rels/.rels", error.part
  end

  def test_content_types_with_many_entries_are_limited
    many = (1..60).map { |n| %(<Default Extension="e#{n}" ContentType="t"/>) }.join
    parts = WorkbookParts.parts.merge("[Content_Types].xml" => "<Types>#{many}</Types>")
    error = assert_raises(SheetKit::LimitExceededError) do
      SheetKit::Reader.new(io(WorkbookParts.zip(parts)), limits: { max_entries: 50 }).format
    end

    assert_equal :max_entries, error.limit
    assert_equal "[Content_Types].xml", error.part
  end

  def test_max_seconds_stops_a_long_xml_parse
    many = Array.new(5000) { %(<Relationship Id="r" Type="t" Target="x"/>) }.join
    parts = WorkbookParts.parts.merge("_rels/.rels" => "<Relationships>#{many}</Relationships>")
    limits = SheetKit::Limits.new(max_entries: nil, max_seconds: 10)
    clock = SheetKit::Clock.new(10, now: Ticking.new)

    error = assert_raises(SheetKit::LimitExceededError) do
      SheetKit::Package.open(io(WorkbookParts.zip(parts)), limits: limits, source_label: nil, clock: clock, &:format)
    end
    assert_equal :max_seconds, error.limit
    assert_equal "_rels/.rels", error.part
  end

  def test_a_wide_row_is_refused_before_it_is_built
    text = "a,b\n\"x\ny\",z\n#{'a,' * 2_000_000}a\n"
    error = assert_raises(SheetKit::LimitExceededError) { rows_of(io(text), limits: { max_columns: 100 }) }

    assert_equal :max_columns, error.limit
    assert_equal 3, error.row
  end

  def test_delimiters_in_quotes_are_not_columns
    text = "\"#{'a,' * 200}\",b\n"

    assert_equal [["a," * 200, "b"]], rows_of(io(text), limits: { max_columns: 2 })
  end

  def test_the_guard_keeps_a_crlf_split_between_texts_whole
    guard = SheetKit::Text::ColumnGuard.new(col_sep: ",", row_sep: "\r\n", max_columns: 2, source_label: nil)
    guard.scan("a,b\r")
    error = assert_raises(SheetKit::LimitExceededError) { guard.scan("\na,b,c\r\n") }

    assert_equal 2, error.row
  end

  RECORDS = [
    "a,b,c",
    %("a,b",c),
    %("He said ""hi, you""",x,y),
    %(5" box,a,b),
    %(A,"b",z),
    %("",,""),
    %("x\ny,z",w),
    %(a"b"c,d),
    %(caf\u00E9,"na\u00EFve, \u2013",\u00FC)
  ].freeze

  # The guard counts fields as csv does, for each record shape, whether it
  # takes its fast path or reads token by token.
  def test_the_guard_counts_fields_as_csv_does
    [",", ";", "\t", "|", "::"].each do |separator|
      ["\n", "\r\n"].each do |line_end|
        RECORDS.each do |record|
          record = record.tr(",", "\u0001").gsub("\u0001", separator)
          text = "#{record}#{line_end}" * 3
          fields = CSV.parse_line(record, col_sep: separator, row_sep: line_end, liberal_parsing: true).size
          guard = ->(max) { SheetKit::Text::ColumnGuard.new(col_sep: separator, row_sep: line_end, max_columns: max, source_label: nil) }

          guard.call(fields).scan(text)
          error = assert_raises(SheetKit::LimitExceededError, record.inspect) { guard.call(fields - 1).scan(text) }
          assert_equal 1, error.row
        end
      end
    end
  end

  def test_a_line_end_inside_the_first_quoted_field_does_not_decide
    text = "\"Note\nline two\",Time\r\n\"Easy\",0:45\r\n"

    assert_equal [["Note\nline two", "Time"], %w[Easy 0:45]], rows_of(io(text))
  end

  def test_the_delimiter_sample_splits_records_outside_quotes
    text = "\"a;b\nc;d\nE;f\",x\r\n1,2\r\n3,4\r\n"

    assert_equal [["a;b\nc;d\nE;f", "x"], %w[1 2], %w[3 4]], rows_of(io(text))
  end

  def test_a_part_with_a_non_ascii_name_in_two_cases
    parts = {
      "[Content_Types].xml" => WorkbookParts.content_types(main_part: "/xl/ÜNÏCODE.xml"),
      "_rels/.rels" => WorkbookParts.root_relationships("xl/%C3%BCn%C3%AFcode.xml"),
      "xl/Ünïcode.xml" => WorkbookParts.workbook
    }

    assert_equal :xlsx, SheetKit::Reader.new(io(WorkbookParts.zip(parts))).format
  end

  def test_the_m2_placeholder_is_a_sheetkit_error
    reader = SheetKit::Reader.new(io(WorkbookParts.zip(WorkbookParts.parts)))

    error = assert_raises(StandardError) { reader.sheets }
    assert_kind_of SheetKit::Error, error
  end
end
