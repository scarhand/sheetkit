# frozen_string_literal: true

module SheetKit
  # A worksheet of a workbook, or the one sheet of delimited text
  # (SPECIFICATION.md, section 6.2).
  class Sheet
    STATES = %i[visible hidden very_hidden].freeze

    attr_reader :name, :index, :state

    def initialize(name:, index:, state: :visible, merged_ranges: [], hidden_columns: [])
      raise ArgumentError, "unknown state #{state.inspect}" unless STATES.include?(state)

      @name = name
      @index = index
      @state = state
      @merged_ranges = merged_ranges
      @hidden_columns = hidden_columns
    end

    def hidden?
      state != :visible
    end

    # Ranges such as "A2:A6". Delimited text has none.
    def merged_ranges
      @merged_ranges.respond_to?(:call) ? (@merged_ranges = @merged_ranges.call) : @merged_ranges
    end

    # 0-based indexes of hidden columns. Delimited text has none.
    def hidden_columns
      @hidden_columns.respond_to?(:call) ? (@hidden_columns = @hidden_columns.call) : @hidden_columns
    end

    def inspect
      "#<#{self.class.name} name=#{name.inspect} index=#{index} state=#{state}>"
    end
  end
end
