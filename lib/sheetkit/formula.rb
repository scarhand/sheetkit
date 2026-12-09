# frozen_string_literal: true

module SheetKit
  # Formulas for the opt-in evaluator (SPECIFICATION.md, section 6.7):
  # parsing formula text into a tree, and moving a shared formula's
  # references to another cell. Internal API.
  #
  # Formula.parse gives a tree of the node structs below, or the Symbol
  # reason it will not be evaluated (:function, :external, :name or
  # :unsupported). It never raises for any text.
  module Formula
    # The functions SheetKit evaluates, and how many arguments each takes.
    FUNCTIONS = {
      "SUM" => 1..255, "AVERAGE" => 1..255, "MIN" => 1..255, "MAX" => 1..255, "COUNT" => 1..255,
      "ROUND" => 2..2, "IF" => 2..3
    }.freeze
    ERRORS = %w[#DIV/0! #N/A #NAME? #NULL! #NUM! #REF! #VALUE!].freeze
    # Excel's own bounds: formula text of at most 8,192 characters and 64
    # levels of nesting. Longer or deeper text is not evaluated.
    MAX_LENGTH = 8_192
    MAX_NESTING = 64
    # Operators chained or nested more deeply than this (counting the
    # operators) are not evaluated,
    # so that reading a tree never recurses deeper.
    MAX_DEPTH = 1_000
    LAST_ROW = 1_048_576
    LAST_COLUMN = 16_383

    # A number literal: a Float.
    Number = Struct.new(:value)
    # A string literal.
    Text = Struct.new(:value)
    # TRUE or FALSE.
    Bool = Struct.new(:value)
    # An error literal such as "#DIV/0!", or a reference moved off the sheet.
    ErrorValue = Struct.new(:value)
    # An argument left empty, as in IF(A1,,0).
    Missing = Struct.new(:value)
    # One side of a reference: row is 1-based and nil for a whole column,
    # column 0-based and nil for a whole row; the flags are the $ marks.
    Corner = Struct.new(:row, :column, :row_absolute, :column_absolute)
    # A cell (first == last) or a range, on sheet (nil: the formula's own
    # sheet). Whole columns have corners without rows, whole rows corners
    # without columns.
    Reference = Struct.new(:sheet, :first, :last)
    # op is :negate, :plus or :percent.
    Unary = Struct.new(:op, :operand)
    # op is one of BINARY.
    Binary = Struct.new(:op, :left, :right)
    # name is upper case; args are nodes.
    Call = Struct.new(:name, :args)

    BINARY = %w[+ - * / ^ = <> < > <= >=].freeze

    module_function

    # The tree of text, or a reason. functions narrows FUNCTIONS to the
    # names given, upper case.
    def parse(text, functions: FUNCTIONS.keys)
      Parser.new(text, functions).parse
    end

    # tree with its relative references moved by rows and columns, as a
    # shared formula's master is moved to one of its cells. A reference
    # moved off the sheet becomes the error #REF!, as in Excel.
    def move(tree, rows:, columns:)
      case tree
      when Reference then move_reference(tree, rows, columns)
      when Unary then Unary.new(tree.op, move(tree.operand, rows: rows, columns: columns))
      when Binary then Binary.new(tree.op, move(tree.left, rows: rows, columns: columns),
                                  move(tree.right, rows: rows, columns: columns))
      when Call then Call.new(tree.name, tree.args.map { |arg| move(arg, rows: rows, columns: columns) })
      else tree
      end
    end

    def move_reference(reference, rows, columns)
      first = move_corner(reference.first, rows, columns)
      last = move_corner(reference.last, rows, columns)
      return ErrorValue.new("#REF!") unless first && last

      ordered(reference.sheet, first, last)
    end

    # A Reference with its corners in order, each row and column with its
    # own $ mark, as Excel stores B2:A1 as A1:B2. Where the rows (or the
    # columns) are equal, they follow the other axis, so a range in one
    # column keeps its corners whole.
    def ordered(sheet, first, last)
      rows = first.row.to_i <=> last.row.to_i
      columns = first.column.to_i <=> last.column.to_i
      rows = columns if rows.zero?
      columns = rows if columns.zero?
      top, bottom = rows.positive? ? [last, first] : [first, last]
      left, right = columns.positive? ? [last, first] : [first, last]
      Reference.new(sheet,
                    Corner.new(top.row, left.column, top.row_absolute, left.column_absolute),
                    Corner.new(bottom.row, right.column, bottom.row_absolute, right.column_absolute))
    end

    # The nearest double to unsigned decimal text ("57.5", ".5", "1E3"),
    # or nil when it is beyond the largest double. Its size is worked out from the text
    # first, so that no conversion goes out of range (Ruby would warn and
    # quote the text). Below Excel's smallest number (Float::MIN,
    # 2.2250738585072014E-308) it is 0, as Excel makes it.
    def decimal(text)
      mantissa, exponent = text.downcase.split("e", 2)
      whole, fraction = mantissa.split(".", 2)
      fraction = fraction.to_s
      digits = "#{whole}#{fraction}"
      return 0.0 unless digits.match?(/[1-9]/)

      power = exponent_of(exponent) or return 0.0
      return nil if power == :huge

      # The power of ten of the first significant digit.
      leading = whole.sub(/\A0+/, "")
      magnitude = power + (leading.empty? ? -(fraction[/\A0*/].size + 1) : leading.size - 1)
      return nil if magnitude > 308
      return 0.0 if magnitude < -308

      significant = digits.sub(/\A0+/, "")
      exponent = power - fraction.size
      exact = Rational(Integer(significant, 10)) * (Rational(10)**exponent)
      return nil if exact > LARGEST
      return 0.0 if exact < SMALLEST

      # Float() of decimal text is the nearest double; Rational#to_f is not
      # always. The text is in range, so Float() never warns.
      Float("#{significant}e#{exponent}")
    end

    LARGEST = Rational(Float::MAX)
    SMALLEST = Rational(Float::MIN)

    # The exponent as an Integer, :huge for one far above any double, or
    # nil for one far below (the number is then 0).
    def exponent_of(text)
      return 0 if text.nil?

      negative = text.start_with?("-")
      digits = text.delete("+-").sub(/\A0+/, "")
      return (negative ? nil : :huge) if digits.size > 5

      value = digits.empty? ? 0 : Integer(digits, 10)
      negative ? -value : value
    end

    # The number of terms in a tree: references, numbers, strings,
    # booleans, errors, empty arguments, operators and calls.
    def size(tree)
      case tree
      when Unary then 1 + size(tree.operand)
      when Binary then 1 + size(tree.left) + size(tree.right)
      when Call then tree.args.sum(1) { |arg| size(arg) }
      else 1
      end
    end

    def move_corner(corner, rows, columns)
      row = corner.row
      row += rows if row && !corner.row_absolute
      column = corner.column
      column += columns if column && !corner.column_absolute
      return nil if row && !row.between?(1, LAST_ROW)
      return nil if column && !column.between?(0, LAST_COLUMN)

      Corner.new(row, column, corner.row_absolute, corner.column_absolute)
    end
  end
end
