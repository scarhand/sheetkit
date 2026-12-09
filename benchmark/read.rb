# frozen_string_literal: true

# Times reading a synthetic sheet (SPECIFICATION.md, section 12, M4): a
# workout log of BENCH_ROWS rows (100,000 by default) with a shared string,
# a date, a whole number, a decimal, a split time under m:ss and a formula
# with its result. The same rows as CSV are timed too, and a bare Nokogiri
# SAX pass over the sheet part shows what XML parsing alone costs. The
# sheet is read once more with evaluate: true after its formulas' results
# are taken out, so each is computed (SPECIFICATION.md, section 6.7).
#
#   bundle exec rake bench
#   BENCH_ROWS=20000 bundle exec rake bench

require "sheetkit"
require "nokogiri"
require "stringio"
require_relative "../test/support/zip_builder"
require_relative "../test/support/workbook_builder"

ROWS = Integer(ENV.fetch("BENCH_ROWS", "100000"))
EXERCISES = ["Back squat", "Bench press", "Deadlift", "Overhead press", "Pull-up", "Row"].freeze

def sheet_data
  data = +""
  ROWS.times do |index|
    number = index + 2
    serial = 46_000 + (index / 50)
    split = 0.0006 + ((index % 97) * 0.000001)
    data << %(<row r="#{number}"><c r="A#{number}" t="s"><v>#{index % EXERCISES.size}</v></c>) <<
      %(<c r="B#{number}" s="1"><v>#{serial}</v></c><c r="C#{number}"><v>#{1 + (index % 10)}</v></c>) <<
      %(<c r="D#{number}"><v>#{57.5 + (index % 40)}</v></c><c r="E#{number}" s="2"><v>#{split}</v></c>) <<
      %(<c r="F#{number}"><f>C#{number}*D#{number}</f><v>#{(1 + (index % 10)) * (57.5 + (index % 40))}</v></c></row>)
  end
  data
end

def csv_text
  text = +"Exercise,Date,Reps,Kg,Split,Volume\n"
  ROWS.times do |index|
    reps = 1 + (index % 10)
    kg = 57.5 + (index % 40)
    text << "#{EXERCISES[index % EXERCISES.size]},2026-#{format('%02d', 1 + (index % 12))}-16,#{reps},#{kg},1:#{format('%02d', index % 60)},#{reps * kg}\n"
  end
  text
end

def measure(label)
  GC.start
  objects = GC.stat(:total_allocated_objects)
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  result = yield
  seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  allocated = GC.stat(:total_allocated_objects) - objects
  puts format("%-28s %7.2f s %12d objects  %s", label, seconds, allocated, result)
end

data = sheet_data
styles = WorkbookBuilder.styles([0, 14, 164], 164 => "m:ss")
xlsx = WorkbookBuilder.build({ "Log" => data }, shared: EXERCISES, styles: styles).b
sheet_xml = %(<worksheet xmlns="#{WorkbookBuilder::MAIN}"><sheetData>#{data}</sheetData></worksheet>)
csv = csv_text.b
# The same sheet with no saved results: every formula is evaluated.
unsaved = WorkbookBuilder.build({ "Log" => data.gsub(%r{(</f>)<v>[^<]*</v>}, '\\1') }, shared: EXERCISES, styles: styles).b

puts "Ruby #{RUBY_VERSION}, #{ROWS} rows of 6 cells; xlsx #{xlsx.bytesize / 1024} KB, CSV #{csv.bytesize / 1024} KB"

measure("Nokogiri SAX, sheet only") do
  Nokogiri::XML::SAX::Parser.new(Nokogiri::XML::SAX::Document.new).parse(sheet_xml)
  "-"
end

measure("xlsx each_row") do
  count = 0
  SheetKit::Reader.new(StringIO.new(xlsx)).each_row { |row| count += row.cells.size }
  "#{count} cells"
end

measure("xlsx each_row + to_s") do
  last = nil
  SheetKit::Reader.new(StringIO.new(xlsx)).each_row { |row| last = row.cells.map(&:to_s) }
  last.inspect
end

measure("csv each_row + to_s") do
  last = nil
  SheetKit::Reader.new(StringIO.new(csv)).each_row { |row| last = row.cells.map(&:to_s) }
  last.inspect
end

measure("xlsx evaluate: true + to_s") do
  last = nil
  SheetKit::Reader.new(StringIO.new(unsaved), evaluate: true).each_row { |row| last = row.cells.map(&:to_s) }
  last.inspect
end
