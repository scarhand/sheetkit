# frozen_string_literal: true

module SheetKit
  module Formula
    # Evaluates the formulas of a Store that have no saved result, by the
    # rules of SPECIFICATION.md, section 6.7. Internal API.
    #
    #   evaluator = Evaluator.new(store, max_depth: 64, max_steps: 10_000_000, max_formulas: 100_000)
    #   evaluator.result(0, 7, 4)  # sheet index, row, column
    #   # => Result(value: 175.0) or Result(reason: :circular)
    #
    # A value is a Float, a String, true or false, or an ErrorValue.
    #
    # Formulas are evaluated as they are needed, so only the branch IF
    # takes is ever a dependency. When a formula needs others that have no
    # result yet (every one in a range it reads, the first of single
    # references), its evaluation stops, those are evaluated, and the first
    # starts again; Ruby's stack holds one formula at a time, never a chain
    # of them. A formula needed while it is itself waiting is part of a
    # circular reference.
    #
    # Limits (nil switches one off):
    # - max_depth: levels of formulas below the one asked for. A formula
    #   that needs one deeper is :dependency, and the deeper one is left to
    #   be evaluated when it is asked for itself; so under this limit
    #   results depend on the order cells are asked in.
    # - max_steps: values read (each cell of a range every time it is
    #   read, again when a formula starts over, and each row or column a
    #   range walks without a cell in it).
    # - max_formulas: formulas evaluated.
    # Once max_steps or max_formulas is reached, every formula not yet
    # evaluated is :limit. A formula that cannot be read keeps its reason.
    class Evaluator
      Result = Struct.new(:value, :reason)

      # Stops one evaluation with a reason.
      class Stop < StandardError
        attr_reader :reason

        def initialize(reason)
          @reason = reason
          super(reason.to_s)
        end
      end

      # Stops one evaluation until cells have results.
      class Need < StandardError
        attr_reader :cells

        def initialize(cells)
          @cells = cells
          super("needs #{cells.size} cells")
        end
      end
      private_constant :Stop, :Need

      AGGREGATES = %w[SUM AVERAGE MIN MAX COUNT].freeze
      ARITHMETIC = %w[+ - * / ^].freeze
      # Text Excel reads as a number in every language.
      PLAIN = /\A *([+-]?) *((?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?) *\z/
      # Text whose order SheetKit knows Excel's to be: its collation skips
      # hyphens and apostrophes and depends on the language for the rest.
      ORDERED_TEXT = /\A[A-Za-z0-9 ]*\z/
      DIV0 = ErrorValue.new("#DIV/0!").freeze
      NUM = ErrorValue.new("#NUM!").freeze
      VALUE = ErrorValue.new("#VALUE!").freeze
      CIRCULAR = Result.new(nil, :circular).freeze
      DEPENDENCY = Result.new(nil, :dependency).freeze
      LIMIT = Result.new(nil, :limit).freeze

      def initialize(store, max_depth: 64, max_steps: 10_000_000, max_formulas: 100_000)
        @store = store
        @max_depth = max_depth
        @max_steps = max_steps
        @max_formulas = max_formulas
        @results = {}
        # What each range read whole holds, by sheet and corners.
        @scans = {}
        @started = {}
        @steps = 0
        @stopped = false
        @idle = method(:step)
      end

      attr_reader :steps

      # The Result of the formula at a cell (sheet by its index), or nil
      # when the store holds no formula without a saved result there.
      def result(sheet, row, column)
        cell = [sheet, row, column]
        return nil unless @store.get(*cell).is_a?(Store::Pending)

        settle(cell)
        @results.fetch(cell)
      end

      private

      # Evaluates cell and what it needs, without recursion between
      # formulas. waiting holds formulas to evaluate, the last first;
      # those that have started and wait for others are active, with their
      # place in waiting. The active formulas always form one chain, each
      # needing the next, so a formula needed while active closes a loop.
      def settle(cell)
        waiting = [cell]
        active = {}
        until waiting.empty?
          current = waiting.last
          if @results.include?(current)
            waiting.pop
            next
          end

          outcome = attempt(current)
          if outcome.is_a?(Result)
            @results[current] = outcome
            active.delete(waiting.pop)
            next
          end

          active[current] ||= waiting.size - 1
          if (at = outcome.filter_map { |needed| active[needed] }.min)
            # The formulas from the one needed again up to here form a loop.
            waiting.slice!(at..).each { |member| @results[member] = CIRCULAR if active.delete(member) }
          elsif @max_depth && active.size > @max_depth
            # The next level is too deep below the formula asked for.
            @results[current] = DEPENDENCY
            active.delete(waiting.pop)
          else
            outcome.reverse_each { |needed| waiting << needed }
          end
        end
      end

      # A Result, or the cells that must be evaluated first.
      def attempt(cell)
        formula = @store.get(*cell).formula
        return Result.new(nil, formula) if formula.is_a?(Symbol)
        return LIMIT if @stopped

        unless @started.include?(cell)
          @started[cell] = true
          return stop_all if @max_formulas && @started.size > @max_formulas
        end
        @sheet = cell[0]
        value = value(formula)
        Result.new(value.is_a?(Float) ? Store.flush(value) : (value.nil? ? 0.0 : value), nil)
      rescue Stop => e
        Result.new(nil, e.reason)
      rescue Need => e
        e.cells
      end

      def stop_all
        @stopped = true
        LIMIT
      end

      def unsupported
        raise Stop, :unsupported
      end

      # One value of node: nil for an empty cell.
      def value(node)
        case node
        when Number, Text, Bool then node.value
        when ErrorValue then node
        when Reference then single(node)
        when Unary then unary(node)
        when Binary then binary(node)
        when Call then call(node)
        else unsupported
        end
      end

      # The value of a reference to one cell; a range where one value is
      # expected is Excel's implicit intersection, which is not evaluated.
      def single(reference)
        row = reference.first.row
        column = reference.first.column
        unsupported unless row && column && reference.last.row == row && reference.last.column == column
        read(sheet_of(reference), row, column)
      end

      def sheet_of(reference)
        return @sheet unless reference.sheet

        @store.sheet(reference.sheet) || unsupported
      end

      def read(sheet, row, column)
        step
        stored(@store.get(sheet, row, column), [sheet, row, column])
      end

      # A stored value, with a pending formula replaced by its result.
      def stored(value, cell)
        case value
        when Store::Pending
          result = @results[cell] or raise Need, [cell]
          raise Stop, :dependency if result.reason

          result.value
        when Store::UNSUPPORTED then unsupported
        else value
        end
      end

      def step
        @steps += 1
        return unless @max_steps && @steps > @max_steps

        @stopped = true
        raise Stop, :limit
      end

      def unary(node)
        operand = value(node.operand)
        return operand if node.op == :plus

        number = number(operand)
        return number if number.is_a?(ErrorValue)

        finite(node.op == :negate ? -number : number / 100.0)
      end

      def binary(node)
        left = value(node.left)
        right = value(node.right)
        return arithmetic(node.op, left, right) if ARITHMETIC.include?(node.op)

        compare(node.op, left, right)
      end

      def arithmetic(op, left, right)
        a = number(left)
        return a if a.is_a?(ErrorValue)

        b = number(right)
        return b if b.is_a?(ErrorValue)

        case op
        when "+" then finite(a + b)
        when "-" then finite(a - b)
        when "*" then finite(a * b)
        when "/" then b.zero? ? DIV0 : finite(a / b)
        else power(a, b)
        end
      end

      def power(base, exponent)
        return NUM if base.zero? && exponent.zero?
        return DIV0 if base.zero? && exponent.negative?
        return NUM if base.negative? && exponent != exponent.truncate

        finite(base**exponent)
      end

      # A Float, without -0.0 and with numbers below Excel's smallest as 0;
      # #NUM! for a result that is not finite.
      def finite(number)
        return NUM unless number.finite?

        Store.flush(number)
      end

      # A value as a number for arithmetic, or the error it holds.
      def number(value)
        case value
        when ErrorValue, Float then value
        when nil, false then 0.0
        when true then 1.0
        when String then text_number(value) || unsupported
        else unsupported
        end
      end

      # The number of text Excel reads the same way in every language, or
      # nil.
      def text_number(text)
        match = PLAIN.match(text) or return nil
        number = Formula.decimal(match[2]) or return nil
        match[1] == "-" ? finite(-number) : number
      end

      RANKS = { Float => 0, String => 1, TrueClass => 2, FalseClass => 2 }.freeze
      EMPTY = { 0 => 0.0, 1 => "", 2 => false }.freeze

      def compare(op, left, right)
        return left if left.is_a?(ErrorValue)
        return right if right.is_a?(ErrorValue)

        left = EMPTY.fetch(RANKS.fetch(right.class)) if left.nil? && !right.nil?
        right = EMPTY.fetch(RANKS.fetch(left.class)) if right.nil? && !left.nil?
        order = left.nil? ? 0 : ordering(op, left, right)
        case op
        when "=" then order.zero?
        when "<>" then !order.zero?
        when "<" then order.negative?
        when ">" then order.positive?
        when "<=" then !order.positive?
        else !order.negative?
        end
      end

      def ordering(op, left, right)
        ranks = RANKS.fetch(left.class) <=> RANKS.fetch(right.class)
        return ranks unless ranks.zero?

        case left
        when Float then numbers(left, right)
        when String then texts(op, left, right)
        else (left ? 1 : 0) <=> (right ? 1 : 0)
        end
      end

      # Excel compares numbers to 15 significant digits: two that differ
      # only beyond them are not compared here.
      def numbers(left, right)
        return 0 if left == right
        unsupported if format("%.14e", left) == format("%.14e", right)

        left <=> right
      end

      def texts(op, left, right)
        return (left.casecmp?(right) ? 0 : 1) if %w[= <>].include?(op)
        unsupported unless left.match?(ORDERED_TEXT) && right.match?(ORDERED_TEXT)

        left.downcase <=> right.downcase
      end

      def call(node)
        return aggregate(node.name, node.args) if AGGREGATES.include?(node.name)
        return round(node.args) if node.name == "ROUND"

        branch(node.args)
      end

      # IF: only the branch taken is evaluated.
      def branch(args)
        condition = args[0].is_a?(Missing) ? false : value(args[0])
        return condition if condition.is_a?(ErrorValue)

        taken = case condition
                when nil, false then false
                when true then true
                when Float then !condition.zero?
                else unsupported
                end
        return false if !taken && args.size == 2

        chosen = args[taken ? 1 : 2]
        chosen.is_a?(Missing) ? 0.0 : value(chosen)
      end

      def round(args)
        unsupported if args.any?(Missing)
        number = number(value(args[0]))
        return number if number.is_a?(ErrorValue)

        digits = number(value(args[1]))
        return digits if digits.is_a?(ErrorValue)

        digits = digits.truncate.clamp(-400, 400)
        # Half away from zero, on the shortest decimal that gives back the
        # double, as Excel rounds 2.675 to 2.68.
        rounded = Rational(number.to_s).round(digits, half: :up)
        return NUM if rounded.abs > LARGEST

        # Float() of the decimal is the nearest double; Rational#to_f may
        # not be.
        text = digits.positive? ? "#{(rounded * (10**digits)).to_i}e-#{digits}" : rounded.to_i.to_s
        finite(Float(text))
      end

      LARGEST = Rational(Float::MAX)

      # Numbers an aggregate has taken, one at a time.
      class Total
        attr_reader :sum, :count, :min, :max

        def initialize
          @sum = 0.0
          @count = 0
        end

        # Left to right, one addition at a time, as Excel adds: Array#sum
        # compensates for rounding, which Excel does not.
        def add(number)
          @sum += number
          @count += 1
          @min = number if @min.nil? || number < @min
          @max = number if @max.nil? || number > @max
        end

        # Takes the numbers of a range summed on their own. Their sum is
        # exact only on an empty total: 0.0 + s is s.
        def merge(other)
          @sum = @count.zero? ? other.sum : @sum + other.sum
          @count += other.count
          @min = other.min if other.min && (@min.nil? || other.min < @min)
          @max = other.max if other.max && (@max.nil? || other.max > @max)
        end
      end

      # A range read whole: the Total of its numbers, its first error and
      # the first reason it cannot be read (:unsupported, :dependency),
      # each with its place in the range.
      Scan = Struct.new(:total, :error, :error_at, :stop, :stop_at)
      private_constant :Total, :Scan

      def aggregate(name, args)
        total = Total.new
        args.each do |arg|
          error = arg.is_a?(Reference) ? collect_range(name, arg, total) : collect_value(name, arg, total)
          return error if error
        end
        reduce(name, total)
      end

      # The numbers of the stored cells in a range; text, booleans and
      # empty cells are skipped. The first error is returned, except by
      # COUNT. Once every cell in a range has its value, the range cannot
      # change, so what it holds is kept and read again in one step.
      def collect_range(name, reference, total)
        sheet = sheet_of(reference)
        first = [reference.first.row, reference.first.column]
        last = [reference.last.row, reference.last.column]
        # SUM and AVERAGE add their numbers one at a time, so a kept sum
        # serves only a total that is still empty.
        return walk(name, sheet, first, last, total) if total.count.positive? && SUMS.include?(name)

        key = [sheet, *first, *last]
        scan = @scans[key]
        if scan
          step
        else
          scan = @scans[key] = scan(sheet, first, last)
        end
        apply(name, scan, total)
      end

      SUMS = %w[SUM AVERAGE].freeze

      def apply(name, scan, total)
        if name != "COUNT" && scan.error && (scan.stop.nil? || scan.error_at < scan.stop_at)
          return scan.error
        end
        raise Stop, scan.stop if scan.stop

        total.merge(scan.total)
        nil
      end

      # Reads a range whole. Every formula in it without a result is asked
      # for at once, so the formula starts again only once.
      def scan(sheet, first, last)
        scan = Scan.new(Total.new)
        missing = nil
        place = 0
        @store.each_in(sheet, first, last, @idle) do |row, column, stored|
          step
          place += 1
          cell = [sheet, row, column]
          if stored.is_a?(Store::Pending)
            result = @results[cell]
            if result.nil?
              (missing ||= []) << cell
              next
            end
            stored = result.reason ? stop(scan, :dependency, place) : result.value
          end
          next if missing

          case stored
          when Float then scan.total.add(stored)
          when ErrorValue
            unless scan.error
              scan.error = stored
              scan.error_at = place
            end
          when Store::UNSUPPORTED then stop(scan, :unsupported, place)
          end
        end
        raise Need, missing if missing

        scan
      end

      def stop(scan, reason, place)
        unless scan.stop
          scan.stop = reason
          scan.stop_at = place
        end
        nil
      end

      # The numbers of a range added one at a time to a total that already
      # holds some, as before a range is kept.
      def walk(name, sheet, first, last, total)
        missing = nil
        @store.each_in(sheet, first, last, @idle) do |row, column, stored|
          step
          cell = [sheet, row, column]
          if stored.is_a?(Store::Pending) && !@results.include?(cell)
            (missing ||= []) << cell
            next
          end
          next if missing

          value = stored(stored, cell)
          case value
          when Float then total.add(value)
          when ErrorValue then return value unless name == "COUNT"
          end
        end
        raise Need, missing if missing

        nil
      end

      # A value given directly: numbers, booleans and plain numeric text
      # count.
      def collect_value(name, arg, total)
        unsupported if arg.is_a?(Missing)
        value = value(arg)
        case value
        when ErrorValue then return value unless name == "COUNT"
        when Float then total.add(value)
        when true, false then total.add(value ? 1.0 : 0.0)
        when String then total.add(text_number(value) || unsupported)
        end
        nil
      end

      def reduce(name, total)
        case name
        when "SUM" then finite(total.sum)
        when "AVERAGE" then total.count.zero? ? DIV0 : finite(total.sum / total.count)
        when "MIN" then total.min || 0.0
        when "MAX" then total.max || 0.0
        else total.count.to_f
        end
      end
    end
  end
end
