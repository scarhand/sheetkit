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
  class Cell
    KINDS = %i[string number boolean date time date_time error empty].freeze
    FORMULA_TYPES = %i[normal shared array data_table].freeze

    attr_reader :row, :column, :kind, :value, :raw_value, :formula, :formula_type,
                :shared_formula_index, :shared_formula, :shared_formula_master, :array_formula_range

    def initialize(row:, column:, kind:, value: nil, raw_value: nil, number_format: nil, formula: nil,
                   formula_type: formula.nil? ? nil : :normal, shared_formula_index: nil, shared_formula: nil,
                   shared_formula_master: nil, array_formula_range: nil, cached: !raw_value.nil?, elapsed: false)
      raise ArgumentError, "unknown kind #{kind.inspect}" unless KINDS.include?(kind)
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

    def number_text
      return "#{Decimal.plain(raw_value, shift: 2)}%" if @format&.percent?

      Decimal.plain(raw_value)
    end
  end
end
