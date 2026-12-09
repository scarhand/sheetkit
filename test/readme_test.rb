# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"

# The README's examples, run against files that match them. Each checked
# line must appear in the README as written, so the two cannot drift apart.
class ReadmeTest < Minitest::Test
  README = File.read(File.expand_path("../README.md", __dir__))

  def test_the_delimited_text_example
    in_files("log.csv" => "Datum;Oefening;Kg\r\n16-11;Back squat;57,5\r\n") do
      reader = SheetKit::Reader.new("log.csv")
      documented "reader.format                              # => :csv, from the bytes, never the name", reader.format

      row = reader.each_row.to_a[1]
      documented "row.number                                 # => 2", row.number
      documented 'row.cells.map(&:to_s)                      # => ["16-11", "Back squat", "57,5"]', row.cells.map(&:to_s)
      reader.close
    end
  end

  def test_the_workbook_example
    styles = WorkbookBuilder.styles([0, 14, 164], 164 => "m:ss")
    data = %(<row r="1"><c r="A1" s="1"><v>46342</v></c><c r="B1" t="s"><v>0</v></c><c r="C1"><v>5</v></c>) +
           %(<c r="D1"><v>100</v></c><c r="E1" s="2"><v>0.00106481481481481</v></c></row>)
    file = WorkbookBuilder.build({ "Log" => data, "Notes" => "" }, shared: ["Back squat"], styles: styles)

    in_files("log.xlsx" => file) do
      reader = SheetKit::Reader.new("log.xlsx")
      documented "reader.sheets.map(&:name)            # => [\"Log\", \"Notes\"]", reader.sheets.map(&:name)
      documented '  row.cells.map(&:to_s)              # => ["2026-11-16", "Back squat", "5", "100", "1:32"]',
                 reader.each_row("Log").first.cells.map(&:to_s)

      cell = reader.each_row("Log").first.cells.last
      documented "cell.kind                            # => :time", cell.kind
      documented "cell.value                           # => (92/1), seconds", cell.value
      documented 'cell.raw_value                       # => "0.00106481481481481"', cell.raw_value
      documented 'cell.number_format                   # => "m:ss"', cell.number_format
    end
  end

  def test_the_evaluation_example
    data = %(<row r="1"><c r="A1"><v>46342</v></c><c r="B1"><v>0</v></c><c r="C1"><v>5</v></c>) +
           %(<c r="D1"><v>100</v></c><c r="E1"><f>C1*D1</f></c></row>)

    in_files("log.xlsx" => WorkbookBuilder.build({ "Log" => data })) do
      reader = SheetKit::Reader.new("log.xlsx", evaluate: true)
      assert README.include?('reader = SheetKit::Reader.new("log.xlsx", evaluate: true)   # or evaluate: { functions: %w[SUM] }')
      cell = reader.each_row("Log").first.cells.last
      assert README.include?("cell = reader.each_row(\"Log\").first.cells.last              # =C1*D1, saved without a result\n")
      assert_equal "C1*D1", cell.formula
      refute cell.cached?
      documented "cell.computed?                       # => true", cell.computed?
      documented "cell.value                           # => 500.0", cell.value
      documented "cell.raw_value                       # => nil, nothing was stored", cell.raw_value
      documented 'cell.to_s                            # => "500"', cell.to_s
    end
  end

  private

  def in_files(files, &block)
    Dir.mktmpdir do |directory|
      files.each { |name, content| File.binwrite(File.join(directory, name), content) }
      Dir.chdir(directory, &block)
    end
  end

  # line is in the README, and the value after "# => " (up to a comma
  # that starts a remark) is actual's inspect.
  def documented(line, actual)
    assert README.include?("#{line}\n"), "the README no longer has: #{line}"
    expected = line.split("# => ", 2).last.sub(/, [a-z].*\z/, "")
    assert_equal expected, actual.inspect
  end
end
