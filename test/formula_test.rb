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
    # In one column or row, corners stay whole.
    assert_equal "A1:$A$5", show("$A$5:A1")
    assert_equal "A1:$B1", show("$B1:A1")
    assert_equal "$A1:B$2", show("B$2:$A1")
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
      "SUM((A1,B1))" => :unsupported, "R1C1" => :unsupported, "RC[1]" => :unsupported, "R[1]C[1]" => :unsupported, "C[1]" => :unsupported,
      "R1C1[2]" => :unsupported, "Rate[x]" => :name, "A1#" => :unsupported,
      "@A1" => :unsupported, "'Jan:Feb'!A1" => :unsupported, "Jan:Feb!A1" => :unsupported, "A1:B" => :unsupported,
      "A1:SUM(A2)" => :unsupported, "#SPILL!" => :unsupported, "1A" => :unsupported, "\"open" => :unsupported,
      "ROUND(1)" => :unsupported, "IF(1)" => :unsupported, "SUM()" => :unsupported, "IF(1,2,3,4)" => :unsupported,
      "1+" => :unsupported, "(1" => :unsupported, "1)" => :unsupported, "" => :unsupported, " " => :unsupported,
      "=1" => :unsupported, "1E999" => :unsupported, "Log!" => :unsupported, "Log!Distance" => :unsupported,
      "SUM(1 2)" => :unsupported, "RTD(\"x\",,\"y\")" => :external,
      "_xlfn.RTD(\"x\")" => :external, "[Book.xlsx]Log!A1" => :external, "[1]!Distance" => :external,
      "[Book.xlsx]!Distance" => :external, "[Distance]" => :name, "NOW()+[1]Log!A1" => :function, "[1]Log!A1+NOW()" => :external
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
    assert_kind_of F::Call, F.parse("#{'SUM(' * 64}1#{')' * 64}")
    assert_equal :unsupported, F.parse("#{'SUM(' * 65}1#{')' * 65}")
    assert_kind_of F::Call, F.parse("#{'(SUM(' * 32}1#{'))' * 32}")
    assert_equal :unsupported, F.parse("(#{'(SUM(' * 32}1#{'))' * 32})")
  end

  # Operators chained or nested up to 1,000 deep are read; deeper are not.
  def test_operator_depth
    {
      "+" => ->(count) { Array.new(count + 1, "1").join("+") },
      "-" => ->(count) { "#{'-' * count}1" },
      "%" => ->(count) { "1#{'%' * count}" },
      "^" => ->(count) { Array.new(count + 1, "2").join("^") }
    }.each do |operator, text|
      refute_kind_of Symbol, F.parse(text.call(999)), operator
      refute_kind_of Symbol, F.parse(text.call(1_000)), operator
      assert_equal :unsupported, F.parse(text.call(1_001)), operator
    end
  end

  def test_bounds_of_length_and_text
    assert_equal :unsupported, F.parse("1#{'+1' * 4_096}")
    assert_equal :unsupported, F.parse("\xFF".b.force_encoding("UTF-8"))
    assert_equal :unsupported, F.parse("A1:#{'B' * 9_000}")
  end

  # Text in another encoding is read in UTF-8 when it has a UTF-8 form;
  # anything that is not a String is not a formula.
  def test_encodings_and_inputs
    assert_equal "A1", show("A1".b)
    assert_equal :unsupported, F.parse("\xC3\xA9".b)
    assert_equal "(+ A1 1.0)", show("A1+1".encode("UTF-16LE"))
    assert_equal "(+ A1 1.0)", show("A1+1".encode("UTF-32BE"))
    assert_equal :name, F.parse("caf\xE9".dup.force_encoding("Windows-1252"))
    assert_equal :name, F.parse("\x82\xA0".dup.force_encoding("Shift_JIS"))
    [nil, 5, ["A1"], Object.new, :A1].each { |input| assert_equal :unsupported, F.parse(input), input.inspect }
    assert_equal "(SUM A1)", show("SUM(A1)", functions: "SUM")
    assert_equal :function, F.parse("SUM(A1)", functions: [nil, 5, Object.new])
  end

  # Number literals: sizes are worked out before converting, so nothing
  # warns; beyond the largest double is not evaluated, below Excel's
  # smallest number is 0.
  def test_number_sizes
    old = $VERBOSE
    $VERBOSE = true
    %w[1E999 1e309 1E99999999999999 1e-324 1e-999 1E-99999999999999 0.0000001e-310 1e-310].each do |text|
      assert_silent { F.parse(text) }
    end
  ensure
    $VERBOSE = old
  end

  def test_number_values
    assert_equal :unsupported, F.parse("1e309")
    assert_equal :unsupported, F.parse("1.8e308")
    assert_equal :unsupported, F.parse("1E99999999999999")
    assert_equal "1.7976931348623157e+308", show("1.7976931348623157e308")
    assert_equal "2.2250738585072014e-308", show("2.2250738585072014e-308")
    %w[2.2e-308 1e-310 1e-324 1e-999 1E-99999999999999 0.0000001e-301].each { |text| assert_equal "0.0", show(text), text }
    assert_equal "0.0", show("0E99999999999999")
    assert_equal "0.0", show("000.000")
    assert_equal "123.0", show("000123")
    assert_equal "0.000123", show("0.000123")
    assert_equal "1.5e+300", show("0.0015e303")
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
    # Corners with mixed $ marks stay in order.
    assert_equal "$A$5:A11", moved.call("$A$5:A1", 10, 0)
    assert_equal "A$5:$A11", moved.call("$A1:A$5", 10, 0)
    assert_equal "$B1:D1", moved.call("$B1:A1", 0, 3)
    assert_equal "B$2:$D$5", moved.call("$D$5:A$2", 0, 1)
  end

  NODES = [F::Number, F::Text, F::Bool, F::ErrorValue, F::Missing, F::Reference, F::Unary, F::Binary, F::Call].freeze

  # Any text, in any encoding, gives a tree or a reason, never an exception;
  # moving any tree gives a tree with its ranges in order.
  def test_never_raises
    pieces = ["A1", "$B$2", "B:B", "2:2", "Log!", "'Q 1'!", "SUM(", "IF(", "ROUND(", "NOW(", "RTD(", "(", ")", ",", ":",
              "+", "-", "*", "/", "^", "%", "&", "=", "<>", "<=", "<", " ", "\t", "\"x\"", "\"", "'", "1", "1.5", "1E3",
              "1e309", "1e-310", "E", "#REF!", "#", "{", "}", "[1]", "[Book]", "[", "]", "@", "|", "!", "$", ".", "TRUE",
              "é", "\n", "_xlfn.", "XFD1048577", "R[1]C", "\xFF".b, "\xE9".b]
    random = Random.new(20_261_208)
    3_000.times do
      text = Array.new(random.rand(1..12)) { pieces[random.rand(pieces.size)] }.map(&:b).join
      text = text.dup.force_encoding("UTF-8") if random.rand(2).zero?
      result = F.parse(text)
      assert(REASONS.include?(result) || NODES.include?(result.class), text.inspect)
      next if result.is_a?(Symbol)

      moved = F.move(result, rows: random.rand(-5..5), columns: random.rand(-5..5))
      assert ordered?(moved), text.inspect
    end
  end


  # Review of PR #11, finding 1: number text gives the nearest double.
  def test_decimal_is_the_nearest_double
    assert_equal 409.33583057693244, F.decimal("409.33583057693244")
    assert_equal 1.94e-199, F.decimal("194e-201")
    assert_equal 6.9e-144, F.decimal("690e-146")
    assert_equal 0.0, F.decimal("2.2250738585072011e-308"), "below Float::MIN, exactly"
    assert_equal Float::MIN, F.decimal("2.2250738585072014e-308")
    assert_equal 409.33583057693244, F.parse("409.33583057693244").value
    random = Random.new(20_261_209)
    10_000.times do
      number = [random.rand * (10**random.rand(-300..300)), random.bytes(8).unpack1("D")].sample(random: random).abs
      next unless number.finite? && number >= Float::MIN

      assert_equal number, F.decimal(number.to_s.sub("e+", "e")), number.to_s
    end
  end

  private

  # Every range in tree has its first corner above and left of its last.
  def ordered?(tree)
    case tree
    when F::Reference
      tree.first.row.to_i <= tree.last.row.to_i && tree.first.column.to_i <= tree.last.column.to_i
    when F::Unary then ordered?(tree.operand)
    when F::Binary then ordered?(tree.left) && ordered?(tree.right)
    when F::Call then tree.args.all? { ordered?(_1) }
    else true
    end
  end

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
