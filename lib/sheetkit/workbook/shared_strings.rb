# frozen_string_literal: true

module SheetKit
  module Workbook
    # The shared-string table: the text of each item, with rich-text runs
    # joined and phonetic runs (rPh) left out, and _xHHHH_ escapes decoded
    # (SPECIFICATION.md, sections 5.3 and 6.4). Held to max_shared_strings,
    # max_shared_strings_bytes and, item by item as it is read, to
    # max_cell_bytes. Internal API.
    class SharedStrings < XML::Parser::Handler
      def self.read(package, part, limits:, clock:, source_label:)
        handler = new(part: part, limits: limits, source_label: source_label)
        package.open_part(part) do |io|
          XML::Parser.parse(io, handler, part: part, source_label: source_label, limits: limits, clock: clock)
        end
        handler.strings.freeze
      end

      attr_reader :strings

      def initialize(part:, limits:, source_label:)
        super()
        @part = part
        @source_label = source_label
        @max_count = limits.max_shared_strings
        @max_bytes = limits.max_shared_strings_bytes
        @max_item = limits.max_cell_bytes
        @strings = []
        @bytes = 0
        @item = nil
        @text = nil
        @phonetic = 0
      end

      def start(name, _attributes)
        case name
        when "si" then @item = +""
        when "rPh" then @phonetic += 1
        when "t" then @text = +"" if @item && @phonetic.zero?
        end
      end

      def text(string)
        return unless @text

        @text << string
        check_item(@item.bytesize + @text.bytesize)
      end

      def finish(name)
        case name
        when "t"
          if @text
            @item << @text
            @text = nil
          end
        when "rPh" then @phonetic -= 1
        when "si" then add
        end
      end

      private

      def add
        item = Escapes.decode(@item)
        @item = nil
        check_item(item.bytesize)
        if @max_count && @strings.size >= @max_count
          limit(:max_shared_strings, "The shared-string table has more than #{@max_count} items")
        end
        @bytes += item.bytesize
        limit(:max_shared_strings_bytes, "The shared strings are over #{@max_bytes} bytes") if @max_bytes && @bytes > @max_bytes
        # Interned, so a table that repeats an item holds it once.
        @strings << -item
      end

      def check_item(bytes)
        return unless @max_item && bytes > @max_item

        limit(:max_cell_bytes, "Shared string #{@strings.size} is over the #{@max_item}-byte limit")
      end

      def limit(name, message)
        raise LimitExceededError.new(message, limit: name, source: @source_label, part: @part)
      end
    end
  end
end
