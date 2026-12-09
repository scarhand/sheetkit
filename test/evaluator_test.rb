# frozen_string_literal: true

require_relative "test_helper"

# The evaluator of the opt-in formula evaluation (SPECIFICATION.md, 6.7),
# over cells given in a Store.
class EvaluatorTest < Minitest::Test
  F = SheetKit::Formula
  E = F::Evaluator

  # Builds a store from { "Log" => { "A1" => value or "=formula" } }; the
  # sheets have their indexes in that order.
  def store(sheets)
    @names = sheets.keys
    store = F::Store.new(@names)
    sheets.each_with_index do |(_name, cells), sheet|
      cells.each do |reference, value|
        row, column = SheetKit::Reference.parse(reference)
        if value.is_a?(String) && value.start_with?("=")
          store.add_formula(sheet, row, column, F.parse(value[1..]))
        else
          store.add(sheet, row, column, value)
        end
      end
    end
    store
  end

  # The value or reason of formula in Log!XFD1048576, over cells of Log.
  # options holds sheets: (more sheets) and limits: (for the Evaluator),
  # not as keywords, so that cells can be given without braces.
  def eval(formula, cells = {}, options = {})
    sheets = options.fetch(:sheets, {})
    evaluator = E.new(store({ "Log" => cells.merge("XFD1048576" => "=#{formula}") }.merge(sheets)),
                      **options.fetch(:limits, {}))
    result(evaluator, "Log", "XFD1048576")
  end

  # sheet is a name of the store built last.
  def result(evaluator, sheet, reference)
    row, column = SheetKit::Reference.parse(reference)
    result = evaluator.result(@names.index(sheet), row, column)
    result.reason || shown(result.value)
  end

  def shown(value)
    value.is_a?(F::ErrorValue) ? value.value : value
  end

  def test_literals_and_references
    assert_equal 57.5, eval("57.5")
    assert_equal "kg", eval(%("kg"))
    assert_equal true, eval("TRUE")
    assert_equal "#N/A", eval("#N/A")
    assert_equal 5.0, eval("A1", "A1" => 5)
    assert_equal "x", eval("A1", "A1" => "x")
    assert_equal 0.0, eval("A1"), "an empty cell gives 0"
    assert_equal 7.0, eval("Week!B2", {}, sheets: { "Week" => { "B2" => 7 } })
    assert_equal 7.0, eval("'week'!B2", {}, sheets: { "Week" => { "B2" => 7 } }), "sheet names ignore case"
    assert_equal :unsupported, eval("Nope!A1")
    assert_equal :unsupported, eval("A1:A3+1", "A1" => 1)
    assert_equal :unsupported, eval("A1:A3")
    assert_equal :unsupported, eval("A1", "A1" => F::Store::UNSUPPORTED)
    assert_equal "#REF!", eval("#REF!+1")
  end

  def test_arithmetic
    assert_equal 4.0, eval("-2^2")
    assert_equal(-4.0, eval("0-2^2"))
    assert_equal 64.0, eval("2^3^2")
    assert_equal 0.5, eval("50%")
    assert_equal 7.0, eval("1+2*3")
    assert_equal 0.30000000000000004, eval("0.1+0.2")
    assert_equal 0.0, eval("-0")
    assert_equal 0.0, eval("0*-1")
    assert_equal 3.0, eval("A1+1", "A1" => 2)
    assert_equal 1.0, eval("A1+1"), "empty is 0"
    assert_equal 2.0, eval("TRUE+1")
    assert_equal 13.5, eval(%(" 12.5 "+1))
    assert_equal(-11.5, eval(%("-12.5"+1)))
    assert_equal 1001.0, eval(%("1E3"+1))
    assert_equal "a", eval(%(+"a"))
    assert_equal "x", eval("+A1", "A1" => "x")
  end

  def test_arithmetic_errors
    assert_equal "#DIV/0!", eval("1/0")
    assert_equal "#DIV/0!", eval("1/A1")
    assert_equal "#DIV/0!", eval("0^-1")
    assert_equal "#NUM!", eval("0^0")
    assert_equal "#NUM!", eval("(-8)^(1/3)")
    assert_equal(-2.0, eval("(-8)^(1)*2/8*8/8"))
    assert_equal "#NUM!", eval("1E308*10")
    assert_equal "#NUM!", eval("10^400")
    assert_equal "#N/A", eval("#N/A+#DIV/0!")
    assert_equal "#DIV/0!", eval("1/0+#N/A"), "the first error, left to right"
    assert_equal "#VALUE!", eval("A1*2", "A1" => F::ErrorValue.new("#VALUE!"))
  end

  # Text Excel would read by the language is not evaluated.
  def test_locale_text
    %w[1,5 50% 8-12-2026 €12 1:30 abc TRUE].push("").each do |text|
      assert_equal :unsupported, eval("A1+1", "A1" => text), text
    end
    assert_equal :unsupported, eval(%("1e999"+0))
  end

  def test_comparisons
    assert_equal true, eval("1<2")
    assert_equal true, eval(%(2<"a")), "numbers before text"
    assert_equal true, eval(%("z"<TRUE)), "text before booleans"
    assert_equal true, eval("FALSE<TRUE")
    assert_equal true, eval(%("Kg"="kG"))
    assert_equal true, eval(%("ÉTÉ"="été"))
    assert_equal true, eval(%("abc"<"ABD"))
    assert_equal true, eval(%("Run 10"<>"run 2"))
    assert_equal true, eval(%(A1=0))
    assert_equal true, eval(%(A1=""))
    assert_equal true, eval(%(A1=FALSE))
    assert_equal true, eval(%(A1=B1))
    assert_equal false, eval(%(A1<0))
    assert_equal "#N/A", eval("#N/A=1")
    assert_equal "#N/A", eval("1=#N/A")
    assert_equal false, eval("0.1+0.2=0.4")
  end

  def test_comparisons_not_evaluated
    assert_equal :unsupported, eval("0.1+0.2=0.3"), "equal to 15 digits but not exactly"
    assert_equal :unsupported, eval(%("a-b"<"ab"))
    assert_equal :unsupported, eval(%("é"<"f"))
    assert_equal :unsupported, eval(%("it's">"its"))
  end

  def test_aggregates
    cells = { "A1" => 1, "A2" => 2, "A3" => "x", "A4" => true, "B1" => 10, "C5" => 4 }

    assert_equal 13.0, eval("SUM(A1:B2)", cells)
    assert_equal 17.0, eval("SUM(A:C)", cells)
    assert_equal 13.0, eval("SUM(1:1,A2)", cells)
    assert_equal 3.0, eval("SUM(A1:A4)", cells), "text and booleans in ranges are skipped"
    assert_equal 4.0, eval("SUM(A1:A4,TRUE)", cells), "a boolean given directly counts"
    assert_equal 6.5, eval(%(SUM(A1:A2,"3.5")), cells)
    assert_equal :unsupported, eval(%(SUM(A1:A2,"3,5")), cells)
    assert_equal :unsupported, eval("SUM(A1,)", cells)
    assert_equal 1.5, eval("AVERAGE(A1:A4)", cells)
    assert_equal "#DIV/0!", eval("AVERAGE(D1:D9)", cells)
    assert_equal 1.0, eval("MIN(A:A)", cells)
    assert_equal 10.0, eval("MAX(A1:B9)", cells)
    assert_equal 0.0, eval("MAX(D1:D9)", cells)
    assert_equal 0.0, eval("MIN(D:D)", cells)
    assert_equal 2.0, eval("COUNT(A1:A4)", cells)
    assert_equal 4.0, eval(%(COUNT(A1:A4,TRUE,"7")), cells)
    assert_equal 0.30000000000000004, eval("SUM(0.1,0.2)"), "one addition at a time"
    assert_equal "#NUM!", eval("SUM(1E308,1E308,-1E308)"), "added one at a time, the total overflows"
  end

  def test_errors_in_aggregates
    cells = { "A1" => 1, "A2" => F::ErrorValue.new("#N/A"), "B1" => F::ErrorValue.new("#DIV/0!") }

    assert_equal "#DIV/0!", eval("SUM(A1:B2)", cells), "row by row: B1 comes before A2"
    assert_equal "#N/A", eval("SUM(A:A,B1)", cells)
    assert_equal 1.0, eval("COUNT(A1:B2,#N/A)", cells)
    assert_equal "#N/A", eval("MAX(1,#N/A)")
  end

  def test_round
    assert_equal 2.68, eval("ROUND(2.675,2)")
    assert_equal(-2.68, eval("ROUND(-2.675,2)"))
    assert_equal 3.0, eval("ROUND(2.5,0)")
    assert_equal 1200.0, eval("ROUND(1234,-2)")
    assert_equal 1.2, eval("ROUND(1.23,1.9)"), "digits truncate"
    assert_equal 1.0, eval("ROUND(1.23,-0.5)")
    assert_equal 1.23, eval("ROUND(1.23,500)")
    assert_equal 0.0, eval("ROUND(1.23,-500)")
    assert_equal 1.0, eval("ROUND(TRUE,0)")
    assert_equal "#N/A", eval("ROUND(#N/A,0)")
    assert_equal :unsupported, eval("ROUND(1.5,)")
    assert_equal :unsupported, eval("ROUND(A1:A2,0)")
  end

  def test_if
    assert_equal "yes", eval(%(IF(1,"yes","no")))
    assert_equal "no", eval(%(IF(0,"yes","no")))
    assert_equal "no", eval(%(IF(A1,"yes","no"))), "empty is false"
    assert_equal "no", eval(%(IF(,"yes","no"))), "an empty condition is false"
    assert_equal false, eval(%(IF(0,"yes")))
    assert_equal 0.0, eval(%(IF(0,"yes",)))
    assert_equal 0.0, eval("IF(1,,2)")
    assert_equal "#N/A", eval("IF(#N/A,1,2)")
    assert_equal :unsupported, eval(%(IF("TRUE",1,2)))
    assert_equal :unsupported, eval("IF(A1:A2,1,2)")
    assert_equal 0.0, eval("IF(1,B1)"), "an empty cell as the result gives 0"
    assert_equal 1.0, eval("IF(1,1,1/0)"), "the branch not taken is not evaluated"
  end

  def test_reasons_from_the_parser
    assert_equal :function, eval("NOW()")
    assert_equal :external, eval("[1]Log!A1")
    assert_equal :name, eval("Distance")
  end

  def test_dependencies
    store = store("Log" => { "A1" => 2, "A2" => "=A1*2", "A3" => "=A2+A1", "B1" => "=SUM(A1:A3)",
                             "C1" => "=NOW()", "C2" => "=C1+1", "C3" => "=SUM(C1:C2)" })
    evaluator = E.new(store)

    assert_equal 12.0, result(evaluator, "Log", "B1")
    assert_equal 4.0, result(evaluator, "Log", "A2")
    assert_equal 6.0, result(evaluator, "Log", "A3")
    assert_equal :function, result(evaluator, "Log", "C1")
    assert_equal :dependency, result(evaluator, "Log", "C2")
    assert_equal :dependency, result(evaluator, "Log", "C3")
    assert_nil evaluator.result(0, 1, 0), "a stored value is not a formula to evaluate"
    assert_nil evaluator.result(5, 1, 0)
  end

  def test_forward_and_cross_sheet_dependencies
    store = store("Log" => { "A1" => "=Week!A5+A9", "A9" => "=1+1" }, "Week" => { "A5" => "=Log!A9*10" })

    assert_equal 22.0, result(E.new(store), "Log", "A1")
  end

  def test_circular_references
    store = store("Log" => { "A1" => "=A1+1", "B1" => "=B2", "B2" => "=B3", "B3" => "=B1", "C1" => "=B2+1",
                             "D1" => "=IF(1,1,D1)", "E1" => "=IF(E2,1,2)", "E2" => "=E1" })
    evaluator = E.new(store)

    assert_equal :circular, result(evaluator, "Log", "A1")
    assert_equal :dependency, result(evaluator, "Log", "C1")
    assert_equal %i[circular circular circular], %w[B1 B2 B3].map { result(evaluator, "Log", _1) }
    assert_equal 1.0, result(evaluator, "Log", "D1"), "a loop through a branch not taken is not one"
    assert_equal :circular, result(evaluator, "Log", "E1")
  end

  # Order does not change results: each cell is asked for first in turn.
  def test_order_does_not_matter
    cells = { "A1" => "=B1+C1", "B1" => "=C1*2", "C1" => 3, "D1" => "=D2", "D2" => "=D1", "E1" => "=D1+A1" }
    expected = { "A1" => 9.0, "B1" => 6.0, "D1" => :circular, "D2" => :circular, "E1" => :dependency }
    expected.each_key do |first|
      evaluator = E.new(store("Log" => cells))
      result(evaluator, "Log", first)
      expected.each { |reference, value| assert_equal value, result(evaluator, "Log", reference), "#{first}, #{reference}" }
    end
  end

  def test_depth_limit
    cells = (1..100).to_h { |row| ["A#{row}", "=A#{row + 1}+1"] }.merge("A101" => 0)

    # A100 is 99 levels below A1.
    assert_equal 100.0, result(E.new(store("Log" => cells), max_depth: 99), "Log", "A1")
    limited = E.new(store("Log" => cells), max_depth: 98)
    assert_equal :dependency, result(limited, "Log", "A1")
    assert_equal :dependency, result(limited, "Log", "A99"), "A99 needed a formula too deep below A1"
    assert_equal 1.0, result(limited, "Log", "A100"), "the deeper formula is evaluated when asked for"
    assert_equal 100.0, result(E.new(store("Log" => cells), max_depth: nil), "Log", "A1")
    assert_equal :dependency, result(E.new(store("Log" => { "A1" => "=A2", "A2" => "=A3", "A3" => "=1" }), max_depth: 1), "Log", "A1")
    assert_equal 1.0, result(E.new(store("Log" => { "A1" => "=A2", "A2" => "=1" }), max_depth: 1), "Log", "A1"),
                 "one level below"
  end

  # A long chain is evaluated without deep recursion.
  def test_long_chain_without_a_depth_limit
    cells = (1..20_000).to_h { |row| ["A#{row}", "=A#{row + 1}+1"] }.merge("A20001" => 0)

    assert_equal 20_000.0, result(E.new(store("Log" => cells), max_depth: nil), "Log", "A1")
  end

  def test_step_limit
    cells = (1..100).to_h { |row| ["A#{row}", row] }

    assert_equal 5050.0, eval("SUM(A1:A100)", cells, limits: { max_steps: 100 })
    assert_equal :limit, eval("SUM(A1:A100)", cells, limits: { max_steps: 99 })
    store = store("Log" => cells.merge("B1" => "=SUM(A:A)", "B2" => "=1+1"))
    evaluator = E.new(store, max_steps: 99)
    assert_equal :limit, result(evaluator, "Log", "B1")
    assert_equal :limit, result(evaluator, "Log", "B2"), "nothing more is evaluated once a limit is reached"
  end

  def test_formula_limit
    cells = { "A1" => "=1", "A2" => "=2", "A3" => "=A1+A2" }
    evaluator = E.new(store("Log" => cells), max_formulas: 2)

    assert_equal 1.0, result(evaluator, "Log", "A1")
    assert_equal 2.0, result(evaluator, "Log", "A2")
    assert_equal :limit, result(evaluator, "Log", "A3")
    assert_equal 1.0, result(evaluator, "Log", "A1"), "results already found stay"
  end

  # Ranges are read by the cells stored, not their size, and a range read
  # whole is kept: reading it again is one step.
  def test_wide_ranges
    cells = { "A1" => 1, "A1048576" => 2, "XFD1" => 3 }
    many = (2..1_001).to_h { |row| ["B#{row}", "=SUM(A:A)+SUM(1:1)"] }
    evaluator = E.new(store("Log" => cells.merge(many)), max_steps: 3_000)

    assert_equal [7.0], (2..1_001).map { result(evaluator, "Log", "B#{_1}") }.uniq
    assert_operator evaluator.steps, :<, 3_000
  end

  # Kept ranges give what reading them again would: the first error by
  # place, a reason that stops the formula, and SUM adding left to right.
  def test_kept_ranges
    cells = { "A1" => 0.1, "A2" => "=1/0", "A3" => "=#N/A", "A4" => 0.2, "C1" => 1e16, "C2" => 1, "C3" => 1,
              "D1" => 1, "D2" => "=Nope!A1", "D3" => "=1/0" }
    formulas = { "SUM(A1:A4)" => "#DIV/0!", "COUNT(A1:A4)" => 2.0, "MIN(A1,A4:A4)" => 0.1,
                 "SUM(C1:C3)" => 1e16, "SUM(C2:C3,C1)" => 1e16 + 2, "SUM(C1,C2:C3)" => 1e16,
                 "SUM(D1:D3)" => :dependency, "COUNT(D1:D3)" => :dependency, "SUM(D3:D3,D1:D3)" => "#DIV/0!" }
    twice = formulas.keys * 2
    formula_cells = twice.each_with_index.to_h { |formula, index| ["F#{index + 1}", "=#{formula}"] }
    evaluator = E.new(store("Log" => cells.merge(formula_cells)))

    twice.each_with_index do |formula, index|
      assert_equal formulas[formula], result(evaluator, "Log", "F#{index + 1}"), formula
    end
  end

  REASONS = %i[function external name unsupported circular dependency limit].freeze

  # Random formulas over random cells give a value or a reason, never an
  # exception, within the limits.
  def test_random_formulas
    pieces = %w[A1 A2 B1 B2 A:A 1:2 A1:B2 Week!A1 Nope!A1 SUM( AVERAGE( MIN( MAX( COUNT( ROUND( IF( NOW( ( ) , + - * / ^ %
                = <> < <= > >= 0 1 2.5 -1 1E308 1E-308 "x" "1.5" "" TRUE FALSE #N/A #DIV/0!]
    values = [nil, 0.0, 1.0, -2.5, 1e308, "x", "1.5", "", true, false, F::ErrorValue.new("#N/A"), F::Store::UNSUPPORTED]
    random = Random.new(20_261_209)
    500.times do |run|
      store = F::Store.new(%w[Log Week])
      %w[A1 A2 B1 B2].each do |reference|
        row, column = SheetKit::Reference.parse(reference)
        if random.rand(3).zero?
          text = Array.new(random.rand(1..8)) { pieces[random.rand(pieces.size)] }.join
          store.add_formula(0, row, column, F.parse(text))
        else
          value = values[random.rand(values.size)]
          store.add(0, row, column, value) unless value.nil?
        end
      end
      store.add(1, 1, 0, 3.0)
      text = Array.new(random.rand(1..10)) { pieces[random.rand(pieces.size)] }.join
      store.add_formula(0, 9, 9, F.parse(text))
      evaluator = E.new(store, max_steps: 10_000)
      [[9, 9], [1, 0], [2, 1]].each do |row, column|
        result = evaluator.result(0, row, column)
        next if result.nil?

        assert(REASONS.include?(result.reason) || allowed?(result.value), "run #{run}: #{text.inspect} #{result.inspect}")
      end
    end
  end

  def allowed?(value)
    case value
    when Float then value.finite? && !(value.zero? && 1.0 / value < 0)
    when String, true, false, F::ErrorValue then true
    else false
    end
  end

  def test_store_ranges
    store = F::Store.new(["Log"])
    [[5, 2], [1, 9], [5, 0], [3, 3], [1, 0]].each { |row, column| store.add(0, row, column, (row * 10) + column) }
    cells = ->(first, last) { [].tap { |found| store.each_in(0, first, last) { |row, column, _| found << [row, column] } } }

    assert_equal [[1, 0], [1, 9], [3, 3], [5, 0], [5, 2]], cells.call([nil, nil], [nil, nil])
    assert_equal [[3, 3], [5, 0], [5, 2]], cells.call([2, nil], [nil, nil])
    assert_equal [[1, 0], [5, 0]], cells.call([nil, 0], [nil, 0])
    assert_equal [[3, 3], [5, 2]], cells.call([2, 1], [5, 3])
    assert_empty cells.call([6, nil], [9, nil])
    assert_nil store.sheet("Week")
  end

  # Review of PR #11, finding 2: ROUND gives the nearest double to the
  # rounded decimal, so a number that needs no rounding is unchanged.
  def test_round_gives_the_nearest_double
    assert_equal 9489773067815.627, eval("ROUND(A1,3)", "A1" => 9489773067815.627)
    assert_equal 1391817957.8774703, eval("ROUND(A1,17)", "A1" => 1391817957.8774703)
    assert_equal 65989423.088021815, eval("ROUND(A1,10)", "A1" => 65989423.088021815)
    assert_equal "#NUM!", eval("ROUND(A1,-308)", "A1" => 1.7976931348623157e308)
    random = Random.new(11)
    2_000.times do
      x = (random.rand * (10**random.rand(0..12))).round(random.rand(0..6))
      assert_equal x, eval("ROUND(A1,15)", "A1" => x), x.to_s
    end
  end

  # Finding 3: a range over columns that hold nothing, in rows full of
  # other cells, counts its work.
  def test_empty_columns_of_full_rows_are_cheap_and_counted
    cells = (1..100_000).to_h { |row| ["A#{row}", row] }
    cells.merge!((1..1_000).to_h { |row| ["C#{row}", "=SUM(B:B)"] })
    evaluator = E.new(store("Log" => cells), max_steps: 10_000)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    results = (1..1_000).map { |row| result(evaluator, "Log", "C#{row}") }

    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 1
    assert_equal [0.0], results.uniq, "column B is walked by its own cells"

    wide = F::Store.new(["Log"])
    (0...1_000).each { |column| wide.add(0, 1, column, 1.0) }
    (1..50).each { |row| wide.add(0, row, 999, 2.0) }
    idle = 0
    found = []
    wide.each_in(0, [nil, 500], [nil, 500], -> { idle += 1 }) { |row, column, _| found << [row, column] }
    assert_equal [[[1, 500]], 0], [found, idle]
  end

  # Finding 4: a total over formulas without results starts again once,
  # not once for each of them.
  def test_a_total_over_formulas_is_linear
    cells = (2..20_001).to_h { |row| ["B#{row}", "=2*2"] }.merge("A1" => "=SUM(B2:B20001)")
    evaluator = E.new(store("Log" => cells))

    assert_equal 80_000.0, result(evaluator, "Log", "A1")
    assert_operator evaluator.steps, :<, 50_000
    column_first = E.new(store("Log" => cells))
    result(column_first, "Log", "B2")
    assert_equal 80_000.0, result(column_first, "Log", "A1")
  end

  def test_formulas_in_a_range_are_evaluated_in_order
    cells = { "A1" => "=SUM(B1:B3)", "B1" => "=B2+1", "B2" => "=B3*2", "B3" => "=1", "C1" => "=SUM(D1:D2)",
              "D1" => "=D2", "D2" => "=C1" }
    evaluator = E.new(store("Log" => cells))

    assert_equal 6.0, result(evaluator, "Log", "A1"), "B1 needs B2, which is waiting in the range but not started"
    assert_equal %i[circular circular circular], %w[C1 D1 D2].map { result(evaluator, "Log", _1) }
  end

  # Finding 6: sheets whose names match without regard to case keep their
  # own cells, and a reference by that name is :unsupported.
  def test_sheet_names_that_collide
    store = store("Log" => { "A1" => 1, "B1" => "=LOG!A1", "C1" => "=Week!A1" }, "LOG" => { "A1" => 2 },
                  "Week" => { "A1" => 3 })
    evaluator = E.new(store)

    assert_equal :unsupported, result(evaluator, "Log", "B1")
    assert_equal 3.0, result(evaluator, "Log", "C1")
    assert_equal [1.0, 2.0], [store.get(0, 1, 0), store.get(1, 1, 0)]
    assert_equal 0, F::Store.new(["Straße"]).sheet("STRASSE"), "full case folding, as Reader#find_sheet"
    assert_nil F::Store.new([nil, "Log"]).sheet("Nope")
  end

  # Findings 7 and 9: no -0.0, and numbers below Excel's smallest are 0.
  def test_negative_zero_and_tiny_numbers
    %w[A1 +A1 IF(1,A1) MIN(A1) MAX(A1)].each do |formula|
      value = eval(formula, "A1" => -0.0)
      assert_equal [0.0, 1], [value, (1.0 / value).positive? ? 1 : -1], formula
    end
    assert_equal 0.0, eval("1E-300/1E10")
    assert_equal 0.0, eval("A1", "A1" => 1e-310)
    assert_equal 0.0, eval("1E-310")
    assert_equal 2.2250738585072014e-308, eval("A1", "A1" => Float::MIN)
  end

  # Finding 8: the store takes Integers as Floats and anything else it
  # cannot read as unsupported.
  def test_values_the_store_converts
    assert_equal true, eval("A1=5", "A1" => 5)
    assert_equal 5.0, eval("SUM(A1)", "A1" => 5)
    assert_equal 2.0**60, eval("A1", "A1" => 2**60)
    assert_equal 12_345_678_901_234_567_890.0, eval("A1", "A1" => 12_345_678_901_234_567_890)
    assert_equal :unsupported, eval("A1+1", "A1" => 10**400)
    assert_equal :unsupported, eval("A1=1", "A1" => Rational(1, 3))
    assert_equal :unsupported, eval("A1=1", "A1" => :x)
    assert_raises(ArgumentError) { F::Store.new(["Log"]).add(1, 1, 0, 1.0) }
    assert_raises(ArgumentError) { F::Store.new(["Log", nil]).add(1, 1, 0, 1.0) }
  end

  # Finding 10: a one-cell range with mixed $ is one cell.
  def test_one_cell_with_mixed_marks
    assert_equal 4.0, eval("A1:$A$1*2", "A1" => 2)
    assert_equal :unsupported, eval("A1:A2*2", "A1" => 2)
  end

  # Finding 11: a formula that cannot be read keeps its reason after a
  # limit is reached.
  def test_reasons_after_a_limit
    evaluator = E.new(store("Log" => { "A1" => "=1", "A2" => "=2", "A3" => "=NOW()" }), max_formulas: 1)

    assert_equal [1.0, :limit, :function], %w[A1 A2 A3].map { result(evaluator, "Log", _1) }
  end
end
