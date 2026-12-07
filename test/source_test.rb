# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"

class SourceTest < Minitest::Test
  def test_paths_and_pathnames
    Dir.mktmpdir do |dir|
      path = File.join(dir, "log.csv")
      File.write(path, "a,b\n")

      assert_equal [%w[a b]], rows_of(path)
      assert_equal [%w[a b]], rows_of(Pathname.new(path))
      assert_equal path, SheetKit::Reader.new(path).source_label
    end
  end

  def test_a_missing_path
    assert_raises(SheetKit::Error) { rows_of("/nonexistent/sheetkit/log.csv") }
  end

  def test_a_seekable_io_is_read_from_its_position_on_every_pass
    source = io("skip\na,b\n")
    source.gets
    reader = SheetKit::Reader.new(source)

    assert_equal :csv, reader.format
    assert_equal [%w[a b]], reader.each_row.map { |row| row.cells.map(&:to_s) }
    assert_equal [%w[a b]], reader.each_row.map { |row| row.cells.map(&:to_s) }
  end

  def test_a_forward_only_io_is_copied_once_and_can_be_read_again
    reader = SheetKit::Reader.new(ForwardOnly.new("a,b\n"))

    assert_equal :csv, reader.format
    assert_equal [%w[a b]], reader.each_row.map { |row| row.cells.map(&:to_s) }
    assert_equal [%w[a b]], reader.each_row.map { |row| row.cells.map(&:to_s) }
    reader.close
  end

  def test_caller_io_is_closed_only_with_close_io
    source = io("a\n")
    reader = SheetKit::Reader.new(source)
    reader.each_row.to_a
    reader.close
    refute source.closed?

    source = io("a\n")
    reader = SheetKit::Reader.new(source, close_io: true)
    reader.each_row.to_a
    refute source.closed?, "still open until the reader is closed"
    reader.close
    assert source.closed?
    assert_raises(SheetKit::Error) { reader.each_row.to_a }
  end

  def test_sources_that_are_not_readable
    assert_raises(ArgumentError) { SheetKit::Reader.new(42) }
    assert_raises(ArgumentError) { SheetKit::Reader.new(io("a"), format: :ods) }
  end
end
