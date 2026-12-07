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
  # format: :xlsx, :xlsm, :csv or :tsv skips detection; nil detects it from
  # the first bytes, never the name. csv: takes encoding:, col_sep: and
  # row_sep: for delimited text (section 6.6).
  #
  # limits: a SheetKit::Limits, or a Hash of its keywords. Limits::DEFAULT
  # unless given; Limits.none switches them off.
  #
  # Workbooks are recognised and checked in this milestone (M1); their sheets
  # and rows arrive in M2.
  class Reader
    FORMATS = %i[xlsx xlsm csv tsv].freeze
    TEXT_FORMATS = %i[csv tsv].freeze
    CSV_OPTIONS = %i[encoding col_sep row_sep].freeze

    attr_reader :limits

    def initialize(source, format: nil, close_io: false, source_label: nil, limits: Limits::DEFAULT, csv: {})
      raise ArgumentError, "format must be one of #{FORMATS.join(', ')} or nil" unless format.nil? || FORMATS.include?(format)

      unknown = csv.keys - CSV_OPTIONS
      raise ArgumentError, "unknown csv option #{unknown.first.inspect}" unless unknown.empty?

      @source = Source.new(source, close_io: close_io, source_label: source_label)
      @format = format
      @limits = Limits.coerce(limits)
      @csv = csv.dup.freeze
    end

    def source_label
      @source.label
    end

    # :xlsx, :xlsm, :csv or :tsv. Raises UnsupportedFormatError for a format
    # this gem recognises but does not read.
    def format
      @format ||= @source.open(limits: @limits) { |stream| detect(stream) }
    end

    def sheets
      return [Sheet.new(name: source_label, index: 0)] if text?

      workbook_pending
    end

    # Streams the rows of a sheet, given as a Sheet, its index or its name.
    # Returns an Enumerator without a block.
    def each_row(sheet = 0, &block)
      return enum_for(__method__, sheet) unless block

      find_sheet(sheet)
      clock = Clock.new(@limits.max_seconds)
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

    def detect(stream)
      case Detector.kind(stream.head)
      when :zip
        Package.open(stream.seekable_io, limits: @limits, source_label: source_label, &:format)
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

    def find_sheet(sheet)
      found = sheets.find do |candidate|
        case sheet
        when Sheet then candidate.index == sheet.index && candidate.name == sheet.name
        when Integer then candidate.index == sheet
        else !sheet.nil? && candidate.name == sheet.to_s
        end
      end
      found or raise SheetNotFoundError.new("No sheet #{sheet.inspect}", source: source_label)
    end

    def workbook_pending
      raise NotImplementedError, "Reading the sheets of a workbook arrives in milestone M2"
    end
  end
end
