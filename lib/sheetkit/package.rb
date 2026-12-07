# frozen_string_literal: true

require "zip"

module SheetKit
  # The ZIP container of a workbook and its Open Packaging Conventions
  # (SPECIFICATION.md, sections 5.2, 7 and 8). Internal API.
  #
  # - The directory is checked before rubyzip reads it: the entry count from
  #   the end-of-central-directory record, against Limits#max_entries.
  # - Entry names are only looked up, never used as paths; nothing is
  #   extracted. Part names compare case-insensitively, as OPC requires, and
  #   a name that appears twice is refused rather than one copy picked.
  # - Parts are read only when asked for, as streams, each counted against
  #   max_part_bytes and max_compression_ratio as it inflates, whatever the
  #   directory claims. Only stored and deflated, unencrypted entries are
  #   read.
  # - #format finds the main part through the package relationships and its
  #   content type, and refuses what it cannot read.
  class Package
    CONTENT_TYPES = "[Content_Types].xml"
    ROOT_RELATIONSHIPS = "_rels/.rels"
    OFFICE_DOCUMENT = %r{/officeDocument\z}

    FORMATS = {
      "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml" => :xlsx,
      "application/vnd.openxmlformats-officedocument.spreadsheetml.template.main+xml" => :xlsx,
      "application/vnd.ms-excel.sheet.macroEnabled.main+xml" => :xlsm,
      "application/vnd.ms-excel.template.macroEnabled.main+xml" => :xlsm
    }.freeze
    XLSB = "application/vnd.ms-excel.sheet.binary.macroEnabled.main"
    ODS_MIMETYPE = "application/vnd.oasis.opendocument.spreadsheet"

    STORED = 0
    DEFLATED = 8
    ENCRYPTED_FLAGS = 0x0001 | 0x0040

    EOCD = "PK\x05\x06".b
    ZIP64_LOCATOR = "PK\x06\x07".b
    ZIP64_EOCD = "PK\x06\x06".b
    EOCD_SEARCH_BYTES = 22 + 65_535

    Relationship = Struct.new(:id, :type, :target, :external, keyword_init: true) do
      def external? = external
    end

    attr_reader :main_part

    def self.open(io, limits:, source_label:)
      package = new(io, limits: limits, source_label: source_label)
      return package unless block_given?

      begin
        yield package
      ensure
        package.close
      end
    end

    def initialize(io, limits:, source_label:)
      @limits = limits
      @source_label = source_label
      check_entry_count(io)
      @zip = Zip::File.new(io, buffer: true)
      @entries = index(@zip.entries)
    rescue Zip::Error, EOFError => e
      raise InvalidFileError.new("The ZIP container cannot be read (#{e.class.name.split('::').last})",
                                 source: source_label)
    end

    def close
      @zip&.close
      @zip = nil
    end

    def part?(name)
      @entries.key?(key(name))
    end

    # :xlsx or :xlsm; raises UnsupportedFormatError for anything else.
    def format
      @format ||= detect_format
    end

    # Yields an IO over the inflated part, limited as described above.
    def open_part(name)
      entry = @entries[key(name)] or raise InvalidFileError.new("The part is missing", source: @source_label, part: name)
      check_entry(entry, name)
      entry.get_input_stream do |stream|
        yield PartIO.new(stream, entry: entry, part: name, limits: @limits, source_label: @source_label)
      end
    rescue Zip::Error, Zlib::Error => e
      raise InvalidFileError.new("The part cannot be inflated (#{e.class.name.split('::').last})",
                                 source: @source_label, part: name)
    end

    # The whole part as a binary String, for small parts.
    def read_part(name)
      open_part(name) do |io|
        data = "".b
        while (chunk = io.read(PartIO::CHUNK_BYTES))
          data << chunk
        end
        data
      end
    end

    # The relationships of a part (or of the package, for nil), with targets
    # resolved to part names; [] when the part has none.
    def relationships(part = nil)
      name = relationships_part(part)
      return [] unless part?(name)

      handler = RelationshipsHandler.new
      open_part(name) { |io| XML::Parser.parse(io, handler, part: name, source_label: @source_label) }
      handler.relationships.map do |attributes|
        external = attributes["TargetMode"].to_s.casecmp?("External")
        target = external ? attributes["Target"] : resolve(part, attributes["Target"].to_s, name)
        Relationship.new(id: attributes["Id"], type: attributes["Type"].to_s, target: target, external: external)
      end
    end

    # A part name for target, relative to the part source (or the package).
    # Refuses a target outside the package.
    def resolve(source, target, relationships_part = nil)
      base = target.start_with?("/") ? [] : (source.to_s.split("/")[0...-1] || [])
      segments = base.dup
      target.split("/").each do |segment|
        case segment
        when "", "." then next
        when ".."
          if segments.empty?
            raise InvalidFileError.new("A relationship points outside the package",
                                       source: @source_label, part: relationships_part)
          end
          segments.pop
        else segments << segment
        end
      end
      segments.join("/")
    end

    private

    def key(name)
      name.to_s.delete_prefix("/").downcase
    end

    def index(entries)
      max = @limits.max_entries
      if max && entries.size > max
        raise LimitExceededError.new("The ZIP directory has more than #{max} entries", limit: :max_entries,
                                                                                         source: @source_label)
      end

      entries.each_with_object({}) do |entry, index|
        next if entry.name.end_with?("/")

        name = key(entry.name)
        if index.key?(name)
          raise InvalidFileError.new("The ZIP directory names a part twice", source: @source_label)
        end

        index[name] = entry
      end
    end

    def check_entry(entry, name)
      if entry.gp_flags.to_i.anybits?(ENCRYPTED_FLAGS)
        raise UnsafeContentError.new("The part is encrypted", source: @source_label, part: name)
      end
      return if [STORED, DEFLATED].include?(entry.compression_method)

      raise UnsafeContentError.new("The part uses compression method #{entry.compression_method}",
                                   source: @source_label, part: name)
    end

    def detect_format
      return detect_open_document unless part?(CONTENT_TYPES)

      office = relationships.find { |relationship| OFFICE_DOCUMENT.match?(relationship.type) && !relationship.external? }
      refuse(:not_a_spreadsheet, "The package has no main document") unless office && part?(office.target)

      content_type = content_type_of(office.target)
      refuse(:xlsb, "Binary workbooks (.xlsb) are not read") if content_type == XLSB
      format = FORMATS[content_type] or refuse(:not_a_spreadsheet, "The package is not a spreadsheet")
      @main_part = office.target
      format
    end

    def detect_open_document
      if part?("mimetype")
        mimetype = open_part("mimetype") { |io| io.read(256).to_s }
        refuse(:ods, "OpenDocument spreadsheets are not read") if mimetype.start_with?(ODS_MIMETYPE)
      end
      refuse(:not_a_spreadsheet, "The ZIP file is not a spreadsheet")
    end

    def content_type_of(part)
      handler = ContentTypesHandler.new
      open_part(CONTENT_TYPES) do |io|
        XML::Parser.parse(io, handler, part: CONTENT_TYPES, source_label: @source_label)
      end
      handler.overrides[key(part)] || handler.defaults[File.extname(part).delete_prefix(".").downcase]
    end

    def relationships_part(part)
      return ROOT_RELATIONSHIPS if part.nil?

      directory, _, base = part.rpartition("/")
      [directory, "_rels", "#{base}.rels"].reject(&:empty?).join("/")
    end

    def refuse(reason, message)
      raise UnsupportedFormatError.new(message, reason: reason, source: @source_label)
    end

    # The entry count from the end-of-central-directory record (or its ZIP64
    # form), read before rubyzip builds an entry for each.
    def check_entry_count(io)
      max = @limits.max_entries
      return unless max

      count = entry_count(io)
      return unless count && count > max

      raise LimitExceededError.new("The ZIP directory has more than #{max} entries", limit: :max_entries,
                                                                                       source: @source_label)
    ensure
      io.rewind
    end

    def entry_count(io)
      size = io.size
      tail_size = [size, EOCD_SEARCH_BYTES].min
      io.seek(size - tail_size)
      tail = io.read(tail_size).to_s.b
      at = tail.rindex(EOCD) or return nil
      count = tail.byteslice(at + 10, 2).to_s.unpack1("v")
      return count unless count == 0xFFFF

      locator = at >= 20 ? tail.byteslice(at - 20, 20) : nil
      return count unless locator&.start_with?(ZIP64_LOCATOR)

      io.seek(locator.byteslice(8, 8).unpack1("Q<"))
      record = io.read(56).to_s.b
      record.start_with?(ZIP64_EOCD) ? record.byteslice(32, 8).unpack1("Q<") : count
    rescue IOError, SystemCallError, TypeError, ArgumentError
      nil
    end

    # Collects the Relationship elements of a .rels part.
    class RelationshipsHandler < XML::Parser::Handler
      attr_reader :relationships

      def initialize
        super
        @relationships = []
      end

      def start(name, attributes)
        @relationships << attributes if name == "Relationship"
      end
    end

    # Collects [Content_Types].xml: defaults by extension, overrides by part.
    class ContentTypesHandler < XML::Parser::Handler
      attr_reader :defaults, :overrides

      def initialize
        super
        @defaults = {}
        @overrides = {}
      end

      def start(name, attributes)
        case name
        when "Default" then @defaults[attributes["Extension"].to_s.downcase] = attributes["ContentType"]
        when "Override" then @overrides[attributes["PartName"].to_s.delete_prefix("/").downcase] = attributes["ContentType"]
        end
      end
    end
  end

  # An inflating part, counted against Limits#max_part_bytes and
  # #max_compression_ratio as it is read. Internal API.
  class PartIO
    CHUNK_BYTES = 64 * 1024

    def initialize(stream, entry:, part:, limits:, source_label:)
      @stream = stream
      @part = part
      @source_label = source_label
      @max_part_bytes = limits.max_part_bytes
      @max_ratio = limits.max_compression_ratio
      @compressed = [entry.compressed_size.to_i, 1].max
      @bytes = 0
    end

    attr_reader :bytes

    def read(length = CHUNK_BYTES, _buffer = nil)
      data = @stream.read(length)
      return nil if data.nil? || data.empty?

      @bytes += data.bytesize
      check
      data.b
    end

    private

    def check
      if @max_part_bytes && @bytes > @max_part_bytes
        raise LimitExceededError.new("The part inflates to more than #{@max_part_bytes} bytes",
                                     limit: :max_part_bytes, source: @source_label, part: @part)
      end
      return unless @max_ratio && @bytes > Limits::RATIO_FLOOR && @bytes > @max_ratio * @compressed

      raise LimitExceededError.new("The part inflates more than #{@max_ratio} times its compressed size",
                                   limit: :max_compression_ratio, source: @source_label, part: @part)
    end
  end
end
