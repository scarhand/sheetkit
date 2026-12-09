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
      # The start of an R1C1 reference with brackets: R[1]C[1], RC[1], C[1].
      R1C1_PREFIX = /\A(?:R\d*(?:C\d*)?|C\d*)\z/i
      # A workbook before a sheet: [1]Log!A1, [Book.xlsx]Log!A1, [1]!Name.
      EXTERNAL = /\[\d+\]|\[[^\[\]]*\][^\[\]()'"!,]*!/
      EXTERNAL_FUNCTIONS = %w[RTD _XLFN.RTD].freeze
      OPERATORS = /<=|>=|<>|[-+*\/^=<>&]/
      LEVELS = [%w[= <> < > <= >=], %w[+ -], %w[* /], %w[^]].freeze

      def initialize(text, functions)
        @text = text
        @functions = Array(functions).each_with_object({}) do |name, names|
          names[name.to_s.upcase] = true if name.is_a?(String) || name.is_a?(Symbol)
        end
        @nesting = 0
      end

      def parse
        text = utf8(@text)
        return :unsupported if text.nil? || text.length > MAX_LENGTH

        @scanner = StringScanner.new(text)
        tree = expression
        skip_space
        stop(:unsupported) unless @scanner.eos?
        # MAX_DEPTH operators make MAX_DEPTH + 1 levels with the operands.
        stop(:unsupported) if deeper_than?(tree, MAX_DEPTH + 1)
        tree
      rescue Stop => e
        e.reason
      end

      private

      # text in UTF-8, or nil when it is not a String or has no valid
      # UTF-8 form: the patterns are UTF-8, and other encodings would make
      # them raise.
      def utf8(text)
        return nil unless text.is_a?(String)

        text = text.encode(Encoding::UTF_8) unless text.encoding == Encoding::UTF_8
        text.valid_encoding? ? text : nil
      rescue EncodingError
        nil
      end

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
        when "[" then stop(@scanner.check(EXTERNAL) ? :external : :name)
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

      # A number literal as a Float. Its size is worked out from the text
      # first, so that no conversion goes out of range (Ruby would warn and
      # quote the text): above the largest double it is not evaluated, and
      # below Excel's smallest number (Float::MIN, 2.2250738585072014E-308)
      # it is 0, as Excel makes it.
      def number
        value = @scanner.scan(NUMBER) or stop(:unsupported)
        mantissa, exponent = value.downcase.split("e", 2)
        whole, fraction = mantissa.split(".", 2)
        digits = "#{whole}#{fraction}"
        return Number.new(0.0) unless digits.match?(/[1-9]/)

        power = exponent_of(exponent) or return Number.new(0.0)
        stop(:unsupported) if power == :huge
        # The power of ten of the first significant digit.
        leading = whole.sub(/\A0+/, "")
        magnitude = power + (leading.empty? ? -(fraction.to_s[/\A0*/].size + 1) : leading.size - 1)
        stop(:unsupported) if magnitude > 308
        return Number.new(0.0) if magnitude < -308

        exact = Rational(Integer(digits, 10)) * (Rational(10)**(power - fraction.to_s.size))
        stop(:unsupported) if exact > Float::MAX
        return Number.new(0.0) if exact < Float::MIN

        Number.new(exact.to_f)
      end

      # The exponent as an Integer, :huge for one far above any double, or
      # nil for one far below (the number is then 0).
      def exponent_of(text)
        return 0 if text.nil?

        negative = text.start_with?("-")
        digits = text.delete("+-").sub(/\A0+/, "")
        return (negative ? nil : :huge) if digits.size > 5

        negative ? -Integer(digits.empty? ? "0" : digits, 10) : Integer(digits.empty? ? "0" : digits, 10)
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
        when "[" then stop(name.match?(R1C1_PREFIX) ? :unsupported : :name)
        when "(" then return call(name)
        when "#" then stop(:unsupported)
        end
        stop(:unsupported) if @scanner.check(/:/)
        return Bool.new(name.casecmp?("TRUE")) if name.casecmp?("TRUE") || name.casecmp?("FALSE")

        stop(name.match?(R1C1) ? :unsupported : :name)
      end

      def call(name)
        name = name.upcase
        stop(:external) if EXTERNAL_FUNCTIONS.include?(name)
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
          return Formula.ordered(sheet, first, last)
        end
        return nil unless (match = @scanner.check(COLUMN_RANGE))

        first = corner(@scanner[2], nil, nil, @scanner[1])
        last = corner(@scanner[4], nil, nil, @scanner[3])
        return nil unless first && last

        @scanner.pos += match.bytesize
        Formula.ordered(sheet, first, last)
      end

      def row_range(sheet = nil)
        return nil unless (match = @scanner.check(ROW_RANGE))

        first = corner(nil, @scanner[2], @scanner[1], nil)
        last = corner(nil, @scanner[4], @scanner[3], nil)
        return nil unless first && last

        @scanner.pos += match.bytesize
        Formula.ordered(sheet, first, last)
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
    end
  end
end
