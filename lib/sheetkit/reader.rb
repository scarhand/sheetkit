# frozen_string_literal: true

module SheetKit
  # Lists the sheets of a spreadsheet and streams the rows of one
  # (SPECIFICATION.md, section 6.1).
  #
  #   reader = SheetKit::Reader.new("log.csv")
  #   reader.format                       # => :csv
  #   reader.each_row { |row| row.cells.map(&:to_s) }
  #
  # source is a path, a Pathname or an IO-like object that responds to read.
  # The format is detected from the first bytes, never the name. format:
  # :csv or :tsv chooses how text is split, and :xlsx or :xlsm requires that
  # kind of workbook; none of them makes SheetKit read a file as something it
  # is not. csv: takes encoding:, col_sep: and row_sep: for delimited text
  # (section 6.6).
  #
  # limits: a SheetKit::Limits, or a Hash of its keywords. Limits::DEFAULT
  # unless given; Limits.none switches them off.
  #
  # evaluate: true, or { functions: [...] } to narrow the allow-list, makes
  # each_row of a workbook evaluate formulas without a saved result
  # (section 6.7). It reads the sheet, and the sheets it refers to, in
  # passes of their own before the first row is yielded.
  #
  # Each of format, sheets and each_row reads the source in a pass of its
  # own. A workbook's sheet list is read once and kept; its shared strings
  # and styles are read by each pass over a sheet.
  class Reader
    FORMATS = %i[xlsx xlsm csv tsv].freeze
    TEXT_FORMATS = %i[csv tsv].freeze
    CSV_OPTIONS = %i[encoding col_sep row_sep].freeze

    attr_reader :limits

    def initialize(source, format: nil, close_io: false, source_label: nil, limits: Limits::DEFAULT, csv: {},
                   evaluate: false)
      raise ArgumentError, "format must be one of #{FORMATS.join(', ')} or nil" unless format.nil? || FORMATS.include?(format)

      unknown = csv.keys - CSV_OPTIONS
      raise ArgumentError, "unknown csv option #{unknown.first.inspect}" unless unknown.empty?

      @source = Source.new(source, close_io: close_io, source_label: source_label)
      @requested_format = format
      @limits = Limits.coerce(limits)
      @csv = csv.dup.freeze
      @functions = functions_of(evaluate)
    end

    def source_label
      @source.label
    end

    # :xlsx, :xlsm, :csv or :tsv. Raises UnsupportedFormatError for a format
    # this gem recognises but does not read, or one that is not format:.
    def format
      @format ||= requested(@source.open(limits: @limits) { |stream| detect(stream) })
    end

    def sheets
      return [Sheet.new(name: source_label, index: 0)] if text?

      @sheets ||= workbook.sheets.each_with_index.map do |entry, index|
        Sheet.new(name: entry.name, index: index, state: entry.state,
                  merged_ranges: -> { sheet_metadata(index).merged_ranges },
                  hidden_columns: -> { sheet_metadata(index).hidden_columns })
      end.freeze
    end

    # Streams the rows of a sheet, given as a Sheet, its index or its name.
    # Returns an Enumerator without a block.
    def each_row(sheet = 0, &block)
      return enum_for(__method__, sheet) unless block

      found = find_sheet(sheet)
      clock = Clock.new(@limits.max_seconds)
      return each_workbook_row(found, clock, &block) unless text?

      @source.open(limits: @limits) do |stream|
        table = Text::Table.new(stream, format: format, options: @csv, limits: @limits, clock: clock,
                                        source_label: source_label)
        table.each_row { |row| clock.outside { block.call(row) } }
      end
      nil
    end

    # Removes any copy of a non-seekable source and closes the caller's IO
    # with close_io: true.
    def close
      @source.close
    end

    private

    def text?
      TEXT_FORMATS.include?(format)
    end

    def each_workbook_row(sheet, clock, &block)
      emit = ->(row) { clock.outside { block.call(row) } }
      # The shared strings and styles, read once for all passes.
      parts = {}
      computed = @functions && evaluation(sheet.index, clock, parts)
      with_worksheet(sheet.index, clock, computed: computed, parts: parts) { |worksheet| worksheet.each_row(&emit) }
      nil
    end

    # The results of the sheet's formulas without a saved result, found in
    # passes of their own, or nil when it has none.
    def evaluation(index, clock, parts)
      names = workbook.sheets.map { |entry| entry.target && entry.name }
      pass = lambda do |sheet, &block|
        with_worksheet(sheet, clock, parts: parts) { |worksheet| worksheet.each_row(&block) }
      end
      Workbook::Evaluation.new(names, functions: @functions, limits: @limits, &pass).run(index)
    end

    # The functions to evaluate, upper case, or nil when evaluate: is off.
    def functions_of(evaluate)
      case evaluate
      when false then nil
      when true then Formula::FUNCTIONS.keys.freeze
      when Hash
        unless evaluate.keys == [:functions] && evaluate[:functions].is_a?(Array)
          raise ArgumentError, "evaluate: takes functions: and a list of names"
        end

        evaluate[:functions].map do |name|
          raise ArgumentError, "evaluate: functions are names, not #{name.inspect}" unless name.is_a?(String) || name.is_a?(Symbol)

          upper = name.to_s.upcase
          raise ArgumentError, "#{name} is not on the allow-list (#{Formula::FUNCTIONS.keys.join(', ')})" unless Formula::FUNCTIONS.key?(upper)

          upper
        end.uniq.freeze
      else raise ArgumentError, "evaluate: must be false, true or { functions: [...] }"
      end
    end

    def sheet_metadata(index)
      @sheet_metadata ||= {}
      @sheet_metadata[index] ||= with_worksheet(index, Clock.new(@limits.max_seconds), styles: false, &:metadata)
    end

    # The workbook's sheets, date system and parts, read once.
    def workbook
      @workbook ||= with_package(Clock.new(@limits.max_seconds)) do |package, clock|
        Workbook.read(package, limits: @limits, clock: clock, source_label: source_label)
      end
    end

    # One pass over a worksheet: its shared strings and styles first, read
    # whole, since parts are read one at a time, then the worksheet itself.
    # parts, a Hash, keeps them for the next pass of the same each_row.
    def with_worksheet(index, clock, styles: true, computed: nil, parts: nil)
      info = workbook
      entry = info.sheets.fetch(index)
      with_package(clock) do |package|
        unless entry.target
          raise InvalidFileError.new("The worksheet part of sheet #{index} is missing", source: source_label)
        end

        context = { limits: @limits, clock: clock, source_label: source_label }
        if parts&.include?(:strings)
          strings, formats = parts.values_at(:strings, :formats)
        else
          strings = styles && info.shared_strings_part && Workbook::SharedStrings.read(package, info.shared_strings_part, **context)
          formats = styles && info.styles_part && Workbook::Styles.read(package, info.styles_part, **context)
          parts&.update(strings: strings, formats: formats)
        end
        yield Workbook::Worksheet.new(package, entry.target, strings: strings || nil, styles: formats || nil,
                                                          date1904: info.date1904, computed: computed, **context)
      end
    end

    def with_package(clock)
      format
      @source.open(limits: @limits) do |stream|
        Package.open(stream.seekable_io, limits: @limits, source_label: source_label, clock: clock) do |package|
          package.format
          yield package, clock
        end
      end
    end

    def detect(stream)
      case Detector.kind(stream.head)
      when :zip
        Package.open(stream.seekable_io, limits: @limits, source_label: source_label,
                                         clock: Clock.new(@limits.max_seconds), &:format)
      when :ole
        reason = Detector.ole_reason(stream)
        message = reason == :encrypted ? "Password-protected workbooks are not read" : "Legacy .xls workbooks are not read"
        raise UnsupportedFormatError.new(message, reason: reason, source: source_label)
      when :binary
        raise UnsupportedFormatError.new("The file is not a spreadsheet", reason: :not_a_spreadsheet,
                                                                           source: source_label)
      else :csv
      end
    end

    # The detected format, checked against format: when it was passed.
    def requested(detected)
      return detected if @requested_format.nil? || @requested_format == detected
      return @requested_format if TEXT_FORMATS.include?(@requested_format) && TEXT_FORMATS.include?(detected)

      message = if TEXT_FORMATS.include?(detected)
                  "The file is delimited text, not a workbook"
                elsif TEXT_FORMATS.include?(@requested_format)
                  "The file is a workbook, not delimited text"
                else
                  "The workbook is #{detected}, not #{@requested_format}"
                end
      raise UnsupportedFormatError.new(message, reason: :not_a_spreadsheet, source: source_label)
    end

    # A Sheet, an index in sheets, or a name: exact first, then without
    # regard to case, as Excel compares sheet names.
    def find_sheet(sheet)
      all = sheets
      found = case sheet
              when Sheet then all.find { |candidate| candidate.index == sheet.index && candidate.name == sheet.name }
              when Integer then all.find { |candidate| candidate.index == sheet }
              when String, Symbol
                name = sheet.to_s
                all.find { |candidate| candidate.name == name } ||
                  all.find { |candidate| candidate.name&.casecmp?(name) }
              end
      found or raise SheetNotFoundError.new("No sheet #{sheet.inspect}", source: source_label)
    end

  end
end
