# frozen_string_literal: true

module SheetKit
  # Bounds on what one pass of a Reader will read, enforced while reading
  # (SPECIFICATION.md, section 8).
  #
  # The reader runs inside the caller's process and cannot be stopped safely
  # from outside, so it checks its own limits and raises LimitExceededError as
  # soon as one is crossed:
  #
  # - max_bytes:                bytes read from the source.
  # - max_part_bytes:           bytes inflated from one part of a workbook,
  #                             counted as they are produced.
  # - max_compression_ratio:    inflated bytes per compressed byte of a part,
  #                             checked as it inflates, once a part is over
  #                             RATIO_FLOOR bytes (small parts compress well).
  # - max_entries:              entries in a workbook's ZIP directory, from
  #                             the end-of-central-directory record.
  # - max_total_bytes:          bytes inflated in one pass over a workbook,
  #                             all parts together.
  # - max_depth:                XML element nesting in a part.
  # - max_elements:             XML elements opened in one part.
  # - max_shared_strings:       items in the shared-string table.
  # - max_shared_strings_bytes: text held from the shared-string table.
  # - max_rows, max_columns:    the largest row number and column, by
  #                             reference.
  # - max_cells:                cells stored in one sheet, or fields of
  #                             delimited text, in one pass.
  # - max_cell_bytes:           text of one cell value, inline string,
  #                             shared-string item, formula, sheet name or
  #                             CSV field.
  # - max_seconds:              time spent reading, on a monotonic clock. Time
  #                             spent in the caller's block is not counted.
  #
  # Formula evaluation (section 6.7) has limits of its own, which do not
  # raise: formulas not evaluated when one is reached are :limit.
  #
  # - max_evaluation_cells:     cells held for references, over all passes
  #                             (about 0.7 KB each).
  # - max_evaluation_terms:     terms of the formulas held (references,
  #                             numbers, strings, operators, calls; about
  #                             0.3 KB each).
  # - max_evaluation_depth:     levels of formulas below the formula being
  #                             evaluated, and so rounds of passes.
  # - max_evaluation_passes:    passes over sheets to find references, for
  #                             one each_row.
  # - max_evaluation_steps:     values read while evaluating: each cell of a
  #                             range when it is first read whole, then one
  #                             step each time it is used again.
  # - max_evaluated_formulas:   formulas evaluated, dependencies included.
  #
  # max_seconds is the one bound on the time of all passes together: set
  # it when evaluating untrusted files.
  #
  # nil switches a limit off.
  class Limits
    MB = 1024 * 1024
    # Parts smaller than this are not held to max_compression_ratio: a short
    # run of repeated XML compresses far better than a real sheet.
    RATIO_FLOOR = MB

    KEYS = %i[max_bytes max_part_bytes max_total_bytes max_compression_ratio max_entries max_depth
              max_elements max_shared_strings max_shared_strings_bytes
              max_rows max_columns max_cells max_cell_bytes max_seconds
              max_evaluation_cells max_evaluation_terms max_evaluation_depth max_evaluation_passes
              max_evaluation_steps max_evaluated_formulas].freeze

    attr_reader(*KEYS)

    def initialize(max_bytes: 100 * MB, max_part_bytes: 512 * MB, max_total_bytes: 1024 * MB,
                   max_compression_ratio: 1_000, max_entries: 10_000, max_depth: 64, max_elements: 100_000_000,
                   max_shared_strings: 10_000_000, max_shared_strings_bytes: 256 * MB, max_rows: 1_048_576,
                   max_columns: 16_384, max_cells: 20_000_000, max_cell_bytes: 128 * 1024, max_seconds: nil,
                   max_evaluation_cells: 1_000_000, max_evaluation_terms: 1_000_000, max_evaluation_depth: 64,
                   max_evaluation_passes: 200, max_evaluation_steps: 10_000_000, max_evaluated_formulas: 100_000)
      @max_bytes = positive(:max_bytes, max_bytes)
      @max_part_bytes = positive(:max_part_bytes, max_part_bytes)
      @max_total_bytes = positive(:max_total_bytes, max_total_bytes)
      @max_compression_ratio = positive(:max_compression_ratio, max_compression_ratio)
      @max_entries = positive(:max_entries, max_entries)
      @max_depth = positive(:max_depth, max_depth)
      @max_elements = positive(:max_elements, max_elements)
      @max_shared_strings = positive(:max_shared_strings, max_shared_strings)
      @max_shared_strings_bytes = positive(:max_shared_strings_bytes, max_shared_strings_bytes)
      @max_rows = positive(:max_rows, max_rows)
      @max_columns = positive(:max_columns, max_columns)
      @max_cells = positive(:max_cells, max_cells)
      @max_cell_bytes = positive(:max_cell_bytes, max_cell_bytes)
      @max_seconds = positive(:max_seconds, max_seconds)
      @max_evaluation_cells = positive(:max_evaluation_cells, max_evaluation_cells)
      @max_evaluation_terms = positive(:max_evaluation_terms, max_evaluation_terms)
      @max_evaluation_depth = positive(:max_evaluation_depth, max_evaluation_depth)
      @max_evaluation_passes = positive(:max_evaluation_passes, max_evaluation_passes)
      @max_evaluation_steps = positive(:max_evaluation_steps, max_evaluation_steps)
      @max_evaluated_formulas = positive(:max_evaluated_formulas, max_evaluated_formulas)
      freeze
    end

    def self.none
      new(**KEYS.to_h { |key| [key, nil] })
    end

    # A Limits, or a Hash of its keywords (missing keys keep their defaults).
    def self.coerce(value)
      case value
      when Limits then value
      when Hash then new(**value)
      else raise ArgumentError, "limits must be a #{name} or a Hash"
      end
    end

    def to_h
      KEYS.to_h { |key| [key, public_send(key)] }
    end

    private

    def positive(name, value)
      return nil if value.nil?
      raise ArgumentError, "#{name} must be a positive number or nil" unless value.is_a?(Numeric) && value.positive?

      value
    end
  end

  # Generous for any real spreadsheet; applications set tighter values.
  Limits::DEFAULT = Limits.new
end
