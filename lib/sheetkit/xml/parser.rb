# frozen_string_literal: true

require "nokogiri"

module SheetKit
  module XML
    # Reads one XML part of a workbook with Nokogiri's SAX parser and hands
    # its elements to a Handler, by local name: SpreadsheetML's transitional
    # and strict namespaces name the same elements (SPECIFICATION.md, 5.3).
    #
    # Refuses a DTD (UnsafeContentError): SpreadsheetML never needs one, and
    # it is where entities are declared. Entities are never replaced, and a
    # reference to one declared anyway is refused too. Element nesting and
    # the number of elements are held to Limits#max_depth and #max_elements,
    # and the time to #max_seconds, through the pass's Clock: checked every
    # CLOCK_ELEMENTS elements, after each element that ends at depth
    # CLOCK_DEPTH or less (a row, a column range, a number format), and when
    # the part ends.
    # Errors give the line and column in the part. Internal API.
    module Parser
      # Carries an exception raised by the caller's block out of the parser
      # unchanged: it is the caller's, not a problem with the file.
      class Passthrough < Exception # rubocop:disable Lint/InheritException
        attr_reader :original

        def initialize(original)
          @original = original
          super("passthrough")
        end
      end

      module_function

      def parse(io, handler, part:, source_label:, limits: Limits::DEFAULT, clock: nil)
        guard = Guard.new(io, part: part, source_label: source_label)
        document = Document.new(handler, part: part, source_label: source_label, limits: limits, clock: clock)
        Nokogiri::XML::SAX::Parser.new(document).parse_io(guard) do |context|
          context.replace_entities = false
          context.recovery = false
          document.context = context
        end
        raise guard.error if guard.error

        clock&.check!(source: source_label, part: part)
        handler
      rescue Passthrough => e
        raise e.original
      rescue Error
        # A refusal while reading ends the input early, which libxml2 then
        # reports as malformed XML: the refusal is the cause.
        raise guard&.error || $!
      rescue StandardError => e
        raise guard.error if guard&.error

        raise InvalidFileError.new("The part cannot be read as XML (#{e.class.name})", source: source_label, part: part,
                                                                                       **document&.position.to_h)
      end

      # Receives a part's elements. Subclasses override what they need.
      class Handler
        def start(_name, _attributes); end
        def text(_string); end
        def finish(_name); end
      end

      # The SAX document: turns Nokogiri's callbacks into Handler calls.
      class Document < Nokogiri::XML::SAX::Document
        attr_writer :context

        # The clock is checked every CLOCK_ELEMENTS elements.
        CLOCK_ELEMENTS = 4096
        CLOCK_DEPTH = 3

        def initialize(handler, part:, source_label:, limits:, clock: nil)
          super()
          @clock = clock
          @handler = handler
          @part = part
          @source_label = source_label
          @max_depth = limits.max_depth
          @max_elements = limits.max_elements
          @depth = 0
          @elements = 0
        end

        # line: and column: of the parser in the part, as far as known.
        def position
          return {} unless @context

          { line: @context.line, column: @context.column }.reject { |_, value| value.nil? || value.zero? }
        rescue StandardError
          {}
        end

        def start_element_namespace(name, attrs = [], _prefix = nil, _uri = nil, _namespaces = [])
          @depth += 1
          @elements += 1
          limit(:max_depth, "Elements nest more than #{@max_depth} deep") if @max_depth && @depth > @max_depth
          limit(:max_elements, "More than #{@max_elements} elements") if @max_elements && @elements > @max_elements
          check_clock if @clock && (@elements % CLOCK_ELEMENTS).zero?

          attributes = {}
          attrs.each { |attribute| attributes[attribute.localname] = attribute.value }
          @handler.start(name, attributes)
        end

        def end_element_namespace(name, _prefix = nil, _uri = nil)
          depth = @depth
          @depth -= 1
          @handler.finish(name)
          check_clock if @clock && depth <= CLOCK_DEPTH
        end

        def characters(string)
          @handler.text(string)
        end

        def cdata_block(string)
          @handler.text(string)
        end

        # Nokogiri calls this for a reference to an entity declared in a DTD,
        # never for the five predefined entities or character references.
        def reference(_name, _content)
          raise UnsafeContentError.new("A reference to a DTD entity", source: @source_label, part: @part, **position)
        end

        # libxml2's message names the problem; it never quotes the part's text
        # beyond a name, and is cut short to be safe.
        def error(message)
          raise InvalidFileError.new("Malformed XML: #{message.to_s.strip[0, 120]}", source: @source_label,
                                                                                    part: @part, **position)
        end

        def warning(_message); end

        private

        # The position is found only once the time is up.
        def check_clock
          @clock.exceeded!(source: @source_label, part: @part, **position) if @clock.exceeded?
        end

        def limit(name, message)
          raise LimitExceededError.new(message, limit: name, source: @source_label, part: @part, **position)
        end
      end

      # The IO Nokogiri reads from. It refuses a DTD in the prolog before
      # anything reaches libxml2, and keeps errors raised while reading,
      # which Nokogiri would swallow, for #parse to raise.
      class Guard
        CHUNK_BYTES = 64 * 1024
        # The prolog of a real part is a declaration of a few dozen bytes.
        MAX_PROLOG_BYTES = 64 * 1024

        attr_reader :error

        def initialize(io, part:, source_label:)
          @io = io
          @part = part
          @source_label = source_label
          @pending = nil
          @error = nil
        end

        def read(length, _buffer = nil)
          return nil if @error

          @pending ||= prolog
          return nil if @error

          unless @pending.empty?
            data = @pending.byteslice(0, length)
            @pending = @pending.byteslice(length..) || "".b
            return data
          end
          @io.read(length)
        rescue Error => e
          @error ||= e
          nil
        end

        private

        def prolog
          buffer = "".b
          loop do
            chunk = @io.read(CHUNK_BYTES)
            buffer << chunk if chunk
            result = Prolog.scan(buffer, complete: chunk.nil?)
            if result == :unsafe || (result != :more && doctype?(buffer, result))
              @error = UnsafeContentError.new("The part declares a DTD", source: @source_label, part: @part)
              return "".b
            end
            if result == :more && buffer.bytesize > MAX_PROLOG_BYTES
              @error = InvalidFileError.new("The part's prolog is too long", source: @source_label, part: @part)
              return "".b
            end
            return buffer unless result == :more
          end
        end

        # Any document type declaration, with or without an internal subset
        # (SPECIFICATION.md, section 8). Prolog.scan reports positions in
        # its UTF-8 copy of a UTF-16 prolog.
        def doctype?(buffer, position)
          text = Prolog.utf16(buffer) || buffer
          text.byteslice(0, position).to_s.include?("<!DOCTYPE")
        end
      end
    end
  end
end
