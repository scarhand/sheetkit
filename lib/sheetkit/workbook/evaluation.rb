# frozen_string_literal: true

module SheetKit
  module Workbook
    # Evaluates the formulas without a saved result of one sheet
    # (SPECIFICATION.md, section 6.7). Internal API.
    #
    #   evaluation = Evaluation.new(names, functions: %w[SUM], limits: limits) do |index, &block|
    #     # streams the Rows of sheet index to block
    #   end
    #   results = evaluation.run(0)  # nil, or a callable (row, column) => Result
    #
    # names are the workbook's sheet names by index, nil for a sheet that
    # cannot be read. The first pass over the sheet finds its formulas
    # without a saved result. Each later round reads again the sheets that
    # those formulas point into, holding only the cells inside the ranges
    # referenced, and stops a pass once its rows are past the last of them;
    # formulas held then add their own references to the next round. A
    # formula found more than max_evaluation_depth rounds down is :limit.
    # Every formula of the sheet is :limit once more than
    # max_evaluation_cells cells or max_evaluation_terms terms of formulas
    # (references, numbers, strings, operators and calls) are held, or
    # once more than max_evaluation_passes passes are needed.
    class Evaluation
      Result = Formula::Evaluator::Result
      LIMIT = Result.new(nil, :limit).freeze
      NUMBER_KINDS = %i[number date time date_time].freeze
      # Stored number text, as the worksheet has already checked it.
      NUMBER = /\A[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?\z/

      def initialize(names, functions:, limits:, &pass)
        @names = names
        @store = Formula::Store.new(names)
        @functions = functions
        @limits = limits
        @pass = pass
        @passes = 0
        @held = 0
        @terms = 0
        @full = false
        @seen = {}
        @requests = Hash.new { |requests, sheet| requests[sheet] = [] }
        @masters = {}
      end

      def run(sheet)
        return nil unless @names[sheet] && count_pass

        found = false
        @pass.call(sheet) do |row|
          row.cells.each do |cell|
            next unless cell.missing_result? && cell.empty?

            found = true
            hold(sheet, cell, 0)
          end
        end
        return nil unless found

        collect
        return ->(_row, _column) { LIMIT } if @full

        evaluator = Formula::Evaluator.new(@store, max_depth: @limits.max_evaluation_depth,
                                                   max_steps: @limits.max_evaluation_steps,
                                                   max_formulas: @limits.max_evaluated_formulas)
        ->(row, column) { evaluator.result(sheet, row, column) }
      end

      private

      # The rounds of passes, until no formula held needs a cell not read.
      def collect
        round = 0
        until @requests.empty? || @full
          round += 1
          current = @requests
          @requests = Hash.new { |requests, sheet| requests[sheet] = [] }
          current.each do |sheet, ranges|
            break unless count_pass

            read(sheet, Formula::Ranges.new(ranges), round)
            break if @full
          end
        end
      end

      # Whether one more pass is within max_evaluation_passes.
      def count_pass
        @passes += 1
        max = @limits.max_evaluation_passes
        @full = true if max && @passes > max
        !@full
      end

      def read(sheet, ranges, round)
        last = ranges.last_row
        @pass.call(sheet) do |row|
          # Leaves the pass: no range reaches further down.
          break if @full || row.number > last
          next unless ranges.row(row.number)

          row.cells.each do |cell|
            next unless ranges.cover?(cell.column) && @store.get(sheet, cell.row, cell.column).nil?

            hold(sheet, cell, round)
          end
        end
      end

      # Holds the value of a cell, or its formula without a saved result.
      def hold(sheet, cell, round)
        value = stored(sheet, cell, round)
        return if value.nil? || @full

        max = @limits.max_evaluation_cells
        if max && @held >= max
          @full = true
          return
        end

        @held += 1
        @store.add(sheet, cell.row, cell.column, value)
      end

      def stored(sheet, cell, round)
        return pending(sheet, cell, round) if cell.missing_result? && cell.empty?

        case cell.kind
        when :empty then nil
        when :string, :boolean then cell.value
        when :error then Formula::ErrorValue.new(cell.value)
        else number(cell)
        end
      end

      # A number as Excel holds it: the stored number, a serial for a date
      # or a time. A t="d" value has no serial here.
      def number(cell)
        text = cell.raw_value.to_s.strip
        return Formula::Store::UNSUPPORTED unless NUMBER_KINDS.include?(cell.kind) && NUMBER.match?(text)

        negative = text.start_with?("-")
        value = Formula.decimal(text.delete_prefix("-").delete_prefix("+")) or return Formula::Store::UNSUPPORTED
        negative && !value.zero? ? -value : value
      end

      def pending(sheet, cell, round)
        tree = formula(sheet, cell)
        unless tree.is_a?(Symbol)
          depth = @limits.max_evaluation_depth
          if depth && round > depth
            tree = :limit
          else
            request(sheet, tree)
          end
        end
        Formula::Store::Pending.new(tree)
      end

      # The tree of a cell's formula, or the reason it is not evaluated. A
      # cell of a shared formula is its master's tree, moved.
      # Counted against max_evaluation_terms before a shared formula is
      # moved, so a formula past the budget is never built.
      def formula(sheet, cell)
        case cell.formula_type
        when :normal
          tree = Formula.parse(cell.formula, functions: @functions)
          tree.is_a?(Symbol) || afford(Formula.size(tree)) ? tree : :limit
        when :shared
          text = cell.shared_formula
          master = cell.shared_formula_master && Reference.parse(cell.shared_formula_master)
          return :unsupported unless text && master&.first

          parsed = @masters[[sheet, cell.shared_formula_index, text]] ||= begin
            tree = Formula.parse(text, functions: @functions)
            [tree, tree.is_a?(Symbol) ? 0 : Formula.size(tree)]
          end
          tree, size = parsed
          return tree if tree.is_a?(Symbol)
          return :limit unless afford(size)

          Formula.move(tree, rows: cell.row - master[0], columns: cell.column - master[1])
        else :unsupported
        end
      end

      # Whether size more terms are within max_evaluation_terms.
      def afford(size)
        @terms += size
        max = @limits.max_evaluation_terms
        @full = true if max && @terms > max
        !@full
      end

      # Adds the ranges node refers to, not asked for before, to the next
      # round. A sheet the workbook does not have is left to the evaluator.
      def request(sheet, node)
        case node
        when Formula::Reference
          target = node.sheet ? @store.sheet(node.sheet) : sheet
          return unless target

          range = [node.first.row || 1, node.last.row || Formula::LAST_ROW, node.first.column || 0,
                   node.last.column || Formula::LAST_COLUMN]
          key = [target, *range]
          return if @seen.include?(key)

          @seen[key] = true
          @requests[target] << range
        when Formula::Unary then request(sheet, node.operand)
        when Formula::Binary
          request(sheet, node.left)
          request(sheet, node.right)
        when Formula::Call then node.args.each { |arg| request(sheet, arg) }
        end
      end
    end
  end
end
