# frozen_string_literal: true

module SheetKit
  # The workbook-level parts of an .xlsx or .xlsm package
  # (SPECIFICATION.md, sections 5.3 and 6.2). Internal API.
  module Workbook
    WORKSHEET = %r{/worksheet\z}
    SHARED_STRINGS = %r{/sharedStrings\z}
    STYLES = %r{/styles\z}
    TRUE_VALUES = %w[1 true].freeze

    # A worksheet as the workbook lists it; target is its part, or nil when
    # its relationship is missing or not followed.
    SheetEntry = Struct.new(:name, :state, :target, keyword_init: true)

    # What one pass needs to know about the workbook: its worksheets in
    # order, the date system, and the shared-string and styles parts.
    Info = Struct.new(:sheets, :date1904, :shared_strings_part, :styles_part, keyword_init: true)

    module_function

    def read(package, limits:, clock:, source_label:)
      main = package.main_part || (package.format && package.main_part)
      relationships = package.relationships(main)
      by_id = relationships.to_h { |relationship| [relationship.id, relationship] }

      handler = WorkbookHandler.new(part: main, limits: limits, source_label: source_label)
      package.open_part(main) do |io|
        XML::Parser.parse(io, handler, part: main, source_label: source_label, limits: limits, clock: clock)
      end

      sheets = handler.sheets.filter_map do |attributes|
        relationship = by_id[attributes[:id]]
        # Chart, dialog and macro sheets are not listed; a sheet whose
        # relationship is missing is, and fails only when it is read.
        next if relationship && !WORKSHEET.match?(relationship.type)

        target = relationship&.target
        target = nil if target && !package.part?(target)
        SheetEntry.new(name: attributes[:name], state: attributes[:state], target: target)
      end

      Info.new(sheets: sheets, date1904: handler.date1904,
               shared_strings_part: part_of(relationships, SHARED_STRINGS, package),
               styles_part: part_of(relationships, STYLES, package))
    end

    def part_of(relationships, type, package)
      target = relationships.find { |relationship| type.match?(relationship.type) && relationship.target }&.target
      target if target && package.part?(target)
    end

    # Reads workbookPr and the sheets of the workbook part.
    class WorkbookHandler < XML::Parser::Handler
      STATES = { nil => :visible, "visible" => :visible, "hidden" => :hidden, "veryHidden" => :very_hidden }.freeze

      attr_reader :sheets, :date1904

      def initialize(part:, limits:, source_label:)
        super()
        @part = part
        @limits = limits
        @source_label = source_label
        @sheets = []
        @date1904 = false
      end

      def start(name, attributes)
        case name
        when "workbookPr" then @date1904 = TRUE_VALUES.include?(attributes["date1904"].to_s.downcase)
        when "sheet" then sheet(attributes)
        end
      end

      private

      def sheet(attributes)
        name = Escapes.decode(attributes["name"].to_s)
        max = @limits.max_cell_bytes
        if max && name.bytesize > max
          raise LimitExceededError.new("A sheet name is over the #{max}-byte limit", limit: :max_cell_bytes,
                                                                                     source: @source_label, part: @part)
        end
        max_entries = @limits.max_entries
        if max_entries && @sheets.size >= max_entries
          raise LimitExceededError.new("The workbook lists more than #{max_entries} sheets", limit: :max_entries,
                                                                                            source: @source_label,
                                                                                            part: @part)
        end

        state = STATES.fetch(attributes["state"]) { :visible }
        @sheets << { name: name, state: state, id: attributes["id"] }
      end
    end
  end
end
