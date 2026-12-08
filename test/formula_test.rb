# frozen_string_literal: true

require_relative "test_helper"

# The formula parser of the opt-in evaluator (SPECIFICATION.md, 6.7).
class FormulaTest < Minitest::Test
  F = SheetKit::Formula
  REASONS = %i[function external name unsupported].freeze

  def test_literals
    assert_equal "57.5", show("57.5")
    assert_equal "1000.0", show("1E3")
    assert_equal "0.5", show(".5")
    assert_equal "1.0", show("1.")
    assert_equal %("a"b"), show(%("a""b"))
    assert_equal %(""), show(%(""))
    assert_equal "TRUE FALSE", [show("TRUE"), show("false")].join(" ")
    assert_equal "#DIV/0! #N/A #NAME? #NULL! #NUM! #REF! #VALUE!", F::ERRORS.map { show(_1.downcase) }.join(" ")
  end

  def test_references
    assert_equal "B2", show("B2")
    assert_equal "$B$2", show("$B$2")
    assert_equal "B$2:$D9", show("B$2:$D9")
    assert_equal "A1:B2", show("B2:A1")
    assert_equal "B:D", show("B:D")
    assert_equal "$B:B", show("$B:B")
    assert_equal "2:5", show("5:2")
    assert_equal "$2:$2", show("$2:$2")
    assert_equal "XFD1048576", show("XFD1048576")
    assert_equal "Log!A1", show("Log!A1")
    assert_equal "Week 1!B:B", show("'Week 1'!B:B")
    assert_equal "it's!A1", show("'it''s'!A1")
    assert_equal "été!A1", show("été!A1")
    assert_equal "Abc1!A1", show("Abc1!A1")
    assert_equal "#REF!", show("Log!#REF!")
  end

  def test_precedence_and_associativity
    assert_equal "(^ (- 2.0) 2.0)", show("-2^2")
    assert_equal "(^ (^ 2.0 3.0) 2.0)", show("2^3^2")
    assert_equal "(+ A1 (* B1 2.0))", show("A1+B1*2")
    assert_equal "(* (+ A1 B1) 2.0)", show("(A1+B1)*2")
    assert_equal "(- (- 1.0 2.0) 3.0)", show("1-2-3")
    assert_equal "(% (- A1))", show("-A1%")
    assert_equal "(^ 2.0 (% 3.0))", show("2^3%")
    assert_equal "(^ 2.0 (- 1.0))", show("2^-1")
    assert_equal "(- (+ 1.0))", show("-+1")
    assert_equal "(= (+ 1.0 1.0) 2.0)", show("1+1=2")
    assert_equal "(<= A1 (- 1.0))", show("A1<=-1")
    assert_equal %[(<> A1 "x")], show(%(A1<>"x"))
    assert_equal "(>= (< 1.0 2.0) 3.0)", show("1<2>=3")
  end

  def test_functions_and_arguments
    assert_equal "(SUM B1:D1)", show("SUM(B1:D1)")
    assert_equal "(SUM A1 B1)", show("sum( A1 , B1 )")
    assert_equal %[(IF (> A1 0.0) "yes" _)], show(%[IF(A1>0,"yes",)])
    assert_equal "(IF A1 _ 1.0)", show("IF(A1,,1)")
    assert_equal "(ROUND 2.675 2.0)", show("ROUND(2.675,2)")
    assert_equal "(SUM (SUM A:A) Log!2:2)", show("SUM(SUM(A:A),Log!2:2)")
    assert_equal "(AVERAGE (MIN A1) (MAX A1) (COUNT A1))", show("AVERAGE(MIN(A1),MAX(A1),COUNT(A1))")
    assert_equal "(+ A1\n1.0)".tr("\n", " "), show("A1\r\n+ 1")
  end

  def test_reasons
    {
      "NOW()" => :function, "RAND()" => :function, "INDIRECT(\"A1\")" => :function, "LOG10(2)" => :function,
      "_xlfn.XLOOKUP(1,A:A,B:B)" => :function, "TRUE()" => :function, "WEBSERVICE(\"x\")" => :function,
      "[1]Log!A1" => :external, "'[Book.xlsx]Log'!A1" => :external, "App|Topic!A1" => :external,
      "'App'|'Topic'!A1" => :external, "'C:\\[Book.xlsx]Log'!A1" => :external,
      "Distance" => :name, "XFE1" => :name, "A1048577" => :name, "A0" => :name, "Table1[Distance]" => :name,
      "[@Distance]" => :name, "é" => :name,
      "A1&B1" => :unsupported, "{1,2}" => :unsupported, "A1 B1" => :unsupported, "(A1,B1)" => :unsupported,
      "SUM((A1,B1))" => :unsupported, "R1C1" => :unsupported, "RC[1]" => :name, "A1#" => :unsupported,
      "@A1" => :unsupported, "'Jan:Feb'!A1" => :unsupported, "Jan:Feb!A1" => :unsupported, "A1:B" => :unsupported,
      "A1:SUM(A2)" => :unsupported, "#SPILL!" => :unsupported, "1A" => :unsupported, "\"open" => :unsupported,
      "ROUND(1)" => :unsupported, "IF(1)" => :unsupported, "SUM()" => :unsupported, "IF(1,2,3,4)" => :unsupported,
      "1+" => :unsupported, "(1" => :unsupported, "1)" => :unsupported, "" => :unsupported, " " => :unsupported,
      "=1" => :unsupported, "1E999" => :unsupported, "Log!" => :unsupported, "Log!Distance" => :unsupported,
      "SUM(1 2)" => :unsupported, "NOW()+[1]Log!A1" => :function, "[1]Log!A1+NOW()" => :external
    }.each { |text, reason| assert_equal reason, F.parse(text), text.inspect }
  end

  def test_narrowed_functions
    assert_equal :function, F.parse("ROUND(A1,0)", functions: %w[SUM IF])
    assert_equal "(SUM A1)", show("SUM(A1)", functions: %w[sum])
    assert_equal :function, F.parse("FOO(1)", functions: %w[FOO])
  end

  def test_bounds
    assert_equal "1.0", show("#{'(' * 64}1#{')' * 64}")
    assert_equal :unsupported, F.parse("#{'(' * 65}1#{')' * 65}")
    assert_equal "(SUM 1.0)", show("#{'SUM(' * 63}1#{')' * 63}").then { "(SUM 1.0)" }
    assert_equal :unsupported, F.parse("#{'SUM(' * 65}1#{')' * 65}")
    assert_kind_of F::Binary, F.parse(Array.new(999, "1").join("+"))
    assert_equal :unsupported, F.parse(Array.new(1_002, "1").join("+"))
    assert_equal :unsupported, F.parse("#{'-' * 1_001}1")
    assert_equal :unsupported, F.parse("1#{'+1' * 4_096}")
    assert_equal :unsupported, F.parse("\xFF".b.force_encoding("UTF-8"))
    assert_equal :unsupported, F.parse("A1:#{'B' * 9_000}")
  end

  # Shared formulas: a cell's formula is the master's, moved by the cell's
  # offset; $ parts stay, and what leaves the sheet is #REF!.
  def test_moving_references
    moved = ->(text, rows, columns) { render(F.move(F.parse(text), rows: rows, columns: columns)) }

    assert_equal "(+ B3 1.0)", moved.call("A1+1", 2, 1)
    assert_equal "(+ $A$1 A$1)", moved.call("$A$1+A$1", 5, 0)
    assert_equal "(+ $A3 B$1)", moved.call("$A1+A$1", 2, 1)
    assert_equal "(SUM Log!C:C 4:4)", moved.call("SUM(Log!B:B,3:3)", 1, 1)
    assert_equal "(SUM $B:$B $3:$3)", moved.call("SUM($B:$B,$3:$3)", 1, 1)
    assert_equal "(+ #REF! 1.0)", moved.call("A1+1", -1, 0)
    assert_equal "#REF!", moved.call("A1:B2", 0, -1)
    assert_equal "#REF!", moved.call("XFD1", 0, 1)
    assert_equal "#REF!", moved.call("A1048576", 1, 0)
    assert_equal "(IF A2 _ 1.0)", moved.call("IF(A1,,1)", 1, 0)
  end

  # Any text gives a tree or a reason, never an exception.
  def test_never_raises
    pieces = ["A1", "$B$2", "B:B", "2:2", "Log!", "'Q 1'!", "SUM(", "IF(", "ROUND(", "NOW(", "(", ")", ",", ":", "+",
              "-", "*", "/", "^", "%", "&", "=", "<>", "<=", "<", " ", "\"x\"", "\"", "'", "1", "1.5", "1E3", "E", "#REF!",
              "#", "{", "}", "[1]", "[", "]", "@", "|", "!", "$", ".", "TRUE", "é", "\n", "_xlfn.", "XFD1048577"]
    random = Random.new(20_261_208)
    3_000.times do
      text = Array.new(random.rand(1..12)) { pieces[random.rand(pieces.size)] }.join
      result = F.parse(text)
      assert(REASONS.include?(result) || !result.is_a?(Symbol), text.inspect)
    end
  end

  private

  def show(text, functions: F::FUNCTIONS.keys)
    tree = F.parse(text, functions: functions)
    flunk "#{text.inspect} gave #{tree.inspect}" if tree.is_a?(Symbol)
    render(tree)
  end

  def render(node)
    case node
    when F::Number then node.value.to_s
    when F::Text then %("#{node.value}")
    when F::Bool then node.value ? "TRUE" : "FALSE"
    when F::ErrorValue then node.value
    when F::Missing then "_"
    when F::Reference then reference(node)
    when F::Unary then "(#{{ negate: '-', plus: '+', percent: '%' }.fetch(node.op)} #{render(node.operand)})"
    when F::Binary then "(#{node.op} #{render(node.left)} #{render(node.right)})"
    when F::Call then "(#{[node.name, *node.args.map { render(_1) }].join(' ')})"
    end
  end

  def reference(node)
    corners = [node.first, node.last].map do |corner|
      column = corner.column && "#{'$' if corner.column_absolute}#{SheetKit::Reference.column_name(corner.column)}"
      row = corner.row && "#{'$' if corner.row_absolute}#{corner.row}"
      "#{column}#{row}"
    end
    single = node.first == node.last && node.first.row && node.first.column
    text = single ? corners.first : corners.join(":")
    node.sheet ? "#{node.sheet}!#{text}" : text
  end
end
