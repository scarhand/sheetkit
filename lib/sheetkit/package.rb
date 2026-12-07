# frozen_string_literal: true

require "zip"

module SheetKit
  # The ZIP container of a workbook and its Open Packaging Conventions
  # (SPECIFICATION.md, sections 5.2, 7 and 8). Internal API.
  #
  # - The end-of-central-directory record is found first: without it the file
  #   is truncated. Its entry count (or the ZIP64 one) is checked against
  #   Limits#max_entries before rubyzip builds an entry for each.
  # - Entry names are only looked up, never used as paths; nothing is
  #   extracted. Part names compare case-insensitively, as OPC requires, and
  #   a name that appears twice is refused rather than one copy picked.
  # - A part is read only when asked for, as a stream, and only when its
  #   local header agrees with its directory entry on the name, the
  #   compression method and the encryption flag, when it is stored or
  #   deflated and not encrypted, and when it does not overlap a part read
  #   before. It is counted against max_part_bytes, max_total_bytes and
  #   max_compression_ratio as it inflates, whatever the directory claims.
  # - Relationship targets resolve as OPC does; a target that leaves the
  #   package or names a URI scheme is never followed.
  # - #format finds the main part through the package relationships and its
  #   content type, and refuses what it cannot read.
  # - rubyzip's global settings (Zip.*) are never changed, and its errors,
  #   and Zlib's, never escape.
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
    NUMBERS_PARTS = ["Index/Document.iwa", "Index.zip"].freeze

    STORED = 0
    DEFLATED = 8
    ENCRYPTED_FLAGS = 0x0001 | 0x0040

    LOCAL_HEADER = "PK\x03\x04".b
    LOCAL_HEADER_BYTES = 30
    EOCD = "PK\x05\x06".b
    ZIP64_LOCATOR = "PK\x06\x07".b
    ZIP64_EOCD = "PK\x06\x06".b
    EOCD_BYTES = 22
    EOCD_SEARCH_BYTES = EOCD_BYTES + 65_535
    URI_SCHEME = /\A[A-Za-z][A-Za-z0-9+.-]*:/

    # target is the part name, or nil when the target is external or is not
    # followed (it leaves the package or names a URI scheme).
    Relationship = Struct.new(:id, :type, :target, :external, keyword_init: true) do
      def external? = external
    end

    attr_reader :main_part

    def self.open(io, limits:, source_label:, clock: Clock.new(limits.max_seconds))
      package = new(io, limits: limits, source_label: source_label, clock: clock)
      return package unless block_given?

      begin
        yield package
      ensure
        package.close
      end
    end

    def initialize(io, limits:, source_label:, clock: Clock.new(limits.max_seconds))
      @io = io
      @limits = limits
      @clock = clock
      @source_label = source_label
      @read = {}
      @total = TotalBytes.new(limits.max_total_bytes, source_label)
      declared = check_end_record(io)
      @zip = Zip::File.new(io, buffer: true)
      if @zip.entries.size != declared
        raise InvalidFileError.new("The ZIP directory does not match its end record", source: source_label)
      end

      @entries = index(@zip.entries)
    rescue Zip::Error, Zlib::Error, EOFError, IOError, SystemCallError => e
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
        yield PartIO.new(stream, entry: entry, part: name, limits: @limits, total: @total, source_label: @source_label)
      end
    rescue Zlib::BufError, EOFError
      raise TruncatedFileError.new("The part ends early", source: @source_label, part: name)
    rescue Zip::Error, Zlib::Error, IOError, SystemCallError => e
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

      handler = RelationshipsHandler.new(max: @limits.max_entries, part: name, source_label: @source_label)
      open_part(name) { |io| parse(io, handler, name) }
      handler.relationships.map do |attributes|
        external = attributes["TargetMode"].to_s.casecmp?("External")
        target = external ? nil : resolve(part, attributes["Target"].to_s)
        Relationship.new(id: attributes["Id"], type: attributes["Type"].to_s, target: target, external: external)
      end
    end

    # The part name target points at, from the part source (nil for the
    # package), as OPC resolves it: relative to the source's folder, or from
    # the root when it starts with "/", with percent-encoded characters
    # decoded and "." and ".." applied. nil when the target leaves the
    # package or names a URI scheme.
    def resolve(source, target)
      return nil if target.empty? || URI_SCHEME.match?(target)

      target = decode(target.split("#", 2).first.to_s) or return nil
      segments = target.start_with?("/") ? [] : source.to_s.split("/")[0...-1].to_a
      target.split("/").each do |segment|
        case segment
        when "", "." then next
        when ".."
          return nil if segments.empty?

          segments.pop
        else segments << segment
        end
      end
      segments.empty? ? nil : segments.join("/")
    end

    # The key a part name is compared by: UTF-8, without a leading "/", and
    # case-folded, as OPC compares part names. rubyzip gives names as
    # binary strings, so both sides are made UTF-8 first. A name that is
    # not valid UTF-8 is compared byte for byte, with ASCII folded.
    def self.key(name)
      text = name.to_s.dup.force_encoding(Encoding::UTF_8).delete_prefix("/")
      text.valid_encoding? ? text.downcase(:fold) : text.b.downcase
    end

    private

    def key(name)
      Package.key(name)
    end

    def decode(target)
      decoded = target.b.gsub(/%(\h\h)/) { Regexp.last_match(1).hex.chr }.force_encoding(Encoding::UTF_8)
      decoded.valid_encoding? ? decoded : nil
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
        raise InvalidFileError.new("The ZIP directory names a part twice", source: @source_label) if index.key?(name)

        index[name] = entry
      end
    end

    def check_entry(entry, name)
      flags = entry.gp_flags.to_i
      unsafe("The part is encrypted", name) if flags.anybits?(ENCRYPTED_FLAGS)
      unless [STORED, DEFLATED].include?(entry.compression_method)
        unsafe("The part uses compression method #{entry.compression_method}", name)
      end
      check_local_header(entry, name, flags)
    end

    # The local header must agree with the directory, and the part's bytes
    # must not overlap those of another part read in this pass.
    def check_local_header(entry, name, flags)
      offset = entry.local_header_offset.to_i
      header = read_at(offset, LOCAL_HEADER_BYTES)
      unless header&.bytesize == LOCAL_HEADER_BYTES && header.start_with?(LOCAL_HEADER)
        raise InvalidFileError.new("The part's local header is missing", source: @source_label, part: name)
      end

      local_flags, method = header.unpack("@6vv")
      name_length, extra_length = header.unpack("@26vv")
      local_name = read_at(offset + LOCAL_HEADER_BYTES, name_length).to_s
      if local_name != entry.name.b || method != entry.compression_method ||
         local_flags.anybits?(ENCRYPTED_FLAGS) != flags.anybits?(ENCRYPTED_FLAGS)
        unsafe("The part's local header disagrees with its directory entry", name)
      end

      finish = offset + LOCAL_HEADER_BYTES + name_length + extra_length + entry.compressed_size.to_i
      check_overlap(key(name), offset...finish, name)
    end

    def check_overlap(part_key, range, name)
      @read.each do |other, other_range|
        next if other == part_key
        next if range.end <= other_range.begin || other_range.end <= range.begin

        unsafe("The part overlaps another part", name)
      end
      @read[part_key] = range
    end

    # Reads length bytes at offset, leaving the IO where it was, for
    # rubyzip, which shares it.
    def read_at(offset, length)
      position = @io.pos
      @io.seek(offset)
      @io.read(length)&.b
    ensure
      @io.seek(position) if position
    end

    def unsafe(message, name)
      raise UnsafeContentError.new(message, source: @source_label, part: name)
    end

    def detect_format
      return detect_other_package unless part?(CONTENT_TYPES)

      office = relationships.find { |relationship| OFFICE_DOCUMENT.match?(relationship.type) && !relationship.external? }
      refuse(:not_a_spreadsheet, "The package has no main document") unless office
      unless office.target
        raise InvalidFileError.new("The main document's relationship is not followed", source: @source_label,
                                                                                        part: ROOT_RELATIONSHIPS)
      end
      refuse(:not_a_spreadsheet, "The package has no main document") unless part?(office.target)

      content_type = content_type_of(office.target)
      refuse(:xlsb, "Binary workbooks (.xlsb) are not read") if content_type == XLSB
      format = FORMATS[content_type] or refuse(:not_a_spreadsheet, "The package is not a spreadsheet")
      @main_part = office.target
      format
    end

    def detect_other_package
      if part?("mimetype")
        mimetype = open_part("mimetype") { |io| io.read(256).to_s }
        refuse(:ods, "OpenDocument spreadsheets are not read") if mimetype.start_with?(ODS_MIMETYPE)
      end
      refuse(:numbers, "Apple Numbers documents are not read") if NUMBERS_PARTS.any? { |part| part?(part) }
      refuse(:not_a_spreadsheet, "The ZIP file is not a spreadsheet")
    end

    def content_type_of(part)
      handler = ContentTypesHandler.new(max: @limits.max_entries, part: CONTENT_TYPES, source_label: @source_label)
      open_part(CONTENT_TYPES) { |io| parse(io, handler, CONTENT_TYPES) }
      handler.overrides[key(part)] || handler.defaults[File.extname(part).delete_prefix(".").downcase]
    end

    def parse(io, handler, name)
      XML::Parser.parse(io, handler, part: name, source_label: @source_label, limits: @limits, clock: @clock)
    end

    def relationships_part(part)
      return ROOT_RELATIONSHIPS if part.nil?

      directory, _, base = part.rpartition("/")
      [directory, "_rels", "#{base}.rels"].reject(&:empty?).join("/")
    end

    def refuse(reason, message)
      raise UnsupportedFormatError.new(message, reason: reason, source: @source_label)
    end

    # The end-of-central-directory record must be there; its entry count (or
    # the ZIP64 one) is checked before rubyzip reads the directory, and
    # returned, so a directory rubyzip reads only in part is noticed.
    def check_end_record(io)
      size = io.size
      tail_size = [size, EOCD_SEARCH_BYTES].min
      io.seek(size - tail_size)
      tail = io.read(tail_size).to_s.b
      at = tail.rindex(EOCD)
      unless at && tail.bytesize - at >= EOCD_BYTES
        raise TruncatedFileError.new("The ZIP file has no end-of-central-directory record", source: @source_label)
      end

      count = entry_count(io, tail, at)
      max = @limits.max_entries
      if max && count > max
        raise LimitExceededError.new("The ZIP directory has more than #{max} entries", limit: :max_entries,
                                                                                         source: @source_label)
      end

      count
    ensure
      io.rewind
    end

    def entry_count(io, tail, at)
      count = tail.byteslice(at + 10, 2).unpack1("v")
      return count unless count == 0xFFFF

      locator = at >= 20 ? tail.byteslice(at - 20, 20) : nil
      return count unless locator&.start_with?(ZIP64_LOCATOR)

      io.seek(locator.byteslice(8, 8).unpack1("Q<"))
      record = io.read(56).to_s.b
      record.bytesize == 56 && record.start_with?(ZIP64_EOCD) ? record.byteslice(32, 8).unpack1("Q<") : count
    rescue IOError, SystemCallError
      count
    end

    # A handler that keeps at most max items of a metadata part
    # (Limits#max_entries), so a small ZIP cannot hold millions of them.
    class BoundedHandler < XML::Parser::Handler
      def initialize(max:, part:, source_label:)
        super()
        @max = max
        @part = part
        @source_label = source_label
        @count = 0
      end

      private

      def count!
        @count += 1
        return unless @max && @count > @max

        raise LimitExceededError.new("The part lists more than #{@max} items", limit: :max_entries,
                                                                               source: @source_label, part: @part)
      end
    end

    # Collects the Relationship elements of a .rels part.
    class RelationshipsHandler < BoundedHandler
      attr_reader :relationships

      def initialize(**)
        super
        @relationships = []
      end

      def start(name, attributes)
        return unless name == "Relationship"

        count!
        @relationships << attributes.slice("Id", "Type", "Target", "TargetMode")
      end
    end

    # Collects [Content_Types].xml: defaults by extension, overrides by part.
    class ContentTypesHandler < BoundedHandler
      attr_reader :defaults, :overrides

      def initialize(**)
        super
        @defaults = {}
        @overrides = {}
      end

      def start(name, attributes)
        case name
        when "Default"
          count!
          @defaults[attributes["Extension"].to_s.downcase] = attributes["ContentType"]
        when "Override"
          count!
          @overrides[Package.key(attributes["PartName"])] = attributes["ContentType"]
        end
      end
    end

    # Bytes inflated in one pass, all parts together, against
    # Limits#max_total_bytes.
    class TotalBytes
      def initialize(max, source_label)
        @max = max
        @source_label = source_label
        @bytes = 0
      end

      def add(count, part)
        @bytes += count
        return unless @max && @bytes > @max

        raise LimitExceededError.new("The workbook inflates to more than #{@max} bytes", limit: :max_total_bytes,
                                                                                          source: @source_label,
                                                                                          part: part)
      end
    end
  end

  # An inflating part, counted against Limits#max_part_bytes,
  # #max_total_bytes and #max_compression_ratio as it is read. Errors of
  # rubyzip and Zlib become SheetKit errors here, so the XML parser, which
  # reads through this, reports them as they are. Internal API.
  class PartIO
    CHUNK_BYTES = 64 * 1024

    def initialize(stream, entry:, part:, limits:, total:, source_label:)
      @stream = stream
      @part = part
      @source_label = source_label
      @max_part_bytes = limits.max_part_bytes
      @max_ratio = limits.max_compression_ratio
      @total = total
      @compressed = [entry.compressed_size.to_i, 1].max
      @bytes = 0
    end

    attr_reader :bytes

    def read(length = CHUNK_BYTES, _buffer = nil)
      data = inflate(length)
      return nil if data.nil? || data.empty?

      @bytes += data.bytesize
      check
      @total.add(data.bytesize, @part)
      data.b
    end

    private

    def inflate(length)
      @stream.read(length)
    rescue Zlib::BufError, EOFError
      raise TruncatedFileError.new("The part ends early", source: @source_label, part: @part)
    rescue Zip::Error, Zlib::Error, IOError, SystemCallError => e
      raise InvalidFileError.new("The part cannot be inflated (#{e.class.name.split('::').last})",
                                 source: @source_label, part: @part)
    end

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
