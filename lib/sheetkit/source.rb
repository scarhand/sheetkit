# frozen_string_literal: true

require "pathname"
require "tempfile"

module SheetKit
  # Where a Reader's bytes come from: a path, a Pathname, or an IO-like
  # object that responds to read (SPECIFICATION.md, section 6.1).
  #
  # Each pass opens a Stream. A path is opened and closed by the pass. A
  # seekable IO is read from its position at construction on every pass. A
  # non-seekable IO is copied to a Tempfile on first use, counted against
  # Limits#max_bytes, so it can be read again; #close removes the copy.
  # Caller-owned IO is closed only with close_io: true, by #close (or once
  # copied).
  class Source
    attr_reader :label

    def initialize(source, close_io: false, source_label: nil)
      @close_io = close_io

      # Pathname responds to read (it reads the whole file), so paths come first.
      if source.is_a?(String) || source.is_a?(Pathname)
        @path = source.to_s
        @label = source_label || @path
      elsif source.respond_to?(:read)
        @io = source
        @label = source_label || (source.respond_to?(:path) ? source.path : nil)
        @initial_position = initial_position(source)
        raise ArgumentError, "close_io requires a closeable IO-like source" if @close_io && !source.respond_to?(:close)
      elsif source.respond_to?(:to_path)
        @path = source.to_path
        @label = source_label || @path
      else
        raise ArgumentError, "source must be a filesystem path or an IO-like object"
      end
    end

    # Yields a Stream for one pass, and closes what the pass opened.
    def open(limits:)
      io, owned = open_io(limits)
      begin
        stream = Stream.new(io, label: @label, limits: limits)
        yield stream
      ensure
        stream&.close
        io.close if owned
      end
    end

    # Removes the copy of a non-seekable IO, and closes the caller's IO with
    # close_io: true.
    def close
      @spool&.close!
      @spool = nil
      close_caller_io if @close_io && @io
    end

    private

    def initial_position(io)
      return unless io.respond_to?(:pos) && io.respond_to?(:seek)

      io.pos
    rescue IOError, Errno::ESPIPE
      nil
    end

    def open_io(limits)
      if @path
        begin
          return [File.open(@path, "rb"), true]
        rescue SystemCallError => e
          raise Error.new("The file cannot be opened (#{e.class.name.split('::').last})", source: @label)
        end
      end
      return [rewound(@spool), false] if @spool

      raise Error.new("The IO source is closed", source: @label) if @io.respond_to?(:closed?) && @io.closed?

      if @initial_position
        @io.seek(@initial_position)
        return [@io, false]
      end

      @spool = spool(limits)
      [rewound(@spool), false]
    end

    def rewound(io)
      io.rewind
      io
    end

    def spool(limits)
      file = Tempfile.new("sheetkit")
      file.binmode
      bytes = 0
      max = limits.max_bytes
      while (chunk = @io.read(Stream::CHUNK_BYTES)) && !chunk.empty?
        bytes += chunk.bytesize
        if max && bytes > max
          file.close!
          raise LimitExceededError.new("The input is over the #{max}-byte limit", limit: :max_bytes, source: @label)
        end
        file.write(chunk)
      end
      file.flush
      close_caller_io if @close_io
      file
    end

    def close_caller_io
      @io.close unless @io.respond_to?(:closed?) && @io.closed?
    end
  end

  # The bytes of one pass over a Source, from a seekable IO, counted against
  # Limits#max_bytes. Internal API.
  class Stream
    HEAD_BYTES = 8192
    CHUNK_BYTES = 64 * 1024

    attr_reader :label

    def initialize(io, label:, limits:)
      @io = io
      @label = label
      @max_bytes = limits.max_bytes
      @start = io.pos
      @bytes = 0
      @eof = false
      check_size
    end

    # Up to HEAD_BYTES from the start, without consuming them.
    def head
      @head ||= begin
        data = read(HEAD_BYTES) || "".b
        @io.seek(@start)
        @bytes = 0
        @eof = false
        data
      end
    end

    # The next bytes, binary, or nil at the end.
    def read(length = CHUNK_BYTES)
      return nil if @eof

      data = @io.read(length)
      if data.nil? || data.empty?
        @eof = true
        return nil
      end

      @bytes += data.bytesize
      exceeded if @max_bytes && @bytes > @max_bytes
      data.b
    end

    # The input as a seekable IO from its start with a size, for a ZIP, which
    # is read from its central directory at the end.
    def seekable_io
      @io.seek(@start)
      return @io if @start.zero? && @io.respond_to?(:size)

      @copy ||= begin
        file = Tempfile.new("sheetkit")
        file.binmode
        while (chunk = read)
          file.write(chunk)
        end
        file.flush
        file
      end
      @copy.rewind
      @copy
    end

    def close
      @copy&.close!
      @copy = nil
    end

    private

    # The size is known, so an input over max_bytes is refused before any of
    # it is read.
    def check_size
      return unless @max_bytes

      size = size_of(@io)
      exceeded if size && size - @start > @max_bytes
    end

    def size_of(io)
      return io.size if io.respond_to?(:size)

      ending = io.seek(0, IO::SEEK_END) && io.pos
      io.seek(@start)
      ending
    rescue IOError, SystemCallError
      nil
    end

    def exceeded
      raise LimitExceededError.new("The input is over the #{@max_bytes}-byte limit", limit: :max_bytes, source: @label)
    end
  end
end
