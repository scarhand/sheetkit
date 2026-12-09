# frozen_string_literal: true

module SheetKit
  # One cell of a row (SPECIFICATION.md, section 6.4).
  #
  # kind is :string, :number, :boolean, :date, :time, :date_time, :error or
  # :empty. value is typed, raw_value the text the file stores; both are nil
  # when there is none.
  #
  # formula_type is :normal, :shared, :array or :data_table for a cell that
  # belongs to a formula; formula is the text the cell itself stores.
  #
  # With formula evaluation (section 6.7), computed? is true for a formula
  # SheetKit evaluated, and not_evaluated_reason says why one was not.
  class Cell
    KINDS = %i[string number boolean date time date_time error empty].freeze
    FORMULA_TYPES = %i[normal shared array data_table].freeze
    REASONS = %i[function external name unsupported circular dependency limit].freeze

    attr_reader :row, :column, :kind, :value, :raw_value, :formula, :formula_type,
                :shared_formula_index, :shared_formula, :shared_formula_master, :array_formula_range,
                :not_evaluated_reason

    def initialize(row:, column:, kind:, value: nil, raw_value: nil, number_format: nil, formula: nil,
                   formula_type: formula.nil? ? nil : :normal, shared_formula_index: nil, shared_formula: nil,
                   shared_formula_master: nil, array_formula_range: nil, cached: !raw_value.nil?, elapsed: false,
                   computed: false, not_evaluated_reason: nil)
      raise ArgumentError, "unknown kind #{kind.inspect}" unless KINDS.include?(kind)
      unless not_evaluated_reason.nil? || REASONS.include?(not_evaluated_reason)
        raise ArgumentError, "unknown reason #{not_evaluated_reason.inspect}"
      end
      raise ArgumentError, "unknown formula type #{formula_type.inspect}" unless formula_type.nil? || FORMULA_TYPES.include?(formula_type)

      @row = row
      @column = column
      @kind = kind
      @value = value
      @raw_value = raw_value
      # A NumberFormat, given as one or as its code.
      @format = NumberFormat.wrap(number_format)
      @formula = formula
      @formula_type = formula_type
      @shared_formula_index = shared_formula_index
      @shared_formula = shared_formula
      @shared_formula_master = shared_formula_master
      @array_formula_range = array_formula_range
      @cached = cached
      @elapsed = elapsed
      @computed = computed
      @not_evaluated_reason = not_evaluated_reason
      freeze
    end

    # The number format code, or nil.
    def number_format
      @format&.code
    end

    def self.empty(row:, column:)
      new(row: row, column: column, kind: :empty)
    end

    def reference
      Reference.cell(row, column)
    end

    def formula?
      !formula_type.nil?
    end

    def cached?
      @cached
    end

    # Whether SheetKit computed the value of a formula without a saved
    # result (section 6.7). A computed cell is never cached?.
    def computed?
      @computed
    end

    def missing_result?
      formula? && !cached?
    end

    def elapsed?
      @elapsed
    end

    def empty?
      kind == :empty
    end

    # Whether the cell shows its date: true for a :date or :date_time
    # unless its number format shows a time and no date, as h:mm:ss does;
    # false for every other kind. Numbers saves a time typed as 0:04:18
    # with the day it was typed, so its date is a :date_time that a
    # spreadsheet shows only as its time (SPECIFICATION.md, section 6.4).
    def shows_date?
      return false unless kind == :date || kind == :date_time

      !(@format&.time? && !@format.date?)
    end

    # Canonical text (SPECIFICATION.md, section 6.5): never
    # locale-dependent, and never less than the file stores.
    def to_s
      case kind
      when :empty then ""
      when :string, :error then value
      when :boolean then value ? "TRUE" : "FALSE"
      when :number then number_text
      when :date then value.iso8601
      when :date_time then value.to_s
      when :time then Duration.text(value, @format)
      end
    end

    def inspect
      "#<#{self.class.name} #{reference} #{kind}>"
    end

    private

    # A computed number has no stored text: its shortest decimal is used.
    def number_text
      text = raw_value || value.to_s
      return "#{Decimal.plain(text, shift: 2)}%" if @format&.percent?

      Decimal.plain(text)
    end
  end
end
