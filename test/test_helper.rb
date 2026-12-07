# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "sheetkit"
require_relative "support/zip_builder"
require_relative "support/workbook_builder"

module SheetKitTestHelpers
  def rows_of(source, **options)
    SheetKit::Reader.new(source, **options).each_row.map { |row| row.cells.map(&:to_s) }
  end

  def io(bytes)
    StringIO.new(bytes.b)
  end

  # An IO that can only be read forward, like a pipe or a socket.
  class ForwardOnly
    def initialize(bytes)
      @io = StringIO.new(bytes.b)
    end

    def read(length = nil, buffer = nil)
      @io.read(length, buffer)
    end

    def close
      @closed = true
    end

    def closed?
      @closed == true
    end
  end
end

Minitest::Test.include(SheetKitTestHelpers)
