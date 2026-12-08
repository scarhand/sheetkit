# frozen_string_literal: true

require "strscan"

module SheetKit
  module Formula
    # Reads formula text (without a leading "=") into a tree by Excel's
    # precedence (SPECIFICATION.md, section 6.7), or gives the reason it will
    # not be evaluated. The first reason found, left to right, wins.
    #
    # Recursion happens only through parentheses and function calls, which
    # are bounded by MAX_NESTING, so no text can exhaust the stack.
    # Internal API.
    class Parser
      # Raised inside the parser only, to stop at the first reason.
      class Stop < StandardError
        attr_reader :reason

        def initialize(reason)
          @reason = reason
          super(reason.to_s)
        end
      end
      private_constant :Stop

      SPACE = /[ \r\n]+/
      NAME_CHAR = /[\p{L}\p{N}_.\\?]/
      # What may not follow a reference, a name or a number.
      ENDS = /(?![\p{L}\p{N}_.\\?(!\[|$#])/
      CELL = /\$?([A-Za-z]{1,3})\$?(\d{1,7})/
      CELL_RANGE = /(\$?)([A-Za-z]{1,3})(\$?)(\d{1,7})(?::(\$?)([A-Za-z]{1,3})(\$?)(\d{1,7}))?#{ENDS}/
      COLUMN_RANGE = /(\$?)([A-Za-z]{1,3}):(\$?)([A-Za-z]{1,3})#{ENDS}/
      ROW_RANGE = /(\$?)(\d{1,7}):(\$?)(\d{1,7})#{ENDS}/
      NUMBER = /(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?#{ENDS}/
      IDENTIFIER = /[\p{L}_\\][\p{L}\p{N}_.\\?]*/
      ERROR = %r{#(?:DIV/0!|N/A|NAME\?|NULL!|NUM!|REF!|VALUE!)}i
      QUOTED_SHEET = /'((?:[^']|'')+)'/
      R1C1 = /\AR\d*C\d*\z/i
      OPERATORS = /<=|>=|<>|[-+*\/^=<>&]/
      LEVELS = [%w[= <> < > <= >=], %w[+ -], %w[* /], %w[^]].freeze

      def initialize(text, functions)
        @text = text.to_s
        @functions = functions.to_h { |name| [name.to_s.upcase, true] }
        @nesting = 0
      end

      def parse
        return :unsupported if @text.length > MAX_LENGTH || !@text.valid_encoding?

        @scanner = StringScanner.new(@text)
        tree = expression
        skip_space
        stop(:unsupported) unless @scanner.eos?
        stop(:unsupported) if deeper_than?(tree, MAX_DEPTH)
        tree
      rescue Stop => e
        e.reason
      end

      private

      # Whether tree has more than depth levels, counted without recursion,
      # so that what reads the tree later never recurses deeper.
      def deeper_than?(tree, depth)
        level = [tree]
        depth.times do
          level = level.flat_map { |node| children(node) }
          return false if level.empty?
        end
        true
      end

      def children(node)
        case node
        when Unary then [node.operand]
        when Binary then [node.left, node.right]
        when Call then node.args
        else []
        end
      end

      def stop(reason)
        raise Stop, reason
      end

      def next_char
        @scanner.check(/./m) || ""
      end

      def skip_space
        @scanner.skip(SPACE)
      end

      def expression
        binary(0)
      end

      # Left-associative levels, from the comparisons (0) to ^ (3).
      def binary(level)
        return percent if level == LEVELS.size

        left = binary(level + 1)
        loop do
          skip_space
          operator = @scanner.check(OPERATORS)
          stop(:unsupported) if operator == "&"
          break unless operator && LEVELS[level].include?(operator)

          @scanner.pos += operator.bytesize
          left = Binary.new(operator, left, binary(level + 1))
        end
        left
      end

      def percent
        operand = unary
        loop do
          skip_space
          break unless @scanner.skip(/%/)

          operand = Unary.new(:percent, operand)
        end
        operand
      end

      # Negation binds tighter than %, ^ and everything else. The signs are
      # counted, not recursed on.
      def unary
        signs = []
        loop do
          skip_space
          sign = @scanner.scan(/[-+]/) or break
          signs << (sign == "-" ? :negate : :plus)
        end
        signs.reverse.inject(primary) { |operand, sign| Unary.new(sign, operand) }
      end

      def primary
        skip_space
        node = operand
        skip_space
        # A space between two operands is Excel's intersection operator;
        # a # after one is its spill operator.
        stop(:unsupported) if @scanner.check(/[#@{'"\[\p{L}\p{N}_\\$.(]/)
        node
      end

      def operand
        char = next_char
        case char
        when "" then stop(:unsupported)
        when "(" then parenthesised
        when "\"" then text
        when "#" then error
        when "{", "@" then stop(:unsupported)
        when "[" then stop(@scanner.check(/\[\d+\]/) ? :external : :name)
        when "'" then quoted_sheet
        when "$", /\d/, "." then row_range || column_or_cell(nil) || number
        else name_or_reference
        end
      end

      def nested
        @nesting += 1
        stop(:unsupported) if @nesting > MAX_NESTING
        yield
      ensure
        @nesting -= 1
      end

      def parenthesised
        @scanner.pos += 1
        nested do
          node = expression
          skip_space
          # (A1,B1) is Excel's union operator.
          stop(:unsupported) unless @scanner.skip(/\)/)
          node
        end
      end

      def text
        @scanner.scan(/"((?:[^"]|"")*)"/) or stop(:unsupported)
        Text.new(@scanner[1].gsub('""', '"'))
      end

      def error
        value = @scanner.scan(ERROR) or stop(:unsupported)
        ErrorValue.new(value.upcase)
      end

      def number
        value = @scanner.scan(NUMBER) or stop(:unsupported)
        float = value.to_f
        stop(:unsupported) unless float.finite?
        Number.new(float)
      end

      def quoted_sheet
        @scanner.scan(QUOTED_SHEET) or stop(:unsupported)
        name = @scanner[1].gsub("''", "'")
        stop(:external) if @scanner.check(/\|/) || name.include?("[")
        # 'Jan:Feb'!A1 is a reference through several sheets.
        stop(:unsupported) if name.include?(":")
        sheet_reference(name)
      end

      def sheet_reference(sheet)
        stop(:unsupported) unless @scanner.skip(/!/)
        return ErrorValue.new("#REF!") if @scanner.skip(/#REF!/i)

        row_range(sheet) || column_or_cell(sheet) || stop(:unsupported)
      end

      def name_or_reference
        reference = column_or_cell(nil)
        return reference if reference

        name = @scanner.scan(IDENTIFIER) or stop(:unsupported)
        case next_char
        when "!" then return sheet_reference(name)
        when "|" then stop(:external)
        when "[" then stop(:name)
        when "(" then return call(name)
        when "#" then stop(:unsupported)
        end
        stop(:unsupported) if @scanner.check(/:/)
        return Bool.new(name.casecmp?("TRUE")) if name.casecmp?("TRUE") || name.casecmp?("FALSE")

        stop(name.match?(R1C1) ? :unsupported : :name)
      end

      def call(name)
        name = name.upcase
        stop(:function) unless @functions.include?(name) && FUNCTIONS.include?(name)

        @scanner.pos += 1
        args = nested { arguments }
        stop(:unsupported) unless FUNCTIONS.fetch(name).cover?(args.size)
        Call.new(name, args)
      end

      def arguments
        args = []
        skip_space
        return args if @scanner.skip(/\)/)

        loop do
          skip_space
          args << (@scanner.check(/[,)]/) ? Missing.new(nil) : expression)
          skip_space
          next if @scanner.skip(/,/)
          break if @scanner.skip(/\)/)

          stop(:unsupported)
        end
        args
      end

      # A cell, a range of cells or a range of whole columns, or nil with
      # the scanner where it was.
      def column_or_cell(sheet)
        if (match = @scanner.check(CELL_RANGE))
          first = corner(@scanner[2], @scanner[4], @scanner[3], @scanner[1])
          last = @scanner[6] ? corner(@scanner[6], @scanner[8], @scanner[7], @scanner[5]) : first
          return nil unless first && last

          @scanner.pos += match.bytesize
          return range(sheet, first, last)
        end
        return nil unless (match = @scanner.check(COLUMN_RANGE))

        first = corner(@scanner[2], nil, nil, @scanner[1])
        last = corner(@scanner[4], nil, nil, @scanner[3])
        return nil unless first && last

        @scanner.pos += match.bytesize
        range(sheet, first, last)
      end

      def row_range(sheet = nil)
        return nil unless (match = @scanner.check(ROW_RANGE))

        first = corner(nil, @scanner[2], @scanner[1], nil)
        last = corner(nil, @scanner[4], @scanner[3], nil)
        return nil unless first && last

        @scanner.pos += match.bytesize
        range(sheet, first, last)
      end

      # A Corner, or nil when it is off Excel's sheet (then the letters and
      # digits are a name, as Excel reads them).
      def corner(letters, digits, row_dollar, column_dollar)
        column = letters && SheetKit::Reference.column_index(letters)
        row = digits && Integer(digits, 10)
        return nil if column && column > LAST_COLUMN
        return nil if row && !row.between?(1, LAST_ROW)

        Corner.new(row, column, row_dollar == "$", column_dollar == "$")
      end

      # Corners in order, as Excel stores B2:A1 as A1:B2.
      def range(sheet, first, last)
        top, bottom = first.row.to_i <= last.row.to_i ? [first, last] : [last, first]
        left, right = first.column.to_i <= last.column.to_i ? [first, last] : [last, first]
        Reference.new(sheet,
                      Corner.new(top.row, left.column, top.row_absolute, left.column_absolute),
                      Corner.new(bottom.row, right.column, bottom.row_absolute, right.column_absolute))
      end
    end
  end
end
