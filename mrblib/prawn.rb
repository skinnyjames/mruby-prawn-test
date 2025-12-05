# frozen_string_literal: true
class File
   module Private
    def self.to_path_str(path, is_optional=false)
      if path.kind_of?(String)
        path
      else
        if path.respond_to?(:to_path)
          path = path.to_path
        elsif path.respond_to?(:to_str)
          path = path.to_str
        elsif is_optional && path.nil?
          nil
        else
          raise TypeError.new("String expected")
        end
      end
    end
  end
end

class Pathname
  ROOT = '/'
  DOT = '.'
  DOT_DOT = '..'
  
  def initialize(path_str)
    path_str = File::Private.to_path_str(path_str)
    @path = path_str.dup
  end
  
  def self.join(*parts)
    parts = parts.flatten
    
    rooted = false
    if parts[0] == ROOT
      rooted = true
    end
    
    parts = parts.select{ |p|
      !p.nil? && p != File::SEPARATOR
    }.map { |p| 
      p.to_s
    }
    
    str = parts.join(File::SEPARATOR)
    if rooted
      str = "#{ROOT}#{str}"
    end
    
    str = str.each_char.inject('') do |acc, cur|
      acc.concat(cur) unless acc[acc.length - 1] == cur && cur == File::SEPARATOR
      acc
    end
    
    str
  end
  
  def +(other)
    Pathname.new(self.to_s + File::SEPARATOR + other.to_s)
  end
  
  # Non-standard
  def <<(other)
    @path.concat(File::SEPARATOR).concat(other.to_s)
    self
  end
  
  def absolute?
    @path.start_with?(ROOT)
  end
  
  def dup
    Pathname.new(@path.dup)
  end
  
  # Non-standard
  def cleanpath!
    parts = each_filename.to_a
    
    if absolute?
      parts.unshift ROOT
    end

    result = []
    parts.each do |part|
      case part
      when DOT
        next
      when DOT_DOT
        case result.last
        when ROOT
          # No parent directory of the root
          next
        when DOT_DOT
          # If the last part was deemed a useful parent ref,
          # then we need this one too.
          result.push(DOT_DOT)
        when nil
          # This is the first part of the path, it must be useful.
          result.push(DOT_DOT)
        else
          # There is a path segment we can just pop to reduce the ..
          result.pop
        end
      else
        result.push(part)
      end
    end

    replace(result.empty? ? DOT : self.class.join(*result))
    
    self
  end

  # Cleans the path by removing consecutive slashes, and useless dots.
  def cleanpath
    dup.cleanpath!
  end
  
  def hash
    @path.hash
  end
  
  def parent
    if root?
      self
    else
      names = each_filename.to_a[0...-1]
      if self.absolute?
        names.unshift(ROOT)
      end
      Pathname.new(Pathname.join(names))
    end
  end
  
  # Non-standard
  def replace(new_path)
    @path = new_path.to_s.dup
    self
  end
  
  def relative?
    !@path.start_with?(ROOT)
  end
  
  def root?
    return false if @path.length == 0
    @path.each_char do |c|
      return false unless c == ROOT
    end
    true
  end
  
  def sub(pattern, replacement)
    Pathname.new(self.to_s.sub(pattern, replacement))
  end
  
  def each_filename
    return self.enum_for(:each_filename) unless block_given?
    
    @path.split(File::SEPARATOR).
      select { |p| p && !p.empty? }.
      each { |f| yield f }
  end
  
  def to_s
    @path.dup
  end
  alias to_str to_s
end

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Base class for different aggregate values and accumulators.
  #
  # @see TTFunk::Min
  # @see TTFunk::Max
  # @see TTFunk::Sum
  class Aggregate
    private

    def coerce(other)
      if other.respond_to?(:value_or)
        other.value_or(0)
      else
        other
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # SFNT table directory.
  class Directory
    # Table descriptors
    # @return [Hash{String => Hash}]
    attr_reader :tables

    # Scaler type
    # @return [Integer]
    attr_reader :scaler_type

    def initialize(io, offset = 0)
      io.seek(offset)

      # https://www.microsoft.com/typography/otspec/otff.htm#offsetTable
      # We're ignoring searchRange, entrySelector, and rangeShift here, but
      # skipping past them to get to the table information.
      @scaler_type, table_count = io.read(12).unpack('Nn')

      @tables = {}
      table_count.times do
        tag, checksum, offset, length = io.read(16).unpack('a4N*')
        @tables[tag] = {
          tag: tag,
          checksum: checksum,
          offset: offset,
          length: length,
        }
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # Data-fork suitcases resource file
  class ResourceFile
    # Resource map
    #
    # @return [Hash]
    attr_reader :map

    # Open a resource file
    #
    # @param path [String, Pathname]
    # @yieldparam resource_file [TTFunk::ResourceFile]
    # @return [any] result of the block
    def self.open(path)
      ::File.open(path, 'rb') { |io|
        file = new(io)
        yield(file)
      }
    end

    # @param io [IO]
    def initialize(io)
      @io = io

      data_offset, map_offset, map_length = @io.read(16).unpack('NNx4N')

      @map = {}
      # skip header copy, next map handle, file reference, and attrs
      @io.pos = map_offset + 24
      type_list_offset, name_list_offset = @io.read(4).unpack('n*')

      type_list_offset += map_offset
      name_list_offset += map_offset

      @io.pos = type_list_offset
      max_index = @io.read(2).unpack1('n')
      0.upto(max_index) do
        type, max_type_index, ref_list_offset = @io.read(8).unpack('A4nn')
        @map[type] = { list: [], named: {} }

        parse_from(type_list_offset + ref_list_offset) do
          0.upto(max_type_index) do
            id, name_ofs, attr = @io.read(5).unpack('nnC')
            data_ofs = @io.read(3)
            data_ofs = data_offset + [0, data_ofs].pack('CA*').unpack1('N')
            handle = @io.read(4).unpack1('N')

            entry = {
              id: id,
              attributes: attr,
              offset: data_ofs,
              handle: handle,
            }

            if name_list_offset + name_ofs < map_offset + map_length
              parse_from(name_ofs + name_list_offset) do
                len = @io.read(1).unpack1('C')
                entry[:name] = @io.read(len)
              end
            end

            @map[type][:list] << entry
            @map[type][:named][entry[:name]] = entry if entry[:name]
          end
        end
      end
    end

    # Get resource
    #
    # @overload [](type, index = 0)
    #   @param type [String]
    #   @param inxed [Integer]
    #   @return [String]
    # @overload [](type, name)
    #   @param type [String]
    #   @param name [String]
    #   @return [String]
    def [](type, index = 0)
      if @map[type]
        collection = index.is_a?(Integer) ? :list : :named
        if @map[type][collection][index]
          parse_from(@map[type][collection][index][:offset]) do
            length = @io.read(4).unpack1('N')
            return @io.read(length)
          end
        end
      end
    end

    # Get resource names
    #
    # @param type [String]
    # @return [Array<String>]
    def resources_for(type)
      ((@map[type] && @map[type][:named]) || {}).keys
    end

    private

    def parse_from(offset)
      saved = @io.pos
      @io.pos = offset
      yield
    ensure
      @io.pos = saved
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # TrueType font collection. Usually a file with `.ttc` extension.
  class Collection
    include Enumerable

    # Load a TrueType collection.
    #
    # @overload open(io)
    #   @param io [IO] IO to read the collection from.
    #   @yieldparam collection [TTFunk::Collection]
    #   @return [any] whatever the block returns
    # @overload open(file_path)
    #   @param file_path [String, Pathname] Path to the font collection file.
    #   @yieldparam collection [TTFunk::Collection]
    #   @return [any] whatever the block returns
    def self.open(path)
      if path.respond_to?(:read)
        result = yield(new(path))
        path.rewind
        result
      else
        ::File.open(path, 'rb') do |io|
          yield(new(io))
        end
      end
    end

    # @param io [IO(#read & #rewind)]
    # @raise [ArgumentError] if `io` doesn't start with a ttc tag
    def initialize(io)
      tag = io.read(4)
      raise ArgumentError, 'not a TTC file' unless tag == 'ttcf'

      _major, _minor = io.read(4).unpack('n*')
      count = io.read(4).unpack1('N')
      @offsets = io.read(count * 4).unpack('N*')

      io.rewind
      @contents = io.read
      @cache = []
    end

    # Number of fonts in this collection.
    #
    # @return [Integer]
    def count
      @offsets.length
    end

    # Iterate over fonts in the collection.
    #
    # @yieldparam font [TTFunk::File]
    # @return [self]
    def each
      count.times do |index|
        yield(self[index])
      end
      self
    end

    # Get font by index.
    #
    # @param index [Integer]
    # @return [TTFunk::File]
    def [](index)
      @cache[index] ||= TTFunk::File.new(@contents, @offsets[index])
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # Encodes a TrueType font subset to its binary representation.
  class TTFEncoder
    # Optimal table order according to TrueType specification.
    OPTIMAL_TABLE_ORDER = [
      'head', 'hhea', 'maxp', 'OS/2', 'hmtx', 'LTSH', 'VDMX',
      'hdmx', 'cmap', 'fpgm', 'prep', 'cvt ', 'loca', 'glyf',
      'kern', 'name', 'post', 'gasp', 'PCLT',
    ].freeze

    # Original font.
    # @return [TTFunk::File]
    attr_reader :original

    # Subset to encode.
    # @return [TTFunk::Subset]
    attr_reader :subset

    # Encoding options.
    # @return [Hash]
    attr_reader :options

    # @param original [TTFunk::File]
    # @param subset [TTFunk::Subset]
    # @param options [Hash]
    # @option options :kerning [Boolean] whether to encode Kerning (`kern`)
    #   table.
    def initialize(original, subset, options = {})
      @original = original
      @subset = subset
      @options = options
    end

    # Encode the font subset.
    #
    # @return [String]
    def encode
      # https://www.microsoft.com/typography/otspec/otff.htm#offsetTable
      search_range = (2**Math.log2(tables.length).floor) * 16
      entry_selector = Integer(Math.log2(2**Math.log2(tables.length).floor))
      range_shift = (tables.length * 16) - search_range
      range_shift = 0 if range_shift.negative?

      newfont = EncodedString.new

      newfont << [
        original.directory.scaler_type,
        tables.length,
        search_range,
        entry_selector,
        range_shift,
      ].pack('Nn*')

      # Tables are supposed to be listed in ascending order whereas there is a
      # known optimal order for table data.
      tables.keys.sort.each do |tag|
        newfont << [tag, checksum(tables[tag])].pack('A4N')
        newfont << Placeholder.new(tag, length: 4)
        newfont << [tables[tag].length].pack('N')
      end

      optimal_table_order.each do |optimal_tag|
        next unless tables.include?(optimal_tag)

        newfont.resolve_placeholder(optimal_tag, [newfont.length].pack('N'))
        newfont << tables[optimal_tag]
        newfont.align!(4)
      end

      sum = checksum(newfont)
      adjustment = 0xB1B0AFBA - sum
      newfont.resolve_placeholder(:checksum, [adjustment].pack('N'))

      newfont.string
    end

    private

    def optimal_table_order
      OPTIMAL_TABLE_ORDER +
        (tables.keys - ['DSIG'] - OPTIMAL_TABLE_ORDER) +
        ['DSIG']
    end

    # "mandatory" tables. Every font should ("should") have these

    def cmap_table
      @cmap_table ||= subset.new_cmap_table
    end

    def glyf_table
      @glyf_table ||= TTFunk::Table::Glyf.encode(glyphs, new_to_old_glyph, old_to_new_glyph)
    end

    def loca_table
      @loca_table ||= TTFunk::Table::Loca.encode(glyf_table[:offsets])
    end

    def hmtx_table
      @hmtx_table ||= TTFunk::Table::Hmtx.encode(original.horizontal_metrics, new_to_old_glyph)
    end

    def hhea_table
      @hhea_table = TTFunk::Table::Hhea.encode(original.horizontal_header, hmtx_table, original, new_to_old_glyph)
    end

    def maxp_table
      @maxp_table ||= TTFunk::Table::Maxp.encode(original.maximum_profile, old_to_new_glyph)
    end

    def post_table
      @post_table ||= TTFunk::Table::Post.encode(original.postscript, new_to_old_glyph)
    end

    def name_table
      @name_table ||= TTFunk::Table::Name.encode(original.name, glyf_table.fetch(:table, ''))
    end

    def head_table
      @head_table ||= TTFunk::Table::Head.encode(original.header, loca_table, new_to_old_glyph)
    end

    # "optional" tables. Fonts may omit these if they do not need them.
    # Because they apply globally, we can simply copy them over, without
    # modification, if they exist.

    def os2_table
      @os2_table ||= TTFunk::Table::OS2.encode(original.os2, subset)
    end

    def cvt_table
      @cvt_table ||= TTFunk::Table::Simple.new(original, 'cvt ').raw
    end

    def fpgm_table
      @fpgm_table ||= TTFunk::Table::Simple.new(original, 'fpgm').raw
    end

    def prep_table
      @prep_table ||= TTFunk::Table::Simple.new(original, 'prep').raw
    end

    def gasp_table
      @gasp_table ||= TTFunk::Table::Simple.new(original, 'gasp').raw
    end

    def kern_table
      # for PDFs, the kerning info is all included in the PDF as the text is
      # drawn. Thus, the PDF readers do not actually use the kerning info in
      # embedded fonts. If the library is used for something else, the
      # generated subfont may need a kerning table... in that case, you need
      # to opt into it.
      if options[:kerning]
        @kern_table ||= TTFunk::Table::Kern.encode(original.kerning, old_to_new_glyph)
      end
    end

    def vorg_table
      @vorg_table ||= TTFunk::Table::Vorg.encode(original.vertical_origins)
    end

    def dsig_table
      @dsig_table ||= TTFunk::Table::Dsig.encode(original.digital_signature)
    end

    def tables
      @tables ||= {
        'cmap' => cmap_table[:table],
        'glyf' => glyf_table[:table],
        'loca' => loca_table[:table],
        'kern' => kern_table,
        'hmtx' => hmtx_table[:table],
        'hhea' => hhea_table,
        'maxp' => maxp_table,
        'OS/2' => os2_table,
        'post' => post_table,
        'name' => name_table,
        'head' => head_table,
        'prep' => prep_table,
        'fpgm' => fpgm_table,
        'cvt ' => cvt_table,
        'VORG' => vorg_table,
        'DSIG' => dsig_table,
        'gasp' => gasp_table,
      }.compact
    end

    def glyphs
      subset.glyphs
    end

    def new_to_old_glyph
      subset.new_to_old_glyph
    end

    def old_to_new_glyph
      subset.old_to_new_glyph
    end

    def checksum(data)
      align(raw(data), 4).unpack('N*').sum & 0xFFFF_FFFF
    end

    def raw(data)
      data.respond_to?(:unresolved_string) ? data.unresolved_string : data
    end

    def align(data, width)
      if (data.length % width).positive?
        data + ("\0" * (width - (data.length % width)))
      else
        data
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Encoded String placeholder.
  #
  # @api private
  class Placeholder
    # Placeholder position in the cintaining Encoded String
    # @return [Integer]
    attr_accessor :position

    # Planceholder name
    # @return [Symbol]
    attr_reader :name

    # Length of the placeholder
    # @return [Integer]
    attr_reader :length

    # @param name [Symbol]
    # @param length [Integer]
    def initialize(name, length: 1)
      @name = name
      @length = length
    end
  end
end


module TTFunk
  # Risen when the final encoded string was requested but there were some
  # unresolved placeholders in it.
  class UnresolvedPlaceholderError < StandardError
  end

  # Risen when a placeholder is added to an Encoded String but it already
  # contains a placeholder with the same name.
  class DuplicatePlaceholderError < StandardError
  end

  # Encoded string takes care of placeholders in binary strings. Placeholders
  # are used when bytes need to be placed in the stream before their value is
  # known.
  #
  # @api private
  class EncodedString
    # @yieldparam [self]
    def initialize
      yield(self) if block_given?
    end

    # Append to string.
    #
    # @param obj [String, Placeholder, EncodedString]
    # @return [self]
    def <<(obj)
      case obj
      when String
        io << obj
      when Placeholder
        add_placeholder(obj)
        io << ("\0" * obj.length)
      when self.class
        # adjust placeholders to be relative to the entire encoded string
        obj.placeholders.each_pair do |_, placeholder|
          add_placeholder(placeholder.dup, placeholder.position + io.length)
        end

        io << obj.unresolved_string
      end

      self
    end

    # Append multiple objects.
    #
    # @param objs [Array<String, Placeholder, EncodedString>]
    # @return [self]
    def concat(*objs)
      objs.each do |obj|
        self << obj
      end
      self
    end

    # Append padding to align string to the specified word width.
    #
    # @param width [Integer]
    # @return [self]
    def align!(width = 4)
      if (length % width).positive?
        self << ("\0" * (width - (length % width)))
      end

      self
    end

    # Length of this string.
    #
    # @return [Integer]
    def length
      io.length
    end

    # Raw string.
    #
    # @return [String]
    # @raise [UnresolvedPlaceholderError] if there are any unresolved
    #   placeholders left.
    def string
      unless placeholders.empty?
        raise UnresolvedPlaceholderError,
          "string contains #{placeholders.size} unresolved placeholder(s)"
      end

      io.string
    end

    # Raw bytes.
    #
    # @return [Array<Integer>]
    # @raise [UnresolvedPlaceholderError] if there are any unresolved
    #   placeholders left.
    def bytes
      string.bytes
    end

    # Unresolved raw string.
    #
    # @return [String]
    def unresolved_string
      io.string
    end

    # Resolve placeholder.
    #
    # @param name [Symbol]
    # @param value [String]
    # @return [void]
    def resolve_placeholder(name, value)
      last_pos = io.pos

      if (placeholder = placeholders[name])
        io.seek(placeholder.position)
        io.write(value[0..placeholder.length])
        placeholders.delete(name)
      end
    ensure
      io.seek(last_pos)
    end

    # Plaholders
    #
    # @return [Hash{Symbol => Plaholder}]
    def placeholders
      @placeholders ||= {}
    end

    private

    def add_placeholder(new_placeholder, pos = io.pos)
      if placeholders.include?(new_placeholder.name)
        raise DuplicatePlaceholderError,
          "placeholder #{new_placeholder.name} already exists"
      end

      new_placeholder.position = pos
      placeholders[new_placeholder.name] = new_placeholder
    end

    def io
      @io ||= StringIO.new(''.b).binmode
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # Encoded String placeholder.
  #
  # @api private
  class Placeholder
    # Placeholder position in the cintaining Encoded String
    # @return [Integer]
    attr_accessor :position

    # Planceholder name
    # @return [Symbol]
    attr_reader :name

    # Length of the placeholder
    # @return [Integer]
    attr_reader :length

    # @param name [Symbol]
    # @param length [Integer]
    def initialize(name, length: 1)
      @name = name
      @length = length
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # Encodes a CFF-based OpenType font subset to its binary representation.
  class OTFEncoder < TTFEncoder
    # Optimal table order according to OpenType specification.
    OPTIMAL_TABLE_ORDER = ['head', 'hhea', 'maxp', 'OS/2', 'name', 'cmap', 'post', 'CFF '].freeze

    private

    # CFF fonts don't maintain a glyf table, all glyph information is stored
    # in the charstrings index. Return an empty hash here to indicate a glyf
    # table should not be encoded.
    def glyf_table
      @glyf_table ||= {}
    end

    # Since CFF fonts don't maintain a glyf table, they also don't maintain
    # a loca table. Return an empty hash here to indicate a loca table
    # shouldn't be encoded.
    def loca_table
      @loca_table ||= {}
    end

    def base_table
      @base_table ||= TTFunk::Table::Simple.new(original, 'BASE').raw
    end

    def cff_table
      @cff_table ||= original.cff.encode(subset)
    end

    def vorg_table
      @vorg_table ||= TTFunk::Table::Vorg.encode(original.vertical_origins)
    end

    def tables
      @tables ||= super.merge(
        'BASE' => base_table,
        'VORG' => vorg_table,
        'CFF ' => cff_table,
      ).compact
    end

    def optimal_table_order
      # DSIG is always last
      OPTIMAL_TABLE_ORDER +
        (tables.keys - ['DSIG'] - OPTIMAL_TABLE_ORDER) +
        ['DSIG']
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # Scientific number representation
  class SciForm
    # Significand
    # @return [Float, Integer]
    attr_reader :significand

    # Exponent
    # @return [Float, Integer]
    attr_reader :exponent

    # @param significand [Float, Integer]
    # @param exponent [Float, Integer]
    def initialize(significand, exponent = 0)
      @significand = significand
      @exponent = exponent
    end

    # Convert to Float.
    #
    # @return [Float]
    def to_f
      significand * (10**exponent)
    end

    # Check equality to another number.
    #
    # @param other [Float, SciForm]
    # @return [Boolean]
    def ==(other)
      case other
      when Float
        other == to_f # rubocop: disable Lint/FloatComparison
      when self.class
        other.significand == significand &&
          other.exponent == exponent
      else
        false
      end
    end

    alias eql? ==
  end
end

# frozen_string_literal: true

module TTFunk
  # Bitfield represents a series of bits that can individually be toggled.
  class BitField
    # Serialized value.
    # @return [Integer]
    attr_reader :value

    # @param value [Integer] initial value
    def initialize(value = 0)
      @value = value
    end

    # Set bit on.
    #
    # @param pos [Integer] bit position
    # @return [void]
    def on(pos)
      @value |= 2**pos
    end

    # If bit on?
    #
    # @param pos [Integer]
    # @return [Boolean]
    def on?(pos)
      (value & (2**pos)).positive?
    end

    # Set bit off.
    #
    # @param pos [Integer]
    # @return [void]
    def off(pos)
      @value &= (2**Math.log2(value).ceil) - (2**pos) - 1
    end

    # Is bit off?
    #
    # @param pos [Integer]
    # @return [Boolean]
    def off?(pos)
      !on?(pos)
    end

    # Get a duplicate of this bit field.
    #
    # @return [BitField]
    def dup
      self.class.new(value)
    end
  end
end

# frozen_string_literal: true

module TTFunk # rubocop: disable Style/Documentation # false positive
  # Bit crunching utility methods.
  module BinUtils
    # Turn a bunch of small integers into one big integer. Assumes big-endian.
    #
    # @param arr [Array<Integer>]
    # @param bit_width [Integer] bit width of the elements
    # @return [Integer]
    def stitch_int(arr, bit_width:)
      value = 0

      arr.each_with_index do |element, index|
        value |= element << (bit_width * index)
      end

      value
    end

    # Slice a big integer into a bunch of small integers. Assumes big-endian.
    #
    # @param value [Integer]
    # @param bit_width [Integer] bit width of the elements
    # @param slice_count [Integer] number of elements to slice into. This is
    #   needed for cases where top bits are zero.
    # @return [Array<Integer>]
    def slice_int(value, bit_width:, slice_count:)
      mask = (2**bit_width) - 1

      Array.new(slice_count) do |i|
        (value >> (bit_width * i)) & mask
      end
    end

    # Two's compliment to an integer.
    #
    # @param num [Integer]
    # @param bit_width [Integer] number width
    # @return [Integer]
    def twos_comp_to_int(num, bit_width:)
      if num >> (bit_width - 1) == 1
        # we want all ones
        mask = (2**bit_width) - 1

        # find 2's complement, i.e. flip bits (xor with mask) and add 1
        -((num ^ mask) + 1)
      else
        num
      end
    end

    # Turns a (sorted) sequence of values into a series of two-element arrays
    # where the first element is the start and the second is the length.
    #
    # @param values [Array<Integer>]
    # @return [Array<Array(Integer, Integer)>]
    def rangify(values)
      values
        .slice_when { |a, b| b - a > 1 }
        .map { |span| [span.first, span.length - 1] }
    end
  end

  BinUtils.extend(BinUtils)
end

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT sub-table
  class SubTable
    # A read past sub-table end was attempted.
    class EOTError < StandardError
    end

    include Reader

    # File or IO this sub-table is in.
    # @return [IO]
    attr_reader :file

    # This sub-table's offset from the file beginning.
    # @return [Integer]
    attr_reader :table_offset

    # This sub-table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [IO]
    # @param offset [Integer]
    # @param length [Integer]
    def initialize(file, offset, length = nil)
      @file = file
      @table_offset = offset
      @length = length
      parse_from(@table_offset) { parse! }
    end

    # End of sub-table?
    #
    # @return [Boolean]
    def eot?
      # if length isn't set yet there's no way to know if we're at the end of
      # the sub-table or not
      return false unless length

      io.pos > table_offset + length
    end

    # Read a series of values.
    #
    # @overload read(bytes, format)
    #   @param bytes [Integer] number of bytes to read.
    #   @param format [String] format to parse the bytes.
    #   @return [Array]
    #   @raise [EOTError]
    #   @see # Ruby Packed data
    def read(*args)
      if eot?
        raise EOTError, 'attempted to read past the end of the table'
      end

      super
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # Minimum aggregate. Its value can only become lower.
  class Min < Aggregate
    # Value
    #
    # @return [Comparable, nil]
    attr_reader :value

    # @param init_value [Comparable] initial value
    def initialize(init_value = nil)
      super()
      @value = init_value
    end

    # Push a value. It will become the new value if it's lower than the current
    # value (or if there was no value).
    #
    # @param new_value [Comparable]
    # @return [void]
    def <<(new_value)
      new_value = coerce(new_value)

      if value.nil? || new_value < value
        @value = new_value
      end
    end

    # Get the stored value or default.
    #
    # @param default [any]
    # @return [any]
    def value_or(default)
      return default if value.nil?

      value
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # Maximum aggregate. Its value can only become greater.
  class Max < Aggregate
    # Value
    #
    # @return [Comparable, nil]
    attr_reader :value

    # @param init_value [Comparable] initial value
    def initialize(init_value = nil)
      super()
      @value = init_value
    end

    # Push a value. It will become the new value if it's greater than the
    # current value (or if there was no value).
    #
    # @param new_value [Comparable]
    # @return [void]
    def <<(new_value)
      new_value = coerce(new_value)

      if value.nil? || new_value > value
        @value = new_value
      end
    end

    # Get the stored value or default.
    #
    # @param default [any]
    # @return [any]
    def value_or(default)
      return default if value.nil?

      value
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # Sum aggreaget. Is sums all pushed values.
  class Sum < Aggregate
    # Value
    #
    # @return [#+]
    attr_reader :value

    # @param init_value [#+] initial value
    def initialize(init_value = 0)
      super()
      @value = init_value
    end

    # Push a value. It will be added to the current value.
    #
    # @param operand [any]
    # @return [void]
    def <<(operand)
      @value += coerce(operand)
    end

    # Get the stored value or default.
    #
    # @param _default [any] Unused. Here for API compatibility.
    # @return [any]
    def value_or(_default)
      # value should always be non-nil
      value
    end
  end
end

# frozen_string_literal: true

module TTFunk
  # Array with indexing starting at 1.
  class OneBasedArray
    include Enumerable

    # @overload initialize(size)
    #   @param size [Integer] number of entries in this array
    # @overload initialize(entries)
    #   @param entries [Array] an array to take entries from
    def initialize(size = 0)
      @entries = Array.new(size)
    end

    # Get element by index.
    #
    # @param idx [Integer]
    # @return [any, nil]
    # @raise IndexError if index is 0
    def [](idx)
      if idx.zero?
        raise IndexError,
          "index #{idx} was outside the bounds of the array"
      end

      entries[idx - 1]
    end

    # Number of elements in this array.
    #
    # @return [Integer]
    def size
      entries.size
    end

    # Convert to native array.
    #
    # @return [Array]
    def to_ary
      entries
    end

    # Iterate over elements.
    #
    # @yieldparam element [any]
    # @return [void]
    def each(&block)
      entries.each(&block)
    end

    private

    attr_reader :entries
  end
end


# TTFunk is a TrueType and OpenType font library written in pure ruby. It
# supports both parsing and encoding of fonts. Also provides limited font
# subsetting.
#
# It supports a veriety of SFNT-based formats:
# * TrueType fonts (ttf)
# * OpenType fonts (otf), with both TrueType and CFF glyph outlines
# * DFont resources (dfont)
# * TrueType Collections (ttc)
#
# While not all TrueType and OpenType tables are implemented the most common
# ones are.
module TTFunk
  # TTFunk-specific exceptions
  class Error < StandardError; end

  # File represents an individual font. It can represents both TrueType and
  # OpenType fonts.
  class File
    # Raw content of the font.
    # @return [String]
    attr_reader :contents

    # Font tables directory.
    # @return [TTFunk::Directory]
    attr_reader :directory

    # Open font file
    #
    # @overload open(io)
    #   @param io [IO] IO to read font content from. IO position and binmode
    #     might change.
    #   @return [TTFunk::File]
    # @overload open(path)
    #   @param path [String, Pathname] Path to file to read the font from.
    #   @return [TTFunk::File]
    def self.open(io_or_path)
      new(verify_and_read(io_or_path))
    end

    # Load a font from a resource file.
    #
    # @param file [String, Pathname] Path to the resource file.
    # @param which [Integer, String] index or name of the font to load
    # @return [TTFunk::File]]
    def self.from_dfont(file, which = 0)
      new(ResourceFile.open(file) { |dfont| dfont['sfnt', which] })
    end

    # Load a font from a TrueType collection.
    #
    # @overload from_ttc(io, which = 0)
    #   @param file [IO] IO to read the collection from.
    #   @param which [Integer] index of the font to load
    #   @return [TTFunk::File]
    # @overload from_ttc(file_path, which = 0)
    #   @param file_path [String, Pathname] Path to the resource file.
    #   @param which [Integer] index of the font to load
    #   @return [TTFunk::File]
    def self.from_ttc(file, which = 0)
      Collection.open(file) { |ttc| ttc[which] }
    end

    # Turn a path or IO into an IO convenient for TTFunk. The resulting IO is
    # going to be in bin mode and its position set to the beginning.
    #
    # @overload verify_and_open(io)
    #   @param io [IO] IO to prepare. Its position and binmode might
    #     change.
    #   @return [io]
    # @overload verify_and_open(path)
    #   @param path [String, Pathname] path of the file to turn into an IO.
    #   @return [IO] newly opened IO for the path
    # @deprecated This method might retain open files for longer than necessary.
    # @see .verify_and_read
    def self.verify_and_open(io_or_path)
      # File or IO
      if io_or_path.respond_to?(:rewind)
        io = io_or_path
        # Rewind if the object we're passed is an IO, so that multiple embeds of
        # the same IO object will work
        io.rewind
        # read the file as binary so the size is calculated correctly
        # guard binmode because some objects acting io-like don't implement it
        io.binmode if io.respond_to?(:binmode)
        return io
      end
      # String or Pathname
      io_or_path = Pathname.new(io_or_path)
      raise ArgumentError, "#{io_or_path} not found" unless io_or_path.file?

      io_or_path.open('rb')
    end

    # Read contents of a path or IO.
    #
    # @overload verify_and_read(io)
    #   @param io [IO] IO to read from. Its position and binmode might
    #     change. IO is read from the beginning regardless of its initial
    #     position.
    #   @return [String]
    # @overload verify_and_read(path)
    #   @param path [String, Pathname] path of the file to read.
    #   @return [String]
    def self.verify_and_read(io_or_path)
      # File or IO
      if io_or_path.respond_to?(:rewind)
        io = io_or_path
        # Rewind if the object we're passed is an IO, so that multiple embeds of
        # the same IO object will work
        io.rewind
        # read the file as binary so the size is calculated correctly
        # guard binmode because some objects acting io-like don't implement it
        io.binmode if io.respond_to?(:binmode)
        return io.read
      end
      # String or Pathname
      io_or_path = Pathname.new(io_or_path)
      raise ArgumentError, "#{io_or_path} not found" unless io_or_path.file?

      io_or_path.binread
    end

    # @param contents [String] binary string containg the font data
    # @param offset [Integer] offset at which the font data starts
    def initialize(contents, offset = 0)
      @contents = StringIO.new(contents)
      @directory = Directory.new(@contents, offset)
    end

    # Glyphs ascent as defined for in the font.
    #
    # @return [Integer]
    def ascent
      @ascent ||= (os2.exists? && os2.ascent && os2.ascent.nonzero?) ||
        horizontal_header.ascent
    end

    # Glyphs descent as defined in the font.
    #
    # @return [Integer]
    def descent
      @descent ||= (os2.exists? && os2.descent && os2.descent.nonzero?) ||
        horizontal_header.descent
    end

    # Line gap as defined in the font.
    #
    # @return [Integer]
    def line_gap
      @line_gap ||= (os2.exists? && os2.line_gap && os2.line_gap.nonzero?) ||
        horizontal_header.line_gap
    end

    # Glyps bounding box as defined in the font.
    #
    # @return [Array(Integer, Integer, Integer, Integer)]
    def bbox
      [header.x_min, header.y_min, header.x_max, header.y_max]
    end

    # Font directory entry for the table with the provided tag.
    #
    # @param tag [String] table tab
    # @return [Hash, nil]
    def directory_info(tag)
      directory.tables[tag.to_s]
    end

    # Font Header (`head`) table
    #
    # @return [TTFunk::Table::Head, nil]
    def header
      @header ||= TTFunk::Table::Head.new(self)
    end

    # Character to Glyph Index Mapping (`cmap`) table
    #
    # @return [TTFunk::Tbale::Cmap, nil]
    def cmap
      @cmap ||= TTFunk::Table::Cmap.new(self)
    end

    # Horizontal Header (`hhea`) table
    #
    # @return [TTFunk::Table::Hhea, nil]
    def horizontal_header
      @horizontal_header ||= TTFunk::Table::Hhea.new(self)
    end

    # Horizontal Metrics (`hmtx`) table
    #
    # @return [TTFunk::Table::Hmtx, nil]
    def horizontal_metrics
      @horizontal_metrics ||= TTFunk::Table::Hmtx.new(self)
    end

    # Maximum Profile (`maxp`) table
    #
    # @return [TTFunk::Table::Maxp, nil]
    def maximum_profile
      @maximum_profile ||= TTFunk::Table::Maxp.new(self)
    end

    # Kerning (`kern`) table
    #
    # @return [TTFunk::Table::Kern, nil]
    def kerning
      @kerning ||= TTFunk::Table::Kern.new(self)
    end

    # Naming (`name`) table
    #
    # @return [TTFunk::Table::Name, nil]
    def name
      @name ||= TTFunk::Table::Name.new(self)
    end

    # OS/2 and Windows Metrics (`OS/2`) table
    #
    # @return [TTFunk::Table:OS2, nil]
    def os2
      @os2 ||= TTFunk::Table::OS2.new(self)
    end

    # PostScript (`post`) table
    #
    # @return [TTFunk::Table::Post, nil]
    def postscript
      @postscript ||= TTFunk::Table::Post.new(self)
    end

    # Index to Location (`loca`) table
    #
    # @return [TTFunk::Table::Loca, nil]
    def glyph_locations
      @glyph_locations ||= TTFunk::Table::Loca.new(self)
    end

    # Glyph Data (`glyf`) table
    #
    # @return [TTFunk::Table::Glyf, nil]
    def glyph_outlines
      @glyph_outlines ||= TTFunk::Table::Glyf.new(self)
    end

    # Standard Bitmap Graphics (`sbix`) table
    #
    # @return [TTFunk::Table::Sbix, nil]
    def sbix
      @sbix ||= TTFunk::Table::Sbix.new(self)
    end

    # Compact Font Format (`CFF `) table
    #
    # @return [Table::Table::Cff, nil]
    def cff
      @cff ||= TTFunk::Table::Cff.new(self)
    end

    # Vertical Origin (`VORG`) table
    #
    # @return [TTFunk::Table::Vorg, nil]
    def vertical_origins
      @vertical_origins ||=
        if directory.tables.include?(TTFunk::Table::Vorg::TAG)
          TTFunk::Table::Vorg.new(self)
        end
    end

    # Digital Signature (`DSIG`) table
    #
    # @return [TTFunk::Table::Dsig, nil]
    def digital_signature
      @digital_signature ||=
        if directory.tables.include?(TTFunk::Table::Dsig::TAG)
          TTFunk::Table::Dsig.new(self)
        end
    end

    # Find glyph by its index.
    #
    # @return [TTFunk::Table::Cff::Charstring] if it's a CFF-based OpenType font
    # @return [TTFunk::Table::Glyf::Simple, TTFunk::Table::Glyf::Compound]
    #   if it's a TrueType font
    def find_glyph(glyph_id)
      if cff.exists?
        cff.top_index[0].charstrings_index[glyph_id].glyph
      else
        glyph_outlines.for(glyph_id)
      end
    end
  end
end

# frozen_string_literal: true
      
      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Header.
      class Header < TTFunk::SubTable
        # CFF table major version.
        # @return [Integer]
        attr_reader :major

        # CFF table minor version.
        # @return [Integer]
        attr_reader :minor

        # Size of the header itself.
        # @return [Integer]
        attr_reader :header_size

        # Size of all offsets from beginning of table.
        # @return [Integer]
        attr_reader :absolute_offset_size

        # Length of header.
        #
        # @return [Integer]
        def length
          4
        end

        # Encode header.
        #
        # @return [String]
        def encode
          [major, minor, header_size, absolute_offset_size].pack('C*')
        end

        private

        def parse!
          @major, @minor, @header_size, @absolute_offset_size = read(4, 'C*')
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Index.
      class Index < TTFunk::SubTable
        include Enumerable

        # Get value by index.
        #
        # @param index [Integer]
        # @return [any]
        def [](index)
          return if index >= items_count

          entry_cache[index] ||=
            decode_item(
              index,
              data_reference_offset + offsets[index],
              offsets[index + 1] - offsets[index],
            )
        end

        # Iterate over index items.
        #
        # @overload each()
        #   @yieldparam item [any]
        #   @return [void]
        # @overload each()
        #   @return [Enumerator]
        def each(&block)
          return to_enum(__method__) unless block

          items_count.times do |i|
            yield(self[i])
          end
        end

        # Numer of items in this index.
        #
        # @return [Integer]
        def items_count
          items.length
        end

        # Encode index.
        #
        # @param args all arguments are passed to `encode_item` method.
        # @return [TTFunk::EncodedString]
        def encode(*args)
          new_items = encode_items(*args)

          if new_items.empty?
            return [0].pack('n')
          end

          if new_items.length > 0xffff
            raise Error, 'Too many items in a CFF index'
          end

          offsets_array =
            new_items
              .each_with_object([1]) { |item, offsets|
                offsets << (offsets.last + item.length)
              }

          offset_size = (offsets_array.last.bit_length / 8.0).ceil

          offsets_array.map! { |offset| encode_offset(offset, offset_size) }

          EncodedString.new.concat(
            [new_items.length, offset_size].pack('nC'),
            *offsets_array,
            *new_items,
          )
        end

        private

        attr_reader :items
        attr_reader :offsets
        attr_reader :data_reference_offset

        def entry_cache
          @entry_cache ||= {}
        end

        # Returns an array of EncodedString elements (plain strings,
        # placeholders, or EncodedString instances). Each element is supposed to
        # represent an encoded item.
        #
        # This is the place to do all the filtering, reordering, or individual
        # item encoding.
        #
        # It gets all the arguments `encode` gets.
        def encode_items(*)
          items
        end

        # By default do nothing
        def decode_item(index, _offset, _length)
          items[index]
        end

        def encode_offset(offset, offset_size)
          case offset_size
          when 1
            [offset].pack('C')
          when 2
            [offset].pack('n')
          when 3
            [offset].pack('N')[1..]
          when 4
            [offset].pack('N')
          end
        end

        def parse!
          @entry_cache = {}

          num_entries = read(2, 'n').first

          if num_entries.zero?
            @length = 2
            @items = []
            return
          end

          offset_size = read(1, 'C').first

          @offsets =
            Array.new(num_entries + 1) {
              unpack_offset(io.read(offset_size), offset_size)
            }

          @data_reference_offset = table_offset + 3 + (offsets.length * offset_size) - 1

          @length =
            2 + # num entries
            1 + # offset size
            (offsets.length * offset_size) + # offsets
            offsets.last - 1 # items

          @items =
            offsets.each_cons(2).map { |offset, next_offset|
              io.read(next_offset - offset)
            }
        end

        def unpack_offset(offset_data, offset_size)
          padding = "\x00" * (4 - offset_size)
          (padding + offset_data).unpack1('N')
        end
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Charset
      class Charset < TTFunk::SubTable
        include Enumerable

        # First glyph string. This is an implicit glyph present in all charsets.
        FIRST_GLYPH_STRING = '.notdef'

        # Format 0.
        ARRAY_FORMAT = 0

        # Format 1.
        RANGE_FORMAT_8 = 1

        # Format 2.
        RANGE_FORMAT_16 = 2

        # Predefined ISOAdobe charset ID.
        ISO_ADOBE_CHARSET_ID = 0

        # Predefined Expert charset ID.
        EXPERT_CHARSET_ID = 1

        # Predefined Expert Subset charset ID.
        EXPERT_SUBSET_CHARSET_ID = 2

        # Default charset ID.
        DEFAULT_CHARSET_ID = ISO_ADOBE_CHARSET_ID

        class << self
          # Standard strings defined in the spec that do not need to be defined
          # in the CFF.
          #
          # @return [TTFunk::OneBasedArray<String>]
          def standard_strings
            Charsets::STANDARD_STRINGS
          end

          # Strings for charset ID.
          #
          # @param charset_id [Integer]
          # @return [TTFunk::OneBasedArray<String>]
          def strings_for_charset_id(charset_id)
            case charset_id
            when ISO_ADOBE_CHARSET_ID
              Charsets::ISO_ADOBE
            when EXPERT_CHARSET_ID
              Charsets::EXPERT
            when EXPERT_SUBSET_CHARSET_ID
              Charsets::EXPERT_SUBSET
            end
          end
        end

        # Encoded entries.
        # @return [TTFunk::OneBasedArray<Integer>, Array<Range<Integer>>]
        attr_reader :entries

        # Length of encoded charset subtable.
        # @return [Integer]
        attr_reader :length

        # Top dict.
        # @return [TTFunk::Table::Cff::TopDict]
        attr_reader :top_dict

        # Encodign format.
        # @return [Integer]
        attr_reader :format

        # Number of encoded items.
        # @return [Integer]
        attr_reader :items_count

        # Offset or charset ID.
        # @return [Integer]
        attr_reader :offset_or_id

        # @overload initialize(top_dict, file, offset = nil, length = nil)
        #   @param top_dict [TTFunk::Table:Cff::TopDict]
        #   @param file [TTFunk::File]
        #   @param offset [Integer]
        #   @param length [Integer]
        # @overload initialize(top_dict, file, charset_id)
        #   @param top_dict [TTFunk::Table:Cff::TopDict]
        #   @param file [TTFunk::File]
        #   @param charset_id [Integer] 0, 1, or 2
        def initialize(top_dict, file, offset_or_id = nil, length = nil)
          @top_dict = top_dict
          @offset_or_id = offset_or_id || DEFAULT_CHARSET_ID

          if offset
            super(file, offset, length)
          else
            @items_count = self.class.strings_for_charset_id(offset_or_id).size
          end
        end

        # Iterate over character names.
        #
        # @overload each()
        #   @yieldparam name [String]
        #   @return [void]
        # @overload each()
        #   @return [Enumerator]
        def each
          return to_enum(__method__) unless block_given?

          # +1 adjusts for the implicit .notdef glyph
          (items_count + 1).times { |i| yield(self[i]) }
        end

        # Get character name for glyph index.
        #
        # @param glyph_id [Integer]
        # @return [String, nil]
        def [](glyph_id)
          return FIRST_GLYPH_STRING if glyph_id.zero?

          find_string(sid_for(glyph_id))
        end

        # Charset offset in the file.
        #
        # @return [Integer, nil]
        def offset
          # Numbers from 0..2 mean charset IDs instead of offsets. IDs are
          # basically pre-defined sets of characters.
          #
          # In the case of an offset, add the CFF table's offset since the
          # charset offset is relative to the start of the CFF table. Otherwise
          # return nil (no offset).
          if offset_or_id > 2
            offset_or_id + top_dict.cff_offset
          end
        end

        # Encode charset.
        #
        # @param charmap [Hash{Integer => Hash}] keys are the charac codes,
        #   values are hashes:
        #   * `:old` (<tt>Integer</tt>) - glyph ID in the original font.
        #   * `:new` (<tt>Integer</tt>) - glyph ID in the subset font.
        # @return [String]
        def encode(charmap)
          # no offset means no charset was specified (i.e. we're supposed to
          # use a predefined charset) so there's nothing to encode
          return '' unless offset

          sids =
            charmap
              .values
              .reject { |mapping| mapping[:new].zero? }
              .sort_by { |mapping| mapping[:new] }
              .map { |mapping| sid_for(mapping[:old]) }

          ranges = TTFunk::BinUtils.rangify(sids)
          range_max = ranges.map(&:last).max

          range_bytes =
            if range_max.positive?
              (Math.log2(range_max) / 8).floor + 1
            else
              # for cases when there are no sequences at all
              Float::INFINITY
            end

          # calculate whether storing the charset as a series of ranges is
          # more efficient (i.e. takes up less space) vs storing it as an
          # array of SID values
          total_range_size = (2 * ranges.size) + (range_bytes * ranges.size)
          total_array_size = sids.size * element_width(:array_format)

          if total_array_size <= total_range_size
            ([format_int(:array_format)] + sids).pack('Cn*')
          else
            fmt = range_bytes == 1 ? :range_format8 : :range_format16
            element_fmt = element_format(fmt)
            result = [format_int(fmt)].pack('C')
            ranges.each { |range| result << range.pack(element_fmt) }
            result
          end
        end

        private

        def sid_for(glyph_id)
          return 0 if glyph_id.zero?

          # rather than validating the glyph as part of one of the predefined
          # charsets, just pass it through
          return glyph_id unless offset

          case format_sym
          when :array_format
            entries[glyph_id]

          when :range_format8, :range_format16
            entries.reduce(glyph_id) do |remaining, range|
              if range.size >= remaining
                break (range.first + remaining) - 1
              end

              remaining - range.size
            end
          end
        end

        def find_string(sid)
          if offset
            return self.class.standard_strings[sid] if sid <= 390

            idx = sid - 390

            if idx < file.cff.string_index.items_count
              file.cff.string_index[idx]
            end
          else
            self.class.strings_for_charset_id(offset_or_id)[sid]
          end
        end

        def parse!
          return unless offset

          @format = read(1, 'C').first

          case format_sym
          when :array_format
            @items_count = top_dict.charstrings_index.items_count - 1
            @length = @items_count * element_width
            @entries = OneBasedArray.new(read(length, 'n*'))

          when :range_format8, :range_format16
            # The number of ranges is not explicitly specified in the font.
            # Instead, software utilizing this data simply processes ranges
            # until all glyphs in the font are covered.
            @items_count = 0
            @entries = []
            @length = 0

            until @items_count >= top_dict.charstrings_index.items_count - 1
              @length += 1 + element_width
              sid, num_left = read(element_width, element_format)
              @entries << (sid..(sid + num_left))
              @items_count += num_left + 1
            end
          end
        end

        def element_width(fmt = format_sym)
          {
            array_format: 2, # SID
            range_format8: 3, # SID + Card8
            range_format16: 4, # SID + Card16
          }[fmt]
        end

        def element_format(fmt = format_sym)
          {
            array_format: 'n',
            range_format8: 'nC',
            range_format16: 'nn',
          }[fmt]
        end

        def format_sym
          case @format
          when ARRAY_FORMAT then :array_format
          when RANGE_FORMAT_8 then :range_format8
          when RANGE_FORMAT_16 then :range_format16
          else
            raise Error, "unsupported charset format '#{fmt}'"
          end
        end

        def format_int(sym = format_sym)
          {
            array_format: ARRAY_FORMAT,
            range_format8: RANGE_FORMAT_8,
            range_format16: RANGE_FORMAT_16,
          }[sym]
        end
      end
    end
  end
end

      # frozen_string_literal: true
        # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      module Charsets
        # Predefinde CFF Expert charset
        EXPERT = OneBasedArray.new(
          [
            'space',
            *[nil] * 11,
            'comma',
            'hyphen',
            'period',
            *[nil] * 11,
            'colon',
            'semicolon',
            *[nil] * 70,
            'fraction',
            *[nil] * 9,
            'fi',
            'fl',
            *[nil] * 39,
            'onesuperior',
            *[nil] * 4,
            'onehalf',
            nil,
            nil,
            'onequarter',
            *[nil] * 4,
            'threequarters',
            'twosuperior',
            *[nil] * 4,
            'threesuperior',
            *[nil] * 59,
            'exclamsmall',
            'Hungarumlautsmall',
            'dollaroldstyle',
            'dollarsuperior',
            'ampersandsmall',
            'Acutesmall',
            'parenleftsuperior',
            'parenrightsuperior',
            'twodotenleader',
            'onedotenleader',
            'zerooldstyle',
            'oneoldstyle',
            'twooldstyle',
            'threeoldstyle',
            'fouroldstyle',
            'fiveoldstyle',
            'sixoldstyle',
            'sevenoldstyle',
            'eightoldstyle',
            'nineoldstyle',
            'commasuperior',
            'threequartersemdash',
            'periodsuperior',
            'questionsmall',
            'asuperior',
            'bsuperior',
            'centsuperior',
            'dsuperior',
            'esuperior',
            'isuperior',
            'lsuperior',
            'msuperior',
            'nsuperior',
            'osuperior',
            'rsuperior',
            'ssuperior',
            'tsuperior',
            'ff',
            'ffi',
            'ffl',
            'parenleftinferior',
            'parenrightinferior',
            'Circumflexsmall',
            'hyphensuperior',
            'Gravesmall',
            'Asmall',
            'Bsmall',
            'Csmall',
            'Dsmall',
            'Esmall',
            'Fsmall',
            'Gsmall',
            'Hsmall',
            'Ismall',
            'Jsmall',
            'Ksmall',
            'Lsmall',
            'Msmall',
            'Nsmall',
            'Osmall',
            'Psmall',
            'Qsmall',
            'Rsmall',
            'Ssmall',
            'Tsmall',
            'Usmall',
            'Vsmall',
            'Wsmall',
            'Xsmall',
            'Ysmall',
            'Zsmall',
            'colonmonetary',
            'onefitted',
            'rupiah',
            'Tildesmall',
            'exclamdownsmall',
            'centoldstyle',
            'Lslashsmall',
            'Scaronsmall',
            'Zcaronsmall',
            'Dieresissmall',
            'Brevesmall',
            'Caronsmall',
            'Dotaccentsmall',
            'Macronsmall',
            'figuredash',
            'hypheninferior',
            'Ogoneksmall',
            'Ringsmall',
            'Cedillasmall',
            'questiondownsmall',
            'oneeighth',
            'threeeighths',
            'fiveeighths',
            'seveneighths',
            'onethird',
            'twothirds',
            'zerosuperior',
            'foursuperior',
            'fivesuperior',
            'sixsuperior',
            'sevensuperior',
            'eightsuperior',
            'ninesuperior',
            'zeroinferior',
            'oneinferior',
            'twoinferior',
            'threeinferior',
            'fourinferior',
            'fiveinferior',
            'sixinferior',
            'seveninferior',
            'eightinferior',
            'nineinferior',
            'centinferior',
            'dollarinferior',
            'periodinferior',
            'commainferior',
            'Agravesmall',
            'Aacutesmall',
            'Acircumflexsmall',
            'Atildesmall',
            'Adieresissmall',
            'Aringsmall',
            'AEsmall',
            'Ccedillasmall',
            'Egravesmall',
            'Eacutesmall',
            'Ecircumflexsmall',
            'Edieresissmall',
            'Igravesmall',
            'Iacutesmall',
            'Icircumflexsmall',
            'Idieresissmall',
            'Ethsmall',
            'Ntildesmall',
            'Ogravesmall',
            'Oacutesmall',
            'Ocircumflexsmall',
            'Otildesmall',
            'Odieresissmall',
            'OEsmall',
            'Oslashsmall',
            'Ugravesmall',
            'Uacutesmall',
            'Ucircumflexsmall',
            'Udieresissmall',
            'Yacutesmall',
            'Thornsmall',
          ],
        ).freeze
      end
    end
  end
end

        # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      module Charsets
        # Predefined CFF Expert Subset charset
        EXPERT_SUBSET = OneBasedArray.new(
          [
            'space',
            *[nil] * 11,
            'comma',
            'hyphen',
            'period',
            *[nil] * 11,
            'colon',
            'semicolon',
            *[nil] * 70,
            'fraction',
            *[nil] * 9,
            'fi',
            'fl',
            *[nil] * 39,
            'onesuperior',
            *[nil] * 4,
            'onehalf',
            nil,
            nil,
            'onequarter',
            *[nil] * 4,
            'threequarters',
            'twosuperior',
            *[nil] * 4,
            'threesuperior',
            *[nil] * 61,
            'dollaroldstyle',
            'dollarsuperior',
            nil,
            nil,
            'parenleftsuperior',
            'parenrightsuperior',
            'twodotenleader',
            'onedotenleader',
            'zerooldstyle',
            'oneoldstyle',
            'twooldstyle',
            'threeoldstyle',
            'fouroldstyle',
            'fiveoldstyle',
            'sixoldstyle',
            'sevenoldstyle',
            'eightoldstyle',
            'nineoldstyle',
            'commasuperior',
            'threequartersemdash',
            'periodsuperior',
            nil,
            'asuperior',
            'bsuperior',
            'centsuperior',
            'dsuperior',
            'esuperior',
            'isuperior',
            'lsuperior',
            'msuperior',
            'nsuperior',
            'osuperior',
            'rsuperior',
            'ssuperior',
            'tsuperior',
            'ff',
            'ffi',
            'ffl',
            'parenleftinferior',
            'parenrightinferior',
            nil,
            'hyphensuperior',
            *[nil] * 27,
            'colonmonetary',
            'onefitted',
            'rupiah',
            nil,
            nil,
            'centoldstyle',
            *[nil] * 8,
            'figuredash',
            'hypheninferior',
            *[nil] * 4,
            'oneeighth',
            'threeeighths',
            'fiveeighths',
            'seveneighths',
            'onethird',
            'twothirds',
            'zerosuperior',
            'foursuperior',
            'fivesuperior',
            'sixsuperior',
            'sevensuperior',
            'eightsuperior',
            'ninesuperior',
            'zeroinferior',
            'oneinferior',
            'twoinferior',
            'threeinferior',
            'fourinferior',
            'fiveinferior',
            'sixinferior',
            'seveninferior',
            'eightinferior',
            'nineinferior',
            'centinferior',
            'dollarinferior',
            'periodinferior',
          ],
        ).freeze
      end
    end
  end
end

        # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      module Charsets
        # Predefined CFF ISOAdobe charset
        ISO_ADOBE = OneBasedArray.new(
          [
            'space',
            'exclam',
            'quotedbl',
            'numbersign',
            'dollar',
            'percent',
            'ampersand',
            'quoteright',
            'parenleft',
            'parenright',
            'asterisk',
            'plus',
            'comma',
            'hyphen',
            'period',
            'slash',
            'zero',
            'one',
            'two',
            'three',
            'four',
            'five',
            'six',
            'seven',
            'eight',
            'nine',
            'colon',
            'semicolon',
            'less',
            'equal',
            'greater',
            'question',
            'at',
            'A',
            'B',
            'C',
            'D',
            'E',
            'F',
            'G',
            'H',
            'I',
            'J',
            'K',
            'L',
            'M',
            'N',
            'O',
            'P',
            'Q',
            'R',
            'S',
            'T',
            'U',
            'V',
            'W',
            'X',
            'Y',
            'Z',
            'bracketleft',
            'backslash',
            'bracketright',
            'asciicircum',
            'underscore',
            'quoteleft',
            'a',
            'b',
            'c',
            'd',
            'e',
            'f',
            'g',
            'h',
            'i',
            'j',
            'k',
            'l',
            'm',
            'n',
            'o',
            'p',
            'q',
            'r',
            's',
            't',
            'u',
            'v',
            'w',
            'x',
            'y',
            'z',
            'braceleft',
            'bar',
            'braceright',
            'asciitilde',
            'exclamdown 97 cent',
            'sterling',
            'fraction',
            'yen',
            'florin',
            'section',
            'currency',
            'quotesingle',
            'quotedblleft',
            'guillemotleft',
            'guilsinglleft',
            'guilsinglright',
            'fi',
            'fl',
            'endash',
            'dagger',
            'daggerdbl',
            'periodcentered',
            'paragraph',
            'bullet',
            'quotesinglbase',
            'quotedblbase',
            'quotedblright',
            'guillemotright',
            'ellipsis',
            'perthousand',
            'questiondown',
            'grave',
            'acute',
            'circumflex',
            'tilde',
            'macron',
            'breve',
            'dotaccent',
            'dieresis',
            'ring',
            'cedilla',
            'hungarumlaut',
            'ogonek',
            'caron',
            'emdash',
            'AE',
            'ordfeminine',
            'Lslash',
            'Oslash',
            'OE',
            'ordmasculine',
            'ae',
            'dotlessi',
            'lslash',
            'oslash',
            'oe',
            'germandbls',
            'onesuperior',
            'logicalnot',
            'mu',
            'trademark',
            'Eth',
            'onehalf',
            'plusminus',
            'Thorn',
            'onequarter',
            'divide',
            'brokenbar',
            'degree',
            'thorn',
            'threequarters',
            'twosuperior',
            'registered',
            'minus',
            'eth',
            'multiply',
            'threesuperior',
            'copyright',
            'Aacute',
            'Acircumflex',
            'Adieresis',
            'Agrave',
            'Aring',
            'Atilde',
            'Ccedilla',
            'Eacute',
            'Ecircumflex',
            'Edieresis',
            'Egrave',
            'Iacute',
            'Icircumflex',
            'Idieresis',
            'Igrave',
            'Ntilde',
            'Oacute',
            'Ocircumflex',
            'Odieresis',
            'Ograve',
            'Otilde',
            'Scaron',
            'Uacute',
            'Ucircumflex',
            'Udieresis',
            'Ugrave',
            'Yacute',
            'Ydieresis',
            'Zcaron',
            'aacute',
            'acircumflex',
            'adieresis',
            'agrave',
            'aring',
            'atilde',
            'ccedilla',
            'eacute',
            'ecircumflex',
            'edieresis',
            'egrave',
            'iacute',
            'icircumflex',
            'idieresis',
            'igrave',
            'ntilde',
            'oacute',
            'ocircumflex',
            'odieresis',
            'ograve',
            'otilde',
            'scaron',
            'uacute',
            'ucircumflex',
            'udieresis',
            'ugrave',
            'yacute',
            'ydieresis',
            'zcaron',
          ],
        ).freeze
      end
    end
  end
end

        # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      module Charsets
        # Standard CFF strings
        STANDARD_STRINGS = OneBasedArray.new(
          [
            'space',
            'exclam',
            'quotedbl',
            'numbersign',
            'dollar',
            'percent',
            'ampersand',
            'quoteright',
            'parenleft',
            'parenright',
            'asterisk',
            'plus',
            'comma',
            'hyphen',
            'period',
            'slash',
            'zero',
            'one',
            'two',
            'three',
            'four',
            'five',
            'six',
            'seven',
            'eight',
            'nine',
            'colon',
            'semicolon',
            'less',
            'equal',
            'greater',
            'question',
            'at',
            'A',
            'B',
            'C',
            'D',
            'E',
            'F',
            'G',
            'H',
            'I',
            'J',
            'K',
            'L',
            'M',
            'N',
            'O',
            'P',
            'Q',
            'R',
            'S',
            'T',
            'U',
            'V',
            'W',
            'X',
            'Y',
            'Z',
            'bracketleft',
            'backslash',
            'bracketright',
            'asciicircum',
            'underscore',
            'quoteleft',
            'a',
            'b',
            'c',
            'd',
            'e',
            'f',
            'g',
            'h',
            'i',
            'j',
            'k',
            'l',
            'm',
            'n',
            'o',
            'p',
            'q',
            'r',
            's',
            't',
            'u',
            'v',
            'w',
            'x',
            'y',
            'z',
            'braceleft',
            'bar',
            'braceright',
            'asciitilde',
            'exclamdown',
            'cent',
            'sterling',
            'fraction',
            'yen',
            'florin',
            'section',
            'currency',
            'quotesingle',
            'quotedblleft',
            'guillemotleft',
            'guilsinglleft',
            'guilsinglright',
            'fi',
            'fl',
            'endash',
            'dagger',
            'daggerdbl',
            'periodcentered',
            'paragraph',
            'bullet',
            'quotesinglbase',
            'quotedblbase',
            'quotedblright',
            'guillemotright',
            'ellipsis',
            'perthousand',
            'questiondown',
            'grave',
            'acute',
            'circumflex',
            'tilde',
            'macron',
            'breve',
            'dotaccent',
            'dieresis',
            'ring',
            'cedilla',
            'hungarumlaut',
            'ogonek',
            'caron',
            'emdash',
            'AE',
            'ordfeminine',
            'Lslash',
            'Oslash',
            'OE',
            'ordmasculine',
            'ae',
            'dotlessi',
            'lslash',
            'oslash',
            'oe',
            'germandbls',
            'onesuperior',
            'logicalnot',
            'mu',
            'trademark',
            'Eth',
            'onehalf',
            'plusminus',
            'Thorn',
            'onequarter',
            'divide',
            'brokenbar',
            'degree',
            'thorn',
            'threequarters',
            'twosuperior',
            'registered',
            'minus',
            'eth',
            'multiply',
            'threesuperior',
            'copyright',
            'Aacute',
            'Acircumflex',
            'Adieresis',
            'Agrave',
            'Aring',
            'Atilde',
            'Ccedilla',
            'Eacute',
            'Ecircumflex',
            'Edieresis',
            'Egrave',
            'Iacute',
            'Icircumflex',
            'Idieresis',
            'Igrave',
            'Ntilde',
            'Oacute',
            'Ocircumflex',
            'Odieresis',
            'Ograve',
            'Otilde',
            'Scaron',
            'Uacute',
            'Ucircumflex',
            'Udieresis',
            'Ugrave',
            'Yacute',
            'Ydieresis',
            'Zcaron',
            'aacute',
            'acircumflex',
            'adieresis',
            'agrave',
            'aring',
            'atilde',
            'ccedilla',
            'eacute',
            'ecircumflex',
            'edieresis',
            'egrave',
            'iacute',
            'icircumflex',
            'idieresis',
            'igrave',
            'ntilde',
            'oacute',
            'ocircumflex',
            'odieresis',
            'ograve',
            'otilde',
            'scaron',
            'uacute',
            'ucircumflex',
            'udieresis',
            'ugrave',
            'yacute',
            'ydieresis',
            'zcaron',
            'exclamsmall',
            'Hungarumlautsmall',
            'dollaroldstyle',
            'dollarsuperior',
            'ampersandsmall',
            'Acutesmall',
            'parenleftsuperior',
            'parenrightsuperior',
            '266 ff',
            'onedotenleader',
            'zerooldstyle',
            'oneoldstyle',
            'twooldstyle',
            'threeoldstyle',
            'fouroldstyle',
            'fiveoldstyle',
            'sixoldstyle',
            'sevenoldstyle',
            'eightoldstyle',
            'nineoldstyle',
            'commasuperior',
            'threequartersemdash',
            'periodsuperior',
            'questionsmall',
            'asuperior',
            'bsuperior',
            'centsuperior',
            'dsuperior',
            'esuperior',
            'isuperior',
            'lsuperior',
            'msuperior',
            'nsuperior',
            'osuperior',
            'rsuperior',
            'ssuperior',
            'tsuperior',
            'ff',
            'ffi',
            'ffl',
            'parenleftinferior',
            'parenrightinferior',
            'Circumflexsmall',
            'hyphensuperior',
            'Gravesmall',
            'Asmall',
            'Bsmall',
            'Csmall',
            'Dsmall',
            'Esmall',
            'Fsmall',
            'Gsmall',
            'Hsmall',
            'Ismall',
            'Jsmall',
            'Ksmall',
            'Lsmall',
            'Msmall',
            'Nsmall',
            'Osmall',
            'Psmall',
            'Qsmall',
            'Rsmall',
            'Ssmall',
            'Tsmall',
            'Usmall',
            'Vsmall',
            'Wsmall',
            'Xsmall',
            'Ysmall',
            'Zsmall',
            'colonmonetary',
            'onefitted',
            'rupiah',
            'Tildesmall',
            'exclamdownsmall',
            'centoldstyle',
            'Lslashsmall',
            'Scaronsmall',
            'Zcaronsmall',
            'Dieresissmall',
            'Brevesmall',
            'Caronsmall',
            'Dotaccentsmall',
            'Macronsmall',
            'figuredash',
            'hypheninferior',
            'Ogoneksmall',
            'Ringsmall',
            'Cedillasmall',
            'questiondownsmall',
            'oneeighth',
            'threeeighths',
            'fiveeighths',
            'seveneighths',
            'onethird',
            'twothirds',
            'zerosuperior',
            'foursuperior',
            'fivesuperior',
            'sixsuperior',
            'sevensuperior',
            'eightsuperior',
            'ninesuperior',
            'zeroinferior',
            'oneinferior',
            'twoinferior',
            'threeinferior',
            'fourinferior',
            'fiveinferior',
            'sixinferior',
            'seveninferior',
            'eightinferior',
            'nineinferior',
            'centinferior',
            'dollarinferior',
            'periodinferior',
            'commainferior',
            'Agravesmall',
            'Aacutesmall',
            'Acircumflexsmall',
            'Atildesmall',
            'Adieresissmall',
            'Aringsmall',
            'AEsmall',
            'Ccedillasmall',
            'Egravesmall',
            'Eacutesmall',
            'Ecircumflexsmall',
            'Edieresissmall',
            'Igravesmall',
            'Iacutesmall',
            'Icircumflexsmall',
            'Idieresissmall',
            'Ethsmall',
            'Ntildesmall',
            'Ogravesmall',
            'Oacutesmall',
            'Ocircumflexsmall',
            'Otildesmall',
            'Odieresissmall',
            'OEsmall',
            'Oslashsmall',
            'Ugravesmall',
            'Uacutesmall',
            'Ucircumflexsmall',
            'Udieresissmall',
            'Yacutesmall',
            'Thornsmall',
            'Ydieresissmall',
            '001.000',
            '001.001',
            '001.002',
            '001.003',
            'Black',
            'Bold',
            'Book',
            'Light',
            'Medium',
            'Regular',
            'Roman',
            'Semibold',
          ],
        ).freeze
      end
    end
  end
end

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # Predefined CFF data
      module Charsets

      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Charstring.
      class Charstring
        # Type 2 charstring operators
        CODE_MAP = {
          1 => :hstem,
          3 => :vstem,
          4 => :vmoveto,
          5 => :rlineto,
          6 => :hlineto,
          7 => :vlineto,
          8 => :rrcurveto,
          10 => :callsubr,
          12 => :flex_select,
          14 => :endchar,
          18 => :hstemhm,
          19 => :hintmask,
          20 => :cntrmask,
          21 => :rmoveto,
          22 => :hmoveto,
          23 => :vstemhm,
          24 => :rcurveline,
          25 => :rlinecurve,
          26 => :vvcurveto,
          27 => :hhcurveto,
          28 => :shortint,
          29 => :callgsubr,
          30 => :vhcurveto,
          31 => :hvcurveto,
        }.freeze

        # Type 2 Flex operators.
        FLEX_CODE_MAP = {
          35 => :flex,
          34 => :hflex,
          36 => :hflex1,
          37 => :flex1,
        }.freeze

        # Glyph ID.
        # @return [Integer]
        attr_reader :glyph_id

        # Encoded charstring.
        # @return [String]
        attr_reader :raw

        # @param glyph_id [Integer]
        # @param top_dict [TTFunk::Table:Cff::TopDict]
        # @param font_dict [TTFunk::Table:Cff::FontDict]
        # @param raw [String]
        def initialize(glyph_id, top_dict, font_dict, raw)
          @glyph_id = glyph_id
          @top_dict = top_dict
          @font_dict = font_dict
          @raw = raw

          default_width_x = (@font_dict || @top_dict).private_dict.default_width_x

          @nominal_width_x = (@font_dict || @top_dict).private_dict.nominal_width_x

          @subrs = (@font_dict || @top_dict).private_dict.subr_index
          @gsubrs = @top_dict.cff.global_subr_index
          @subrs_bias = @subrs.bias if @subrs
          @gsubrs_bias = @gsubrs.bias if @gsubrs

          @stack = []
          @data = raw.bytes
          @index = 0
          @n_stems = 0
          @have_width = false
          @open = false
          @width = default_width_x
          @x = 0
          @y = 0
        end

        # Get path representation of this charstring.
        #
        # @return [TTFunk::Table::Cff::Path]
        def path
          @path || begin
            @path = Path.new
            parse!
            @path
          end
        end

        # Get a TrueType-compatible glyph representation of this charstring.
        #
        # @return [TTFunk::Table::Glyf::PathBased]
        def glyph
          @glyph ||=
            begin
              horizontal_metrics = @top_dict.file.horizontal_metrics.for(glyph_id)
              Glyf::PathBased.new(path, horizontal_metrics)
            end
        end

        # Get path representation of this charstring at the specified font size.
        #
        # @param x [Integer, Float] new horizontal position.
        # @param y [Integer, Float] new vertical position.
        # @param font_size [Integer, Float] font size.
        # @return [TTFunk::Table::Cff::Path]
        def render(x: 0, y: 0, font_size: 72)
          path.render(
            x: x,
            y: y,
            font_size: font_size,
            units_per_em: @top_dict.file.header.units_per_em,
          )
        end

        private

        def parse!
          until @index >= @data.size
            code = @data[@index]
            @index += 1

            # return from callgsubr - do nothing since we inline subrs
            next if code == 11

            if code >= 32 && code <= 246
              @stack << (code - 139)
            elsif (m = CODE_MAP[code])
              __send__(m)
            elsif code >= 247 && code <= 250
              b0 = code
              b1 = @data[@index]
              @index += 1
              @stack << (((b0 - 247) * 256) + b1 + 108)
            elsif code >= 251 && code <= 254
              b0 = code
              b1 = @data[@index]
              @index += 1
              @stack << ((-(b0 - 251) * 256) - b1 - 108)
            else
              b1, b2, b3, b4 = read_bytes(4)
              @stack << (((b1 << 24) | (b2 << 16) | (b3 << 8) | b4) / 65_536)
            end
          end
        end

        def read_bytes(length)
          bytes = @data[@index, length]
          @index += length
          bytes
        end

        def hstem
          stem
        end

        def vstem
          stem
        end

        # rubocop:disable Style/EvenOdd
        def stem
          # The number of stem operators on the stack is always even.
          # If the value is uneven, that means a width is specified.
          has_width_arg = @stack.size % 2 == 1

          if has_width_arg && !@have_width
            @width = @stack.shift + @nominal_width_x
          end

          @n_stems += @stack.length >> 1
          @stack.clear
          @have_width = true
        end
        # rubocop:enable Style/EvenOdd

        def vmoveto
          if @stack.size > 1 && !@have_width
            @width = @stack.shift + @nominal_width_x
            @have_width = true
          end

          @y += @stack.pop
          add_contour(@x, @y)
        end

        def add_contour(x, y)
          if @open
            @path.close_path
          end

          @path.move_to(x, y)
          @open = true
        end

        def rlineto
          until @stack.empty?
            @x += @stack.shift
            @y += @stack.shift
            @path.line_to(@x, @y)
          end
        end

        def hlineto
          until @stack.empty?
            @x += @stack.shift
            @path.line_to(@x, @y)

            break if @stack.empty?

            @y += @stack.shift
            @path.line_to(@x, @y)
          end
        end

        def vlineto
          until @stack.empty?
            @y += @stack.shift
            @path.line_to(@x, @y)

            break if @stack.empty?

            @x += @stack.shift
            @path.line_to(@x, @y)
          end
        end

        def rrcurveto
          until @stack.empty?
            c1x = @x + @stack.shift
            c1y = @y + @stack.shift
            c2x = c1x + @stack.shift
            c2y = c1y + @stack.shift
            @x = c2x + @stack.shift
            @y = c2y + @stack.shift
            @path.curve_to(c1x, c1y, c2x, c2y, @x, @y)
          end
        end

        def callsubr
          code_index = @stack.pop + @subrs_bias
          subr_code = @subrs[code_index].bytes
          @data[@index, 0] = subr_code
        end

        def flex_select
          flex_code = @data[@index]
          @index += 1
          __send__(FLEX_CODE_MAP[flex_code])
        end

        def flex
          c1x = @x + @stack.shift # dx1
          c1y = @y + @stack.shift # dy1
          c2x = c1x + @stack.shift # dx2
          c2y = c1y + @stack.shift # dy2
          jpx = c2x + @stack.shift # dx3
          jpy = c2y + @stack.shift # dy3
          c3x = jpx + @stack.shift # dx4
          c3y = jpy + @stack.shift # dy4
          c4x = c3x + @stack.shift # dx5
          c4y = c3y + @stack.shift # dy5
          @x = c4x + @stack.shift # dx6
          @y = c4y + @stack.shift # dy6
          @stack.shift # flex depth

          @path.curve_to(c1x, c1y, c2x, c2y, jpx, jpy)
          @path.curve_to(c3x, c3y, c4x, c4y, @x, @y)
        end

        def hflex
          c1x = @x + @stack.shift # dx1
          c1y = @y # dy1
          c2x = c1x + @stack.shift # dx2
          c2y = c1y + @stack.shift # dy2
          jpx = c2x + @stack.shift # dx3
          jpy = c2y # dy3
          c3x = jpx + stack.shift # dx4
          c3y = c2y # dy4
          c4x = c3x + stack.shift # dx5
          c4y = @y # dy5
          @x = c4x + stack.shift # dx6

          @path.curve_to(c1x, c1y, c2x, c2y, jpx, jpy)
          @path.curve_to(c3x, c3y, c4x, c4y, @x, @y)
        end

        def hflex1
          c1x = @x + @stack.shift # dx1
          c1y = @y + @stack.shift # dy1
          c2x = c1x + @stack.shift # dx2
          c2y = c1y + @stack.shift # dy2
          jpx = c2x + @stack.shift # dx3
          jpy = c2y # dy3
          c3x = jpx + @stack.shift # dx4
          c3y = c2y # dy4
          c4x = c3x + @stack.shift # dx5
          c4y = c3y + @stack.shift # dy5
          @x = c4x + @stack.shift # dx6

          @path.curve_to(c1x, c1y, c2x, c2y, jpx, jpy)
          @path.curve_to(c3x, c3y, c4x, c4y, @x, @y)
        end

        def flex1
          c1x = @x + @stack.shift # dx1
          c1y = @y + @stack.shift # dy1
          c2x = c1x + @stack.shift # dx2
          c2y = c1y + @stack.shift # dy2
          jpx = c2x + @stack.shift # dx3
          jpy = c2y + @stack.shift # dy3
          c3x = jpx + @stack.shift # dx4
          c3y = jpy + @stack.shift # dy4
          c4x = c3x + @stack.shift # dx5
          c4y = c3y + @stack.shift # dy5

          if (c4x - @x).abs > (c4y - @y).abs
            @x = c4x + @stack.shift
          else
            @y = c4y + @stack.shift
          end

          @path.curve_to(c1x, c1y, c2x, c2y, jpx, jpy)
          @path.curve_to(c3x, c3y, c4x, c4y, @x, @y)
        end

        def endchar
          if !@stack.empty? && !@have_width
            @width = @stack.shift + @nominal_width_x
            @have_width = true
          end

          if @open
            @path.close_path
            @open = false
          end
        end

        def hstemhm
          stem
        end

        def hintmask
          cntrmask
        end

        def cntrmask
          stem

          # skip past hinting data, no need to worry about it since we're not
          # very concerned about rendering glyphs
          read_bytes((@n_stems + 7) >> 3)
        end

        def rmoveto
          if @stack.size > 2 && !@have_width
            @width = @stack.shift + @nominal_width_x
            @have_width = true
          end

          @y += @stack.pop
          @x += @stack.pop
          add_contour(@x, @y)
        end

        def hmoveto
          if @stack.size > 1 && !@have_width
            @width = @stack.shift + @nominal_width_x
            @have_width = true
          end

          @x += @stack.pop
          add_contour(@x, @y)
        end

        def vstemhm
          stem
        end

        def rcurveline
          while @stack.size > 2
            c1x = @x + @stack.shift
            c1y = @y + @stack.shift
            c2x = c1x + @stack.shift
            c2y = c1y + @stack.shift
            @x = c2x + @stack.shift
            @y = c2y + @stack.shift
            @path.curve_to(c1x, c1y, c2x, c2y, @x, @y)
          end

          @x += @stack.shift
          @y += @stack.shift
          @path.line_to(@x, @y)
        end

        def rlinecurve
          while @stack.size > 6
            @x += @stack.shift
            @y += @stack.shift
            @path.line_to(@x, @y)
          end

          c1x = @x + @stack.shift
          c1y = @y + @stack.shift
          c2x = c1x + @stack.shift
          c2y = c1y + @stack.shift
          @x = c2x + @stack.shift
          @y = c2y + @stack.shift

          @path.curve_to(c1x, c1y, c2x, c2y, @x, @y)
        end

        # rubocop:disable Style/EvenOdd
        def vvcurveto
          if @stack.size % 2 == 1
            @x += @stack.shift
          end

          until @stack.empty?
            c1x = @x
            c1y = @y + @stack.shift
            c2x = c1x + @stack.shift
            c2y = c1y + @stack.shift
            @x = c2x
            @y = c2y + @stack.shift
            @path.curve_to(c1x, c1y, c2x, c2y, @x, @y)
          end
        end

        def hhcurveto
          if @stack.size % 2 == 1
            @y += @stack.shift
          end

          until @stack.empty?
            c1x = @x + @stack.shift
            c1y = @y
            c2x = c1x + @stack.shift
            c2y = c1y + @stack.shift
            @x = c2x + @stack.shift
            @y = c2y
            @path.curve_to(c1x, c1y, c2x, c2y, @x, @y)
          end
        end
        # rubocop:enable Style/EvenOdd

        def shortint
          b1, b2 = read_bytes(2)
          @stack << (((b1 << 24) | (b2 << 16)) >> 16)
        end

        def callgsubr
          code_index = @stack.pop + @gsubrs_bias
          subr_code = @gsubrs[code_index].bytes
          @data[@index, 0] = subr_code
        end

        def vhcurveto
          until @stack.empty?
            c1x = @x
            c1y = @y + @stack.shift
            c2x = c1x + @stack.shift
            c2y = c1y + @stack.shift
            @x = c2x + @stack.shift
            @y = c2y + (@stack.size == 1 ? @stack.shift : 0)
            @path.curve_to(c1x, c1y, c2x, c2y, @x, @y)

            break if @stack.empty?

            c1x = @x + @stack.shift
            c1y = @y
            c2x = c1x + @stack.shift
            c2y = c1y + @stack.shift
            @y = c2y + @stack.shift
            @x = c2x + (@stack.size == 1 ? @stack.shift : 0)
            @path.curve_to(c1x, c1y, c2x, c2y, @x, @y)
          end
        end

        def hvcurveto
          until @stack.empty?
            c1x = @x + @stack.shift
            c1y = @y
            c2x = c1x + @stack.shift
            c2y = c1y + @stack.shift
            @y = c2y + @stack.shift
            @x = c2x + (@stack.size == 1 ? @stack.shift : 0)
            @path.curve_to(c1x, c1y, c2x, c2y, @x, @y)

            break if @stack.empty?

            c1x = @x
            c1y = @y + @stack.shift
            c2x = c1x + @stack.shift
            c2y = c1y + @stack.shift
            @x = c2x + @stack.shift
            @y = c2y + (@stack.size == 1 ? @stack.shift : 0)
            @path.curve_to(c1x, c1y, c2x, c2y, @x, @y)
          end
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Charstrings Index.
      class CharstringsIndex < TTFunk::Table::Cff::Index
        # Top dict.
        # @return [TTFunk::Table::Cff::TopDict]
        attr_reader :top_dict

        # @overload initialize(top_dict, file, offset, length = nil)
        #   @param top_dict [TTFunk::Table:Cff::TopDict]
        #   @param file [TTFunk::File]
        #   @param offset [Integer]
        #   @param length [Integer]
        def initialize(top_dict, *remaining_args)
          super(*remaining_args)
          @top_dict = top_dict
        end

        private

        def decode_item(index, _offset, _length)
          TTFunk::Table::Cff::Charstring.new(index, top_dict, font_dict_for(index), super)
        end

        def encode_items(charmap)
          charmap
            .reject { |code, mapping| mapping[:new].zero? && !code.zero? }
            .sort_by { |_code, mapping| mapping[:new] }
            .map { |(_code, mapping)| items[mapping[:old]] }
        end

        def font_dict_for(index)
          # only CID-keyed fonts contain an FD selector and font dicts
          if top_dict.is_cid_font?
            fd_index = top_dict.font_dict_selector[index]
            top_dict.font_index[fd_index]
          end
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Dict.
      class Dict < TTFunk::SubTable
        # Indicates malformed operand.
        class InvalidOperandError < StandardError; end

        # Indicates too many operands.
        class TooManyOperandsError < StandardError; end

        # Single-byte operators.
        OPERATOR_BZERO = (0..21).freeze
        # Bytes indicating an operand.
        OPERAND_BZERO = [28..30, 32..254].freeze

        # Two-byte operator
        WIDE_OPERATOR_BZERO = 12
        # Two-byte operator adjustment. Used for encoding and decoding of wide
        # operators.
        WIDE_OPERATOR_ADJUSTMENT = 1200

        # Maximum number of operands allowed per operator.
        MAX_OPERANDS = 48

        # Scientific notation operand significand validation regular
        # experession.
        VALID_SCI_SIGNIFICAND_RE = /\A-?(\.\d+|\d+|\d+\.\d+)\z/.freeze

        # Scientific notation operand exponent validation regular experession.
        VALID_SCI_EXPONENT_RE = /\A-?\d+\z/.freeze

        include Enumerable

        # Get dict value by operator.
        #
        # @param operator [Integer]
        # @return [Array<Integer, TTFunk::SciForm>]
        def [](operator)
          @dict[operator]
        end

        # Add dict entry.
        #
        # @param operator [Integer] Entry operator. Must be in range 0..255. Wide operators must be in range 1200..1455.
        # @param operands [Array<Integer, TTFunk::SciForm>]
        def []=(operator, *operands)
          @dict[operator] = Array(*operands)
        end

        # Iterate over dict entries.
        #
        # @yieldparam key [Integer]
        # @yieldparam value [Array<Integer, TTFunk::SciForm>]
        # @return [void]
        def each(&block)
          @dict.each(&block)
        end

        alias each_pair each

        # Encode dict.
        #
        # @return [String]
        def encode
          sort_by(&:first)
            .map { |(operator, operands)|
              operands.map { |operand| encode_operand(operand) }.join +
                encode_operator(operator)
            }
            .join
        end

        private

        def encode_operator(operator)
          if operator >= WIDE_OPERATOR_ADJUSTMENT
            [
              WIDE_OPERATOR_BZERO,
              operator - WIDE_OPERATOR_ADJUSTMENT,
            ].pack('C*')
          else
            [operator].pack('C')
          end
        end

        def encode_operand(operand)
          case operand
          when Integer
            encode_integer(operand)
          when Float, BigDecimal
            encode_float(operand)
          when SciForm
            encode_sci(operand)
          end
        end

        def encode_integer(int)
          case int
          when -107..107
            [int + 139].pack('C')

          when 108..1131
            int -= 108
            [(int >> 8) + 247, int & 0xFF].pack('C*')

          when -1131..-108
            int = -int - 108
            [(int >> 8) + 251, int & 0xFF].pack('C*')

          when -32_768..32_767
            [28, (int >> 8) & 0xFF, int & 0xFF].pack('C*')

          else
            encode_integer32(int)
          end
        end

        def encode_integer32(int)
          [29, int].pack('CN')
        end

        def encode_float(float)
          pack_decimal_nibbles(encode_significand(float))
        end

        def encode_sci(sci)
          sig_bytes = encode_significand(sci.significand)
          exp_bytes = encode_exponent(sci.exponent)
          pack_decimal_nibbles(sig_bytes + exp_bytes)
        end

        def encode_exponent(exp)
          return [] if exp.zero?

          [exp.positive? ? 0xB : 0xC, *encode_significand(exp.abs)]
        end

        def encode_significand(sig)
          sig.to_s.each_char.with_object([]) do |char, ret|
            case char
            when '0'..'9'
              ret << Integer(char)
            when '.'
              ret << 0xA
            when '-'
              ret << 0xE
            else
              break ret
            end
          end
        end

        def pack_decimal_nibbles(nibbles)
          bytes = [30]

          nibbles.each_slice(2).each do |(high_nb, low_nb)|
            # low_nb can be nil if nibbles contains an odd number of elements
            low_nb ||= 0xF
            bytes << ((high_nb << 4) | low_nb)
          end

          bytes << 0xFF if nibbles.size.even?
          bytes.pack('C*')
        end

        def parse!
          @dict = {}
          operands = []

          # @length must be set via the constructor
          while io.pos < table_offset + length
            case b_zero = read(1, 'C').first
            when WIDE_OPERATOR_BZERO
              operator = decode_wide_operator
              @dict[operator] = operands
              operands = []
            when OPERATOR_BZERO
              @dict[b_zero] = operands unless operands.empty?
              operands = []
            when *OPERAND_BZERO
              operands << decode_operand(b_zero)

              if operands.size > MAX_OPERANDS
                raise TooManyOperandsError,
                  "found one too many operands at position #{io.pos} in dict at position #{table_offset}"
              end
            else
              raise Error, "dict byte value #{b_zero} is reserved"
            end
          end
        end

        def decode_wide_operator
          WIDE_OPERATOR_ADJUSTMENT + read(1, 'C').first
        end

        def decode_operand(b_zero)
          case b_zero
          when 30
            decode_sci
          else
            decode_integer(b_zero)
          end
        end

        def decode_sci
          significand = ''.b
          exponent = ''.b

          loop do
            current = read(1, 'C').first
            break if current == 0xFF

            high_nibble = current >> 4
            low_nibble = current & 0x0F # 0b00001111

            [high_nibble, low_nibble].each do |nibble|
              case nibble
              when 0..9
                (exponent.empty? ? significand : exponent) << nibble.to_s
              when 0xA
                significand << '.'
              when 0xB
                # take advantage of Integer#to_i not caring about whitespace
                exponent << ' '
              when 0xC
                exponent << '-'
              when 0xE
                significand << '-'
              end
            end

            break if low_nibble == 0xF
          end

          validate_sci!(significand, exponent)

          exponent = 0 if exponent.empty?

          SciForm.new(Float(significand), Integer(exponent))
        end

        def validate_sci!(significand, exponent)
          unless valid_significand?(significand) && valid_exponent?(exponent)
            raise InvalidOperandError,
              'invalid scientific notation operand with significand ' \
                "'#{significand}' and exponent '#{exponent}' ending at " \
                "position #{io.pos} in dict at position #{table_offset}"
          end
        end

        def valid_significand?(significand)
          !(significand.strip =~ VALID_SCI_SIGNIFICAND_RE).nil?
        end

        def valid_exponent?(exponent)
          exponent = exponent.strip
          return true if exponent.empty?

          !(exponent.strip =~ VALID_SCI_EXPONENT_RE).nil?
        end

        def decode_integer(b_zero)
          case b_zero
          when 32..246
            # 1 byte
            b_zero - 139

          when 247..250
            # 2 bytes
            b_one = read(1, 'C').first
            ((b_zero - 247) * 256) + b_one + 108

          when 251..254
            # 2 bytes
            b_one = read(1, 'C').first
            (-(b_zero - 251) * 256) - b_one - 108

          when 28
            # 2 bytes in number (3 total)
            b_one, b_two = read(2, 'C*')
            BinUtils.twos_comp_to_int((b_one << 8) | b_two, bit_width: 16)

          when 29
            # 4 bytes in number (5 total)
            b_one, b_two, b_three, b_four = read(4, 'C*')
            BinUtils.twos_comp_to_int((b_one << 24) | (b_two << 16) | (b_three << 8) | b_four, bit_width: 32)
          end
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Encoding.
      class Encoding < TTFunk::SubTable
        include Enumerable

        # Predefined Standard Encoding ID.
        STANDARD_ENCODING_ID = 0

        # Predefined Expert Encoding ID.
        EXPERT_ENCODING_ID = 1

        # Default encoding ID.
        DEFAULT_ENCODING_ID = STANDARD_ENCODING_ID

        class << self
          # Get predefined encoding by ID.
          #
          # @param encoding_id [Integer]
          # @return [TTFunk::OneBasedArray<Integer>]
          def codes_for_encoding_id(encoding_id)
            case encoding_id
            when STANDARD_ENCODING_ID
              Encodings::STANDARD
            when EXPERT_ENCODING_ID
              Encodings::EXPERT
            end
          end
        end

        # Top dict.
        # @return [TTFunk::Table::Cff::TopDict]
        attr_reader :top_dict

        # Encodign format.
        # @return [Integer]
        attr_reader :format

        # Number of encoded items.
        # @return [Integer]
        attr_reader :items_count

        # Offset or encoding ID.
        # @return [Integer]
        attr_reader :offset_or_id

        # @overload initialize(top_dict, file, offset = nil, length = nil)
        #   @param top_dict [TTFunk::Table:Cff::TopDict]
        #   @param file [TTFunk::File]
        #   @param offset [Integer]
        #   @param length [Integer]
        # @overload initialize(top_dict, file, charset_id)
        #   @param top_dict [TTFunk::Table:Cff::TopDict]
        #   @param file [TTFunk::File]
        #   @param encoding_id [Integer] 0, 1, or 2
        def initialize(top_dict, file, offset_or_id = nil, length = nil)
          @top_dict = top_dict
          @offset_or_id = offset_or_id || DEFAULT_ENCODING_ID

          if offset
            super(file, offset, length)
            @supplemental = format >> 7 == 1
          else
            @items_count = self.class.codes_for_encoding_id(offset_or_id).size
            @supplemental = false
          end
        end

        # Iterate over character codes.
        #
        # @overload each()
        #   @yieldparam code [Integer]
        #   @return [void]
        # @overload each()
        #   @return [Enumerator]
        def each
          return to_enum(__method__) unless block_given?

          # +1 adjusts for the implicit .notdef glyph
          (items_count + 1).times { |i| yield(self[i]) }
        end

        # Get character code for glyph index.
        #
        # @param glyph_id [Integer]
        # @return [Integer, nil]
        def [](glyph_id)
          return 0 if glyph_id.zero?
          return code_for(glyph_id) if offset

          self.class.codes_for_encoding_id(offset_or_id)[glyph_id]
        end

        # Encoding offset in the file.
        #
        # @return [Integer, nil]
        def offset
          # Numbers from 0..1 mean encoding IDs instead of offsets. IDs are
          # pre-defined, generic encodings that define the characters present
          # in the font.
          #
          # In the case of an offset, add the CFF table's offset since the
          # charset offset is relative to the start of the CFF table. Otherwise
          # return nil (no offset).
          if offset_or_id > 1
            offset_or_id + top_dict.cff_offset
          end
        end

        # Encode encoding.
        #
        # @param charmap [Hash{Integer => Hash}] keys are the charac codes,
        #   values are hashes:
        #   * `:old` (<tt>Integer</tt>) - glyph ID in the original font.
        #   * `:new` (<tt>Integer</tt>) - glyph ID in the subset font.
        # @return [String]
        def encode(charmap)
          # Any subset encoding is all but guaranteed to be different from the
          # standard encoding so we don't even attempt to see if it matches. We
          # assume it's different and just encode it anew.

          return encode_supplemental(charmap) if supplemental?

          codes =
            charmap
              .reject { |_code, mapping| mapping[:new].zero? }
              .sort_by { |_code, mapping| mapping[:new] }
              .map { |(code, _m)| code }

          ranges = TTFunk::BinUtils.rangify(codes)

          # calculate whether storing the charset as a series of ranges is
          # more efficient (i.e. takes up less space) vs storing it as an
          # array of SID values
          total_range_size = (2 * ranges.size) +
            (element_width(:range_format) * ranges.size)

          total_array_size = codes.size * element_width(:array_format)

          if total_array_size <= total_range_size
            ([format_int(:array_format), codes.size] + codes).pack('C*')
          else
            element_fmt = element_format(:range_format)
            result = [format_int(:range_format), ranges.size].pack('CC')
            ranges.each { |range| result << range.pack(element_fmt) }
            result
          end
        end

        # Is this a supplemental encoding?
        #
        # @return [Boolean]
        def supplemental?
          # high-order bit set to 1 indicates supplemental encoding
          @supplemental
        end

        private

        def encode_supplemental(charmap)
          new_entries =
            charmap
              .reject { |_code, mapping| mapping[:new].zero? }
              .transform_values { |mapping| mapping[:new] }

          result = [format_int(:supplemental), new_entries.size].pack('CC')
          fmt = element_format(:supplemental)

          new_entries.each do |code, new_gid|
            result << [code, new_gid].pack(fmt)
          end

          result
        end

        def code_for(glyph_id)
          return 0 if glyph_id.zero?

          # rather than validating the glyph as part of one of the predefined
          # encodings, just pass it through
          return glyph_id unless offset

          case format_sym
          when :array_format, :supplemental
            @entries[glyph_id]

          when :range_format
            remaining = glyph_id

            @entries.each do |range|
              if range.size >= remaining
                return (range.first + remaining) - 1
              end

              remaining -= range.size
            end

            0
          end
        end

        def parse!
          @format, entry_count = read(2, 'C*')
          @length = entry_count * element_width

          case format_sym
          when :array_format
            @items_count = entry_count
            @entries = OneBasedArray.new(read(length, 'C*'))

          when :range_format
            @entries = []
            @items_count = 0

            entry_count.times do
              code, num_left = read(element_width, element_format)
              @entries << (code..(code + num_left))
              @items_count += num_left + 1
            end

          when :supplemental
            @entries = {}
            @items_count = entry_count

            entry_count.times do
              code, glyph = read(element_width, element_format)
              @entries[code] = glyph
            end
          end
        end

        def element_format(fmt = format_sym)
          {
            array_format: 'C',
            range_format: 'CC',
            supplemental: 'Cn',
          }[fmt]
        end

        # @TODO: handle supplemental encoding (necessary?)
        def element_width(fmt = format_sym)
          case fmt
          when :array_format then 1
          when :range_format then 2
          when :supplemental then 3
          else
            raise Error, "'#{fmt}' is an unsupported encoding format"
          end
        end

        def format_sym
          return :supplemental if supplemental?

          case @format
          when 0 then :array_format
          when 1 then :range_format
          else
            raise Error, "unsupported charset format '#{fmt}'"
          end
        end

        def format_int(sym = format_sym)
          case sym
          when :array_format then 0
          when :range_format then 1
          when :supplemental then 129
          else
            raise Error, "unsupported charset format '#{sym}'"
          end
        end
      end
    end
  end
end

      # frozen_string_literal: true
# frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      module Encodings
        # CFF predefined Expert encoding.
        EXPERT = OneBasedArray.new(
          [
            *[0] * 31,
            1,
            229,
            230,
            0,
            231,
            232,
            233,
            234,
            235,
            236,
            237,
            238,
            13,
            14,
            15,
            99,
            239,
            240,
            241,
            242,
            243,
            244,
            245,
            246,
            247,
            248,
            27,
            28,
            249,
            250,
            251,
            252,
            0,
            253,
            254,
            255,
            256,
            257,
            0,
            0,
            0,
            258,
            0,
            0,
            259,
            260,
            261,
            262,
            0,
            0,
            263,
            264,
            265,
            0,
            266,
            109,
            110,
            267,
            268,
            269,
            0,
            270,
            271,
            272,
            273,
            274,
            275,
            276,
            277,
            278,
            279,
            280,
            281,
            282,
            283,
            284,
            285,
            286,
            287,
            288,
            289,
            290,
            291,
            292,
            293,
            294,
            295,
            296,
            297,
            298,
            299,
            300,
            301,
            302,
            303,
            *[0] * 34,
            304,
            305,
            306,
            0,
            0,
            307,
            308,
            309,
            310,
            311,
            0,
            312,
            0,
            0,
            313,
            0,
            0,
            314,
            315,
            0,
            0,
            316,
            317,
            318,
            0,
            0,
            0,
            158,
            155,
            163,
            319,
            320,
            321,
            322,
            323,
            324,
            325,
            0,
            0,
            326,
            150,
            164,
            169,
            327,
            328,
            329,
            330,
            331,
            332,
            333,
            334,
            335,
            336,
            337,
            338,
            339,
            340,
            341,
            342,
            343,
            344,
            345,
            346,
            347,
            348,
            349,
            350,
            351,
            352,
            353,
            354,
            355,
            356,
            357,
            358,
            359,
            360,
            361,
            362,
            363,
            364,
            365,
            366,
            367,
            368,
            369,
            370,
            371,
            372,
            373,
            374,
            375,
            376,
            377,
            378,
          ],
        ).freeze
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      module Encodings
        # CFF predefined Standard encoding.
        STANDARD = OneBasedArray.new(
          [
            *[0] * 31,
            1,
            2,
            3,
            4,
            5,
            6,
            7,
            8,
            9,
            10,
            11,
            12,
            13,
            14,
            15,
            16,
            17,
            18,
            19,
            20,
            21,
            22,
            23,
            24,
            25,
            26,
            27,
            28,
            29,
            30,
            31,
            32,
            33,
            34,
            35,
            36,
            37,
            38,
            39,
            40,
            41,
            42,
            43,
            44,
            45,
            46,
            47,
            48,
            49,
            50,
            51,
            52,
            53,
            54,
            55,
            56,
            57,
            58,
            59,
            60,
            61,
            62,
            63,
            64,
            65,
            66,
            67,
            68,
            69,
            70,
            71,
            72,
            73,
            74,
            75,
            76,
            77,
            78,
            79,
            80,
            81,
            82,
            83,
            84,
            85,
            86,
            87,
            88,
            89,
            90,
            91,
            92,
            93,
            94,
            95,
            *[0] * 34,
            96,
            97,
            98,
            99,
            100,
            101,
            102,
            103,
            104,
            105,
            106,
            107,
            108,
            109,
            110,
            0,
            111,
            112,
            113,
            114,
            0,
            115,
            116,
            117,
            118,
            119,
            120,
            121,
            122,
            0,
            123,
            0,
            124,
            125,
            126,
            127,
            128,
            129,
            130,
            131,
            0,
            132,
            133,
            0,
            134,
            135,
            136,
            137,
            *[0] * 16,
            138,
            0,
            139,
            *[0] * 4,
            140,
            141,
            142,
            143,
            *[0] * 5,
            144,
            0,
            0,
            0,
            145,
            0,
            0,
            146,
            147,
            148,
            149,
            *[0] * 4,
          ],
        ).freeze
      end
    end
  end
end

# module TTFunk
#   class Table
#     class Cff < TTFunk::Table
#       # Predefined encodings.
#       module Encodings

#       end
#     end
#   end
# end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF FDSelect.
      class FdSelector < TTFunk::SubTable
        include Enumerable

        # Array format.
        ARRAY_FORMAT = 0

        # Range format.
        RANGE_FORMAT = 3

        # Range entry size.
        RANGE_ENTRY_SIZE = 3

        # Array entry size.
        ARRAY_ENTRY_SIZE = 1

        # Top dict.
        # @return [TTFunk::Table::Cff::TopDict]
        attr_reader :top_dict

        # Number of encoded items.
        # @return [Integer]
        attr_reader :items_count

        # Number of entries.
        # @return [Array<Integer>] if format is array.
        # @return [Array<Array(Range, Integer)>] if format is range.
        attr_reader :entries

        # Number of glyphs.
        # @return [Integer]
        attr_reader :n_glyphs

        # @param top_dict [TTFunk::Table:Cff::TopDict]
        # @param file [TTFunk::File]
        # @param offset [Integer]
        # @param length [Integer]
        def initialize(top_dict, file, offset, length = nil)
          @top_dict = top_dict
          super(file, offset, length)
        end

        # Get font dict index for glyph ID.
        #
        # @return [Integer]
        def [](glyph_id)
          case format_sym
          when :array_format
            entries[glyph_id]

          when :range_format
            if (entry = range_cache[glyph_id])
              return entry
            end

            range, entry =
              entries.bsearch { |rng, _|
                if rng.cover?(glyph_id)
                  0
                elsif glyph_id < rng.first
                  -1
                else
                  1
                end
              }

            range.each { |i| range_cache[i] = entry }
            entry
          end
        end

        # Iterate over font dicts for each glyph ID.
        #
        # @yieldparam [Integer] font dict index.
        # @return [void]
        def each
          return to_enum(__method__) unless block_given?

          items_count.times { |i| yield(self[i]) }
        end

        # Encode Font dict selector.
        #
        # @param charmap [Hash{Integer => Hash}] keys are the charac codes,
        #   values are hashes:
        #   * `:old` (<tt>Integer</tt>) - glyph ID in the original font.
        #   * `:new` (<tt>Integer</tt>) - glyph ID in the subset font.
        # @return [String]
        def encode(charmap)
          # get list of [new_gid, fd_index] pairs
          new_indices =
            charmap
              .reject { |code, mapping| mapping[:new].zero? && !code.zero? }
              .sort_by { |_code, mapping| mapping[:new] }
              .map { |(_code, mapping)| [mapping[:new], self[mapping[:old]]] }

          ranges = rangify_gids(new_indices)
          total_range_size = ranges.size * RANGE_ENTRY_SIZE
          total_array_size = new_indices.size * ARRAY_ENTRY_SIZE

          ''.b.tap do |result|
            if total_array_size <= total_range_size
              result << [ARRAY_FORMAT].pack('C')
              result << new_indices.map(&:last).pack('C*')
            else
              result << [RANGE_FORMAT, ranges.size].pack('Cn')
              ranges.each { |range| result << range.pack('nC') }

              # "A sentinel GID follows the last range element and serves to
              # delimit the last range in the array. (The sentinel GID is set
              # equal to the number of glyphs in the font. That is, its value
              # is 1 greater than the last GID in the font)."
              result << [new_indices.size].pack('n')
            end
          end
        end

        private

        def range_cache
          @range_cache ||= {}
        end

        # values is an array of [new_gid, fd_index] pairs
        def rangify_gids(values)
          start_gid = 0

          [].tap do |ranges|
            values.each_cons(2) do |(_, first_idx), (sec_gid, sec_idx)|
              if first_idx != sec_idx
                ranges << [start_gid, first_idx]
                start_gid = sec_gid
              end
            end

            ranges << [start_gid, values.last[1]]
          end
        end

        def parse!
          @format = read(1, 'C').first
          @length = 1

          case format_sym
          when :array_format
            @n_glyphs = top_dict.charstrings_index.items_count
            data = io.read(n_glyphs)
            @length += data.bytesize
            @items_count = data.bytesize
            @entries = data.bytes

          when :range_format
            # +2 for sentinel GID, +2 for num_ranges
            num_ranges = read(2, 'n').first
            @length += (num_ranges * RANGE_ENTRY_SIZE) + 4

            ranges = Array.new(num_ranges) { read(RANGE_ENTRY_SIZE, 'nC') }

            @entries =
              ranges.each_cons(2).map { |first, second|
                first_gid, fd_index = first
                second_gid, = second
                [(first_gid...second_gid), fd_index]
              }

            # read the sentinel GID, otherwise known as the number of glyphs
            # in the font
            @n_glyphs = read(2, 'n').first

            last_start_gid, last_fd_index = ranges.last
            @entries << [(last_start_gid...(n_glyphs + 1)), last_fd_index]

            @items_count = entries.reduce(0) { |sum, entry| sum + entry.first.size }
          end
        end

        def format_sym
          case @format
          when ARRAY_FORMAT then :array_format
          when RANGE_FORMAT then :range_format
          else
            raise Error, "unsupported fd select format '#{@format}'"
          end
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Font dict.
      class FontDict < TTFunk::Table::Cff::Dict
        # Length of placeholders.
        PLACEHOLDER_LENGTH = 5

        # Operators we care about in this dict.
        OPERATORS = { private: 18 }.freeze

        # Inverse operator mapping.
        OPERATOR_CODES = OPERATORS.invert

        # Top dict.
        # @return [TTFunk::Table::Cff::TopDict]
        attr_reader :top_dict

        # @param top_dict [TTFunk::Table:Cff::TopDict]
        # @param file [TTFunk::File]
        # @param offset [Integer]
        # @param length [Integer]
        def initialize(top_dict, file, offset, length = nil)
          @top_dict = top_dict
          super(file, offset, length)
        end

        # Encode dict.
        #
        # @return [TTFunk::EncodedString]
        def encode
          EncodedString.new do |result|
            each do |operator, operands|
              case OPERATOR_CODES[operator]
              when :private
                result << encode_private
              else
                operands.each { |operand| result << encode_operand(operand) }
              end

              result << encode_operator(operator)
            end
          end
        end

        # Finalize dict.
        #
        # @param new_cff_data [TTFunk::EncodedString]
        # @return [void]
        def finalize(new_cff_data)
          encoded_private_dict = private_dict.encode
          encoded_offset = encode_integer32(new_cff_data.length)
          encoded_length = encode_integer32(encoded_private_dict.length)

          new_cff_data.resolve_placeholder(:"private_length_#{@table_offset}", encoded_length)
          new_cff_data.resolve_placeholder(:"private_offset_#{@table_offset}", encoded_offset)

          private_dict.finalize(encoded_private_dict)
          new_cff_data << encoded_private_dict
        end

        # Private dict.
        #
        # @return [TTFunk::Table::Cff::PrivateDict, nil]
        def private_dict
          @private_dict ||=
            if (info = self[OPERATORS[:private]])
              private_dict_length, private_dict_offset = info

              PrivateDict.new(
                file,
                top_dict.cff_offset + private_dict_offset,
                private_dict_length,
              )
            end
        end

        private

        def encode_private
          EncodedString.new do |result|
            result << Placeholder.new(:"private_length_#{@table_offset}", length: PLACEHOLDER_LENGTH)
            result << Placeholder.new(:"private_offset_#{@table_offset}", length: PLACEHOLDER_LENGTH)
          end
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Font Dict Index.
      class FontIndex < TTFunk::Table::Cff::Index
        # Top dict.
        # @return [TTFunk::Table::Cff::TopDict]
        attr_reader :top_dict

        # @param top_dict [TTFunk::Table:Cff::TopDict]
        # @param file [TTFunk::File]
        # @param offset [Integer]
        # @param length [Integer]
        def initialize(top_dict, file, offset, length = nil)
          super(file, offset, length)
          @top_dict = top_dict
        end

        # Finalize index.
        #
        # @param new_cff_data [TTFunk::EncodedString]
        # @return [void]
        def finalize(new_cff_data)
          each { |font_dict| font_dict.finalize(new_cff_data) }
        end

        private

        def decode_item(_index, offset, length)
          TTFunk::Table::Cff::FontDict.new(top_dict, file, offset, length)
        end

        def encode_items(*)
          # Re-encode font dicts
          map(&:encode)
        end
      end
    end
  end
end


      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Index with indexing starting at 1.
      class OneBasedIndex
        def encode(*args)
          base_index.encode(*args)
        end
        
        def each(&block)
          base_index.each(&block)
        end

        def table_offset(*args)
          base_index.table_offset(*args)
        end

        def items_count
          base_index.items_count
        end

        def length
          base_index.length
        end

        # Underlaying Index.
        # @return [TTFunk::Table::Cff::Index]
        attr_reader :base_index

        # @param args [Array] all params are passed to the base index.
        # @see Index
        def initialize(*args)
          @base_index = Index.new(*args)
        end

        # Get item by index.
        #
        # @param idx [Integer]
        # @return [any]
        # @raise [IndexError] when requested index is 0.
        def [](idx)
          if idx.zero?
            raise IndexError,
              "index #{idx} was outside the bounds of the index"
          end

          base_index[idx - 1]
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # Path. Mostly used for CFF glyph outlines.
      class Path
        # Close path command.
        CLOSE_PATH_CMD = [:close].freeze

        # Commands in this path.
        # @return [Array]
        attr_reader :commands

        # Number of contours in this path.
        # @return [Integer]
        attr_reader :number_of_contours

        def initialize
          @commands = []
          @number_of_contours = 0
        end

        # Move implicit cursor to coordinates.
        #
        # @param x [Integer, Float]
        # @param y [Integer, Float]
        # @return [void]
        def move_to(x, y)
          @commands << [:move, x, y]
        end

        # Add a line to coordinates.
        #
        # @param x [Integer, Float]
        # @param y [Integer, Float]
        # @return [void]
        def line_to(x, y)
          @commands << [:line, x, y]
        end

        # Add a Bézier curve. Current position is the first control point, (`x1`,
        # `y1`) is the second, (`x2`, `y2`) is the third, and (`x`, `y`) is the
        # last control point.
        #
        # @param x1 [Integer, Float]
        # @param y1 [Integer, Float]
        # @param x2 [Integer, Float]
        # @param y2 [Integer, Float]
        # @param x [Integer, Float]
        # @param y [Integer, Float]
        # @return [void]
        def curve_to(x1, y1, x2, y2, x, y) # rubocop: disable Metrics/ParameterLists
          @commands << [:curve, x1, y1, x2, y2, x, y]
        end

        # Close current contour.
        #
        # @return [void]
        def close_path
          @commands << CLOSE_PATH_CMD
          @number_of_contours += 1
        end

        # Reposition and scale path.
        #
        # @param x [Integer, Float] new horizontal position.
        # @param y [Integer, Float] new vertical position.
        # @param font_size [Integer, Float] font size.
        # @param units_per_em [Integer] units per Em as defined in the font.
        # @return [TTFunk::Table::Cff::Path]
        def render(x: 0, y: 0, font_size: 72, units_per_em: 1000)
          new_path = self.class.new
          scale = 1.0 / units_per_em * font_size

          commands.each do |cmd|
            case cmd[:type]
            when :move
              new_path.move_to(x + (cmd[1] * scale), y + (-cmd[2] * scale))
            when :line
              new_path.line_to(x + (cmd[1] * scale), y + (-cmd[2] * scale))
            when :curve
              new_path.curve_to(
                x + (cmd[1] * scale),
                y + (-cmd[2] * scale),
                x + (cmd[3] * scale),
                y + (-cmd[4] * scale),
                x + (cmd[5] * scale),
                y + (-cmd[6] * scale),
              )
            when :close
              new_path.close_path
            end
          end

          new_path
        end

        private

        def format_values(command)
          command[1..].map { |k| format('%.2f', k) }.join(' ')
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Private dict.
      class PrivateDict < TTFunk::Table::Cff::Dict
        # Default value of Default Width X.
        DEFAULT_WIDTH_X_DEFAULT = 0

        # Default value of Nominal Width X.
        DEFAULT_WIDTH_X_NOMINAL = 0

        # Length of placeholders.
        PLACEHOLDER_LENGTH = 5

        # Operators we care about in this dict.
        OPERATORS = {
          subrs: 19,
          default_width_x: 20,
          nominal_width_x: 21,
        }.freeze

        # Inverse operator mapping.
        OPERATOR_CODES = OPERATORS.invert

        # Encode dict.
        #
        # @return [TTFunk::EncodedString]
        def encode
          # TODO: use mapping to determine which subroutines are still used.
          # For now, just encode them all.
          EncodedString.new do |result|
            each do |operator, operands|
              case OPERATOR_CODES[operator]
              when :subrs
                result << encode_subrs
              else
                operands.each { |operand| result << encode_operand(operand) }
              end

              result << encode_operator(operator)
            end
          end
        end

        # Finalize dict.
        #
        # @param private_dict_data [TTFunk::EncodedString]
        # @return [void]
        def finalize(private_dict_data)
          return unless subr_index

          encoded_subr_index = subr_index.encode
          encoded_offset = encode_integer32(private_dict_data.length)

          private_dict_data.resolve_placeholder(:"subrs_#{@table_offset}", encoded_offset)

          private_dict_data << encoded_subr_index
        end

        # Subroutine index.
        #
        # @return [TTFunk::Table::Cff::SubrIndex, nil]
        def subr_index
          @subr_index ||=
            if (subr_offset = self[OPERATORS[:subrs]])
              SubrIndex.new(file, table_offset + subr_offset.first)
            end
        end

        # Default Width X.
        #
        # @return [Integer]
        def default_width_x
          if (width = self[OPERATORS[:default_width_x]])
            width.first
          else
            DEFAULT_WIDTH_X_DEFAULT
          end
        end

        # Nominal Width X.
        #
        # @return [Integer]
        def nominal_width_x
          if (width = self[OPERATORS[:nominal_width_x]])
            width.first
          else
            DEFAULT_WIDTH_X_NOMINAL
          end
        end

        private

        def encode_subrs
          EncodedString.new do |result|
            result << Placeholder.new(:"subrs_#{@table_offset}", length: PLACEHOLDER_LENGTH)
          end
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Subroutine index.
      class SubrIndex < TTFunk::Table::Cff::Index
        # Subroutine index biase. For correct subroutine selection the
        # calculated bias must be added to the subroutine number operand before
        # accessing the index.
        # @return [Integer]
        def bias
          if items.length < 1240
            107
          elsif items.length < 33_900
            1131
          else
            32_768
          end
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF top dict.
      class TopDict < TTFunk::Table::Cff::Dict
        # Default charstring type.
        DEFAULT_CHARSTRING_TYPE = 2

        # Length of placeholders for pointer operators.
        POINTER_PLACEHOLDER_LENGTH = 5

        # Length of placeholders for other operators.
        PLACEHOLDER_LENGTH = 5

        # Operators whose values are offsets that point to other parts
        # of the file.
        POINTER_OPERATORS = {
          charset: 15,
          encoding: 16,
          charstrings_index: 17,
          private: 18,
          font_index: 1236,
          font_dict_selector: 1237,
        }.freeze

        # All the operators we currently care about.
        OPERATORS = {
          **POINTER_OPERATORS,
          ros: 1230,
          charstring_type: 1206,
        }.freeze

        # Inverse operator mapping.
        OPERATOR_CODES = OPERATORS.invert

        # Encode dict.
        #
        # @return [TTFunk::EncodedString]
        def encode(*)
          EncodedString.new do |result|
            each_with_index do |(operator, operands), _idx|
              if operator == OPERATORS[:private]
                result << encode_private
              elsif pointer_operator?(operator)
                result << Placeholder.new(
                  OPERATOR_CODES[operator],
                  length: POINTER_PLACEHOLDER_LENGTH,
                )
              else
                operands.each { |operand| result << encode_operand(operand) }
              end

              result << encode_operator(operator)
            end
          end
        end

        # Finalize the table.
        #
        # @param new_cff_data [TTFunk::EncodedString]
        # @param charmap [Hash{Integer => Hash}] keys are the charac codes,
        #   values are hashes:
        #   * `:old` (<tt>Integer</tt>) - glyph ID in the original font.
        #   * `:new` (<tt>Integer</tt>) - glyph ID in the subset font.
        # @return [void]
        def finalize(new_cff_data, charmap)
          if charset
            finalize_subtable(new_cff_data, :charset, charset.encode(charmap))
          end

          if encoding
            finalize_subtable(new_cff_data, :encoding, encoding.encode(charmap))
          end

          if charstrings_index
            finalize_subtable(new_cff_data, :charstrings_index, charstrings_index.encode(charmap))
          end

          if font_index
            finalize_subtable(new_cff_data, :font_index, font_index.encode)

            font_index.finalize(new_cff_data)
          end

          if font_dict_selector
            finalize_subtable(new_cff_data, :font_dict_selector, font_dict_selector.encode(charmap))
          end

          if private_dict
            encoded_private_dict = private_dict.encode
            encoded_offset = encode_integer32(new_cff_data.length)
            encoded_length = encode_integer32(encoded_private_dict.length)

            new_cff_data.resolve_placeholder(:"private_length_#{@table_offset}", encoded_length)
            new_cff_data.resolve_placeholder(:"private_offset_#{@table_offset}", encoded_offset)

            private_dict.finalize(encoded_private_dict)
            new_cff_data << encoded_private_dict
          end
        end

        # Registry Ordering Supplement.
        #
        # @return [Array(Integer, Integer, Integer), nil]
        def ros
          self[OPERATORS[:ros]]
        end

        # Is Registry Ordering Supplement present in this dict?
        #
        # @return [Boolean]
        def ros?
          !ros.nil?
        end

        alias is_cid_font? ros?

        # Charset specified in this dict.
        #
        # @return [TTFunk::Table::Cff::Charset, nil]
        def charset
          @charset ||=
            if (charset_offset_or_id = self[OPERATORS[:charset]])
              if charset_offset_or_id.empty?
                Charset.new(self, file)
              else
                Charset.new(self, file, charset_offset_or_id.first)
              end
            end
        end

        # Encoding specified in this dict.
        #
        # @return [TTFunk::Table::Cff::Encoding, nil]
        def encoding
          # PostScript type 1 fonts, i.e. CID fonts, i.e. some fonts that use
          # the CFF table, don't specify an encoding, so this can be nil
          @encoding ||=
            if (encoding_offset_or_id = self[OPERATORS[:encoding]])
              Encoding.new(self, file, encoding_offset_or_id.first)
            end
        end

        # Charstrings index specified in this dict.
        #
        # > OpenType fonts with TrueType outlines use a glyph index to specify
        #   and access glyphs within a font; e.g., to index within the `loca`
        #   table and thereby access glyph data in the `glyf` table. This
        #   concept is retained in OpenType CFF fonts, except that glyph data is
        #   accessed through the CharStrings INDEX of the CFF table.
        #
        # > --- [CFF — Compact Font Format Table](https://www.microsoft.com/typography/otspec/cff.htm)
        #
        # @return [TTFunk::Table::Cff::CharstringsIndex, nil]
        def charstrings_index
          @charstrings_index ||=
            if (charstrings_offset = self[OPERATORS[:charstrings_index]])
              CharstringsIndex.new(self, file, cff_offset + charstrings_offset.first)
            end
        end

        # Charstring type specified in this dict.
        #
        # @return [Integer]
        def charstring_type
          @charstring_type =
            self[OPERATORS[:charstring_type]] || DEFAULT_CHARSTRING_TYPE
        end

        # Font index specified in this dict.
        #
        # @return [TTFunk::Table::Cff::FontIndex, nil]
        def font_index
          @font_index ||=
            if (font_index_offset = self[OPERATORS[:font_index]])
              FontIndex.new(self, file, cff_offset + font_index_offset.first)
            end
        end

        # Font dict selector specified in this dict.
        #
        # @return [TTFunk::Table::Cff::FdSelector, nil]
        def font_dict_selector
          @font_dict_selector ||=
            if (fd_select_offset = self[OPERATORS[:font_dict_selector]])
              FdSelector.new(self, file, cff_offset + fd_select_offset.first)
            end
        end

        # Private dict specified in this dict.
        #
        # @return [TTFunk::Table::Cff::PrivateDict, nil]
        def private_dict
          @private_dict ||=
            if (info = self[OPERATORS[:private]])
              private_dict_length, private_dict_offset = info

              PrivateDict.new(file, cff_offset + private_dict_offset, private_dict_length)
            end
        end

        # CFF table in this file.
        #
        # @return [TTFunk::Table::Cff]
        def cff
          file.cff
        end

        # Ofsset of CFF table in the file.
        #
        # @return [Integer]
        def cff_offset
          cff.offset
        end

        private

        def encode_private
          EncodedString.new do |result|
            result << Placeholder.new(
              :"private_length_#{@table_offset}",
              length: PLACEHOLDER_LENGTH,
            )

            result << Placeholder.new(
              :"private_offset_#{@table_offset}",
              length: PLACEHOLDER_LENGTH,
            )
          end
        end

        def finalize_subtable(new_cff_data, name, table_data)
          encoded = encode_integer32(new_cff_data.length)
          new_cff_data.resolve_placeholder(name, encoded)
          new_cff_data << table_data
        end

        def pointer_operator?(operator)
          POINTER_OPERATORS.include?(OPERATOR_CODES[operator])
        end

        def encode_charstring_type(charstring_type)
          if charstring_type == DEFAULT_CHARSTRING_TYPE
            ''
          else
            encode_operand(charstring_type)
          end
        end
      end
    end
  end
end

      # frozen_string_literal: true

module TTFunk
  class Table
    class Cff < TTFunk::Table
      # CFF Index conatining Top dict.
      class TopIndex < TTFunk::Table::Cff::Index
        private

        def decode_item(_index, offset, length)
          TTFunk::Table::Cff::TopDict.new(file, offset, length)
        end

        def encode_items(*)
          # Re-encode the top dict
          map(&:encode)
        end
      end
    end
  end
end

module TTFunk
  class Table
    # Compact Font Format (`CFF `) table
    class Cff < TTFunk::Table
      # Table tag. The extra space is important.
      TAG = 'CFF '

      # Table header.
      # @return [TTFunk::Table::Cff::Header]
      attr_reader :header

      # Name index.
      # @return [TTFunk::Table::Cff::Index]
      attr_reader :name_index

      # Top dict index.
      # @return [TTFunk::Table::Cff::TopIndex]
      attr_reader :top_index

      # Strings index.
      # @return [TTFunk::Table::Cff::OneBasedIndex]
      attr_reader :string_index

      # Global subroutine index.
      # @return [TTFunk::Table::Cff::SubrIndex]
      attr_reader :global_subr_index

      # Table tag.
      # @return [String]
      def tag
        TAG
      end

      # Encode table.
      #
      # @param subset [TTFunk::Subset::MacRoman, TTFunk::Subset::Windows1252,
      #   TTFunk::Subset::Unicode, TTFunk::Subset::Unicode8Bit]
      # @return [TTFunk::EncodedString]
      def encode(subset)
        # Make sure TopDict has an entry for encoding so it could be properly replaced
        top_index[0][TopDict::OPERATORS[:encoding]] = 0

        EncodedString.new do |result|
          result.concat(
            header.encode,
            name_index.encode,
            top_index.encode,
            string_index.encode,
            global_subr_index.encode,
          )

          charmap = subset.new_cmap_table[:charmap]
          top_index[0].finalize(result, charmap)
        end
      end

      private

      def parse!
        @header = Header.new(file, offset)
        @name_index = Index.new(file, @header.table_offset + @header.length)
        @top_index = TopIndex.new(file, @name_index.table_offset + @name_index.length)
        @string_index = OneBasedIndex.new(file, @top_index.table_offset + @top_index.length)
        @global_subr_index = SubrIndex.new(file, @string_index.table_offset + @string_index.length)
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    # Character to Glyph Index Mapping (`cmap`) table.
    class Cmap < Table
      # Table version.
      # @return [Integer]
      attr_reader :version

      # Encoding tables.
      # @return [Array<TTFunk::Table::Cmap::Subtable>]
      attr_reader :tables

      # Encode table.
      #
      # @param charmap [Hash{Integer => Integer}]
      # @param encoding [Symbol]
      # @return [Hash]
      #   * `:charmap` (<tt>Hash{Integer => Hash}</tt>) keys are the characrers in
      #     `charset`, values are hashes:
      #     * `:old` (<tt>Integer</tt>) - glyph ID in the original font.
      #     * `:new` (<tt>Integer</tt>) - glyph ID in the subset font.
      #     that maps the characters in charmap to a
      #   * `:table` (<tt>String</tt>) - serialized table.
      #   * `:max_glyph_id` (<tt>Integer</tt>) - maximum glyph ID in the new font.
      def self.encode(charmap, encoding)
        result = Cmap::Subtable.encode(charmap, encoding)

        # pack 'version' and 'table-count'
        result[:table] = [0, 1, result.delete(:subtable)].pack('nnA*')
        result
      end

      # Get Unicode encoding records.
      #
      # @return [Array<TTFunk::Table::Cmap::Subtable>]
      def unicode
        # Because most callers just call .first on the result, put tables with
        # highest-number format first. Unsupported formats will be ignored.
        @unicode ||=
          @tables
            .select { |table| table.unicode? && table.supported? }
            .sort { |a, b| b.format <=> a.format }
      end

      private

      def parse!
        @version, table_count = read(4, 'nn')
        @tables =
          Array.new(table_count) do
            Cmap::Subtable.new(file, offset)
          end
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  class Table
    class Cmap
      # Character to Glyph Index encoding record.
      # This class can be extended with a format-specific
      #
      # @see TTFunk::Table::Cmap::Format00
      # @see TTFunk::Table::Cmap::Format04
      # @see TTFunk::Table::Cmap::Format06
      # @see TTFunk::Table::Cmap::Format10
      # @see TTFunk::Table::Cmap::Format12
      class Subtable
        include Reader

        # Platform ID.
        # @return [Integer]
        attr_reader :platform_id

        # Platform-specific encoding ID.
        # @return [Integere]
        attr_reader :encoding_id

        # Record encoding format.
        # @return [Integer]
        attr_reader :format

        # Most used encoding mappings.
        ENCODING_MAPPINGS = {
          mac_roman: { platform_id: 1, encoding_id: 0 }.freeze,
          # Use microsoft unicode, instead of generic unicode, for optimal
          # Windows support
          unicode: { platform_id: 3, encoding_id: 1 }.freeze,
          unicode_ucs4: { platform_id: 3, encoding_id: 10 }.freeze,
        }.freeze

        # Encode encoding record.
        #
        # @param charmap [Hash{Integer => Integer}] keys are code points in the
        #   used encoding, values are Unicode code points.
        # @param encoding [Symbol] - one of the encodign mapping in
        #   {ENCODING_MAPPINGS}
        # @return [Hash]
        #   * `:platform_id` (<tt>Integer</tt>) - Platform ID of this encoding record.
        #   * `:encoding_id` (<tt>Integer</tt>) - Encodign ID of this encoding record.
        #   * `:subtable` (<tt>String</tt>) - encoded encoding record.
        #   * `:max_glyph_id` (<tt>Integer</tt>) - maximum glyph ID in this encoding
        #     record.
        #   * `:charmap` (<tt>Hash{Integer => Hash}</tt>) - keys are codepoints in this
        #     encoding record, values are hashes:
        #     * `:new` - new glyph ID.
        #     * `:old` - glyph ID in the original font.
        def self.encode(charmap, encoding)
          case encoding
          when :mac_roman
            result = Format00.encode(charmap)
          when :unicode
            result = Format04.encode(charmap)
          when :unicode_ucs4
            result = Format12.encode(charmap)
          else
            raise NotImplementedError,
              "encoding #{encoding.inspect} is not supported"
          end

          mapping = ENCODING_MAPPINGS[encoding]

          # platform-id, encoding-id, offset
          result.merge(
            platform_id: mapping[:platform_id],
            encoding_id: mapping[:encoding_id],
            subtable: [
              mapping[:platform_id],
              mapping[:encoding_id],
              12,
              result[:subtable],
            ].pack('nnNA*'),
          )
        end

        # @param file [TTFunk::File]
        # @param table_start [Integer]
        def initialize(file, table_start)
          @file = file
          @platform_id, @encoding_id, @offset = read(8, 'nnN')
          @offset += table_start

          parse_from(@offset) do
            @format = read(2, 'n').first

            case @format
            when 0 then extend(TTFunk::Table::Cmap::Format00)
            when 4 then extend(TTFunk::Table::Cmap::Format04)
            when 6 then extend(TTFunk::Table::Cmap::Format06)
            when 10 then extend(TTFunk::Table::Cmap::Format10)
            when 12 then extend(TTFunk::Table::Cmap::Format12)
            end

            parse_cmap!
          end
        end

        # Is this an encoding record for Unicode?
        #
        # @return [Boolean]
        def unicode?
          (platform_id == 3 && (encoding_id == 1 || encoding_id == 10) && format != 0) ||
            (platform_id.zero? && format != 0)
        end

        # Is this encoding record format supported?
        #
        # @return [Boolean]
        def supported?
          false
        end

        # Get glyph ID for character code.
        #
        # @param _code [Integer] character code.
        # @return [Integer] glyph ID.
        def [](_code)
          raise NotImplementedError, "cmap format #{@format} is not supported"
        end

        private

        def parse_cmap!
          # do nothing...
        end
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Cmap
      # Format 0: Byte encoding table.
      #
      # This module conditionally extends {TTFunk::Table::Cmap::Subtable}.
      module Format00
        # Language.
        # @return [Integer]
        attr_reader :language

        # Code map.
        # @return [Array<Integer>]
        attr_reader :code_map

        # Encode the encoding record to format 0.
        #
        # @param charmap [Hash{Integer => Integer}] a hash mapping character
        #   codes to glyph ids (where the glyph ids are from the original font).
        # @return [Hash]
        #   * `:charmap` (<tt>Hash{Integer => Hash}</tt>) keys are the characrers in
        #     `charset`, values are hashes:
        #     * `:old` (<tt>Integer</tt>) - glyph ID in the original font.
        #     * `:new` (<tt>Integer</tt>) - glyph ID in the subset font.
        #     that maps the characters in charmap to a
        #   * `:subtable` (<tt>String</tt>) - serialized encoding record.
        #   * `:max_glyph_id` (<tt>Integer</tt>) - maximum glyph ID in the new font.
        def self.encode(charmap)
          next_id = 0
          glyph_indexes = Array.new(256, 0)
          glyph_map = { 0 => 0 }

          new_map =
            charmap.keys.sort.each_with_object({}) do |code, map|
              glyph_map[charmap[code]] ||= next_id += 1
              map[code] = { old: charmap[code], new: glyph_map[charmap[code]] }
              glyph_indexes[code] = glyph_map[charmap[code]]
              map
            end

          # format, length, language, indices
          subtable = [0, 262, 0, *glyph_indexes].pack('nnnC*')

          { charmap: new_map, subtable: subtable, max_glyph_id: next_id + 1 }
        end

        # Get glyph ID for character code.
        #
        # @param code [Integer] character code.
        # @return [Integer] glyph ID.
        def [](code)
          @code_map[code] || 0
        end

        # Is this encoding record format supported?
        #
        # @return [true]
        def supported?
          true
        end

        private

        def parse_cmap!
          @language = read(4, 'x2n')
          @code_map = read(256, 'C*')
        end
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Cmap
      # Format 4: Segment mapping to delta values.
      #
      # This module conditionally extends {TTFunk::Table::Cmap::Subtable}.
      module Format04
        # Language.
        # @return [Integer]
        attr_reader :language

        # Code map.
        # @return [Hash{Integer => Integer}]
        attr_reader :code_map

        # Encode the encoding record to format 4.
        #
        # @param charmap [Hash{Integer => Integer}] a hash mapping character
        #   codes to glyph IDs from the original font.
        # @return [Hash]
        #   * `:charmap` (<tt>Hash{Integer => Hash}</tt>) keys are the characrers in
        #     `charset`, values are hashes:
        #     * `:old` (<tt>Integer</tt>) - glyph ID in the original font.
        #     * `:new` (<tt>Integer</tt>) - glyph ID in the subset font.
        #     that maps the characters in charmap to a
        #   * `:subtable` (<tt>String</tt>) - serialized encoding record.
        #   * `:max_glyph_id` (<tt>Integer</tt>) - maximum glyph ID in the new font.
        def self.encode(charmap)
          end_codes = []
          start_codes = []
          next_id = 0
          last = difference = nil

          glyph_map = { 0 => 0 }
          new_map =
            charmap.keys.sort.each_with_object({}) do |code, map|
              old = charmap[code]
              glyph_map[old] ||= next_id += 1
              map[code] = { old: old, new: glyph_map[old] }

              delta = glyph_map[old] - code
              if last.nil? || delta != difference
                end_codes << last if last
                start_codes << code
                difference = delta
              end
              last = code

              map
            end

          end_codes << last if last
          end_codes << 0xFFFF
          start_codes << 0xFFFF
          segcount = start_codes.length

          # build the conversion tables
          deltas = []
          range_offsets = []
          glyph_indices = []
          offset = 0

          start_codes.zip(end_codes).each_with_index do |(a, b), segment|
            if a == 0xFFFF
              # We want the final 0xFFFF code to map to glyph 0.
              # The glyph index is calculated as glyph = charcode + delta,
              # which means that delta must be -0xFFFF to map character code
              # 0xFFFF to glyph 0.
              deltas << -0xFFFF
              range_offsets << 0
              break
            end

            start_glyph_id = new_map[a][:new]

            if a - start_glyph_id >= 0x8000
              deltas << 0
              range_offsets << (2 * (glyph_indices.length + segcount - segment))
              a.upto(b) { |code| glyph_indices << new_map[code][:new] }
            else
              deltas << (-a + start_glyph_id)
              range_offsets << 0
            end

            offset += 2
          end

          # format, length, language
          subtable = [
            4, 16 + (8 * segcount) + (2 * glyph_indices.length), 0,
          ].pack('nnn')

          search_range = 2 * (2**Integer(Math.log(segcount) / Math.log(2)))
          entry_selector = Integer(Math.log(search_range / 2) / Math.log(2))
          range_shift = (2 * segcount) - search_range
          subtable << [
            segcount * 2, search_range, entry_selector, range_shift,
          ].pack('nnnn')

          subtable << end_codes.pack('n*') << "\0\0" << start_codes.pack('n*')
          subtable << deltas.pack('n*') << range_offsets.pack('n*')
          subtable << glyph_indices.pack('n*')

          { charmap: new_map, subtable: subtable, max_glyph_id: next_id + 1 }
        end

        # Get glyph ID for character code.
        #
        # @param code [Integer] character code.
        # @return [Integer] glyph ID.
        def [](code)
          @code_map[code] || 0
        end

        # Is this encoding record format supported?
        #
        # @return [true]
        def supported?
          true
        end

        private

        def parse_cmap!
          length, @language, segcount_x2 = read(6, 'nnn')
          segcount = segcount_x2 / 2

          io.read(6) # skip searching hints

          end_code = read(segcount_x2, 'n*')
          io.read(2) # skip reserved value
          start_code = read(segcount_x2, 'n*')
          id_delta = read_signed(segcount)
          id_range_offset = read(segcount_x2, 'n*')

          glyph_ids = read(length - io.pos + @offset, 'n*')

          @code_map = {}

          end_code.each_with_index do |tail, i|
            start_code[i].upto(tail) do |code|
              if (id_range_offset[i]).zero?
                glyph_id = code + id_delta[i]
              else
                index = (id_range_offset[i] / 2) + (code - start_code[i]) - (segcount - i)
                # Because some TTF fonts are broken
                glyph_id = glyph_ids[index] || 0
                glyph_id += id_delta[i] if glyph_id != 0
              end

              @code_map[code] = glyph_id & 0xFFFF
            end
          end
        end
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Cmap
      # Format 6: Trimmed table mapping.
      #
      # This module conditionally extends {TTFunk::Table::Cmap::Subtable}.
      module Format06
        # Language.
        # @return [Integer]
        attr_reader :language

        # Code map.
        # @return [Hash{Integer => Integer}]
        attr_reader :code_map

        # Encode the encoding record to format 6.
        #
        # @param charmap [Hash{Integer => Integer}] a hash mapping character
        #   codes to glyph IDs from the original font.
        # @return [Hash]
        #   * `:charmap` (<tt>Hash{Integer => Hash}</tt>) keys are the characrers in
        #     `charset`, values are hashes:
        #     * `:old` (<tt>Integer</tt>) - glyph ID in the original font.
        #     * `:new` (<tt>Integer</tt>) - glyph ID in the subset font.
        #     that maps the characters in charmap to a
        #   * `:subtable` (<tt>String</tt>) - serialized encoding record.
        #   * `:max_glyph_id` (<tt>Integer</tt>) - maximum glyph ID in the new font.
        def self.encode(charmap)
          next_id = 0
          glyph_map = { 0 => 0 }

          sorted_chars = charmap.keys.sort
          low_char = sorted_chars.first
          high_char = sorted_chars.last
          entry_count = 1 + high_char - low_char
          glyph_indexes = Array.new(entry_count, 0)

          new_map =
            charmap.keys.sort.each_with_object({}) do |code, map|
              glyph_map[charmap[code]] ||= next_id += 1
              map[code] = { old: charmap[code], new: glyph_map[charmap[code]] }
              glyph_indexes[code - low_char] = glyph_map[charmap[code]]
            end

          subtable = [
            6, 10 + (entry_count * 2), 0, low_char, entry_count, *glyph_indexes,
          ].pack('n*')

          { charmap: new_map, subtable: subtable, max_glyph_id: next_id + 1 }
        end

        # Get glyph ID for character code.
        #
        # @param code [Integer] character code.
        # @return [Integer] glyph ID.
        def [](code)
          @code_map[code] || 0
        end

        # Is this encoding record format supported?
        #
        # @return [true]
        def supported?
          true
        end

        private

        def parse_cmap!
          @language, firstcode, entrycount = read(8, 'x2nnn')
          @code_map = {}
          (firstcode...(firstcode + entrycount)).each do |code|
            @code_map[code] = read(2, 'n').first & 0xFFFF
          end
        end
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Cmap
      # Format 10: Trimmed array.
      #
      # This module conditionally extends {TTFunk::Table::Cmap::Subtable}.
      module Format10
        # Language.
        # @return [Integer]
        attr_reader :language

        # Code map.
        # @return [Hash{Integer => Integer}]
        attr_reader :code_map

        # Encode the encoding record to format 10.
        #
        # @param charmap [Hash{Integer => Integer}] a hash mapping character
        #   codes to glyph IDs from the original font.
        # @return [Hash]
        #   * `:charmap` (<tt>Hash{Integer => Hash}</tt>) keys are the characrers in
        #     `charset`, values are hashes:
        #     * `:old` (<tt>Integer</tt>) - glyph ID in the original font.
        #     * `:new` (<tt>Integer</tt>) - glyph ID in the subset font.
        #     that maps the characters in charmap to a
        #   * `:subtable` (<tt>String</tt>) - serialized encoding record.
        #   * `:max_glyph_id` (<tt>Integer</tt>) - maximum glyph ID in the new font.
        def self.encode(charmap)
          next_id = 0
          glyph_map = { 0 => 0 }

          sorted_chars = charmap.keys.sort
          low_char = sorted_chars.first
          high_char = sorted_chars.last
          entry_count = 1 + high_char - low_char
          glyph_indexes = Array.new(entry_count, 0)

          new_map =
            charmap.keys.sort.each_with_object({}) do |code, map|
              glyph_map[charmap[code]] ||= next_id += 1
              map[code] = { old: charmap[code], new: glyph_map[charmap[code]] }
              glyph_indexes[code - low_char] = glyph_map[charmap[code]]
            end

          subtable = [
            10, 0, 20 + (entry_count * 4), 0, low_char, entry_count,
            *glyph_indexes,
          ].pack('nnN*')

          { charmap: new_map, subtable: subtable, max_glyph_id: next_id + 1 }
        end

        # Get glyph ID for character code.
        #
        # @param code [Integer] character code.
        # @return [Integer] glyph ID.
        def [](code)
          @code_map[code] || 0
        end

        # Is this encoding record format supported?
        #
        # @return [true]
        def supported?
          true
        end

        private

        def parse_cmap!
          fractional_version, @language, firstcode, entrycount =
            read(18, 'nx4NNN')
          if fractional_version != 0
            raise NotImplementedError,
              "cmap version 10.#{fractional_version} is not supported"
          end
          @code_map = {}
          (firstcode...(firstcode + entrycount)).each do |code|
            @code_map[code] = read(2, 'n').first & 0xFFFF
          end
        end
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Cmap
      # Format 12: Segmented coverage.
      #
      # This module conditionally extends {TTFunk::Table::Cmap::Subtable}.
      module Format12
        # Language.
        # @return [Integer]
        attr_reader :language

        # Code map.
        # @return [Hash{Integer => Integer}]
        attr_reader :code_map

        # Encode the encoding record to format 12.
        #
        # @param charmap [Hash{Integer => Integer}] a hash mapping character
        #   codes to glyph IDs from the original font.
        # @return [Hash]
        #   * `:charmap` (<tt>Hash{Integer => Hash}</tt>) keys are the characrers in
        #     `charset`, values are hashes:
        #     * `:old` (<tt>Integer</tt>) - glyph ID in the original font.
        #     * `:new` (<tt>Integer</tt>) - glyph ID in the subset font.
        #     that maps the characters in charmap to a
        #   * `:subtable` (<tt>String</tt>) - serialized encoding record.
        #   * `:max_glyph_id` (<tt>Integer</tt>) - maximum glyph ID in the new font.
        def self.encode(charmap)
          next_id = 0
          glyph_map = { 0 => 0 }
          range_firstglyphs = []
          range_firstcodes = []
          range_lengths = []
          last_glyph = last_code = -999

          new_map =
            charmap.keys.sort.each_with_object({}) do |code, map|
              glyph_map[charmap[code]] ||= next_id += 1
              map[code] = { old: charmap[code], new: glyph_map[charmap[code]] }

              if code > last_code + 1 || glyph_map[charmap[code]] > last_glyph + 1
                range_firstcodes << code
                range_firstglyphs << glyph_map[charmap[code]]
                range_lengths << 1
              else
                range_lengths.push(range_lengths.pop) + 1
              end
              last_code = code
              last_glyph = glyph_map[charmap[code]]
            end

          subtable = [
            12, 0, 16 + (12 * range_lengths.size), 0, range_lengths.size,
          ].pack('nnNNN')
          range_lengths.each_with_index do |length, i|
            firstglyph = range_firstglyphs[i]
            firstcode = range_firstcodes[i]
            subtable << [
              firstcode, firstcode + length - 1, firstglyph,
            ].pack('NNN')
          end

          { charmap: new_map, subtable: subtable, max_glyph_id: next_id + 1 }
        end

        # Get glyph ID for character code.
        #
        # @param code [Integer] character code.
        # @return [Integer] glyph ID.
        def [](code)
          @code_map[code] || 0
        end

        # Is this encoding record format supported?
        #
        # @return [true]
        def supported?
          true
        end

        private

        def parse_cmap!
          fractional_version, @language, groupcount = read(14, 'nx4NN')
          if fractional_version != 0
            raise NotImplementedError,
              "cmap version 12.#{fractional_version} is not supported"
          end
          @code_map = {}
          (1..groupcount).each do
            startchar, endchar, startglyph = read(12, 'NNN')
            (0..(endchar - startchar)).each do |offset|
              @code_map[startchar + offset] = startglyph + offset
            end
          end
        end
      end
    end
  end
end



# frozen_string_literal: true

module TTFunk
  class Table
    # Digital Signature (`DSIG`) table.
    class Dsig < Table
      # Signature record.
      class SignatureRecord
        # Format of the signature.
        # @return [Integer]
        attr_reader :format

        # Length of signature in bytes.
        # @return [Integer]
        attr_reader :length

        # Offset to the signature block from the beginning of the table.
        # @return [Integer]
        attr_reader :offset

        # Signature PKCS#7 packet.
        # @return [String]
        attr_reader :signature

        # @param format [Integer]
        # @param length [Integer]
        # @param offset [Integer]
        # @param signature [String]
        def initialize(format, length, offset, signature)
          @format = format
          @length = length
          @offset = offset
          @signature = signature
        end
      end

      # Version umber of this table.
      # @return [Integer]
      attr_reader :version

      # Permission flags.
      # @return [Integer]
      attr_reader :flags

      # Signature records.
      # @return [Array<SignatureRecord>]
      attr_reader :signatures

      # Table tag.
      TAG = 'DSIG'

      # Encode table.
      #
      # **Note**: all signatures will be lost. This encodes an empty table
      # regardless whether the supplied table contains any signtaures or not.
      #
      # @param dsig [TTFunk::Table::Dsig]
      # @return [String]
      def self.encode(dsig)
        return unless dsig

        # Don't attempt to re-sign or anything - just use dummy values.
        # Since we're subsetting that should be permissible.
        [dsig.version, 0, 0].pack('Nnn')
      end

      # Table tag.
      #
      # @return [String]
      def tag
        TAG
      end

      private

      def parse!
        @version, num_signatures, @flags = read(8, 'Nnn')

        @signatures =
          Array.new(num_signatures) {
            format, length, sig_offset = read(12, 'N3')
            signature =
              parse_from(offset + sig_offset) {
                _, _, sig_length = read(8, 'nnN')
                read(sig_length, 'C*')
              }

            SignatureRecord.new(format, length, sig_offset, signature)
          }
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # Glyph Data (`glyf`) table.
    class Glyf < Table
      # Encode table.
      #
      # @param glyphs [Hash] a hash mapping (old) glyph-ids to glyph objects
      # @param new_to_old [Hash{Integer => Integer}] a hash mapping new glyph
      #   IDs to glyph IDs in the original font.
      # @param old_to_new [Hash{Integer => Integer}] a hash mapping old glyph
      #   IDs to new glyph IDs.
      # @return [Hash]
      #   * `:table` (<tt>String</tt>) - encoded table.
      #   * `:offsets` (<tt>Array\<Integer></tt>) - glyph offsets in the table.
      def self.encode(glyphs, new_to_old, old_to_new)
        result = { table: +'', offsets: [] }

        new_to_old.keys.sort.each do |new_id|
          glyph = glyphs[new_to_old[new_id]]
          result[:offsets] << result[:table].length
          result[:table] << glyph.recode(old_to_new) if glyph
        end

        # include an offset at the end of the table, for use in computing the
        # size of the last glyph
        result[:offsets] << result[:table].length
        result
      end

      # Get glyph by ID.
      #
      # @param glyph_id [Integer]
      # @return [TTFunk::Table::Glyf::Simple, TTFunk::Table::Glyf::Compound,
      #   nil]
      def for(glyph_id)
        return @cache[glyph_id] if @cache.key?(glyph_id)

        index = file.glyph_locations.index_of(glyph_id)
        size = file.glyph_locations.size_of(glyph_id)

        if size.zero? # blank glyph, e.g. space character
          @cache[glyph_id] = nil
          return
        end

        parse_from(offset + index) do
          raw = io.read(size)
          number_of_contours = to_signed(raw.unpack1('n'))

          @cache[glyph_id] =
            if number_of_contours == -1
              Compound.new(glyph_id, raw)
            else
              Simple.new(glyph_id, raw)
            end
        end
      end

      private

      def parse!
        # because the glyf table is rather complex to parse, we defer
        # the parse until we need a specific glyf, and then cache it.
        @cache = {}
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  class Table
    class Glyf
      # Composite TrueType glyph.
      class Compound
        include Reader

        # Flags bit 0: arg1 and arg2 are words.
        ARG_1_AND_2_ARE_WORDS = 0x0001

        # Flags bit 3: there is a simple scale for the component.
        WE_HAVE_A_SCALE = 0x0008

        # Flags bit 5: at least one more glyph after this one.
        MORE_COMPONENTS = 0x0020

        # Flags bit 6: the x direction will use a different scale from the
        # y direction.
        WE_HAVE_AN_X_AND_Y_SCALE = 0x0040

        # Flags bit 7: there is a 2 by 2 transformation that will be used to
        # scale the component.
        WE_HAVE_A_TWO_BY_TWO = 0x0080

        # Flags bit 8: following the last component are instructions for the
        # composite character.
        WE_HAVE_INSTRUCTIONS = 0x0100

        # Glyph ID.
        # @return [Integer]
        attr_reader :id

        # Binary serialization of this glyph.
        # @return [String]
        attr_reader :raw

        # Number of contours in this glyph.
        # @return [Integer]
        attr_reader :number_of_contours

        # Minimum x for coordinate.
        # @return [Integer]
        attr_reader :x_min

        # Minimum y for coordinate.
        # @return [Integer]
        attr_reader :y_min

        # Maximum x for coordinate.
        # @return [Integer]
        attr_reader :x_max

        # Maximum y for coordinate.
        # @return [Integer]
        attr_reader :y_max

        # IDs of compound glyphs.
        attr_reader :glyph_ids

        # Component glyph.
        #
        # @!attribute [rw] flags
        #   Component flag.
        #   @return [Integer]
        # @!attribute [rw] glyph_index
        #   Glyph index of component.
        #   @return [Integer]
        # @!attribute [rw] arg1
        #   x-offset for component or point number.
        #   @return [Integer]
        # @!attribute [rw] arg2
        #   y-offset for component or point number.
        #   @return [Integer]
        # @!attribute [rw] transform
        #   Transformation.
        #   @return []
        Component = Struct.new(:flags, :glyph_index, :arg1, :arg2, :transform)

        # @param id [Integer] glyph ID.
        # @param raw [String]
        def initialize(id, raw)
          @id = id
          @raw = raw
          io = StringIO.new(raw)

          @number_of_contours, @x_min, @y_min, @x_max, @y_max =
            io.read(10).unpack('n*').map { |i|
              BinUtils.twos_comp_to_int(i, bit_width: 16)
            }

          # Because TTFunk only cares about glyphs insofar as they (1) provide
          # a bounding box for each glyph, and (2) can be rewritten into a
          # font subset, we don't really care about the rest of the glyph data
          # except as a whole. Thus, we don't actually decompose the glyph
          # into it's parts--all we really care about are the locations within
          # the raw string where the component glyph ids are stored, so that
          # when we rewrite this glyph into a subset we can rewrite the
          # component glyph-ids so they are correct for the subset.

          @glyph_ids = []
          @glyph_id_offsets = []
          offset = 10 # 2 bytes for each of num-contours, min x/y, max x/y

          loop do
            flags, glyph_id = @raw[offset, 4].unpack('n*')
            @glyph_ids << glyph_id
            @glyph_id_offsets << (offset + 2)

            break if (flags & MORE_COMPONENTS).zero?

            offset += 4

            offset +=
              if (flags & ARG_1_AND_2_ARE_WORDS).zero?
                2
              else
                4
              end

            if flags & WE_HAVE_A_TWO_BY_TWO != 0
              offset += 8
            elsif flags & WE_HAVE_AN_X_AND_Y_SCALE != 0
              offset += 4
            elsif flags & WE_HAVE_A_SCALE != 0
              offset += 2
            end
          end
        end

        # Is this a composite glyph?
        # @return [true]
        def compound?
          true
        end

        # Recode glyph.
        #
        # @param mapping [Hash{Integer => Integer}] a hash mapping old glyph IDs
        #   to new glyph IDs.
        # @return [String]
        def recode(mapping)
          result = raw.dup
          new_ids = glyph_ids.map { |id| mapping[id] }

          new_ids.zip(@glyph_id_offsets).each do |new_id, offset|
            result[offset, 2] = [new_id].pack('n')
          end

          result
        end
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Glyf
      # TrueType-compatible representation of a CFF glyph.
      class PathBased
        # Glyph outline.
        # @return [TTFunk::Table::Cff::Path]
        attr_reader :path

        # Glyph horizontal metrics.
        # @return [TTFunk::Table::Hmtx::HorizontalMetric]
        attr_reader :horizontal_metrics

        # Minimum X.
        # @return [Integer, Float]
        attr_reader :x_min

        # Minimum Y.
        # @return [Integer, Float]
        attr_reader :y_min

        # Maximum X.
        # @return [Integer, Float]
        attr_reader :x_max

        # Maximum Y.
        # @return [Integer, Float]
        attr_reader :y_max

        # Left side bearing.
        # @return [Integer, Float]
        attr_reader :left_side_bearing

        # Rigth side bearing.
        # @return [Integer, Float]
        attr_reader :right_side_bearing

        # @param path [TTFunk::Table::Cff::Path]
        # @param horizontal_metrics [TTFunk::Table::Hmtx::HorizontalMetric]
        def initialize(path, horizontal_metrics)
          @path = path
          @horizontal_metrics = horizontal_metrics

          @x_min = 0
          @y_min = 0
          @x_max = horizontal_metrics.advance_width
          @y_max = 0

          path.commands.each do |command|
            cmd, x, y = command
            next if cmd == :close

            @x_min = x if x < @x_min
            @x_max = x if x > @x_max
            @y_min = y if y < @y_min
            @y_max = y if y > @y_max
          end

          @left_side_bearing = horizontal_metrics.left_side_bearing
          @right_side_bearing =
            horizontal_metrics.advance_width -
            @left_side_bearing -
            (@x_max - @x_min)
        end

        # Number of contour.
        #
        # @return [Integer]
        def number_of_contours
          path.number_of_contours
        end

        # Is this glyph compound?
        #
        # @return [false]
        def compound?
          false
        end
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  class Table
    class Glyf
      # Simple TrueType glyph
      class Simple
        # Glyph ID.
        # @return [Integer]
        attr_reader :id

        # Binary serialization of this glyph.
        # @return [String]
        attr_reader :raw

        # Number of contours in this glyph.
        # @return [Integer]
        attr_reader :number_of_contours

        # Minimum x for coordinate.
        # @return [Integer]
        attr_reader :x_min

        # Minimum y for coordinate.
        # @return [Integer]
        attr_reader :y_min

        # Maximum x for coordinate.
        # @return [Integer]
        attr_reader :x_max

        # Maximum y for coordinate.
        # @return [Integer]
        attr_reader :y_max

        # Point indices for the last point of each contour.
        # @return [Array<Integer>]
        attr_reader :end_points_of_contours

        # Total number of bytes for instructions.
        # @return [Integer]
        attr_reader :instruction_length

        # Instruction byte code.
        # @return [Array<Integer>]
        attr_reader :instructions

        # @param id [Integer] glyph ID.
        # @param raw [String]
        def initialize(id, raw)
          @id = id
          @raw = raw
          io = StringIO.new(raw)

          @number_of_contours, @x_min, @y_min, @x_max, @y_max =
            io.read(10).unpack('n*').map { |i|
              BinUtils.twos_comp_to_int(i, bit_width: 16)
            }

          @end_points_of_contours = io.read(number_of_contours * 2).unpack('n*')
          @instruction_length = io.read(2).unpack1('n')
          @instructions = io.read(instruction_length).unpack('C*')
        end

        # Is this glyph compound?
        # @return [false]
        def compound?
          false
        end

        # Recode glyph.
        #
        # @param _mapping Unused, here for API compatibility.
        # @return [String]
        def recode(_mapping)
          raw
        end

        # End point index of last contour.
        # @return [Integer]
        def end_point_of_last_contour
          end_points_of_contours.last + 1
        end
      end
    end
  end
end


# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # Font Header (`head`) Table.
    class Head < TTFunk::Table
      # Table version.
      # @return [Integer]
      attr_reader :version

      # Font revision.
      # @return [Integer]
      attr_reader :font_revision

      # Checksum adjustment.
      # @return [Integer]
      attr_reader :checksum_adjustment

      # Magic number.
      # @return [Integer] must be `0x5F0F3CF5`
      attr_reader :magic_number

      # Flags.
      # @return [Integer]
      attr_reader :flags

      # Units per Em.
      # @return [Integer]
      attr_reader :units_per_em

      # Font creation time.
      # @return [Integer] Long Date Time timestamp.
      attr_reader :created

      # Font modification time.
      # @return [Integer] Long Date Time timestamp.
      attr_reader :modified

      # Minimum x coordinate across all glyph bounding boxes.
      # @return [Integer]
      attr_reader :x_min

      # Minimum y coordinate across all glyph bounding boxes.
      # @return [Integer]
      attr_reader :y_min

      # Maximum x coordinate across all glyph bounding boxes.
      # @return [Integer]
      attr_reader :x_max

      # Maximum y coordinate across all glyph bounding boxes.
      # @return [Integer]
      attr_reader :y_max

      # Mac font style.
      # @return [Integer]
      attr_reader :mac_style

      # Smallest readable size in pixels.
      # @return [Integer]
      attr_reader :lowest_rec_ppem

      # Font direction hint. Deprecated, set to 2.
      # @return [Integer]
      attr_reader :font_direction_hint

      # Index to Location format.
      # @return [Integer]
      attr_reader :index_to_loc_format

      # Glyph data format.
      # @return [Integer]
      attr_reader :glyph_data_format

      class << self
        # Long date time (used in TTF headers).
        # January 1, 1904 00:00:00 UTC basis used by Long date time.
        # @see https://developer.apple.com/fonts/TrueType-Reference-Manual/RM06/Chap6.html
        #   TrueType Font Tables
        LONG_DATE_TIME_BASIS = Time.new(1904, 1, 1, 0, 0, 0, 0).to_i

        # Encode table.
        #
        # @param head [TTFunk::Table::Head]
        # @param loca [Hash] result of encoding Index to Location (`loca`) table
        # @param mapping [Hash{Integer => Integer}] keys are new glyph IDs, values
        #   are old glyph IDs
        # @return [EncodedString]
        def encode(head, loca, mapping)
          EncodedString.new do |table|
            table <<
              [head.version, head.font_revision].pack('N2') <<
              Placeholder.new(:checksum, length: 4) <<
              [
                head.magic_number,
                head.flags, head.units_per_em,
                head.created, head.modified,
                *min_max_values_for(head, mapping),
                head.mac_style, head.lowest_rec_ppem, head.font_direction_hint,
                loca[:type] || 0, head.glyph_data_format,
              ].pack('Nn2q>2n*')
          end
        end

        # Convert Long Date Time timestamp to Time.
        # @param ldt [Float, Integer]
        # @return [Time]
        def from_long_date_time(ldt)
          Time.at(ldt + LONG_DATE_TIME_BASIS, in: 'UTC')
        end

        # Convert Time to Long Date Time timestamp
        # @param time [Time]
        # @return [Integer]
        def to_long_date_time(time)
          Integer(time) - LONG_DATE_TIME_BASIS
        end

        private

        def min_max_values_for(head, mapping)
          x_min = Min.new
          x_max = Max.new
          y_min = Min.new
          y_max = Max.new

          mapping.each_value do |old_glyph_id|
            glyph = head.file.find_glyph(old_glyph_id)
            next unless glyph

            x_min << glyph.x_min
            x_max << glyph.x_max
            y_min << glyph.y_min
            y_max << glyph.y_max
          end

          [
            x_min.value_or(0), y_min.value_or(0),
            x_max.value_or(0), y_max.value_or(0),
          ]
        end
      end

      private

      def parse!
        @version, @font_revision, @check_sum_adjustment, @magic_number,
          @flags, @units_per_em, @created, @modified = read(36, 'N4n2q>2')

        @x_min, @y_min, @x_max, @y_max = read_signed(4)

        @mac_style, @lowest_rec_ppem, @font_direction_hint,
          @index_to_loc_format, @glyph_data_format = read(10, 'n*')
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # Horizontal Header (`hhea`) table.
    class Hhea < Table
      # Table version
      # @return [Integer]
      attr_reader :version

      # Typographic ascent.
      # @return [Integer]
      attr_reader :ascent

      # Typographic descent.
      # @return [Integer]
      attr_reader :descent

      # Typographic line gap.
      # @return [Integer]
      attr_reader :line_gap

      # Maximum advance width value in `hmtx` table.
      # @return [Integer]
      attr_reader :advance_width_max

      # Minimum left sidebearing value in `hmtx` table for glyphs with contours
      # (empty glyphs should be ignored).
      # @return [Integer]
      attr_reader :min_left_side_bearing

      # Minimum right sidebearing value.
      # @return [Integer]
      attr_reader :min_right_side_bearing

      # Maximum extent.
      # @return [Integer]
      attr_reader :x_max_extent

      # Caret slope rise.
      # @return [Integer]
      attr_reader :caret_slope_rise

      # @deprecated Use {caret_slope_rise} instead.
      # @!parse attr_reader :carot_slope_rise
      # @return [Integer]
      def carot_slope_rise
        @caret_slope_rise
      end

      # Caret slope run.
      # @return [Integer]
      attr_reader :caret_slope_run

      # @deprecated Use {caret_slope_run} instead.
      # @!parse attr_reader :carot_slope_run
      # @return [Integer]
      def carot_slope_run
        @caret_slope_run
      end

      # Caret offset.
      # @return [Integer]
      attr_reader :caret_offset

      # Metric data format. `0` for current format.
      # @return [Integer]
      attr_reader :metric_data_format

      # Number of hMetric entries in `hmtx` table.
      # @return [Integer]
      attr_reader :number_of_metrics

      class << self
        # Encode table.
        #
        # @param hhea [TTFunk::Table::Hhea] table to encode.
        # @param hmtx [TTFunk::Table::Hmtx]
        # @param original [TTFunk::File] original font file.
        # @param mapping [Hash{Integer => Integer}] keys are new glyph IDs, values
        #   are old glyph IDs
        # @return [String]
        def encode(hhea, hmtx, original, mapping)
          ''.b.tap do |table|
            table << [hhea.version].pack('N')
            table << [
              hhea.ascent, hhea.descent, hhea.line_gap,
              *min_max_values_for(original, mapping),
              hhea.caret_slope_rise, hhea.caret_slope_run, hhea.caret_offset,
              0, 0, 0, 0, hhea.metric_data_format, hmtx[:number_of_metrics],
            ].pack('n*')
          end
        end

        private

        def min_max_values_for(original, mapping)
          min_lsb = Min.new
          min_rsb = Min.new
          max_aw = Max.new
          max_extent = Max.new

          mapping.each_value do |old_glyph_id|
            horiz_metrics = original.horizontal_metrics.for(old_glyph_id)
            next unless horiz_metrics

            min_lsb << horiz_metrics.left_side_bearing
            max_aw << horiz_metrics.advance_width

            glyph = original.find_glyph(old_glyph_id)
            next unless glyph

            x_delta = glyph.x_max - glyph.x_min

            min_rsb << (horiz_metrics.advance_width - horiz_metrics.left_side_bearing - x_delta)

            max_extent << (horiz_metrics.left_side_bearing + x_delta)
          end

          [
            max_aw.value_or(0), min_lsb.value_or(0),
            min_rsb.value_or(0), max_extent.value_or(0),
          ]
        end
      end

      private

      def parse!
        @version = read(4, 'N').first
        @ascent, @descent, @line_gap = read_signed(3)
        @advance_width_max = read(2, 'n').first

        @min_left_side_bearing, @min_right_side_bearing, @x_max_extent,
          @caret_slope_rise, @caret_slope_run, @caret_offset,
          _reserved, _reserved, _reserved, _reserved,
          @metric_data_format = read_signed(11)

        @number_of_metrics = read(2, 'n').first
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # Horizontal Metrics (`hmtx`) table.
    class Hmtx < Table
      # Glyph horizontal metrics.
      # @return [Array<HorizontalMetric>]
      attr_reader :metrics

      # Left side bearings.
      # @return [Array<Ingteger>]
      attr_reader :left_side_bearings

      # Glyph widths.
      # @return [Array<Integer>]
      attr_reader :widths

      # Encode table.
      #
      # @param hmtx [TTFunk::Table::Hmtx]
      # @param mapping [Hash{Integer => Integer}] keys are new glyph IDs, values
      #   are old glyph IDs
      # @return [Hash{:number_of_metrics => Integer, :table => String}]
      #   * `:number_of_metrics` - number of mertrics is the table.
      #   * `:table` - encoded table.
      def self.encode(hmtx, mapping)
        metrics =
          mapping.keys.sort.map { |new_id|
            metric = hmtx.for(mapping[new_id])
            [metric.advance_width, metric.left_side_bearing]
          }

        {
          number_of_metrics: metrics.length,
          table: metrics.flatten.pack('n*'),
        }
      end

      # Horyzontal glyph metric.
      #
      # @!attribute [rw] advance_width
      #   @return [Integer] Advance width.
      # @!attribute [rw] left_side_bearing
      #   @return [Integer] Left side bearing.
      HorizontalMetric = Struct.new(:advance_width, :left_side_bearing)

      # Get horizontal metric for glyph.
      #
      # @param glyph_id [Integer]
      # @return [HorizontalMetric]
      def for(glyph_id)
        @metrics[glyph_id] ||
          metrics_cache[glyph_id] ||=
            HorizontalMetric.new(
              @metrics.last.advance_width,
              @left_side_bearings[glyph_id - @metrics.length],
            )
      end

      private

      def metrics_cache
        @metrics_cache ||= {}
      end

      def parse!
        @metrics = []

        file.horizontal_header.number_of_metrics.times do
          advance = read(2, 'n').first
          lsb = read_signed(1).first
          @metrics.push(HorizontalMetric.new(advance, lsb))
        end

        lsb_count = file.maximum_profile.num_glyphs -
          file.horizontal_header.number_of_metrics
        @left_side_bearings = read_signed(lsb_count)

        @widths = @metrics.map(&:advance_width)
        @widths += [@widths.last] * @left_side_bearings.length
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # Kerning (`kern`) table
    class Kern < Table
      # Table version
      # @return [Integer]
      attr_reader :version

      # Subtables.
      # @return [Array<TTFunk::Table::Kern::Format0>]
      attr_reader :tables

      # Encode table.
      #
      # @param kerning [TTFunk::Table::Kern]
      # @param mapping [Hash{Integer => Integer}] keys are new glyph IDs, values
      #   are old glyph IDs
      # @return [String, nil]
      def self.encode(kerning, mapping)
        return unless kerning.exists? && kerning.tables.any?

        tables = kerning.tables.filter_map { |table| table.recode(mapping) }
        return if tables.empty?

        [0, tables.length, tables.join].pack('nnA*')
      end

      private

      def parse!
        @version, num_tables = read(4, 'n*')
        @tables = []

        if @version == 1 # Mac OS X fonts
          @version = (@version << 16) + num_tables
          num_tables = read(4, 'N').first
          parse_version_1_tables(num_tables)
        else
          parse_version_0_tables(num_tables)
        end
      end

      def parse_version_0_tables(_num_tables)
        # It looks like some MS fonts report their kerning subtable lengths
        # wrong. In one case, the length was reported to be some 19366, and yet
        # the table also claimed to hold 14148 pairs (each pair consisting of
        # 6 bytes).  You do the math!
        #
        # We're going to assume that the microsoft fonts hold only a single
        # kerning subtable, which occupies the entire length of the kerning
        # table. Worst case, we lose any other subtables that the font contains,
        # but it's better than reading a truncated kerning table.
        #
        # And what's more, it appears to work. So.
        version, length, coverage = read(6, 'n*')
        format = coverage >> 8

        add_table(
          format,
          version: version,
          length: length,
          coverage: coverage,
          data: raw[10..],
          vertical: (coverage & 0x1).zero?,
          minimum: (coverage & 0x2 != 0),
          cross: (coverage & 0x4 != 0),
          override: (coverage & 0x8 != 0),
        )
      end

      def parse_version_1_tables(num_tables)
        num_tables.times do
          length, coverage, tuple_index = read(8, 'Nnn')
          format = coverage & 0x0FF

          add_table(
            format,
            length: length,
            coverage: coverage,
            tuple_index: tuple_index,
            data: io.read(length - 8),
            vertical: (coverage & 0x8000 != 0),
            cross: (coverage & 0x4000 != 0),
            variation: (coverage & 0x2000 != 0),
          )
        end
      end

      def add_table(format, attributes = {})
        if format.zero?
          @tables << Kern::Format0.new(attributes)
        end
        # Unsupported kerning tables are silently ignored
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  class Table
    class Kern
      # Format 0 kerning subtable.
      class Format0
        include Reader

        # Subtable attributes.
        # @return [Hash{Symbol => any}]
        attr_reader :attributes

        # Kerning pairs.
        # @return [Hash{Array(Integer, Integer) => Integer}]
        attr_reader :pairs

        # @param attributes [Hash{Symbol => any}]
        def initialize(attributes = {})
          @attributes = attributes

          num_pairs, *pairs = attributes.delete(:data).unpack('nx6n*')

          @pairs = {}
          num_pairs.times do |i|
            # sanity check, in case there's a bad length somewhere
            break if (i * 3) + 2 > pairs.length

            left = pairs[i * 3]
            right = pairs[(i * 3) + 1]
            value = to_signed(pairs[(i * 3) + 2])
            @pairs[[left, right]] = value
          end
        end

        # Is this vertical kerning?
        # @return [Boolean]
        def vertical?
          @attributes[:vertical]
        end

        # Is this horizontal kerning?
        # @return [Boolean]
        def horizontal?
          !vertical?
        end

        # Is this cross-stream kerning?
        # @return [Boolean]
        def cross_stream?
          @attributes[:cross]
        end

        # Recode this subtable using the specified mapping.
        #
        # @param mapping [Hash{Integer => Integer}] keys are new glyph IDs,
        #   values are old glyph IDs
        # @return [String]
        def recode(mapping)
          subset = []
          pairs.each do |(left, right), value|
            if mapping[left] && mapping[right]
              subset << [mapping[left], mapping[right], value]
            end
          end

          return if subset.empty?

          num_pairs = subset.length
          search_range = 2 * (2**Integer(Math.log(num_pairs) / Math.log(2)))
          entry_selector = Integer(Math.log(search_range / 2) / Math.log(2))
          range_shift = (2 * num_pairs) - search_range

          [
            attributes[:version],
            (num_pairs * 6) + 14,
            attributes[:coverage],
            num_pairs,
            search_range,
            entry_selector,
            range_shift,
            subset,
          ].flatten.pack('n*')
        end
      end
    end
  end
end


# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # Index to Location table.
    class Loca < Table
      # Glyph ofsets
      # @return [Array<Integer>]
      attr_reader :offsets

      # Encode table.
      #
      # @param offsets [Array<Integer>] an array of offsets, with each index
      #   corresponding to the glyph id with that index.
      # @return [Hash] result hash:
      #   * `:type` - the type of offset (to be encoded in the 'head' table):
      #     * `0` - short offsets
      #     * `1` - long offsets
      #   * `:table` - encoded bytes
      def self.encode(offsets)
        long_offsets =
          offsets.any? { |offset|
            short_offset = offset / 2
            short_offset * 2 != offset || short_offset > 0xffff
          }

        if long_offsets
          { type: 1, table: offsets.pack('N*') }
        else
          { type: 0, table: offsets.map { |o| o / 2 }.pack('n*') }
        end
      end

      # Glyph offset by ID.
      #
      # @param glyph_id [Integer]
      # @return [Integer] - offset of the glyph in the `glyf` table
      def index_of(glyph_id)
        @offsets[glyph_id]
      end

      # Size of encoded glyph.
      #
      # @param glyph_id [Integer]
      # @return [Integer]
      def size_of(glyph_id)
        @offsets[glyph_id + 1] - @offsets[glyph_id]
      end

      private

      def parse!
        type = file.header.index_to_loc_format.zero? ? 'n' : 'N'
        @offsets = read(length, "#{type}*")

        if file.header.index_to_loc_format.zero?
          @offsets.map! { |v| v * 2 }
        end
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # Maximum Profile (`maxp`) table
    class Maxp < Table
      # Default maximum levels of recursion.
      DEFAULT_MAX_COMPONENT_DEPTH = 1

      # Size of full table version 1.
      MAX_V1_TABLE_LENGTH = 32

      # Table version.
      # @return [Integer]
      attr_reader :version

      # The number of glyphs in the font.
      # @return [Integer]
      attr_reader :num_glyphs

      # Maximum points in a non-composite glyph.
      # @return [Integer]
      attr_reader :max_points

      # Maximum contours in a non-composite glyph.
      # @return [Integer]
      attr_reader :max_contours

      # Maximum points in a composite glyph.
      # @return [Integer]
      attr_reader :max_component_points

      # Maximum contours in a composite glyph.
      # @return [Integer]
      attr_reader :max_component_contours

      # Maximum zones.
      # * 1 if instructions do not use the twilight zone (Z0)
      # * 2 if instructions do use Z0
      # @return [Integer]
      attr_reader :max_zones

      # Maximum points used in Z0.
      # @return [Integer]
      attr_reader :max_twilight_points

      # Number of Storage Area locations.
      # @return [Integer]
      attr_reader :max_storage

      # Number of FDEFs.
      # @return [Integer]
      attr_reader :max_function_defs

      # Number of IDEFs.
      # @return [Integer]
      attr_reader :max_instruction_defs

      # Maximum stack depth across Font Program, CVT Program and all glyph
      # instructions.
      # @return [Integer]
      attr_reader :max_stack_elements

      # Maximum byte count for glyph instructions.
      # @return [Integer]
      attr_reader :max_size_of_instructions

      # Maximum number of components referenced at "top level" for any composite
      # glyph.
      # @return [Integer]
      attr_reader :max_component_elements

      # Maximum levels of recursion.
      # @return [Integer]
      attr_reader :max_component_depth

      class << self
        # Encode table.
        #
        # @param maxp [TTFunk::Table::Maxp]
        # @param new2old_glyph [Hash{Integer => Integer}] keys are new glyph IDs, values
        #   are old glyph IDs.
        # @return [String]
        def encode(maxp, new2old_glyph)
          ''.b.tap do |table|
            num_glyphs = new2old_glyph.length
            table << [maxp.version, num_glyphs].pack('Nn')

            if maxp.version == 0x10000
              stats = stats_for(maxp, glyphs_from_ids(maxp, new2old_glyph.values))

              table << [
                stats[:max_points],
                stats[:max_contours],
                stats[:max_component_points],
                stats[:max_component_contours],
                # these all come from the fpgm and cvt tables, which
                # we don't support at the moment
                maxp.max_zones,
                maxp.max_twilight_points,
                maxp.max_storage,
                maxp.max_function_defs,
                maxp.max_instruction_defs,
                maxp.max_stack_elements,
                stats[:max_size_of_instructions],
                stats[:max_component_elements],
                stats[:max_component_depth],
              ].pack('n*')
            end
          end
        end

        private

        def glyphs_from_ids(maxp, glyph_ids)
          glyph_ids.each_with_object([]) do |glyph_id, ret|
            if (glyph = maxp.file.glyph_outlines.for(glyph_id))
              ret << glyph
            end
          end
        end

        def stats_for(maxp, glyphs)
          stats_for_simple(maxp, glyphs)
            .merge(stats_for_compound(maxp, glyphs))
            .transform_values { |agg| agg.value_or(0) }
        end

        def stats_for_simple(_maxp, glyphs)
          max_component_elements = Max.new
          max_points = Max.new
          max_contours = Max.new
          max_size_of_instructions = Max.new

          glyphs.each do |glyph|
            if glyph.compound?
              max_component_elements << glyph.glyph_ids.size
            else
              max_points << glyph.end_point_of_last_contour
              max_contours << glyph.number_of_contours
              max_size_of_instructions << glyph.instruction_length
            end
          end

          {
            max_component_elements: max_component_elements,
            max_points: max_points,
            max_contours: max_contours,
            max_size_of_instructions: max_size_of_instructions,
          }
        end

        def stats_for_compound(maxp, glyphs)
          max_component_points = Max.new
          max_component_depth = Max.new
          max_component_contours = Max.new

          glyphs.each do |glyph|
            next unless glyph.compound?

            stats = totals_for_compound(maxp, [glyph], 0)
            max_component_points << stats[:total_points]
            max_component_depth << stats[:max_depth]
            max_component_contours << stats[:total_contours]
          end

          {
            max_component_points: max_component_points,
            max_component_depth: max_component_depth,
            max_component_contours: max_component_contours,
          }
        end

        def totals_for_compound(maxp, glyphs, depth)
          total_points = Sum.new
          total_contours = Sum.new
          max_depth = Max.new(depth)

          glyphs.each do |glyph|
            if glyph.compound?
              stats = totals_for_compound(maxp, glyphs_from_ids(maxp, glyph.glyph_ids), depth + 1)

              total_points << stats[:total_points]
              total_contours << stats[:total_contours]
              max_depth << stats[:max_depth]
            else
              stats = stats_for_simple(maxp, [glyph])
              total_points << stats[:max_points]
              total_contours << stats[:max_contours]
            end
          end

          {
            total_points: total_points,
            total_contours: total_contours,
            max_depth: max_depth,
          }
        end
      end

      private

      def parse!
        @version, @num_glyphs = read(6, 'Nn')

        if @version == 0x10000
          @max_points, @max_contours, @max_component_points,
            @max_component_contours, @max_zones, @max_twilight_points,
            @max_storage, @max_function_defs, @max_instruction_defs,
            @max_stack_elements, @max_size_of_instructions,
            @max_component_elements = read(24, 'n*')

          # a number of fonts omit these last two bytes for some reason,
          # so we have to supply a default here to prevent nils
          @max_component_depth =
            if length == MAX_V1_TABLE_LENGTH
              read(2, 'n').first
            else
              DEFAULT_MAX_COMPONENT_DEPTH
            end
        end
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # Naming (`name`) table
    class Name < Table
      # Name Record.
      class NameString < ::String
        # Platform ID.
        # @return [Integer]
        attr_reader :platform_id

        # Platform-specific encoding ID.
        # @return [Integer]
        attr_reader :encoding_id

        # Language ID.
        # @return [Integer]
        attr_reader :language_id

        # @param text [String]
        # @param platform_id [Integer]
        # @param encoding_id [Integer]
        # @param language_id [Integer]
        def initialize(text, platform_id, encoding_id, language_id)
          super(text)
          @platform_id = platform_id
          @encoding_id = encoding_id
          @language_id = language_id
        end

        # Removes chracter incompatible with PostScript.
        # @return [String] PostScript-compatible version of this string.
        def strip_extended
          stripped = gsub(/[\x00-\x19\x80-\xff]/n, '')
          stripped = '[not-postscript]' if stripped.empty?
          stripped
        end
      end

      # Name records.
      # @return [Array<Hash>]
      attr_reader :entries

      # Name strings.
      # @return [Hash{Integer => NameString}]
      attr_reader :strings

      # Copyright notice.
      # @return [Array<NameString>]
      attr_reader :copyright

      # Font Family names.
      # @return [Array<NameString>]
      attr_reader :font_family

      # Font Subfamily names.
      # @return [Array<NameString>]
      attr_reader :font_subfamily

      # Unique font identifiers.
      # @return [Array<NameString>]
      attr_reader :unique_subfamily

      # Full font names.
      # @return [Array<NameString>]
      attr_reader :font_name

      # Version strings.
      # @return [Array<NameString>]
      attr_reader :version

      # Trademarks.
      # @return [Array<NameString>]
      attr_reader :trademark

      # Manufacturer Names.
      # @return [Array<NameString>]
      attr_reader :manufacturer

      # Designers.
      # @return [Array<NameString>]
      attr_reader :designer

      # Descriptions.
      # @return [Array<NameString>]
      attr_reader :description

      # Vendor URLs.
      # @return [Array<NameString>]
      attr_reader :vendor_url

      # Designer URLs.
      # @return [Array<NameString>]
      attr_reader :designer_url

      # License Descriptions.
      # @return [Array<NameString>]
      attr_reader :license

      # License Info URLs.
      # @return [Array<NameString>]
      attr_reader :license_url

      # Typographic Family names.
      # @return [Array<NameString>]
      attr_reader :preferred_family

      # Typographic Subfamily names.
      # @return [Array<NameString>]
      attr_reader :preferred_subfamily

      # Compatible Full Names.
      # @return [Array<NameString>]
      attr_reader :compatible_full

      # Sample texts.
      # @return [Array<NameString>]
      attr_reader :sample_text

      # Copyright notice ID.
      COPYRIGHT_NAME_ID = 0

      # Font Family name ID.
      FONT_FAMILY_NAME_ID = 1

      # Font Subfamily name ID.
      FONT_SUBFAMILY_NAME_ID = 2

      # Unique font identifier ID.
      UNIQUE_SUBFAMILY_NAME_ID = 3

      # Full font name that reflects all family and relevant subfamily
      # descriptors ID.
      FONT_NAME_NAME_ID = 4

      # Version string ID.
      VERSION_NAME_ID = 5

      # PostScript name for the font ID.
      POSTSCRIPT_NAME_NAME_ID = 6

      # Trademark ID.
      TRADEMARK_NAME_ID = 7

      # Manufacturer Name ID.
      MANUFACTURER_NAME_ID = 8

      # Designer ID.
      DESIGNER_NAME_ID = 9

      # Description ID.
      DESCRIPTION_NAME_ID = 10

      # Vendor URL ID.
      VENDOR_URL_NAME_ID = 11

      # Designer URL ID.
      DESIGNER_URL_NAME_ID = 12

      # License Description ID.
      LICENSE_NAME_ID = 13

      # License Info URL ID.
      LICENSE_URL_NAME_ID = 14

      # Typographic Family name ID.
      PREFERRED_FAMILY_NAME_ID = 16

      # Typographic Subfamily name ID.
      PREFERRED_SUBFAMILY_NAME_ID = 17

      # Compatible Full ID.
      COMPATIBLE_FULL_NAME_ID = 18

      # Sample text ID.
      SAMPLE_TEXT_NAME_ID = 19

      # Encode table.
      #
      # @param names [TTFunk::Table::Name]
      # @param key [String]
      # @return [String]
      def self.encode(names, key = '')
        tag = SHA1.sha(key)[0, 6]

        postscript_name = NameString.new("#{tag}+#{names.postscript_name}", 1, 0, 0)

        strings = names.strings.dup
        strings[6] = [postscript_name]
        str_count = strings.reduce(0) { |sum, (_, list)| sum + list.length }

        table = [0, str_count, 6 + (12 * str_count)].pack('n*')
        strtable = +''

        items = []
        strings.each do |id, list|
          list.each do |string|
            items << [id, string]
          end
        end
        items =
          items.sort_by { |id, string|
            [string.platform_id, string.encoding_id, string.language_id, id]
          }
        items.each do |id, string|
          table << [
            string.platform_id, string.encoding_id, string.language_id, id,
            string.length, strtable.length,
          ].pack('n*')
          strtable << string
        end

        table << strtable
      end

      # PostScript name for the font.
      # @return [String]
      def postscript_name
        return @postscript_name if @postscript_name

        font_family.first || 'unnamed'
      end

      private

      def parse!
        count, string_offset = read(6, 'x2n*')

        @entries = []
        count.times do
          platform, encoding, language, id, length, start_offset =
            read(12, 'n*')
          @entries << {
            platform_id: platform,
            encoding_id: encoding,
            language_id: language,
            name_id: id,
            length: length,
            offset: offset + string_offset + start_offset,
            text: nil,
          }
        end

        @strings = Hash.new { |h, k| h[k] = [] }

        count.times do |i|
          io.pos = @entries[i][:offset]
          @entries[i][:text] = io.read(@entries[i][:length])
          @strings[@entries[i][:name_id]] << NameString.new(
            @entries[i][:text] || '',
            @entries[i][:platform_id],
            @entries[i][:encoding_id],
            @entries[i][:language_id],
          )
        end

        # should only be ONE postscript name

        @copyright = @strings[COPYRIGHT_NAME_ID]
        @font_family = @strings[FONT_FAMILY_NAME_ID]
        @font_subfamily = @strings[FONT_SUBFAMILY_NAME_ID]
        @unique_subfamily = @strings[UNIQUE_SUBFAMILY_NAME_ID]
        @font_name = @strings[FONT_NAME_NAME_ID]
        @version = @strings[VERSION_NAME_ID]

        unless @strings[POSTSCRIPT_NAME_NAME_ID].empty?
          @postscript_name = @strings[POSTSCRIPT_NAME_NAME_ID]
            .first.strip_extended
        end

        @trademark = @strings[TRADEMARK_NAME_ID]
        @manufacturer = @strings[MANUFACTURER_NAME_ID]
        @designer = @strings[DESIGNER_NAME_ID]
        @description = @strings[DESCRIPTION_NAME_ID]
        @vendor_url = @strings[VENDOR_URL_NAME_ID]
        @designer_url = @strings[DESIGNER_URL_NAME_ID]
        @license = @strings[LICENSE_NAME_ID]
        @license_url = @strings[LICENSE_URL_NAME_ID]
        @preferred_family = @strings[PREFERRED_FAMILY_NAME_ID]
        @preferred_subfamily = @strings[PREFERRED_SUBFAMILY_NAME_ID]
        @compatible_full = @strings[COMPATIBLE_FULL_NAME_ID]
        @sample_text = @strings[SAMPLE_TEXT_NAME_ID]
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # OS/2 and Windows Metrics (`OS/2`) table
    class OS2 < Table
      # Table version.
      # @return [Integer]
      attr_reader :version

      # Average weighted escapement.
      # @return [Integer]
      attr_reader :ave_char_width

      # Weight class.
      # @return [Integer]
      attr_reader :weight_class

      # Width class.
      # @return [Integer]
      attr_reader :width_class

      # Type flags.
      # @return [Integer]
      attr_reader :type

      # Subscript horizontal font size.
      # @return [Integer]
      attr_reader :y_subscript_x_size

      # Subscript vertical font size.
      # @return [Integer]
      attr_reader :y_subscript_y_size

      # Subscript x offset.
      # @return [Integer]
      attr_reader :y_subscript_x_offset

      # Subscript y offset.
      # @return [Integer]
      attr_reader :y_subscript_y_offset

      # Superscript horizontal font size.
      # @return [Integer]
      attr_reader :y_superscript_x_size

      # Superscript vertical font size.
      # @return [Integer]
      attr_reader :y_superscript_y_size

      # Superscript x offset.
      # @return [Integer]
      attr_reader :y_superscript_x_offset

      # Superscript y offset.
      # @return [Integer]
      attr_reader :y_superscript_y_offset

      # Strikeout size.
      # @return [Integer]
      attr_reader :y_strikeout_size

      # Strikeout position.
      # @return [Integer]
      attr_reader :y_strikeout_position

      # Font-family class and subclass.
      # @return [Integer]
      attr_reader :family_class

      # PANOSE classification number.
      # @return [Integer]
      attr_reader :panose

      # Unicode Character Range.
      # @return [Integer]
      attr_reader :char_range

      # Font Vendor Identification.
      # @return [String]
      attr_reader :vendor_id

      # Font selection flags.
      # @return [Integer]
      attr_reader :selection

      # The minimum Unicode index (character code) in this font.
      # @return [Integer]
      attr_reader :first_char_index

      # The maximum Unicode index (character code) in this font.
      # @return [Integer]
      attr_reader :last_char_index

      # The typographic ascender for this font.
      # @return [Integer]
      attr_reader :ascent

      # The typographic descender for this font.
      # @return [Integer]
      attr_reader :descent

      # The typographic line gap for this font.
      # @return [Integer]
      attr_reader :line_gap

      # The "Windows ascender" metric.
      # @return [Integer]
      attr_reader :win_ascent

      # The "Windows descender" metric.
      # @return [Integer]
      attr_reader :win_descent

      # Code Page Character Range.
      # @return [Integer]
      attr_reader :code_page_range

      # The distance between the baseline and the approximate height of
      # non-ascending lowercase letters.
      # @return [Integer]
      attr_reader :x_height

      # The distance between the baseline and the approximate height of
      # uppercase letters.
      # @return [Integer]
      attr_reader :cap_height

      # The Unicode code point, in UTF-16 encoding, of a character that can be
      # used for a default glyph if a requested character is not supported in
      # the font.
      # @return [Integer]
      attr_reader :default_char

      # The Unicode code point, in UTF-16 encoding, of a character that can be
      # used as a default break character.
      # @return [Integer]
      attr_reader :break_char

      # The maximum length of a target glyph context for any feature in this
      # font.
      # @return [Integer]
      attr_reader :max_context

      # Code page bits.
      CODE_PAGE_BITS = {
        1252 => 0,
        1250 => 1,
        1251 => 2,
        1253 => 3,
        1254 => 4,
        1255 => 5,
        1256 => 6,
        1257 => 7,
        1258 => 8,
        874 => 16,
        932 => 17,
        936 => 18,
        949 => 19,
        950 => 20,
        1361 => 21,
        10_000 => 29,
        869 => 48,
        866 => 49,
        865 => 50,
        864 => 51,
        863 => 52,
        862 => 53,
        861 => 54,
        860 => 55,
        857 => 56,
        855 => 57,
        852 => 58,
        775 => 59,
        737 => 60,
        708 => 61,
        850 => 62,
        437 => 63,
      }.freeze

      # Unicode blocks.
      UNICODE_BLOCKS = {
        (0x0000..0x007F) => 0,
        (0x0080..0x00FF) => 1,
        (0x0100..0x017F) => 2,
        (0x0180..0x024F) => 3,
        (0x0250..0x02AF) => 4,
        (0x1D00..0x1D7F) => 4,
        (0x1D80..0x1DBF) => 4,
        (0x02B0..0x02FF) => 5,
        (0xA700..0xA71F) => 5,
        (0x0300..0x036F) => 6,
        (0x1DC0..0x1DFF) => 6,
        (0x0370..0x03FF) => 7,
        (0x2C80..0x2CFF) => 8,
        (0x0400..0x04FF) => 9,
        (0x0500..0x052F) => 9,
        (0x2DE0..0x2DFF) => 9,
        (0xA640..0xA69F) => 9,
        (0x0530..0x058F) => 10,
        (0x0590..0x05FF) => 11,
        (0xA500..0xA63F) => 12,
        (0x0600..0x06FF) => 13,
        (0x0750..0x077F) => 13,
        (0x07C0..0x07FF) => 14,
        (0x0900..0x097F) => 15,
        (0x0980..0x09FF) => 16,
        (0x0A00..0x0A7F) => 17,
        (0x0A80..0x0AFF) => 18,
        (0x0B00..0x0B7F) => 19,
        (0x0B80..0x0BFF) => 20,
        (0x0C00..0x0C7F) => 21,
        (0x0C80..0x0CFF) => 22,
        (0x0D00..0x0D7F) => 23,
        (0x0E00..0x0E7F) => 24,
        (0x0E80..0x0EFF) => 25,
        (0x10A0..0x10FF) => 26,
        (0x2D00..0x2D2F) => 26,
        (0x1B00..0x1B7F) => 27,
        (0x1100..0x11FF) => 28,
        (0x1E00..0x1EFF) => 29,
        (0x2C60..0x2C7F) => 29,
        (0xA720..0xA7FF) => 29,
        (0x1F00..0x1FFF) => 30,
        (0x2000..0x206F) => 31,
        (0x2E00..0x2E7F) => 31,
        (0x2070..0x209F) => 32,
        (0x20A0..0x20CF) => 33,
        (0x20D0..0x20FF) => 34,
        (0x2100..0x214F) => 35,
        (0x2150..0x218F) => 36,
        (0x2190..0x21FF) => 37,
        (0x27F0..0x27FF) => 37,
        (0x2900..0x297F) => 37,
        (0x2B00..0x2BFF) => 37,
        (0x2200..0x22FF) => 38,
        (0x2A00..0x2AFF) => 38,
        (0x27C0..0x27EF) => 38,
        (0x2980..0x29FF) => 38,
        (0x2300..0x23FF) => 39,
        (0x2400..0x243F) => 40,
        (0x2440..0x245F) => 41,
        (0x2460..0x24FF) => 42,
        (0x2500..0x257F) => 43,
        (0x2580..0x259F) => 44,
        (0x25A0..0x25FF) => 45,
        (0x2600..0x26FF) => 46,
        (0x2700..0x27BF) => 47,
        (0x3000..0x303F) => 48,
        (0x3040..0x309F) => 49,
        (0x30A0..0x30FF) => 50,
        (0x31F0..0x31FF) => 50,
        (0x3100..0x312F) => 51,
        (0x31A0..0x31BF) => 51,
        (0x3130..0x318F) => 52,
        (0xA840..0xA87F) => 53,
        (0x3200..0x32FF) => 54,
        (0x3300..0x33FF) => 55,
        (0xAC00..0xD7AF) => 56,
        (0xD800..0xDFFF) => 57,
        (0x10900..0x1091F) => 58,
        (0x4E00..0x9FFF) => 59,
        (0x2E80..0x2EFF) => 59,
        (0x2F00..0x2FDF) => 59,
        (0x2FF0..0x2FFF) => 59,
        (0x3400..0x4DBF) => 59,
        (0x20000..0x2A6DF) => 59,
        (0x3190..0x319F) => 59,
        (0xE000..0xF8FF) => 60,
        (0x31C0..0x31EF) => 61,
        (0xF900..0xFAFF) => 61,
        (0x2F800..0x2FA1F) => 61,
        (0xFB00..0xFB4F) => 62,
        (0xFB50..0xFDFF) => 63,
        (0xFE20..0xFE2F) => 64,
        (0xFE10..0xFE1F) => 65,
        (0xFE30..0xFE4F) => 65,
        (0xFE50..0xFE6F) => 66,
        (0xFE70..0xFEFF) => 67,
        (0xFF00..0xFFEF) => 68,
        (0xFFF0..0xFFFF) => 69,
        (0x0F00..0x0FFF) => 70,
        (0x0700..0x074F) => 71,
        (0x0780..0x07BF) => 72,
        (0x0D80..0x0DFF) => 73,
        (0x1000..0x109F) => 74,
        (0x1200..0x137F) => 75,
        (0x1380..0x139F) => 75,
        (0x2D80..0x2DDF) => 75,
        (0x13A0..0x13FF) => 76,
        (0x1400..0x167F) => 77,
        (0x1680..0x169F) => 78,
        (0x16A0..0x16FF) => 79,
        (0x1780..0x17FF) => 80,
        (0x19E0..0x19FF) => 80,
        (0x1800..0x18AF) => 81,
        (0x2800..0x28FF) => 82,
        (0xA000..0xA48F) => 83,
        (0xA490..0xA4CF) => 83,
        (0x1700..0x171F) => 84,
        (0x1720..0x173F) => 84,
        (0x1740..0x175F) => 84,
        (0x1760..0x177F) => 84,
        (0x10300..0x1032F) => 85,
        (0x10330..0x1034F) => 86,
        (0x10400..0x1044F) => 87,
        (0x1D000..0x1D0FF) => 88,
        (0x1D100..0x1D1FF) => 88,
        (0x1D200..0x1D24F) => 88,
        (0x1D400..0x1D7FF) => 89,
        (0xF0000..0xFFFFD) => 90,
        (0x100000..0x10FFFD) => 90,
        (0xFE00..0xFE0F) => 91,
        (0xE0100..0xE01EF) => 91,
        (0xE0000..0xE007F) => 92,
        (0x1900..0x194F) => 93,
        (0x1950..0x197F) => 94,
        (0x1980..0x19DF) => 95,
        (0x1A00..0x1A1F) => 96,
        (0x2C00..0x2C5F) => 97,
        (0x2D30..0x2D7F) => 98,
        (0x4DC0..0x4DFF) => 99,
        (0xA800..0xA82F) => 100,
        (0x10000..0x1007F) => 101,
        (0x10080..0x100FF) => 101,
        (0x10100..0x1013F) => 101,
        (0x10140..0x1018F) => 102,
        (0x10380..0x1039F) => 103,
        (0x103A0..0x103DF) => 104,
        (0x10450..0x1047F) => 105,
        (0x10480..0x104AF) => 106,
        (0x10800..0x1083F) => 107,
        (0x10A00..0x10A5F) => 108,
        (0x1D300..0x1D35F) => 109,
        (0x12000..0x123FF) => 110,
        (0x12400..0x1247F) => 110,
        (0x1D360..0x1D37F) => 111,
        (0x1B80..0x1BBF) => 112,
        (0x1C00..0x1C4F) => 113,
        (0x1C50..0x1C7F) => 114,
        (0xA880..0xA8DF) => 115,
        (0xA900..0xA92F) => 116,
        (0xA930..0xA95F) => 117,
        (0xAA00..0xAA5F) => 118,
        (0x10190..0x101CF) => 119,
        (0x101D0..0x101FF) => 120,
        (0x102A0..0x102DF) => 121,
        (0x10280..0x1029F) => 121,
        (0x10920..0x1093F) => 121,
        (0x1F030..0x1F09F) => 122,
        (0x1F000..0x1F02F) => 122,
      }.freeze

      # Indicates that font supports supplementary characters.
      UNICODE_MAX = 0xFFFF

      # Unicode block ranges.
      UNICODE_RANGES = UNICODE_BLOCKS.keys.sort_by(&:max).freeze

      # Start chracter for average character width calculation.
      LOWERCASE_START = 'a'.ord

      # End chracter for average character width calculation.
      LOWERCASE_END = 'z'.ord

      # Number of chracters for average character width calculation.
      LOWERCASE_COUNT = (LOWERCASE_END - LOWERCASE_START) + 1

      # Space character code point.
      CODEPOINT_SPACE = 32

      # Error message for missing space character.
      SPACE_GLYPH_MISSING_ERROR = "Space glyph (0x#{CODEPOINT_SPACE.to_s(16)}) must be included in the font"

      # Used to calculate the xAvgCharWidth field.
      # From https://docs.microsoft.com/en-us/typography/opentype/spec/os2:
      #
      # "When first defined, the specification was biased toward Basic Latin
      # characters, and it was thought that the xAvgCharWidth value could be
      # used to estimate the average length of lines of text. A formula for
      # calculating xAvgCharWidth was provided using frequency-of-use
      # weighting factors for lowercase letters a - z."
      #
      # The array below contains 26 weight values which correspond to the
      # 26 letters in the Latin alphabet. Each weight is the relative
      # frequency of that letter in the English language.
      WEIGHT_SPACE = 166

      # chracter weights for average character width calculation.
      WEIGHT_LOWERCASE = [
        64, 14, 27, 35, 100, 20, 14, 42, 63, 3, 6, 35, 20,
        56, 56, 17, 4, 49, 56, 71, 31, 10, 18, 3, 18, 2,
      ].freeze

      # Table tag.
      # @return [String]
      def tag
        'OS/2'
      end

      class << self
        # Encode table.
        #
        # @param os2 [TTFunk::Table::OS2]
        # @param subset [TTFunk::Subset::MacRoman, TTFunk::Subset::Windows1252,
        #   TTFunk::Subset::Unicode, TTFunk::Subset::Unicode8Bit]
        # @return [String]
        def encode(os2, subset)
          result = ''.b
          result << [
            os2.version, avg_char_width_for(os2, subset), os2.weight_class,
            os2.width_class, os2.type, os2.y_subscript_x_size,
            os2.y_subscript_y_size, os2.y_subscript_x_offset,
            os2.y_subscript_y_offset, os2.y_superscript_x_size,
            os2.y_superscript_y_size, os2.y_superscript_x_offset,
            os2.y_superscript_y_offset, os2.y_strikeout_size,
            os2.y_strikeout_position, os2.family_class,
          ].pack('n*')

          result << os2.panose

          new_char_range = unicode_blocks_for(os2, os2.char_range, subset)
          result << BinUtils
            .slice_int(
              new_char_range.value,
              bit_width: 32,
              slice_count: 4,
            )
            .pack('N*')

          result << os2.vendor_id

          new_cmap_table = subset.new_cmap_table[:charmap]
          code_points = new_cmap_table
            .keys
            .select { |k| (new_cmap_table[k][:new]).positive? }
            .sort

          # "This value depends on which character sets the font supports.
          # This field cannot represent supplementary character values
          # (codepoints greater than 0xFFFF). Fonts that support
          # supplementary characters should set the value in this field
          # to 0xFFFF."
          first_char_index = [code_points.first || 0, UNICODE_MAX].min
          last_char_index = [code_points.last || 0, UNICODE_MAX].min

          result << [
            os2.selection, first_char_index, last_char_index,
          ].pack('n*')

          if os2.version.positive?
            result << [
              os2.ascent, os2.descent, os2.line_gap,
              os2.win_ascent, os2.win_descent,
            ].pack('n*')

            result << BinUtils
              .slice_int(
                code_pages_for(subset).value,
                bit_width: 32,
                slice_count: 2,
              )
              .pack('N*')

            if os2.version > 1
              result << [
                os2.x_height, os2.cap_height, os2.default_char,
                os2.break_char, os2.max_context,
              ].pack('n*')
            end
          end

          result
        end

        private

        def code_pages_for(subset)
          field = BitField.new(0)
          return field if subset.unicode?

          field.on(CODE_PAGE_BITS[subset.code_page])
          field
        end

        def unicode_blocks_for(os2, original_field, subset)
          field = BitField.new(0)
          return field unless subset.unicode?

          subset_code_points = Set.new(subset.new_cmap_table[:charmap].keys)
          original_code_point_groups = group_original_code_points_by_bit(os2)

          original_code_point_groups.each do |bit, code_points|
            next if original_field.off?(bit)

            if code_points.any? { |cp| subset_code_points.include?(cp) }
              field.on(bit)
            end
          end

          field
        end

        def group_original_code_points_by_bit(os2)
          Hash.new { |h, k| h[k] = [] }.tap do |result|
            code_points = os2.file.cmap.unicode.first.code_map.keys.sort
            UNICODE_RANGES.each do |r|
              code_points = code_points.drop_while { |p| p < r.min }
              code_points.take_while { |p| p <= r.max }.each do |code_point|
                if (bit = UNICODE_BLOCKS[r])
                  result[bit] << code_point
                end
              end
              code_points = code_points.drop_while { |p| p <= r.max }
            end
          end
        end

        def avg_char_width_for(os2, subset)
          if subset.microsoft_symbol?
            avg_ms_symbol_char_width_for(os2, subset)
          else
            avg_weighted_char_width_for(os2, subset)
          end
        end

        def avg_ms_symbol_char_width_for(os2, subset)
          total_width = 0
          num_glyphs = 0

          # use new -> old glyph mapping in order to include compound glyphs
          # in the calculation
          subset.new_to_old_glyph.each_value do |old_gid|
            if (metric = os2.file.horizontal_metrics.for(old_gid))
              total_width += metric.advance_width
              num_glyphs += 1 if metric.advance_width.positive?
            end
          end

          return 0 if num_glyphs.zero?

          total_width / num_glyphs # this should be a whole number
        end

        def avg_weighted_char_width_for(os2, subset)
          # make sure the subset includes the space char
          unless subset.to_unicode_map[CODEPOINT_SPACE]
            raise SPACE_GLYPH_MISSING_ERROR
          end

          space_gid = os2.file.cmap.unicode.first[CODEPOINT_SPACE]
          space_hm = os2.file.horizontal_metrics.for(space_gid)
          return 0 unless space_hm

          total_weight = space_hm.advance_width * WEIGHT_SPACE
          num_lowercase = 0

          # calculate the weighted sum of all the lowercase widths in
          # the subset
          LOWERCASE_START.upto(LOWERCASE_END) do |lowercase_cp|
            # make sure the subset includes the character
            next unless subset.to_unicode_map[lowercase_cp]

            lowercase_gid = os2.file.cmap.unicode.first[lowercase_cp]
            lowercase_hm = os2.file.horizontal_metrics.for(lowercase_gid)

            num_lowercase += 1
            total_weight += lowercase_hm.advance_width *
              WEIGHT_LOWERCASE[lowercase_cp - 'a'.ord]
          end

          # return if all lowercase characters are present in the subset
          return total_weight / 1000 if num_lowercase == LOWERCASE_COUNT

          # If not all lowercase characters are present in the subset, take
          # the average width of all the subsetted characters. This differs
          # from avg_ms_char_width_for in that it includes zero-width glyphs
          # in the calculation.
          total_width = 0
          num_glyphs = subset.new_to_old_glyph.size

          # use new -> old glyph mapping in order to include compound glyphs
          # in the calculation
          subset.new_to_old_glyph.each_value do |old_gid|
            if (metric = os2.file.horizontal_metrics.for(old_gid))
              total_width += metric.advance_width
            end
          end

          return 0 if num_glyphs.zero?

          total_width / num_glyphs # this should be a whole number
        end
      end

      private

      def parse!
        @version = read(2, 'n').first

        @ave_char_width = read_signed(1).first
        @weight_class, @width_class = read(4, 'nn')
        @type, @y_subscript_x_size, @y_subscript_y_size, @y_subscript_x_offset,
          @y_subscript_y_offset, @y_superscript_x_size, @y_superscript_y_size,
          @y_superscript_x_offset, @y_superscript_y_offset, @y_strikeout_size,
          @y_strikeout_position, @family_class = read_signed(12)
        @panose = io.read(10)

        @char_range = BitField.new(BinUtils.stitch_int(read(16, 'N*'), bit_width: 32))

        @vendor_id = io.read(4)
        @selection, @first_char_index, @last_char_index = read(6, 'n*')

        if @version.positive?
          @ascent, @descent, @line_gap = read_signed(3)
          @win_ascent, @win_descent = read(4, 'nn')
          @code_page_range = BitField.new(BinUtils.stitch_int(read(8, 'N*'), bit_width: 32))

          if @version > 1
            @x_height, @cap_height = read_signed(2)
            @default_char, @break_char, @max_context = read(6, 'nnn')

            # Set this to zero until GSUB/GPOS support has been implemented.
            # This value is calculated via those tables, and should be set to
            # zero if the data is not available.
            @max_context = 0
          end
        end
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # PostScript (`post`) table.
    #
    # This class can be extended with version-specific modules.
    #
    # @see TTFunk::Table::Post::Format10
    # @see TTFunk::Table::Post::Format20
    # @see TTFunk::Table::Post::Format30
    # @see TTFunk::Table::Post::Format40
    class Post < Table
      # Table version.
      # @return [Integer]
      attr_reader :format

      # Italic angle in counter-clockwise degrees from the vertical.
      # @return [Integer]
      attr_reader :italic_angle

      # Suggested distance of the top of the underline from the baseline
      # @return [Integer]
      attr_reader :underline_position

      # Suggested values for the underline thickness.
      # @return [Integer]
      attr_reader :underline_thickness

      # 0 if the font is proportionally spaced, non-zero if the font is not
      # proportionally spaced.
      # @return [Integer]
      attr_reader :fixed_pitch

      # Minimum memory usage when an OpenType font is downloaded.
      # @return [Integer]
      attr_reader :min_mem_type42

      # Maximum memory usage when an OpenType font is downloaded.
      # @return [Integer]
      attr_reader :max_mem_type42

      # Minimum memory usage when an OpenType font is downloaded as
      # a Type 1 font.
      # @return [Integer]
      attr_reader :min_mem_type1

      # Maximum memory usage when an OpenType font is downloaded as
      # a Type 1 font.
      # @return [Integer]
      attr_reader :max_mem_type1

      # Version-specific fields.
      # @return [TTFunk::Table::Post::Format10, TTFunk::Table::Post::Format20,
      #   TTFunk::Table::Post::Format30, TTFunk::Table::Post::Format40]
      attr_reader :subtable

      # Encode table.
      #
      # @param post [TTFunk::Table::Post]
      # @param mapping [Hash{Integer => Integer}] keys are new glyph IDs, values
      #   are old glyph IDs
      # @return [String, nil]
      def self.encode(post, mapping)
        return if post.nil?

        post.recode(mapping)
      end

      # Is this font monospaced?
      #
      # @return [Boolean]
      def fixed_pitch?
        @fixed_pitch != 0
      end

      # Get glyph name for character code.
      #
      # This is a placeholder.
      #
      # @param _code [Integer]
      # @return [String]
      def glyph_for(_code)
        '.notdef'
      end

      # Re-encode this table.
      #
      # @param mapping [Hash{Integer => Integer}] keys are new glyph IDs, values
      #   are old glyph IDs
      # @return [String]
      def recode(mapping)
        return raw if format == 0x00030000

        table = raw[0, 32]
        table[0, 4] = [0x00020000].pack('N')

        index = []
        strings = []

        mapping.keys.sort.each do |new_id|
          post_glyph = glyph_for(mapping[new_id])
          position = Format10::POSTSCRIPT_GLYPHS.index(post_glyph)
          if position
            index << position
          else
            index << (257 + strings.length)
            strings << post_glyph
          end
        end

        table << [mapping.length, *index].pack('n*')
        strings.each do |string|
          table << [string.length, string].pack('CA*')
        end

        table
      end

      private

      def parse!
        @format, @italic_angle, @underline_position, @underline_thickness,
          @fixed_pitch, @min_mem_type42, @max_mem_type42,
          @min_mem_type1, @max_mem_type1 = read(32, 'N2n2N*')

        @subtable =
          case @format
          when 0x00010000
            extend(Post::Format10)
          when 0x00020000
            extend(Post::Format20)
          when 0x00025000
            raise NotImplementedError,
              'Post format 2.5 is not supported by TTFunk'
          when 0x00030000
            extend(Post::Format30)
          when 0x00040000
            extend(Post::Format40)
          end

        parse_format!
      end

      def parse_format!
        warn(Kernel.format('postscript table format 0x%08X is not supported', @format))
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Post
      # Version 1.0 provides glyph names for standard 258 glyphs in the standard
      # Macintosh TrueType font file.
      module Format10
        # Glyph names.
        POSTSCRIPT_GLYPHS = %w[
          .notdef .null nonmarkingreturn space exclam quotedbl numbersign dollar
          percent ampersand quotesingle parenleft parenright asterisk plus comma
          hyphen period slash zero one two three four five six seven eight nine
          colon semicolon less equal greater question at
          A B C D E F G H I J K L M N O P Q R S T U V W X Y Z
          bracketleft backslash bracketright asciicircum underscore grave
          a b c d e f g h i j k l m n o p q r s t u v w x y z
          braceleft bar braceright asciitilde Adieresis Aring Ccedilla Eacute
          Ntilde Odieresis Udieresis aacute agrave acircumflex adieresis atilde
          aring ccedilla eacute egrave ecircumflex edieresis iacute igrave
          icircumflex idieresis ntilde oacute ograve ocircumflex odieresis
          otilde uacute ugrave ucircumflex udieresis dagger degree cent sterling
          section bullet paragraph germandbls registered copyright trademark
          acute dieresis notequal AE Oslash infinity plusminus lessequal
          greaterequal yen mu partialdiff summation product pi integral
          ordfeminine ordmasculine Omega ae oslash questiondown exclamdown
          logicalnot radical florin approxequal Delta guillemotleft
          guillemotright ellipsis nonbreakingspace Agrave Atilde Otilde OE oe
          endash emdash quotedblleft quotedblright quoteleft quoteright divide
          lozenge ydieresis Ydieresis fraction currency guilsinglleft
          guilsinglright fi fl daggerdbl periodcentered quotesinglbase
          quotedblbase perthousand Acircumflex Ecircumflex Aacute Edieresis
          Egrave Iacute Icircumflex Idieresis Igrave Oacute Ocircumflex apple
          Ograve Uacute Ucircumflex Ugrave dotlessi circumflex tilde macron
          breve dotaccent ring cedilla hungarumlaut ogonek caron Lslash lslash
          Scaron scaron Zcaron zcaron brokenbar Eth eth Yacute yacute Thorn
          thorn minus multiply onesuperior twosuperior threesuperior onehalf
          onequarter threequarters franc Gbreve gbreve Idotaccent Scedilla
          scedilla Cacute cacute Ccaron ccaron dcroat
        ].freeze

        # Get glyph name for character code.
        #
        # @param code [Integer]
        # @return [String]
        def glyph_for(code)
          POSTSCRIPT_GLYPHS[code] || '.notdef'
        end

        private

        def parse_format!
          # do nothing. Format 1 is easy-sauce.
        end
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  class Table
    class Post
      # Version 1.0 provides glyph names for standard 258 glyphs in the standard
      # Macintosh TrueType font file.
      module Format10
        # Glyph names.
        POSTSCRIPT_GLYPHS = %w[
          .notdef .null nonmarkingreturn space exclam quotedbl numbersign dollar
          percent ampersand quotesingle parenleft parenright asterisk plus comma
          hyphen period slash zero one two three four five six seven eight nine
          colon semicolon less equal greater question at
          A B C D E F G H I J K L M N O P Q R S T U V W X Y Z
          bracketleft backslash bracketright asciicircum underscore grave
          a b c d e f g h i j k l m n o p q r s t u v w x y z
          braceleft bar braceright asciitilde Adieresis Aring Ccedilla Eacute
          Ntilde Odieresis Udieresis aacute agrave acircumflex adieresis atilde
          aring ccedilla eacute egrave ecircumflex edieresis iacute igrave
          icircumflex idieresis ntilde oacute ograve ocircumflex odieresis
          otilde uacute ugrave ucircumflex udieresis dagger degree cent sterling
          section bullet paragraph germandbls registered copyright trademark
          acute dieresis notequal AE Oslash infinity plusminus lessequal
          greaterequal yen mu partialdiff summation product pi integral
          ordfeminine ordmasculine Omega ae oslash questiondown exclamdown
          logicalnot radical florin approxequal Delta guillemotleft
          guillemotright ellipsis nonbreakingspace Agrave Atilde Otilde OE oe
          endash emdash quotedblleft quotedblright quoteleft quoteright divide
          lozenge ydieresis Ydieresis fraction currency guilsinglleft
          guilsinglright fi fl daggerdbl periodcentered quotesinglbase
          quotedblbase perthousand Acircumflex Ecircumflex Aacute Edieresis
          Egrave Iacute Icircumflex Idieresis Igrave Oacute Ocircumflex apple
          Ograve Uacute Ucircumflex Ugrave dotlessi circumflex tilde macron
          breve dotaccent ring cedilla hungarumlaut ogonek caron Lslash lslash
          Scaron scaron Zcaron zcaron brokenbar Eth eth Yacute yacute Thorn
          thorn minus multiply onesuperior twosuperior threesuperior onehalf
          onequarter threequarters franc Gbreve gbreve Idotaccent Scedilla
          scedilla Cacute cacute Ccaron ccaron dcroat
        ].freeze

        # Get glyph name for character code.
        #
        # @param code [Integer]
        # @return [String]
        def glyph_for(code)
          POSTSCRIPT_GLYPHS[code] || '.notdef'
        end

        private

        def parse_format!
          # do nothing. Format 1 is easy-sauce.
        end
      end
    end
  end
end


module TTFunk
  class Table
    class Post
      # Version 2.0 is used for fonts that use glyph names that are not in the
      # set of Macintosh glyph names. A given font may map some of its glyphs to
      # the standard Macintosh glyph names, and some to its own custom names.
      # A version 2.0 `post` table can be used in fonts with TrueType or CFF
      # version 2 outlines.
      module Format20
        include Format10

        # Get glyph name for character code.
        #
        # @param code [Integer]
        # @return [String]
        def glyph_for(code)
          index = @glyph_name_index[code]
          return '.notdef' unless index

          if index <= 257
            POSTSCRIPT_GLYPHS[index]
          else
            @names[index - 258] || '.notdef'
          end
        end

        private

        def parse_format!
          number_of_glyphs = read(2, 'n').first
          @glyph_name_index = read(number_of_glyphs * 2, 'n*')
          @names = []

          strings = StringIO.new(io.read(offset + length - io.pos))
          until strings.eof?
            length = strings.read(1).unpack1('C')
            @names << strings.read(length)
          end
        end
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Post
      # Version 3.0 specifies that no PostScript name information is provided
      # for the glyphs in this font file.
      module Format30
        # Get glyph name for character code.
        #
        # @param _code [Integer]
        # @return [String]
        def glyph_for(_code)
          '.notdef'
        end

        private

        def parse_format!
          # do nothing. Format 3 is easy-sauce.
        end
      end
    end
  end
end

# frozen_string_literal: true

module TTFunk
  class Table
    class Post
      # Version 4.0 names glyphs by their character code.
      module Format40
        # Get glyph name for character code.
        #
        # @param code [Integer]
        # @return [String]
        def glyph_for(code)
          @map[code] || 0xFFFF
        end

        private

        def parse_format!
          @map = read(file.maximum_profile.num_glyphs * 2, 'N*')
        end
      end
    end
  end
end


# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # Standard Bitmap Graphics (`sbix`) table.
    class Sbix < Table
      # Table version.
      # @return [Integer]
      attr_reader :version

      # Flags.
      # @return [Integer]
      attr_reader :flags

      # Number of bitmap strikes.
      # @return [Integer]
      attr_reader :num_strikes

      # Strikes.
      # @return [Array<Hash>]
      attr_reader :strikes

      # Bitmap Data.
      #
      # @!attribute [rw] x
      #   The horizontal (x-axis) position of the left edge of the bitmap
      #   graphic in relation to the glyph design space origin.
      # @!attribute [rw] y
      #   The vertical (y-axis) position of the bottom edge of the bitmap
      #   graphic in relation to the glyph design space origin.
      # @!attribute [rw] type
      #   Indicates the format of the embedded graphic data: one of `jpg `,
      #   `png `, `tiff`, or the special format `dupe`.
      # @!attribute [rw] data
      #   The actual embedded graphic data.
      # @!attribute [rw] ppem
      #   The PPEM size for which this strike was designed.
      # @!attribute [rw] resolution
      #   The device pixel density (in PPI) for which this strike was designed.
      BitmapData = Struct.new(:x, :y, :type, :data, :ppem, :resolution)

      # Get bitmap for glyph strike.
      #
      # @param glyph_id [Integer]
      # @param strike_index [Integer]
      # @return [BitmapData]
      def bitmap_data_for(glyph_id, strike_index)
        strike = strikes[strike_index]
        return if strike.nil?

        glyph_offset = strike[:glyph_data_offset][glyph_id]
        next_glyph_offset = strike[:glyph_data_offset][glyph_id + 1]

        if glyph_offset && next_glyph_offset
          bytes = next_glyph_offset - glyph_offset
          if bytes.positive?
            parse_from(offset + strike[:offset] + glyph_offset) {
              x, y, type = read(8, 's2A4')
              data = StringIO.new(io.read(bytes - 8))
              BitmapData.new(x, y, type, data, strike[:ppem], strike[:resolution])
            }
          end
        end
      end

      # Get all bitmaps for glyph.
      #
      # @param glyph_id [Integer]
      # @return [Array<BitmapData>]
      def all_bitmap_data_for(glyph_id)
        strikes.each_index.filter_map { |strike_index|
          bitmap_data_for(glyph_id, strike_index)
        }
      end

      private

      def parse!
        @version, @flags, @num_strikes = read(8, 'n2N')
        strike_offsets = Array.new(num_strikes) { read(4, 'N').first }

        @strikes =
          strike_offsets.map { |strike_offset|
            parse_from(offset + strike_offset) {
              ppem, resolution = read(4, 'n2')
              data_offsets =
                Array.new(file.maximum_profile.num_glyphs + 1) {
                  read(4, 'N').first
                }
              {
                ppem: ppem,
                resolution: resolution,
                offset: strike_offset,
                glyph_data_offset: data_offsets,
              }
            }
          }
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module TTFunk
  # Helper methods to read form file content.
  # @api rpivate
  module Reader
    private

    def io
      @file.contents
    end

    def read(bytes, format)
      io.read(bytes).unpack(format)
    end

    def read_signed(count)
      read(count * 2, 'n*').map { |i| to_signed(i) }
    end

    def to_signed(number)
      number >= 0x8000 ? -((number ^ 0xFFFF) + 1) : number
    end

    def parse_from(position)
      saved = io.pos
      io.pos = position
      result = yield(position)
      io.pos = saved
      result
    end

    # For debugging purposes
    def hexdump(string)
      bytes = string.unpack('C*')
      bytes.each_with_index do |c, i|
        printf('%02X', c)
        if ((i + 1) % 16).zero?
          puts
        elsif ((i + 1) % 8).zero?
          print('  ')
        else
          print(' ')
        end
      end
      puts if (bytes.length % 16) != 0
    end
  end
end


module TTFunk
  # SFNT table
  class Table
    include Reader

    # File this table is in.
    # @return [TTFunk::File]
    attr_reader :file

    # This table's offset from the file beginning.
    # @return [Integer]
    attr_reader :offset

    # This table's length in byes.
    # @return [Integer, nil]
    attr_reader :length

    # @param file [TTFunk::File]
    def initialize(file)
      @file = file
      @offset = nil
      @length = nil

      info = file.directory_info(tag)

      if info
        @offset = info[:offset]
        @length = info[:length]

        parse_from(@offset) { parse! }
      end
    end

    # Does this table exist in the file?
    #
    # @return [Boolean]
    def exists?
      !@offset.nil?
    end

    # Raw bytes of this table in the file.
    #
    # @return [String, nil]
    def raw
      if exists?
        parse_from(offset) { io.read(length) }
      end
    end

    # Table tag.
    #
    # @return [String]
    def tag
      self.class.name.split('::').last.downcase
    end

    private

    def parse!
      # do nothing, by default
    end
  end
end


module TTFunk
  class Table
    # Vertical Origin (`VORG`) table.
    class Vorg < Table
      # Table tag.
      TAG = 'VORG'

      # Table major version.
      # @return [Integer]
      attr_reader :major_version

      # Table minor version.
      # @return [Integer]
      attr_reader :minor_version

      # The default y coordinate of a glyph’s vertical origin.
      # @return [Integer]
      attr_reader :default_vert_origin_y

      # Number of vertical origin metrics.
      # @return [Integer]
      attr_reader :count

      # Encode table.
      #
      # @return [String]
      def self.encode(vorg)
        return unless vorg

        ''.b.tap do |table|
          table << [
            vorg.major_version, vorg.minor_version,
            vorg.default_vert_origin_y, vorg.count,
          ].pack('n*')

          vorg.origins.each_pair do |glyph_id, vert_origin_y|
            table << [glyph_id, vert_origin_y].pack('n*')
          end
        end
      end

      # Get vertical origina for glyph by ID.
      #
      # @param glyph_id [Integer]
      # @return [Integer]
      def for(glyph_id)
        @origins.fetch(glyph_id, default_vert_origin_y)
      end

      # Table tag.
      #
      # @return [String]
      def tag
        TAG
      end

      # Origins map.
      #
      # @return [Hash{Integer => Integer}]
      def origins
        @origins ||= {}
      end

      private

      def parse!
        @major_version, @minor_version = read(4, 'n*')
        @default_vert_origin_y = read_signed(1).first
        @count = read(2, 'n').first

        count.times do
          glyph_id = read(2, 'n').first
          origins[glyph_id] = read_signed(1).first
        end
      end
    end
  end
end


# frozen_string_literal: true

# Top level Module
module PDF
  # PDF::Core is concerned with low-level PDF functions such as serialization,
  # content streams and such.
  #
  # It's extracted from Prawn but at the moment is not entirely independent.
  module Core
    # PDF::Core-specific errors
    module Errors
      # This error indicates failure of {PDF::Core.pdf_object}
      class FailedObjectConversion < StandardError
      end

      # This error occurs when a graphic state is being restored but the graphic
      # state stack is empty.
      class EmptyGraphicStateStack < StandardError
      end

      # This error is raised when page layout is set to anything other than
      # `:portrait` or `:landscape`
      class InvalidPageLayout < StandardError
      end
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core

    class << self
    # Serializes floating number into a string
    #
    # @param num [Numeric]
    # @return [String]
    def real(num)
      result = format('%.5f', num)
      puts "what then?"
      result.sub!(/((?<!\.)0)+\z/, '')
      result
    end

    # Serializes a n array of numbers. This is specifically for use in PDF
    # content streams.
    #
    # @param array [Array<Numeric>]
    # @return [String]
    def real_params(array)
      array.map { |e| real(e) }.join(' ')
    end

    # Converts string to UTF-16BE encoding as expected by PDF.
    #
    # @param str [String]
    # @return [String]
    # @api private
    def utf8_to_utf16(str)
      puts "sea"
      (+"\xFE\xFF").force_encoding("UTF-8") <<
        str.force_encoding("UTF-8")
    end

    # Encodes any string into a hex representation. The result is a string
    # with only 0-9 and a-f characters. That result is valid ASCII so tag
    # it as such to account for behaviour of different ruby VMs.
    #
    # @param str [String]
    # @return [String]
    def string_to_hex(str)
      str.unpack1('H*').force_encoding(::Encoding::BINARY)
    end

    # Characters to escape in name objects
    # @api private
    ESCAPED_NAME_CHARACTERS = (1..32).to_a + [35, 40, 41, 47, 60, 62] + (127..255).to_a

    # How to escape special characters in literal strings
    # @api private
    STRING_ESCAPE_MAP = { '(' => '\(', ')' => '\)', '\\' => '\\\\', "\r" => '\r' }.freeze

    # Serializes Ruby objects to their PDF equivalents.  Most primitive objects
    # will work as expected, but please note that Name objects are represented
    # by Ruby Symbol objects and Dictionary objects are represented by Ruby
    # hashes (keyed by symbols)
    #
    # Examples:
    #
    #     pdf_object(true)      #=> "true"
    #     pdf_object(false)     #=> "false"
    #     pdf_object(1.2124)    #=> "1.2124"
    #     pdf_object('foo bar') #=> "(foo bar)"
    #     pdf_object(:Symbol)   #=> "/Symbol"
    #     pdf_object(['foo',:bar, [1,2]]) #=> "[foo /bar [1 2]]"
    #
    # @param obj [nil, Boolean, Numeric, Array, Hash, Time, Symbol, String,
    #   PDF::Core::ByteString, PDF::Core::LiteralString,
    #   PDF::Core::NameTree::Node, PDF::Core::NameTree::Value,
    #   PDF::Core::OutlineRoot, PDF::Core::OutlineItem, PDF::Core::Reference]
    #   Object to serialise
    # @param in_content_stream [Boolean] Specifies whether to use content stream
    #   format or object format
    # @return [String]
    # @raise [PDF::Core::Errors::FailedObjectConversion]
    def pdf_object(obj, in_content_stream = false)
      case obj
      when NilClass then 'null'
      when TrueClass then 'true'
      when FalseClass then 'false'
      when Numeric
        num_string = obj.is_a?(Integer) ? String(obj) : real(obj)

        # Truncate trailing fraction zeroes
        num_string.sub!(/(\d*)((\.0*$)|(\.0*[1-9]*)0*$)/, '\1\4')

        num_string
      when Array
        "[#{obj.map { |e| pdf_object(e, in_content_stream) }.join(' ')}]"
      when PDF::Core::LiteralString
        obj = obj.gsub(/[\\\r()]/, STRING_ESCAPE_MAP)
        "(#{obj})"
      when Time
        obj = "#{obj.strftime('D:%Y%m%d%H%M%S%z').chop.chop}'00'"
        obj = obj.gsub(/[\\\r()]/, STRING_ESCAPE_MAP)
        "(#{obj})"
      when PDF::Core::ByteString
        "<#{obj.unpack1('H*')}>"
      when String
        obj = utf8_to_utf16(obj) unless in_content_stream
        "<#{string_to_hex(obj)}>"
      when Symbol
        (@symbol_str_cache ||= {})[obj] ||= (+'/') << obj.to_s.unpack('C*').map { |n|
          if ESCAPED_NAME_CHARACTERS.include?(n)
            "##{n.to_s(16).upcase}"
          else
            n.chr
          end
        }.join
      when ::Hash
        output = +'<< '
        obj
          .sort_by { |k, _v| k.to_s }
          .each do |(k, v)|
          unless k.is_a?(String) || k.is_a?(Symbol)
            raise PDF::Core::Errors::FailedObjectConversion,
              'A PDF Dictionary must be keyed by names'
          end
          output << pdf_object(k.to_sym, in_content_stream) << ' ' <<
            pdf_object(v, in_content_stream) << "\n"
        end
        output << '>>'
      when PDF::Core::Reference
        obj.to_s
      when PDF::Core::NameTree::Node, PDF::Core::OutlineRoot, PDF::Core::OutlineItem
        pdf_object(obj.to_hash)
      when PDF::Core::NameTree::Value
        "#{pdf_object(obj.name)} #{pdf_object(obj.value)}"
      else
        raise PDF::Core::Errors::FailedObjectConversion,
          "This object cannot be serialized to PDF (#{obj.inspect})"
      end
    end
  end
end
end

# frozen_string_literal: true

# annotations.rb : Implements low-level annotation support for PDF
#
# Copyright November 2008, Jamis Buck. All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.
#
module PDF
  module Core
    # Provides very low-level support for annotations.
    #
    # @api private
    module Annotations
      # Adds a new annotation (section *8.4 Annotations* in PDF 1.7 spec) to the
      # current page.
      #
      # @param options [Hash] Annotation options. This is basically an `Annot`
      #   dict as described in the PDF spec.
      # @option options [Symbol<:Text, :Link, :FreeText, :Line, :Square,
      #   :Circle, :Polygon, :PolyLine, :Highlight, :Underline, :Squiggly,
      #   :StrikeOut, :Stamp, :Caret, :Ink, :Popup, :FileAttachment, :Sound,
      #   :Movie, :Widget, :Screen, :PrinterMark, :TrapNet, :Watermark, :3D>]
      #   :Subtype The type of annotation
      # @option options [Array<Numeric, 4>] :Rect The annotation rectangle
      # @option options [String] :Contents Text to be displayed for the
      #   annotation or, if this type of annotation does not display text, an
      #   alternate description of the annotation's contents in human-readable
      #   form.
      # @option options [PDF::Core::Reference] :P An indirect reference to the
      #   page object with which this annotation is associated.
      # @option options [String] :NM The annotation name, a text string uniquely
      #   identifying it among all the annotations on its page.
      # @option options [Date, Time, String] :M The date and time when the
      #   annotation was most recently modified
      # @option options [Integer] :F A set of flags specifying various
      #   characteristics of the annotation
      # @option options [Hash] :AP An appearance dictionary specifying how the
      #   annotation is presented visually on the page
      # @option options [Symbol] :AS The annotation's appearance state
      # @option options [Array<(Numeric, Array<Numeric>)>] :Border the
      #   characteristics of the annotation's border
      # @option options [Array<Float>] :C Color
      # @option options [Integer] :StructParent The integer key of the
      #   annotation's entry in the structural parent tree
      # @option options [Hash] :OC An optional content group or optional content
      #   membership dictionary
      #
      # @return [options]
      def annotate(options)
        state.page.dictionary.data[:Annots] ||= []
        options = sanitize_annotation_hash(options)
        state.page.dictionary.data[:Annots] << ref!(options)
        options
      end

      # A convenience method for creating `Text` annotations.
      #
      # @param rect [Array<Numeric>] An array of four numbers,
      #   describing the bounds of the annotation.
      # @param contents [String] Contents of the annotation
      #
      # @return [Hash] Annotation dictionary
      def text_annotation(rect, contents, options = {})
        options = options.merge(Subtype: :Text, Rect: rect, Contents: contents)
        annotate(options)
      end

      # A convenience method for creating `Link` annotations.
      #
      # @param rect [Array<Numeric>] An array of four numbers,
      #   describing the bounds of the annotation.
      # @param options [Hash] Should include either `:Dest` (describing the target
      #   destination, usually as a string that has been recorded in the
      #   document's `Dests` tree), or `:A` (describing an action to perform on
      #   clicking the link), or `:PA` (for describing a URL to link to).
      #
      # @return [Hash] Annotation dictionary
      def link_annotation(rect, options = {})
        options = options.merge(Subtype: :Link, Rect: rect)
        annotate(options)
      end

      private

      def sanitize_annotation_hash(options)
        options = options.merge(Type: :Annot)

        if options[:Dest].is_a?(String)
          options[:Dest] = PDF::Core::LiteralString.new(options[:Dest])
        end

        options
      end
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # This is used to differentiate strings that must be encoded as
    # a byte string, such as binary data from encrypted strings.
    #
    # @api private
    class ByteString < String
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # Implements destination support for PDF
    #
    # @api private
    module Destinations
      # The maximum number of children to fit into a single node in the Dests
      # tree.
      #
      # @private
      NAME_TREE_CHILDREN_LIMIT = 20

      # The `:Dests` name tree in the Name dictionary. This name tree is used to
      # store named destinations (PDF 1.7 spec 8.2.1). (For more on name trees,
      # see section 3.8.5 in the PDF 1.7 spec.)
      #
      # @return [PDF::Core::Reference<PDF::Core::NameTree::Node>]
      # @see Prawn::Document::Internal#names
      def dests
        names.data[:Dests] ||= ref!(
          PDF::Core::NameTree::Node.new(self, NAME_TREE_CHILDREN_LIMIT),
        )
      end

      # Adds a new destination to the Dests name tree.
      #
      # @param name [Symbol] Destination name
      # @param reference [PDF::Core::Reference, Array, Hash] Destination
      #   definition, will be converted into a {PDF::Core::Reference} if it is
      #   not already one.
      # @return [void]
      # @see #dests
      def add_dest(name, reference)
        reference = ref!(reference) unless reference.is_a?(PDF::Core::Reference)
        dests.data.add(name, reference)
      end

      # Builds a Dest specification for a specific location (and optional zoom
      # level).
      #
      # @param left [Numeric]
      # @param top [Numeric]
      # @param zoom [Numeric]
      # @param dest_page [PDF::Core::Page]
      # @return [Array(PDF::Core::Reference, :XYZ, Numeric, Numeric, [Numeric, null])] a Dest
      #   specification for a specific location
      def dest_xyz(left, top, zoom = nil, dest_page = page)
        [dest_page.dictionary, :XYZ, left, top, zoom]
      end

      # builds a Dest specification that will fit the given page into the
      # viewport.
      #
      # @param dest_page [PDF::Core::Page]
      # @return [Array(PDF::Core::Reference, :Fit)] a Dest specification for a page fitting
      #   viewport
      def dest_fit(dest_page = page)
        [dest_page.dictionary, :Fit]
      end

      # Builds a Dest specification that will fit the given page horizontally
      # into the viewport, aligned vertically at the given top coordinate.
      #
      # @param top [Numeric]
      # @param dest_page [PDF::Core::Page]
      # @return [Array(PDF::Core::Reference, :FitH, Numeric)] a Dest specification for a page
      #   content fitting horizontally at a given top coordinate
      def dest_fit_horizontally(top, dest_page = page)
        [dest_page.dictionary, :FitH, top]
      end

      # Build a Dest specification that will fit the given page vertically
      # into the viewport, aligned horizontally at the given left coordinate.
      #
      # @param left [Numeric]
      # @param dest_page [PDF::Core::Page]
      # @return [Array(Hash, :FitV, Numeric)] a Dest specification for a page
      #   content fitting vertically at a given left coordinate
      def dest_fit_vertically(left, dest_page = page)
        [dest_page.dictionary, :FitV, left]
      end

      # Builds a Dest specification that will fit the given rectangle into the
      # viewport, for the given page.
      #
      # @param left [Numeric]
      # @param bottom [Numeric]
      # @param right [Numeric]
      # @param top [Numeric]
      # @param dest_page [PDF::Core::Page]
      # @return [Array(Hash, :FitR, Numeric, Numeric, Numeric, Numeric)]
      #   a Dest specification for a page fitting the given rectangle in the
      #   viewport
      def dest_fit_rect(left, bottom, right, top, dest_page = page)
        [dest_page.dictionary, :FitR, left, bottom, right, top]
      end

      # Builds a Dest specification that will fit the given page's bounding box
      # into the viewport.
      #
      # @param dest_page [PDF::Core::Page]
      # @return [Array(PDF::Core::Reference, :FitB)] a Dest specification for a page fitting
      #   bounding box into viewport
      def dest_fit_bounds(dest_page = page)
        [dest_page.dictionary, :FitB]
      end

      # Same as {#dest_fit_horizontally}, but works on the page's bounding box
      # instead of the entire page.
      #
      # @param top [Numeric]
      # @param dest_page [PDF::Core::Page]
      # @return [Array(PDF::Core::Reference, :FitBH, Numeric)] a Dest specification for a page
      #   bounding box fitting horizontally at a given top coordinate
      def dest_fit_bounds_horizontally(top, dest_page = page)
        [dest_page.dictionary, :FitBH, top]
      end

      # Same as {#dest_fit_vertically}, but works on the page's bounding box
      # instead of the entire page.
      #
      # @param left [Numeric]
      # @param dest_page [PDF::Core::Page]
      # @return [Array(PDF::Core::Reference, :FitBV, Numeric)] a Dest specification for a page
      #   bounding box fitting vertically at a given top coordinate
      def dest_fit_bounds_vertically(left, dest_page = page)
        [dest_page.dictionary, :FitBV, left]
      end
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # Stream filters
    module Filters
      # zlib/deflate compression
      module FlateDecode
        # Encode stream data
        #
        # @param stream [String] stream data
        # @param _params [nil] unused, here for API compatibility
        # @return [String]
        def self.encode(stream, _params = nil)
          puts "OKAY"
          ZLib.compress(stream)
        end

        # Decode stream data
        #
        # @param stream [String] stream data
        # @param _params [nil] unused, here for API compatibility
        # @return [String]
        def self.decode(stream, _params = nil)
          puts "WHAT"
          ZLib.decompress(stream)
        end
      end

      # Data encoding using DCT (discrete cosine transform) technique based on
      # the JPEG standard.
      #
      # Pass through stub.
      module DCTDecode
        # Encode stream data
        #
        # @param stream [String] stream data
        # @param _params [nil] unused, here for API compatibility
        # @return [String]
        def self.encode(stream, _params = nil)
          stream
        end

        # Decode stream data
        #
        # @param stream [String] stream data
        # @param _params [nil] unused, here for API compatibility
        # @return [String]
        def self.decode(stream, _params = nil)
          stream
        end
      end
    end
  end
end

# frozen_string_literal: true

# prawn/core/stream.rb : Implements Stream objects
#
# Copyright February 2013, Alexander Mankuta.  All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.

module PDF
  module Core
    # PDF Stream object
    class Stream
      # Stream filters
      # @return [PDF::Core::FilterList]
      attr_reader :filters

      # @param io [String] must be mutable
      def initialize(io = nil)
        @filtered_stream = ''
        @stream = io
        @filters = FilterList.new
      end

      # Append data to stream.
      #
      # @param io [String]
      # @return [self]
      def <<(io)
        (@stream ||= +'') << io
        @filtered_stream = nil
        self
      end

      # Set up stream to be compressed when serialized.
      #
      # @return [void]
      def compress!
        unless @filters.names.include?(:FlateDecode)
          @filtered_stream = nil
          @filters << :FlateDecode
        end
      end

      # Is this stream compressed?
      #
      # @return [Boolean]
      def compressed?
        @filters.names.include?(:FlateDecode)
      end

      # Is there any data in this stream?
      #
      # @return [Boolean]
      def empty?
        @stream.nil?
      end

      # Stream data with filters applied.
      #
      # @return [Stream]
      def filtered_stream
        if @stream
          if @filtered_stream.nil?
            @filtered_stream = @stream.dup

            @filters.each do |(filter_name, params)|
              filter = PDF::Core::Filters.const_get(filter_name)
              if filter
                @filtered_stream = filter.encode(@filtered_stream, params)
              end
            end
          end

          @filtered_stream
        end
      end

      # Size of data in the stream
      #
      # @return [Integer]
      def length
        @stream.length
      end

      # Serialized stream data
      #
      # @return [String]
      def object
        if filtered_stream
          "stream\n#{filtered_stream}\nendstream\n"
        else
          ''
        end
      end

      # Stream dictionary
      #
      # @return [Hash]
      def data
        if @stream
          filter_names = @filters.names
          filter_params = @filters.decode_params

          d = {
            Length: filtered_stream.length,
          }
          if filter_names.any?
            d[:Filter] = filter_names
          end
          if filter_params.any? { |f| !f.nil? }
            d[:DecodeParms] = filter_params
          end

          d
        else
          {}
        end
      end

      # String representation of the stream for debugging purposes.
      #
      # @return [String]
      def inspect
        format(
          '#<%<class>s:0x%<object_id>014x @stream=%<stream>s, @filters=%<filters>s>',
          class: self.class.name,
          object_id: object_id,
          stream: @stream.inspect,
          filters: @filters.inspect,
        )
      end
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # PDF indirect objects
    #
    # @api private
    class Reference
      # Object identifier
      # @return [Integer]
      attr_accessor :identifier

      # Object generation
      # @return [Integer]
      attr_accessor :gen

      # Object data
      # @return [any]
      attr_accessor :data

      # Offset of the serialized object in the document
      # @return [Integer]
      attr_accessor :offset

      # Object stream
      # @return [Stream]
      attr_accessor :stream

      # In PDF only dict object can have a stream attached. This exception
      # indicates someone tried to add a stream to another kind of object.
      class CannotAttachStream < StandardError
        # @param message [String] Error message
        def initialize(message = 'Cannot attach stream to a non-dictionary object')
          super
        end
      end

      # @param id [Integer] Object identifier
      # @param data [any] Object data
      def initialize(id, data)
        @identifier = id
        @gen = 0
        @data = data
        @stream = Stream.new
      end

      # Serialized PDF object
      #
      # @return [String]
      def object
        output = +"#{@identifier} #{gen} obj\n"
        if @stream.empty?
          output << PDF::Core.pdf_object(data) << "\n"
        else
          output << PDF::Core.pdf_object(data.merge(@stream.data)) <<
            "\n" << @stream.object
        end

        output << "endobj\n"
      end

      # Appends data to object stream
      #
      # @param io [String] data
      # @return [io]
      # @raise [CannotAttachStream] if object is not a dict
      def <<(io)
        unless @data.is_a?(::Hash)
          raise CannotAttachStream
        end

        (@stream ||= Stream.new) << io
      end

      # Object reference in PDF format
      #
      # @return [String]
      def to_s
        "#{@identifier} #{gen} R"
      end

      # Creates a deep copy of this ref.
      #
      # @param share [Array<Symbol>] a list of dictionary entries to share
      #   between the old ref and the new
      # @return [Reference]
      def deep_copy(share = [])
        r = dup

        case r.data
        when ::Hash
          # Copy each entry not in +share+.
          (r.data.keys - share).each do |k|
            r.data[k] = Utils.deep_clone(r.data[k])
          end
        when PDF::Core::NameTree::Node
          r.data = r.data.deep_copy
        else
          r.data = Utils.deep_clone(r.data)
        end

        r.stream = Utils.deep_clone(r.stream)
        r
      end

      # Replaces the data and stream with that of other_ref.
      #
      # @param other_ref [Reference]
      # @return [void]
      def replace(other_ref)
        @data = other_ref.data
        @stream = other_ref.stream
      end
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # This is used to differentiate strings that must be encoded as a *literal*
    # string, versus those that can be encoded in the PDF hexadecimal format.
    #
    # Some features of the PDF format appear to require that literal strings be
    # used. One such feature is the `Dest` key of a link annotation; if a hex
    # encoded string is used there, the links do not work (as tested in Mac OS
    # X Preview, and Adobe Acrobat Reader).
    #
    # @api private
    class LiteralString < String
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # A representation of a list of filters applied to a stream.
    class FilterList
      # An exception one can expect when adding something to filter list that
      # can not be interpreted as a filter.
      class NotFilter < StandardError
        # Generic default error message
        DEFAULT_MESSAGE = 'Can not interpret input as a filter'

        # Error message template with more details
        MESSAGE_WITH_FILTER = 'Can not interpret input as a filter: %<filter>s'

        def initialize(message = DEFAULT_MESSAGE, filter: nil)
          if filter
            super(format(MESSAGE_WITH_FILTER, filter: filter))
          else
            super(message)
          end
        end
      end

      def initialize
        @list = []
      end

      # Appends a filter to the list
      #
      # @param filter [Symbol, Hash] a filter to append
      # @return [self]
      # @raise [NotFilter]
      def <<(filter)
        case filter
        when Symbol
          @list << [filter, nil]
        when ::Hash
          filter.each do |name, params|
            @list << [name, params]
          end
        else
          raise NotFilter.new(filter: filter)
        end

        self
      end

      # A normalized representation of the filter list
      #
      # @return [Array<Array<(Symbol, [Hash, nil])>>]
      def normalized
        @list
      end
      alias to_a normalized

      # Names of filters in the list
      #
      # @return [Array<Symbol>]
      def names
        @list.map do |(name, _)|
          name
        end
      end

      # Parameters of filters
      #
      # @return [Array<[Hash, nil]>]
      def decode_params
        @list.map do |(_, params)|
          params
        end
      end

      # @return [String]
      def inspect
        @list.inspect
      end

      # Iterates over filters
      #
      # @yield [(name, decode_params)] an array of filter name and decode
      #   parameters
      # @yieldparam name [Symbol] filter name
      # @yieldparam decode_params [Hash, nil] decode params
      # @return [Array<Array<(Symbol, [Hash, nil])>>] normalized filter list
      def each(&block)
        @list.each(&block)
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module PDF
  module Core
    # Graphics state saving and restoring
    class GraphicStateStack
      # Graphic state stack
      attr_accessor :stack

      # @param previous_state [GraphicState, nil]
      def initialize(previous_state = nil)
        self.stack = [GraphicState.new(previous_state)]
      end

      # Pushes graphic state onto stack
      #
      # @param graphic_state [GraphicState, nil]
      # @return [void]
      def save_graphic_state(graphic_state = nil)
        stack.push(GraphicState.new(graphic_state || current_state))
      end

      # Restores previous graphic state
      #
      # @return [void]
      def restore_graphic_state
        if stack.empty?
          raise PDF::Core::Errors::EmptyGraphicStateStack,
            "\n You have reached the end of the graphic state stack"
        end
        stack.pop
      end

      # Current graphic state
      #
      # @return [GraphicState]
      def current_state
        stack.last
      end

      # Tells whether there are any saved graphic states
      #
      # @return [Boolean]
      # @see #empty?
      def present?
        !stack.empty?
      end

      # Tells whether there are no saved graphic states
      #
      # @return [Boolean]
      # @see #present?
      def empty?
        stack.empty?
      end
    end

    # Graphics state.
    # It's a *partial* representation of PDF graphics state. Only the parts
    # implemented in Prawn are present here.
    #
    # NOTE: This class may be a good candidate for a copy-on-write hash.
    class GraphicState
      # Color space
      # @return [Hash]
      attr_accessor :color_space

      # Dash
      # @return [Hash<[:dash, :space, :phase], [nil, Numeric]>]
      attr_accessor :dash

      # Line cap
      # @return [Symbol]
      attr_accessor :cap_style

      # Line Join
      # @return [Symbol]
      attr_accessor :join_style

      # Line width
      # @return [Numeric]
      attr_accessor :line_width

      # Fill color
      # @return [String]
      attr_accessor :fill_color

      # Stroke color
      attr_accessor :stroke_color

      # @param previous_state [GraphicState, nil]
      def initialize(previous_state = nil)
        if previous_state
          initialize_copy(previous_state)
        else
          @color_space = {}
          @fill_color = '000000'
          @stroke_color = '000000'
          @dash = { dash: nil, space: nil, phase: 0 }
          @cap_style = :butt
          @join_style = :miter
          @line_width = 1
        end
      end

      # PDF representation of dash settings
      #
      # @return [String]
      def dash_setting
        return '[] 0 d' unless @dash[:dash]

        array =
          if @dash[:dash].is_a?(Array)
            @dash[:dash]
          else
            [@dash[:dash], @dash[:space]]
          end

        "[#{PDF::Core.real_params(array)}] #{PDF::Core.real(@dash[:phase])} d"
      end

      private

      def initialize_copy(other)
        # mutable state
        @color_space = other.color_space.dup
        @fill_color = other.fill_color.dup
        @stroke_color = other.stroke_color.dup
        @dash = other.dash.dup

        # immutable state that doesn't need to be duped
        @cap_style = other.cap_style
        @join_style = other.join_style
        @line_width = other.line_width
      end
    end
  end
end


module PDF
  module Core
    # Low-level representation of a PDF page
    #
    # @api private
    class Page
      # Page art box indents relative to page edges.
      #
      # @return [Hash<[:left, :right, :top, :bottom], Numeric>
      attr_accessor :art_indents

      # Page bleed box indents.
      #
      # @return [Hash<[:left, :right, :top, :bottom], Numeric>
      attr_accessor :bleeds

      # Page crop box indents.
      #
      # @return [Hash<[:left, :right, :top, :bottom], Numeric>
      attr_accessor :crops

      # Page trim box indents.
      #
      # @return [Hash<[:left, :right, :top, :bottom], Numeric>
      attr_accessor :trims

      # Page margins.
      #
      # @return [Hash<[:left, :right, :top, :bottom], Numeric>
      attr_accessor :margins

      # Owning document.
      #
      # @return [Prawn::Document]
      attr_accessor :document

      # Graphic state stack.
      #
      # @return [GraphicStateStack]
      attr_accessor :stack

      # Page content stream reference.
      #
      # @return [PDF::Core::Reference<Hash>]
      attr_writer :content

      # Page dictionary reference.
      #
      # @return [PDF::Core::Reference<Hash>]
      attr_writer :dictionary

      # A convenience constant of no indents.
      ZERO_INDENTS = {
        left: 0,
        bottom: 0,
        right: 0,
        top: 0,
      }.freeze

      # @param document [Prawn::Document]
      # @param options [Hash]
      # @option options :margins [Hash{:left, :right, :top, :bottom => Number}, nil]
      #   ({ left: 0, right: 0, top: 0, bottom: 0 }) Page margins
      # @option options :crop [Hash{:left, :right, :top, :bottom => Number}, nil] (ZERO_INDENTS)
      #   Page crop box
      # @option options :bleed [Hash{:left, :right, :top, :bottom => Number},  nil] (ZERO_INDENTS)
      #   Page bleed box
      # @option options :trims [Hash{:left, :right, :top, :bottom => Number}, nil] (ZERO_INDENTS)
      #   Page trim box
      # @option options :art_indents [Hash{:left, :right, :top, :bottom => Number}, Numeric>, nil] (ZERO_INDENTS)
      #   Page art box indents.
      # @option options :graphic_state [PDF::Core::GraphicState, nil] (nil)
      #   Initial graphic state
      # @option options :size [String, Array<Numeric>, nil] ('LETTER')
      #   Page size. A string identifies a named page size defined in
      #   {PageGeometry}. An array must be a two element array specifying width
      #   and height in points.
      # @option options :layout [:portrait, :landscape, nil] (:portrait)
      #   Page orientation.
      def initialize(document, options = {})
        @document = document
        @margins = options[:margins] || {
          left: 36,
          right: 36,
          top: 36,
          bottom: 36,
        }
        @crops = options[:crops] || ZERO_INDENTS
        @bleeds = options[:bleeds] || ZERO_INDENTS
        @trims = options[:trims] || ZERO_INDENTS
        @art_indents = options[:art_indents] || ZERO_INDENTS
        @stack = GraphicStateStack.new(options[:graphic_state])
        @size = options[:size] || 'LETTER'
        @layout = options[:layout] || :portrait

        @stamp_stream = nil
        @stamp_dictionary = nil

        @content = document.ref({})
        content << 'q' << "\n"
        @dictionary = document.ref(
          Type: :Page,
          Parent: document.state.store.pages,
          MediaBox: dimensions,
          CropBox: crop_box,
          BleedBox: bleed_box,
          TrimBox: trim_box,
          ArtBox: art_box,
          Contents: content,
        )

        resources[:ProcSet] = %i[PDF Text ImageB ImageC ImageI]
      end

      # Current graphic state.
      #
      # @return [PDF::Core::GraphicState]
      def graphic_state
        stack.current_state
      end

      # Page layout.
      #
      # @return [:portrait] if page is talled than wider
      # @return [:landscape] otherwise
      def layout
        return @layout if instance_variable_defined?("@layout") && @layout

        mb = dictionary.data[:MediaBox]
        if mb[3] > mb[2]
          :portrait
        else
          :landscape
        end
      end

      # Page size.
      #
      # @return [Array<Numeric>] a two-element array containing width and height
      #   of the page.
      def size
        (instance_variable_defined?("@size") && @size) || dimensions[2, 2]
      end

      # Are we drawing to a stamp right now?
      #
      # @return [Boolean]
      def in_stamp_stream?
        !@stamp_stream.nil?
      end

      # Draw to stamp.
      #
      # @param dictionary [PDF::Core::Reference<Hash>] stamp dictionary
      # @yield outputs to the stamp
      # @return [void]
      def stamp_stream(dictionary)
        @stamp_dictionary = dictionary
        @stamp_stream = @stamp_dictionary.stream
        graphic_stack_size = stack.stack.size

        document.save_graphics_state
        document.__send__(:freeze_stamp_graphics)
        yield if block_given?

        until graphic_stack_size == stack.stack.size
          document.restore_graphics_state
        end

        @stamp_stream = nil
        @stamp_dictionary = nil
      end

      # Current content stream. Can be either the page content stream or a stamp
      # content stream.
      #
      # @return [PDF::Core::Reference<Hash>]
      def content
        @stamp_stream || document.state.store[@content]
      end

      # Current content dictionary. Can be either the page dictionary or a stamp
      # dictionary.
      #
      # @return [PDF::Core::Reference<Hash>]
      def dictionary
        (instance_variable_defined?("@stamp_dictionary") && @stamp_dictionary) ||
          document.state.store[@dictionary]
      end

      # Page resources dictionary.
      #
      # @return [Hash]
      def resources
        if dictionary.data[:Resources]
          document.deref(dictionary.data[:Resources])
        else
          dictionary.data[:Resources] = {}
        end
      end

      # Fonts dictionary.
      #
      # @return [Hash]
      def fonts
        if resources[:Font]
          document.deref(resources[:Font])
        else
          resources[:Font] = {}
        end
      end

      # External objects dictionary.
      #
      # @return [Hash]
      def xobjects
        if resources[:XObject]
          document.deref(resources[:XObject])
        else
          resources[:XObject] = {}
        end
      end

      # Graphic state parameter dictionary.
      #
      # @return [Hash]
      def ext_gstates
        if resources[:ExtGState]
          document.deref(resources[:ExtGState])
        else
          resources[:ExtGState] = {}
        end
      end

      # Finalize page.
      #
      # @return [void]
      def finalize
        if dictionary.data[:Contents].is_a?(Array)
          dictionary.data[:Contents].each do |stream|
            stream.stream.compress! if document.compression_enabled?
          end
        elsif document.compression_enabled?
          content.stream.compress!
        end
      end

      # Page dimensions.
      #
      # @return [Array<Numeric>]
      def dimensions
        coords = PDF::Core::PageGeometry::SIZES[size] || size
        coords =
          case layout
          when :portrait
            coords
          when :landscape
            coords.reverse
          else
            raise PDF::Core::Errors::InvalidPageLayout,
              'Layout must be either :portrait or :landscape'
          end
        [0, 0].concat(coords)
      end

      # A rectangle, expressed in default user space units, defining the extent
      # of the page's meaningful content (including potential white space) as
      # intended by the page's creator.
      #
      # @return [Array<Numeric>]
      def art_box
        left, bottom, right, top = dimensions
        [
          left + art_indents[:left],
          bottom + art_indents[:bottom],
          right - art_indents[:right],
          top - art_indents[:top],
        ]
      end

      # Page bleed box. A rectangle, expressed in default user space units,
      # defining the region to which the contents of the page should be clipped
      # when output in a production environment.
      #
      # @return [Array<Numeric>]
      def bleed_box
        left, bottom, right, top = dimensions
        [
          left + bleeds[:left],
          bottom + bleeds[:bottom],
          right - bleeds[:right],
          top - bleeds[:top],
        ]
      end

      # A rectangle, expressed in default user space units, defining the visible
      # region of default user space. When the page is displayed or printed, its
      # contents are to be clipped (cropped) to this rectangle and then imposed
      # on the output medium in some implementation-defined manner.
      #
      # @return [Array<Numeric>]
      def crop_box
        left, bottom, right, top = dimensions
        [
          left + crops[:left],
          bottom + crops[:bottom],
          right - crops[:right],
          top - crops[:top],
        ]
      end

      # A rectangle, expressed in default user space units, defining the
      # intended dimensions of the finished page after trimming.
      #
      # @return [Array<Numeric>]
      def trim_box
        left, bottom, right, top = dimensions
        [
          left + trims[:left],
          bottom + trims[:bottom],
          right - trims[:right],
          top - trims[:top],
        ]
      end

      private

      # some entries in the Page dict can be inherited from parent Pages dicts.
      #
      # Starting with the current page dict, this method will walk up the
      # inheritance chain return the first value that is found for key
      #
      #     inherited_dictionary_value(:MediaBox)
      #     => [ 0, 0, 595, 842 ]
      #
      def inherited_dictionary_value(key, local_dict = nil)
        local_dict ||= dictionary.data

        if local_dict.key?(key)
          local_dict[key]
        elsif local_dict.key?(:Parent)
          inherited_dictionary_value(key, local_dict[:Parent].data)
        end
      end
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # PDF object repository
    #
    # @api private
    class ObjectStore
      include Enumerable

      # Minimum PDF version
      # @return [Float]
      attr_reader :min_version

      # @param opts [Hash]
      # @option opts :info [Hash] Document info dict
      # @option opts :print_scaling [:none, nil] (nil) Print scaling viewer
      #   option
      def initialize(opts = {})
        @objects = {}
        @identifiers = []

        @info ||= ref(opts[:info] || {}).identifier
        @root ||= ref(Type: :Catalog).identifier
        if opts[:print_scaling] == :none
          root.data[:ViewerPreferences] = { PrintScaling: :None }
        end
        if pages.nil?
          root.data[:Pages] = ref(Type: :Pages, Count: 0, Kids: [])
        end
      end

      # Wrap an object into a reference.
      #
      # @param data [Hash, Array, Numeric, String, Symbol, Date, Time, nil]
      #   object data
      # @return [Reference]
      def ref(data)
        push(size + 1, data)
      end

      # Document info dict reference
      #
      # @return [Reference]
      def info
        @objects[@info]
      end

      # Document root dict reference
      #
      # @return [Reference]
      def root
        @objects[@root]
      end

      # Document pages reference
      #
      # @return [Reference]
      def pages
        root.data[:Pages]
      end

      # Number of pages in the document
      #
      # @return [Integer]
      def page_count
        pages.data[:Count]
      end

      # Adds the given reference to the store and returns the reference object.
      # If the object provided is not a PDF::Core::Reference, one is created
      # from the arguments provided.
      #
      # @overload push(reference)
      #   @param reference [Reference]
      #   @return [reference]
      # @overload push(id, data)
      #   @param id [Integer] reference identifier
      #   @param data [Hash, Array, Numeric, String, Symbol, Date, Time, nil]
      #     object data
      #   @return [Reference] - the added reference
      def push(*args)
        reference =
          if args.first.is_a?(PDF::Core::Reference)
            args.first
          else
            PDF::Core::Reference.new(*args)
          end

        @objects[reference.identifier] = reference
        @identifiers << reference.identifier
        reference
      end

      alias << push

      # Iterate over document object references.
      #
      # @yieldparam ref [Reference]
      # @return [void]
      def each
        @identifiers.each do |id|
          yield(@objects[id])
        end
      end

      # Get object reference by its identifier.
      #
      # @param id [Integer] object identifier
      # @return [Reference]
      def [](id)
        @objects[id]
      end

      # Number of object references in the document.
      #
      # @return [Integer]
      def size
        @identifiers.size
      end
      alias length size

      # Get page reference identifier by page number.Pages are indexed starting
      # at 1 (**not 0**).
      #
      # @example
      #   !!!ruby
      #   object_id_for_page(1)
      #   #=> 5
      #   object_id_for_page(10)
      #   #=> 87
      #   object_id_for_page(-11)
      #   #=> 17
      #
      # @param page [Integer] page number
      # @return [Integer] page object identifier
      def object_id_for_page(page)
        page -= 1 if page.positive?
        flat_page_ids = get_page_objects(pages).flatten
        flat_page_ids[page]
      end

      private

      # returns an array with the object IDs for all pages
      def get_page_objects(pages)
        pages.data[:Kids].map(&:identifier)
      end
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # Low-level PDF document representation mostly for keeping intermediate
    # state while document is being constructed.
    #
    # @api private
    class DocumentState
      # @param options [Hash<Symbol, any>]
      # @option options :info [Hash] Document's information dictionary
      # @option options :print_scaling [:none, nil] Viewr preference for
      #   printing scaling
      # @option options :trailer [Hash] ({}) File trailer
      # @option options :compress [Boolean] (false) Whether to compress streams
      # @option options :encrypt [Boolean] (false) Whether to encrypt the
      #   document
      # @option options :encryption_key [String] (nil) Encryption key. Must be
      #   provided if `:encrypt` is `true`
      def initialize(options)
        normalize_metadata(options)

        @store =
          if options[:print_scaling]
            PDF::Core::ObjectStore.new(
              info: options[:info],
              print_scaling: options[:print_scaling],
            )
          else
            PDF::Core::ObjectStore.new(info: options[:info])
          end

        @version = 1.3
        @pages = []
        @page = nil
        @trailer = options.fetch(:trailer, {})
        @compress = options.fetch(:compress, false)
        @encrypt = options.fetch(:encrypt, false)
        @encryption_key = options[:encryption_key]
        @skip_encoding = options.fetch(:skip_encoding, false)
        @before_render_callbacks = []
        @on_page_create_callback = nil
      end

      # Object store
      # @return [PDF::Core::ObjectStore]
      attr_accessor :store

      # PDF version used in this document
      # @return [Float]
      attr_accessor :version

      # Document pages
      # @return [Array<PDF::Core::Page>]
      attr_accessor :pages

      # Current page
      # @return [PDF::Core::Page]
      attr_accessor :page

      # Document trailer dict
      # @return [Hash]
      attr_accessor :trailer

      # Whether to compress streams
      # @return [Boolean]
      attr_accessor :compress

      # Whether to encrypt document
      # @return [Boolean]
      attr_accessor :encrypt

      # Encryption key
      # @return [String, nil]
      attr_accessor :encryption_key

      # @deprecated Unused
      attr_accessor :skip_encoding

      # Before render callbacks
      # @return [Array<Proc>]
      attr_accessor :before_render_callbacks

      # A block to call when a new page is created
      # @return [Proc, nil]
      attr_accessor :on_page_create_callback

      # Loads pages from object store. Only does it when there are no pages
      # loaded and there are some pages in the store.
      #
      # @return [0] if no pages were loaded
      # @return [Array<PDF::Core::Page>] if pages were laded
      def populate_pages_from_store(document)
        return 0 if @store.page_count <= 0 || !@pages.empty?

        count = (1..@store.page_count)
        @pages =
          count.map { |index|
            orig_dict_id = @store.object_id_for_page(index)
            PDF::Core::Page.new(document, object_id: orig_dict_id)
          }
      end

      # Adds Prawn metadata to document info
      #
      # @param options [Hash]
      # @return [Hash] Document `info` hash
      def normalize_metadata(options)
        options[:info] ||= {}
        options[:info][:Creator] ||= 'Prawn'
        options[:info][:Producer] ||= 'Prawn'

        options[:info]
      end

      # Insert a page at the specified position.
      #
      # @param page [PDF::Core::Page]
      # @param page_number [Integer]
      # @return [void]
      def insert_page(page, page_number)
        pages.insert(page_number, page)
        store.pages.data[:Kids].insert(page_number, page.dictionary)
        store.pages.data[:Count] += 1
      end

      # Execute page creation callback if one is defined
      #
      # @param doc [Prawn::Document]
      # @return [void]
      def on_page_create_action(doc)
        on_page_create_callback[doc] if on_page_create_callback
      end

      # Executes before render callbacks
      #
      # @param _doc [Prawn::Document] Unused
      # @return [void]
      def before_render_actions(_doc)
        before_render_callbacks.each { |c| c.call(self) }
      end

      # Number of pages in the document
      #
      # @return [Integer]
      def page_count
        pages.length
      end

      # Renders document body to the output
      #
      # @param output [#<<]
      # @return [void]
      def render_body(output)
        store.each do |ref|
          ref.offset = output.size
          output <<
            if @encrypt
              ref.encrypted_object(@encryption_key)
            else
              ref.object
            end
        end
      end
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # Name Tree for PDF
    #
    # @api private
    module NameTree
      # Name Tree node
      #
      # @api private
      class Node
        # Child nodes
        # @return [Array<Node>]
        attr_reader :children

        # Children number limit
        # @return [Integer]
        attr_reader :limit

        # @return [Prawn::Document]
        attr_reader :document

        # Parent node
        # @return [Node]
        attr_accessor :parent

        # @return [Reference]
        attr_accessor :ref

        # @param document [Prawn::Document] owning document
        # @param limit [Integer] Children limit
        # @param parent [Node] Parent node
        def initialize(document, limit, parent = nil)
          @document = document
          @children = []
          @limit = limit
          @parent = parent
          @ref = nil
        end

        # Tells whether there are any children nodes
        #
        # @return [Boolean]
        def empty?
          children.empty?
        end

        # Number of all (including nested) children nodes
        #
        # @return [Integer]
        def size
          leaf? ? children.size : children.sum(&:size)
        end

        # Tells whether this is a leaf node. A leaf node is the one that has no
        # children or only {Value} children.
        #
        # @return [Boolean]
        def leaf?
          children.empty? || children.first.is_a?(Value)
        end

        # Adds a value
        #
        # @param name [String]
        # @param value [any]
        def add(name, value)
          self << Value.new(name, value)
        end

        # @return [Hash] a hash representation of this node
        def to_hash
          hash = {}

          hash[:Limits] = [least, greatest] if parent
          if leaf?
            hash[:Names] = children if leaf?
          else
            hash[:Kids] = children.map(&:ref)
          end

          hash
        end

        # @return [String] the least (in lexicographic order) value name
        def least
          if leaf?
            children.first.name
          else
            children.first.least
          end
        end

        # @return [String] the greatest (in lexicographic order) value name
        def greatest
          if leaf?
            children.last.name
          else
            children.last.greatest
          end
        end

        # Insert value maintaining order and rebalancing tree if needed.
        #
        # @param value [Value]
        # @return [value]
        def <<(value)
          if children.empty?
            children << value
          elsif leaf?
            children.insert(insertion_point(value), value)
            split! if children.length > limit
          else
            fit = children.find { |child| child >= value }
            fit ||= children.last
            fit << value
          end

          value
        end

        # This is a compatibility method to allow uniform comparison between
        # nodes and values.
        #
        # @api private
        # @return [Boolean]
        # @see Value#<=>
        def >=(other)
          children.empty? || children.last >= other
        end

        # Split the tree at the node.
        #
        # @return [void]
        def split!
          if parent
            parent.split(self)
          else
            left = new_node(self)
            right = new_node(self)
            split_children(self, left, right)
            children.replace([left, right])
          end
        end

        # Returns a deep copy of this node, without copying expensive things
        # like the `ref` to `document`.
        #
        # @return [Node]
        def deep_copy
          node = dup
          node.instance_variable_set(:@children, Utils.deep_clone(children))
          node.instance_variable_set(:@ref, node.ref ? node.ref.deep_copy : nil)
          node
        end

        protected

        def split(node)
          new_child = new_node(self)
          split_children(node, node, new_child)
          index = children.index(node)
          children.insert(index + 1, new_child)
          split! if children.length > limit
        end

        private

        def new_node(parent = nil)
          node = Node.new(document, limit, parent)
          node.ref = document.ref!(node)
          node
        end

        def split_children(node, left, right)
          half = (node.limit + 1) / 2

          left_children = node.children[0...half]
          right_children = node.children[half..]

          left.children.replace(left_children)
          right.children.replace(right_children)

          unless node.leaf?
            left_children.each { |child| child.parent = left }
            right_children.each { |child| child.parent = right }
          end
        end

        def insertion_point(value)
          children.each_with_index do |child, index|
            return index if child >= value
          end
          children.length
        end
      end

      # # Name Tree value
      #
      # @api private
      class Value
        include Comparable

        # @return [String]
        attr_reader :name

        # @return [any]
        attr_reader :value

        # @param name [String]
        # @param value [any]
        def initialize(name, value)
          @name = PDF::Core::LiteralString.new(name)
          @value = value
        end

        # @param other [Value]
        # @return [-1, 0, 1]
        # @see Object#<=>
        # @see Enumerable
        def <=>(other)
          name <=> other.name
        end

        # @return [String] a string containing a human-readable representation
        #   of this value object
        def inspect
          "#<Value: #{name.inspect} : #{value.inspect}>"
        end

        # @return [String] a string representation of this value
        def to_s
          "#{name} : #{value}"
        end
      end
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # Graphics state saving and restoring
    class GraphicStateStack
      # Graphic state stack
      attr_accessor :stack

      # @param previous_state [GraphicState, nil]
      def initialize(previous_state = nil)
        self.stack = [GraphicState.new(previous_state)]
      end

      # Pushes graphic state onto stack
      #
      # @param graphic_state [GraphicState, nil]
      # @return [void]
      def save_graphic_state(graphic_state = nil)
        stack.push(GraphicState.new(graphic_state || current_state))
      end

      # Restores previous graphic state
      #
      # @return [void]
      def restore_graphic_state
        if stack.empty?
          raise PDF::Core::Errors::EmptyGraphicStateStack,
            "\n You have reached the end of the graphic state stack"
        end
        stack.pop
      end

      # Current graphic state
      #
      # @return [GraphicState]
      def current_state
        stack.last
      end

      # Tells whether there are any saved graphic states
      #
      # @return [Boolean]
      # @see #empty?
      def present?
        !stack.empty?
      end

      # Tells whether there are no saved graphic states
      #
      # @return [Boolean]
      # @see #present?
      def empty?
        stack.empty?
      end
    end

    # Graphics state.
    # It's a *partial* representation of PDF graphics state. Only the parts
    # implemented in Prawn are present here.
    #
    # NOTE: This class may be a good candidate for a copy-on-write hash.
    class GraphicState
      # Color space
      # @return [Hash]
      attr_accessor :color_space

      # Dash
      # @return [Hash<[:dash, :space, :phase], [nil, Numeric]>]
      attr_accessor :dash

      # Line cap
      # @return [Symbol]
      attr_accessor :cap_style

      # Line Join
      # @return [Symbol]
      attr_accessor :join_style

      # Line width
      # @return [Numeric]
      attr_accessor :line_width

      # Fill color
      # @return [String]
      attr_accessor :fill_color

      # Stroke color
      attr_accessor :stroke_color

      # @param previous_state [GraphicState, nil]
      def initialize(previous_state = nil)
        if previous_state
          initialize_copy(previous_state)
        else
          @color_space = {}
          @fill_color = '000000'
          @stroke_color = '000000'
          @dash = { dash: nil, space: nil, phase: 0 }
          @cap_style = :butt
          @join_style = :miter
          @line_width = 1
        end
      end

      # PDF representation of dash settings
      #
      # @return [String]
      def dash_setting
        return '[] 0 d' unless @dash[:dash]

        array =
          if @dash[:dash].is_a?(Array)
            @dash[:dash]
          else
            [@dash[:dash], @dash[:space]]
          end

        "[#{PDF::Core.real_params(array)}] #{PDF::Core.real(@dash[:phase])} d"
      end

      private

      def initialize_copy(other)
        # mutable state
        @color_space = other.color_space.dup
        @fill_color = other.fill_color.dup
        @stroke_color = other.stroke_color.dup
        @dash = other.dash.dup

        # immutable state that doesn't need to be duped
        @cap_style = other.cap_style
        @join_style = other.join_style
        @line_width = other.line_width
      end
    end
  end
end

# frozen_string_literal: true

# Describes PDF page geometries
#
# Copyright April 2008, Gregory Brown.  All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.

module PDF
  module Core
    # Dimensions pulled from PDF::Writer, rubyforge.org/projects/ruby-pdf
    module PageGeometry
      # Named page sizes.
      #
      # All of these dimensions are in PDF Points (1/72 inch).
      SIZES = {
        '4A0' => [4767.87, 6740.79],
        '2A0' => [3370.39, 4767.87],
        'A0' => [2383.94, 3370.39],
        'A1' => [1683.78, 2383.94],
        'A2' => [1190.55, 1683.78],
        'A3' => [841.89, 1190.55],
        'A4' => [595.28, 841.89],
        'A5' => [419.53, 595.28],
        'A6' => [297.64, 419.53],
        'A7' => [209.76, 297.64],
        'A8' => [147.40, 209.76],
        'A9' => [104.88, 147.40],
        'A10' => [73.70, 104.88],
        'B0' => [2834.65, 4008.19],
        'B1' => [2004.09, 2834.65],
        'B2' => [1417.32, 2004.09],
        'B3' => [1000.63, 1417.32],
        'B4' => [708.66, 1000.63],
        'B5' => [498.90, 708.66],
        'B6' => [354.33, 498.90],
        'B7' => [249.45, 354.33],
        'B8' => [175.75, 249.45],
        'B9' => [124.72, 175.75],
        'B10' => [87.87, 124.72],
        'C0' => [2599.37, 3676.54],
        'C1' => [1836.85, 2599.37],
        'C2' => [1298.27, 1836.85],
        'C3' => [918.43, 1298.27],
        'C4' => [649.13, 918.43],
        'C5' => [459.21, 649.13],
        'C6' => [323.15, 459.21],
        'C7' => [229.61, 323.15],
        'C8' => [161.57, 229.61],
        'C9' => [113.39, 161.57],
        'C10' => [79.37, 113.39],
        'RA0' => [2437.80, 3458.27],
        'RA1' => [1729.13, 2437.80],
        'RA2' => [1218.90, 1729.13],
        'RA3' => [864.57, 1218.90],
        'RA4' => [609.45, 864.57],
        'SRA0' => [2551.18, 3628.35],
        'SRA1' => [1814.17, 2551.18],
        'SRA2' => [1275.59, 1814.17],
        'SRA3' => [907.09, 1275.59],
        'SRA4' => [637.80, 907.09],
        'EXECUTIVE' => [521.86, 756.00],
        'FOLIO' => [612.00, 936.00],
        'LEGAL' => [612.00, 1008.00],
        'LETTER' => [612.00, 792.00],
        'TABLOID' => [792.00, 1224.00],
      }.freeze
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # Document Outline root.
    #
    # @api private
    # @see # PDF 1.7 spec, section 8.2.2 Document Outline
    class OutlineRoot
      # The total number of open items at all levels of the outline.
      # @return [Integer]
      attr_accessor :count

      # The first top-level item in the outline.
      # @return [Reference]
      attr_accessor :first

      # The last top-level item in the outline.
      # @return [Reference]
      attr_accessor :last

      def initialize
        @count = 0
      end

      # Hash representation of the outline root
      # @return [Hash]
      def to_hash
        { Type: :Outlines, Count: count, First: first, Last: last }
      end
    end
  end
end

# frozen_string_literal: true

module PDF
  module Core
    # Outline item.
    #
    # @api private
    # @see # PDF 1.7 spec, section 8.2.2 Document Outline
    class OutlineItem
      # The total number of its open descendants at all lower levels of the
      # outline hierarchy.
      # @return [Integer]
      attr_accessor :count

      # The first of this item’s immediate children in the outline hierarchy.
      # @return [Reference<PDF::Core::OutlineItem>]
      attr_accessor :first

      # The last of this item’s immediate children in the outline hierarchy.
      # @return [Reference<PDF::Core::OutlineItem>]
      attr_accessor :last

      # The next item at this outline level.
      # @return [Reference<PDF::Core::OutlineItem>]
      attr_accessor :next

      # The previous item at this outline level.
      # @return [Reference<PDF::Core::OutlineItem>]
      attr_accessor :prev

      # The parent of this item in the outline hierarchy.
      # @return [Reference<[PDF::Core::OutlineItem, PDF::Core::OutlineRoot]>]
      attr_accessor :parent

      # The text to be displayed on the screen for this item.
      # @return [String]
      attr_accessor :title

      # The destination to be displayed when this item is activated.
      # @return [String]
      # @return [Symbol]
      # @return [Array]
      # @see Destinations
      attr_accessor :dest

      # Is this item open or closed.
      # @return [Boolean]
      attr_accessor :closed

      # @param title [String]
      # @param parent [PDF::Core::OutlineRoot, PDF::Core::OutlineItem]
      # @param options [Hash]
      # @option options :closed [Boolean]
      def initialize(title, parent, options)
        @closed = options[:closed]
        @title = title
        @parent = parent
        @count = 0
      end

      # A hash representation of this outline item.
      #
      # @return [Hash]
      def to_hash
        hash = {
          Title: title,
          Parent: parent,
          Count: closed ? -count : count,
        }
        [
          { First: first }, { Last: last }, { Next: instance_variable_defined?("@next") && @next },
          { Prev: prev }, { Dest: dest },
        ].each do |h|
          unless h.values.first.nil?
            hash.merge!(h)
          end
        end
        hash
      end
    end
  end
end

# frozen_string_literal: true


module PDF
  module Core
    # Document renderer serializes document into its binary representation.
    class Renderer
      # @param state [PDF::Core::DocumentState]
      def initialize(state)
        @state = state
        @state.populate_pages_from_store(self)

        min_version(state.store.min_version) if state.store.min_version

        @page_number = 0
      end

      # Document state
      # @return [PDF::Core::DocumentState]
      attr_reader :state

      # Creates a new Reference and adds it to the Document's object list.
      #
      # @param data [any] anything that {PDF::Core.pdf_object} can convert.
      # @return [Integer] the identifier of the reference
      def ref(data)
        ref!(data).identifier
      end

      # Like {ref}, but returns the actual reference instead of its identifier.
      #
      # While you can use this to build up nested references within the object
      # tree, it is recommended to persist only identifiers, and then provide
      # helper methods to look up the actual references in the {ObjectStore} if
      # needed. If you take this approach, `Document::Snapshot` will probably
      # work with your extension.
      #
      # @param data [any] anything that {PDF::Core.pdf_object} can convert.
      # @return [PDF::Core::Reference]
      def ref!(data)
        state.store.ref(data)
      end

      # At any stage in the object tree an object can be replaced with an
      # indirect reference. To get access to the object safely, regardless
      # of if it's hidden behind a {Reference}, wrap it in `deref()`.
      #
      # @param obj [PDF::Core::Reference, any]
      # @return [any]
      def deref(obj)
        obj.is_a?(PDF::Core::Reference) ? obj.data : obj
      end

      # Appends a raw string to the current page content.
      #
      # @example Raw line drawing example
      #   x1, y1, x2, y2 = 100, 500, 300, 550
      #
      #   pdf.add_content("#{PDF::Core.real_params([x1, y1])} m")   # move
      #   pdf.add_content("#{PDF::Core.real_params([ x2, y2 ])} l") # draw path
      #   pdf.add_content('S') # stroke
      #
      # @param str [String]
      # @return [void]
      def add_content(str)
        save_graphics_state if graphic_state.nil?
        state.page.content << str << "\n"
      end

      # The Name dictionary for this document. It is lazily initialized, so that
      # documents that do not need a name dictionary do not incur the additional
      # overhead.
      #
      # @return [PDF::Core::Reference<Hash>]
      # @see # PDF 1.7 spec, section 3.6.3 Name Dictionary
      def names
        state.store.root.data[:Names] ||= ref!(Type: :Names)
      end

      # Returns true if the Names dictionary is in use for this document.
      #
      # @return [Boolean]
      def names?
        state.store.root.data.key?(:Names)
      end

      # Defines a block to be called just before the document is rendered.
      #
      # @yieldparam document_state [PDF::Core::DocumentState]
      # @return [void]
      def before_render(&block)
        state.before_render_callbacks << block
      end

      # Defines a block to be called just before a new page is started.
      #
      # @yieldparam document_state [PDF::Core::DocumentState]
      # @return [void]
      def on_page_create(&block)
        state.on_page_create_callback = block
      end

      # Create a new page and set it current.
      #
      # @param options [Hash]
      # @option options :size [String, Array<Numeric>]
      # @option options :layout [:portrait, :landscape]
      # @return [void]
      def start_new_page(options = {})
        last_page = state.page
        if last_page
          last_page_size = last_page.size
          last_page_layout = last_page.layout
          last_page_margins = last_page.margins
        end

        page_options = {
          size: options[:size] || last_page_size,
          layout: options[:layout] || last_page_layout,
          margins: last_page_margins,
        }
        if last_page
          if last_page.graphic_state
            new_graphic_state = last_page.graphic_state.dup
          end

          # Erase the color space so that it gets reset on new page for fussy
          # pdf-readers
          if new_graphic_state
            new_graphic_state.color_space = {}
          end
          page_options[:graphic_state] = new_graphic_state
        end

        state.page = PDF::Core::Page.new(self, page_options)

        state.insert_page(state.page, @page_number)
        @page_number += 1

        state.on_page_create_action(self)
      end

      # Number of pages in the document.
      #
      # @return [Integer]
      def page_count
        state.page_count
      end

      # Re-opens the page with the given (1-based) page number so that you can
      # draw on it.
      #
      # @param page_number [Integer]
      # @return [void]
      # @see # Prawn::Document#number_pages for a sample usage of this capability.
      def go_to_page(page_number)
        @page_number = page_number
        state.page = state.pages[page_number - 1]
      end

      # Finalize all pages
      #
      # @api private
      # @return [void]
      def finalize_all_page_contents
        (1..page_count).each do |i|
          go_to_page(i)
          while graphic_stack.present?
            restore_graphics_state
          end
          state.page.finalize
        end
      end

      # Raise the PDF version of the file we're going to generate.
      # A private method, designed for internal use when the user adds a feature
      # to their document that requires a particular version.
      #
      # @param min [Float]
      # @return [void]
      # @api private
      def min_version(min)
        state.version = min if min > state.version
      end

      # Renders the PDF document to string.
      # Pass an open file descriptor to render to file.
      #
      # @param output [#<<]
      # @return [String]
      def render(output = nil)
        buffer = StringIO.new

        def buffer.<<(input)
          self.print(input)
          self
        end

        finalize_all_page_contents

        render_header(buffer)
        render_body(buffer)
        render_xref(buffer)
        render_trailer(buffer)

        puts "tralier"

        if output.respond_to?(:<<)
          output << buffer.string
        end

        buffer.string
      end

      # Renders the PDF document to file.
      #
      # @example
      #   pdf.render_file 'foo.pdf'
      #
      # @param filename [String, #to_path, Integer]
      # @return [void]
      def render_file(filename)
        puts ["Start render file"]
        File.open(filename, 'wb') { |f| render(f) }
      end

      # Write out the PDF Header, as per spec 3.4.1
      #
      # @api private
      # @param output [#<<]
      # @return [void]
      def render_header(output)
        state.before_render_actions(self)

        # pdf version
        output << "%PDF-#{state.version}\n"

        # 4 binary chars, as recommended by the spec
        output << "%\xFF\xFF\xFF\xFF\n"
      end

      # Write out the PDF Body, as per spec 3.4.2
      #
      # @api private
      # @param output [(#<<, #size)]
      # @return [void]
      def render_body(output)
        state.render_body(output)
      end

      # Write out the PDF Cross Reference Table, as per spec 3.4.3
      #
      # @api private
      # @param output [(#<<, #size)]
      # @return [void]
      def render_xref(output)
        @xref_offset = output.size
        output << "xref\n"
        output << "0 #{state.store.size + 1}\n"
        output << "0000000000 65535 f \n"
        state.store.each do |ref|
          output.send(:printf, '%<offset>010d', offset: ref.offset)
          output << " 00000 n \n"
        end
        puts "xref"
      end

      # Write out the PDF Trailer, as per spec 3.4.4
      #
      # @api private
      # @param output [#<<]
      # @return [void]
      def render_trailer(output)
        trailer_hash = {
          Size: state.store.size + 1,
          Root: state.store.root,
          Info: state.store.info,
        }
        trailer_hash.merge!(state.trailer) if state.trailer

        output << "trailer\n"
        output << PDF::Core.pdf_object(trailer_hash) << "\n"
                        puts "hedog"

        output << "startxref\n"

        output << @xref_offset << "\n"
        output << '%%EOF' << "\n"
      end

      # Open (save) current graphic state in the content stream.
      #
      # @return [void]
      def open_graphics_state
        add_content('q')
      end

      # Close current graphic state (restore previous) in the content stream.
      #
      # @return [void]
      def close_graphics_state
        add_content('Q')
      end

      # Save surrent graphic state both in the graphic state stack and in the
      # page content stream.
      #
      # If a block is given graphic state is automatically restored after the
      # block execution.
      #
      # @param graphic_state [PDF::Core::GraphicState]
      # @yield
      # @return [void]
      def save_graphics_state(graphic_state = nil)
        graphic_stack.save_graphic_state(graphic_state)
        open_graphics_state
        if block_given?
          yield
          restore_graphics_state
        end
      end

      # Returns true if content streams will be compressed before rendering,
      # false otherwise
      #
      # @return [Boolean]
      def compression_enabled?
        state.compress
      end

      # Pops the last saved graphics state off the graphics state stack and
      # restores the state to those values
      #
      # @return [void]
      def restore_graphics_state
        if graphic_stack.empty?
          raise PDF::Core::Errors::EmptyGraphicStateStack,
            "\n You have reached the end of the graphic state stack"
        end
        close_graphics_state
        graphic_stack.restore_graphic_state
      end

      # Graphic state stack of the current document.
      #
      # @return [PDF::Core::GraphicStateStack]
      def graphic_stack
        state.page.stack
      end

      # Current graphic state
      #
      # @return [PDF::Core::GraphicState]
      def graphic_state
        save_graphics_state unless graphic_stack.current_state
        graphic_stack.current_state
      end
    end
  end
end

# frozen_string_literal: true

# prawn/core/text.rb : Implements low level text helpers for Prawn
#
# Copyright January 2010, Daniel Nelson.  All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.

module PDF
  module Core
    # Low-level text rendering.
    module Text
      # Valid options of text drawing.
      # These should be used as a base. Extensions may build on this list
      VALID_OPTIONS = %i[kerning size style].freeze

      # text rendering modes
      MODES = {
        fill: 0,
        stroke: 1,
        fill_stroke: 2,
        invisible: 3,
        fill_clip: 4,
        stroke_clip: 5,
        fill_stroke_clip: 6,
        clip: 7,
      }.freeze

      # Sygnals that a font doesn't have a name.
      class BadFontFamily < StandardError
        def initialize(message = 'Bad font family')
          super
        end
      end

      # @deprecated
      attr_reader :skip_encoding

      # Low level call to set the current font style and extract text options
      # from an options hash. Should be called from within a save_font block
      #
      # @param options [Hash]
      # @option options :style [Symbol, String]
      # @option options :kerning [Boolean]
      # @option options :size [Numeric]
      # @return [void]
      def process_text_options(options)
        if options[:style]
          raise BadFontFamily unless font.family

          font(font.family, style: options[:style])
        end

        # must compare against false to keep kerning on as default
        unless options[:kerning] == false
          options[:kerning] = font.has_kerning_data?
        end

        options[:size] ||= font_size
      end

      # Retrieve the current default kerning setting.
      #
      # Defaults to `true`.
      #
      # @return [Boolean]
      def default_kerning?
        return true unless instance_variable_defined?(@default_kerning)

        @default_kerning
      end

      # Call with a boolean to set the document-wide kerning setting. This can
      # be overridden using the :kerning text option when drawing text or a text
      # box.
      #
      # @example
      #   pdf.default_kerning = false
      #   pdf.text('hello world')                # text is not kerned
      #   pdf.text('hello world', kerning: true) # text is kerned
      #
      # @param value [Boolean]
      # @return [void]
      def default_kerning(value)
        @default_kerning = value
      end

      alias default_kerning= default_kerning

      # Call with no argument to retrieve the current default leading.
      #
      # Call with a number to set the document-wide text leading. This can be
      # overridden using the :leading text option when drawing text or a text
      # box.
      #
      # @example
      #   pdf.default_leading = 7
      #   pdf.text('hello world')             # a leading of 7 is used
      #   pdf.text('hello world', leading: 0) # a leading of 0 is used
      #
      # Defaults to 0.
      #
      # @param number [Numeric]
      # @return [Numeric]
      def default_leading(number = nil)
        if number.nil?
          (instance_variable_defined?(@default_leading) && @default_leading) || 0
        else
          @default_leading = number
        end
      end

      alias default_leading= default_leading

      # Call with no argument to retrieve the current text direction.
      #
      # Call with a symbol to set the document-wide text direction. This can be
      # overridden using the :direction text option when drawing text or a text
      # box.
      #
      # @example
      #   pdf.text_direction = :rtl
      #   pdf.text('hello world')                  # prints 'dlrow olleh'
      #   pdf.text('hello world', direction: :ltr) # prints 'hello world'
      #
      # Valid directions are:
      #
      # * `:ltr` -- left-to-right (default)
      # * `:rtl` -- right-to-left
      #
      # Side effects:
      #
      # * When printing left-to-right, the default text alignment is `:left`
      # * When printing right-to-left, the default text alignment is `:right`
      #
      # @param direction [:ltr, :rtl]
      # @return [:ltr]
      # @return [:rtl]
      def text_direction(direction = nil)
        if direction.nil?
          (instance_variable_defined?(@text_direction) && @text_direction) || :ltr
        else
          @text_direction = direction
        end
      end

      alias text_direction= text_direction

      # Call with no argument to retrieve the current fallback fonts.
      #
      # Call with an array of font names. Each name must be the name of an AFM
      # font or the name that was used to register a family of TTF fonts (see
      # Prawn::Document#font_families). If present, then each glyph will be
      # rendered using the first font that includes the glyph, starting with the
      # current font and then moving through :fallback_fonts from left to right.
      #
      # Call with an empty array to turn off fallback fonts.
      #
      # @example
      #   file = "#{Prawn::DATADIR}/fonts/gkai00mp.ttf"
      #   font_families['Kai'] = {
      #     normal: { file: file, font: 'Kai' }
      #   }
      #   file = "#{Prawn::DATADIR}/fonts/Action Man.dfont"
      #   font_families['Action Man'] = {
      #     normal: { file: file, font: 'ActionMan' },
      #   }
      #   fallback_fonts ['Times-Roman', 'Kai']
      #   font 'Action Man'
      #   text 'hello ƒ 你好'
      #   # hello prints in Action Man
      #   # ƒ prints in Times-Roman
      #   # 你好 prints in Kai
      #
      #   fallback_fonts [] # clears document-wide fallback fonts
      #
      # Side effects:
      #
      # * Increased overhead when fallback fonts are declared as each glyph is
      #   checked to see whether it exists in the current font
      #
      # @param fallback_fonts [Array<String>]
      # @return [Array<String>]
      def fallback_fonts(fallback_fonts = nil)
        if fallback_fonts.nil?
          (instance_variable_defined?(@fallback_fonts) && @fallback_fonts) || []
        else
          @fallback_fonts = fallback_fonts
        end
      end

      alias fallback_fonts= fallback_fonts

      # Call with no argument to retrieve the current text rendering mode.
      #
      # Call with a symbol and block to temporarily change the current
      # text rendering mode.
      #
      # Valid modes are:
      #
      # * `:fill`             - fill text (default)
      # * `:stroke`           - stroke text
      # * `:fill_stroke`      - fill, then stroke text
      # * `:invisible`        - invisible text
      # * `:fill_clip`        - fill text then add to path for clipping
      # * `:stroke_clip`      - stroke text then add to path for clipping
      # * `:fill_stroke_clip` - fill then stroke text, then add to path for
      #                         clipping
      # * `:clip`             - add text to path for clipping
      #
      # @example
      #   pdf.text_rendering_mode(:stroke) do
      #     pdf.text('Outlined Text')
      #   end
      #
      # @param mode [Symbol]
      # @yield Temporariliy set text rendering mode
      # @return [Symbol] if called without mode
      # @return [void] otherwise
      def text_rendering_mode(mode = nil, &block)
        if mode.nil?
          return (instance_variable_defined?(@text_rendering_mode) && @text_rendering_mode) || :fill
        end

        unless MODES.key?(mode)
          raise ArgumentError,
            "mode must be between one of #{MODES.keys.join(', ')} (#{mode})"
        end

        if text_rendering_mode == mode
          yield
        else
          wrap_and_restore_text_rendering_mode(mode, &block)
        end
      end

      # Forget previously set text rendering mode.
      #
      # @return [void]
      def forget_text_rendering_mode!
        @text_rendering_mode = :unknown
      end

      # Increases or decreases the space between characters.
      # For horizontal text, a positive value will increase the space.
      # For vertical text, a positive value will decrease the space.
      #
      # Call with no arguments to retrieve current character spacing.
      #
      # @param amount [Numeric]
      # @yield Temporarily set character spacing
      # @return [Numeric] if called without amount
      # @return [void] otherwise
      def character_spacing(amount = nil, &block)
        if amount.nil?
          return (instance_variable_defined?(@character_spacing) && @character_spacing) || 0
        end

        if character_spacing == amount
          yield
        else
          wrap_and_restore_character_spacing(amount, &block)
        end
      end

      # Increases or decreases the space between words.
      # For horizontal text, a positive value will increase the space.
      # For vertical text, a positive value will decrease the space.
      #
      # Call with no arguments to retrieve current word spacing.
      #
      # @param amount [Numeric]
      # @yield Temporarily set word spacing
      # @return [Numeric] if called without amount
      # @return [void] otherwise
      def word_spacing(amount = nil, &block)
        return (instance_variable_defined?(@word_spacing) && @word_spacing) || 0 if amount.nil?

        if word_spacing == amount
          yield
        else
          wrap_and_restore_word_spacing(amount, &block)
        end
      end

      # Set the horizontal scaling.
      #
      # @param amount [Numeric] the percentage of the normal width.
      # @yield Temporarili set text scaling
      # @return [Numeric] if called with no arguments
      # @return [void] otherwise
      def horizontal_text_scaling(amount = nil, &block)
        if amount.nil?
          return (instance_variable_defined?(@horizontal_text_scaling) && @horizontal_text_scaling) || 100
        end

        if horizontal_text_scaling == amount
          yield
        else
          wrap_and_restore_horizontal_text_scaling(amount, &block)
        end
      end

      # Move the baseline up or down from its default location.
      # Positive values move the baseline up, negative values move it down, and
      # a zero value resets the baseline to its default location.
      #
      # @param amount [Numeric]
      # @yield Temporarily set text rise
      # @return [Numeric] if called with no arguments
      # @return [void] otherwise
      def rise(amount = nil, &block)
        if amount.nil?
          return (instance_variable_defined?(@rise) && @rise) || 0
        end

        if rise == amount
          yield
        else
          wrap_and_restore_rise(amount, &block)
        end
      end

      # Add a text object to content stream.
      #
      # @param text [String]
      # @param x [Numeric] horizontal position of the text origin on the page
      # @param y [Numeric] vertical position of the text origin on the page
      # @param options [Hash]
      # @option options :rotate [Numeric] text rotation angle in degrees
      # @option options :kerning [Boolean]
      def add_text_content(text, x, y, options)
        chunks = font.encode_text(text, options)

        add_content("\nBT")

        if options[:rotate]
          rad = Float(options[:rotate]) * Math::PI / 180
          array = [
            Math.cos(rad),
            Math.sin(rad),
            -Math.sin(rad),
            Math.cos(rad),
            x, y,
          ]
          add_content("#{PDF::Core.real_params(array)} Tm")
        else
          add_content("#{PDF::Core.real(x)} #{PDF::Core.real(y)} Td")
        end

        chunks.each do |(subset, string)|
          font.add_to_current_page(subset)
          add_content(
            [
              PDF::Core.pdf_object(font.identifier_for(subset), true),
              PDF::Core.pdf_object(font_size, true),
              'Tf',
            ].join(' '),
          )

          operation = options[:kerning] && string.is_a?(Array) ? 'TJ' : 'Tj'
          add_content("#{PDF::Core.pdf_object(string, true)} #{operation}")
        end

        add_content("ET\n")
      end

      private

      def wrap_and_restore_text_rendering_mode(block_value)
        original_value = text_rendering_mode
        @text_rendering_mode = block_value
        update_text_rendering_mode_state
        begin
          yield
        ensure
          @text_rendering_mode = original_value
          update_text_rendering_mode_state
        end
      end

      def update_text_rendering_mode_state
        add_content("\n#{MODES[text_rendering_mode]} Tr")
      end

      def wrap_and_restore_character_spacing(block_value)
        original_value = character_spacing
        @character_spacing = block_value
        update_character_spacing_state
        begin
          yield
        ensure
          @character_spacing = original_value
          update_character_spacing_state
        end
      end

      def update_character_spacing_state
        add_content("\n#{PDF::Core.real(character_spacing)} Tc")
      end

      def wrap_and_restore_word_spacing(block_value)
        original_value = word_spacing
        @word_spacing = block_value
        update_word_spacing_state
        begin
          yield
        ensure
          @word_spacing = original_value
          update_word_spacing_state
        end
      end

      def update_word_spacing_state
        add_content("\n#{PDF::Core.real(word_spacing)} Tw")
      end

      def wrap_and_restore_horizontal_text_scaling(block_value)
        original_value = horizontal_text_scaling
        @horizontal_text_scaling = block_value
        update_horizontal_text_scaling_state
        begin
          yield
        ensure
          @horizontal_text_scaling = original_value
          update_horizontal_text_scaling_state
        end
      end

      def update_horizontal_text_scaling_state
        add_content("\n#{PDF::Core.real(horizontal_text_scaling)} Tz")
      end

      def wrap_and_restore_rise(block_value)
        original_value = rise
        @rise = block_value
        update_rise_state
        begin
          yield
        ensure
          @rise = original_value
          update_rise_state
        end
      end

      def update_rise_state
        add_content("\n#{PDF::Core.real(rise)} Ts")
      end
    end
  end
end


# Welcome to Prawn, the best PDF Generation library ever.
# This documentation covers user level functionality.
module Prawn
end

# frozen_string_literal: true

module Prawn
  # Prawn versions
  VERSION = '2.5.0'
end


# frozen_string_literal: true

module Prawn
  # Custom error classes for Prawn.
  module Errors
    # Raised when a table is spanned in an impossible way.
    InvalidTableSpan = Class.new(StandardError)

    # This error is raised when a method requiring a current page is called
    # without being on a page.
    NotOnPage = Class.new(StandardError)

    # This error is raised when Prawn cannot find a specified font.
    UnknownFont = Class.new(StandardError)

    # Raised when Prawn is asked to draw something into a too-small box.
    CannotFit = Class.new(StandardError)

    # Raised if {#group} is called with a block that is too big to be rendered
    # in the current context.
    #
    # @private
    CannotGroup = Class.new(StandardError)

    # This error is raised when Prawn is being used on a M17N aware VM, and the
    # user attempts to add text that isn't compatible with UTF-8 to their
    # document.
    IncompatibleStringEncoding = Class.new(StandardError)

    # This error is raised when Prawn encounters an unknown key in functions
    # that accept an options hash.  This usually means there is a typo in your
    # code or that the option you are trying to use has a different name than
    # what you have specified.
    UnknownOption = Class.new(StandardError)

    # This error is raised when a user attempts to embed an image of an
    # unsupported type. This can either a completely unsupported format, or
    # a dialect of a supported format (i.e. some types of PNG).
    UnsupportedImageType = Class.new(StandardError)

    # This error is raised when a named element has already been created. For
    # example, in the stamp module, stamps must have unique names within
    # a document.
    NameTaken = Class.new(StandardError)

    # This error is raised when a name is not a valid format.
    InvalidName = Class.new(StandardError)

    # This error is raised when an object is attempted to be referenced by name,
    # but no such name is associated with an object.
    UndefinedObjectName = Class.new(StandardError)

    # This error is raised when a required option has not been set.
    RequiredOption = Class.new(StandardError)

    # This error is raised when a requested outline item with a given title does
    # not exist.
    UnknownOutlineTitle = Class.new(StandardError)

    # This error is raised when a block is required, but not provided.
    BlockRequired = Class.new(StandardError)

    # This error is raised when a graphics method is called with improper
    # arguments.
    InvalidGraphicsPath = Class.new(StandardError)

    # Raised when unrecognized content is provided for a table cell.
    UnrecognizedTableContent = Class.new(StandardError)

    # This error is raised when an incompatible join style is specified.
    InvalidJoinStyle = Class.new(StandardError)
  end
end

# frozen_string_literal: true

module Prawn
  # Namespace for different fonts.
  module Fonts
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module Prawn
  # @private
  module Encoding
    # Map between unicode and WinAnsiEnoding
    #
    # @private
    class WinAnsi
      CHARACTERS = %w[
        .notdef .notdef .notdef .notdef
        .notdef .notdef .notdef .notdef
        .notdef .notdef .notdef .notdef
        .notdef .notdef .notdef .notdef
        .notdef .notdef .notdef .notdef
        .notdef .notdef .notdef .notdef
        .notdef .notdef .notdef .notdef
        .notdef .notdef .notdef .notdef

        space exclam quotedbl numbersign
        dollar percent ampersand quotesingle
        parenleft parenright asterisk plus
        comma hyphen period slash
        zero one two three
        four five six seven
        eight nine colon semicolon
        less equal greater question

        at A B C
        D E F G
        H I J K
        L M N O
        P Q R S
        T U V W
        X Y Z bracketleft
        backslash bracketright asciicircum underscore

        grave a b c
        d e f g
        h i j k
        l m n o
        p q r s
        t u v w
        x y z braceleft
        bar braceright asciitilde .notdef

        Euro .notdef quotesinglbase florin
        quotedblbase ellipsis dagger daggerdbl
        circumflex perthousand Scaron guilsinglleft
        OE .notdef Zcaron .notdef
        .notdef quoteleft quoteright quotedblleft
        quotedblright bullet endash emdash
        tilde trademark scaron guilsinglright
        oe .notdef zcaron ydieresis

        space exclamdown cent sterling
        currency yen brokenbar section
        dieresis copyright ordfeminine guillemotleft
        logicalnot hyphen registered macron
        degree plusminus twosuperior threesuperior
        acute mu paragraph periodcentered
        cedilla onesuperior ordmasculine guillemotright
        onequarter onehalf threequarters questiondown

        Agrave Aacute Acircumflex Atilde
        Adieresis Aring AE Ccedilla
        Egrave Eacute Ecircumflex Edieresis
        Igrave Iacute Icircumflex Idieresis
        Eth Ntilde Ograve Oacute
        Ocircumflex Otilde Odieresis multiply
        Oslash Ugrave Uacute Ucircumflex
        Udieresis Yacute Thorn germandbls

        agrave aacute acircumflex atilde
        adieresis aring ae ccedilla
        egrave eacute ecircumflex edieresis
        igrave iacute icircumflex idieresis
        eth ntilde ograve oacute
        ocircumflex otilde odieresis divide
        oslash ugrave uacute ucircumflex
        udieresis yacute thorn ydieresis
      ].freeze
    end
  end
end


module Prawn
  module Fonts
    # AFM font. AFM stands for Adobe Font Metrics. It's not a complete font, it
    # doesn't provide actual glyph outlines. It only contains glyph metrics to
    # make text layout possible. AFM is used for PDF built-in fonts. Those
    # fonts are supposed to be present on the target system making it possible
    # to save a little bit of space by not embedding the fonts. A file that uses
    # these fonts can not be read on a system that doesn't have these fonts
    # installed.
    #
    # @note You shouldn't use this class directly.
    class AFM 
      class << self
        # Prawn would warn you if you're using non-ASCII glyphs with AFM fonts
        # as not all implementations provide those glyphs. This attribute
        # suppresses that warning.
        #
        # @return [Boolean] (false)
        attr_accessor :hide_m17n_warning
      end

      self.hide_m17n_warning = false

      # List of PDF built-in fonts.
      BUILT_INS = %w[
        Courier Helvetica Times-Roman Symbol ZapfDingbats
        Courier-Bold Courier-Oblique Courier-BoldOblique
        Times-Bold Times-Italic Times-BoldItalic
        Helvetica-Bold Helvetica-Oblique Helvetica-BoldOblique
      ].freeze

      # Does this font support Unicode?
      #
      # @return [false]
      def unicode?
        false
      end

      # Paths to look for AFM files at.
      #
      # @return [Array<String>]
      def self.metrics_path
        @metrics_path ||=
          if ENV['METRICS']
            ENV['METRICS'].split(':')
          else
            [
              '.', '/usr/lib/afm',
              '/usr/local/lib/afm',
              '/usr/openwin/lib/fonts/afm',
              "#{Prawn::DATADIR}/fonts",
            ]
          end
      end

      # @private
      attr_reader :attributes

      # Parsed AFM data cache.
      #
      # @return [SynchronizedCache]
      def self.font_data
        @font_data ||= SynchronizedCache.new
      end

      # @param document [Prawn::Document]
      # @param name [String]
      # @param options [Hash]
      # @option options :family [String]
      # @option options :style [Symbol]
      def initialize(document, name, options = {})
        name ||= options[:family]
        unless BUILT_INS.include?(name)
          raise Prawn::Errors::UnknownFont,
            "#{name} (#{options[:style] || 'normal'}) is not a known font."
        end

        super

        file_name = @name.dup
        file_name << '.afm' unless /\.afm$/.match?(file_name)
        file_name = find_font(file_name) unless file_name[0] == '/'

        font_data = self.class.font_data[file_name] ||= parse_afm(file_name)
        @glyph_widths = font_data[:glyph_widths]
        @glyph_table = font_data[:glyph_table]
        @bounding_boxes = font_data[:bounding_boxes]
        @kern_pairs = font_data[:kern_pairs]
        @kern_pair_table = font_data[:kern_pair_table]
        @attributes = font_data[:attributes]

        @ascender = Integer(@attributes.fetch('ascender', '0'), 10)
        @descender = Integer(@attributes.fetch('descender', '0'), 10)
        @line_gap = Float(bbox[3] - bbox[1]) - (@ascender - @descender)
      end

      # The font bbox.
      #
      # @return [Array(Number, Number, Number, Number)]
      def bbox
        @bbox ||= @attributes['fontbbox'].split(/\s+/).map { |e| Integer(e) }
      end

      # Compute width of a string at the specified size, optionally with kerning
      # applied.
      #
      # @param string [String] *must* be encoded as WinAnsi
      # @param options [Hash{Symbol => any}]
      # @option options :size [Number]
      # @option options :kerning [Boolean] (false)
      # @return [Number]
      def compute_width_of(string, options = {})
        scale = (options[:size] || size) / 1000.0

        if options[:kerning]
          strings, numbers = kern(string).partition { |e| e.is_a?(String) }
          total_kerning_offset = numbers.sum
          (unscaled_width_of(strings.join) - total_kerning_offset) * scale
        else
          unscaled_width_of(string) * scale
        end
      end

      # Does this font contain kerning data.
      #
      # @return [Boolean]
      def has_kerning_data? # rubocop: disable Naming/PredicateName
        @kern_pairs.any?
      end

      # Built-in fonts only work with WinAnsi encoding, so translate the
      # string. Changes the encoding in-place, so the argument itself
      # is replaced with a string in WinAnsi encoding.
      #
      # @param text [String]
      # @return [String]
      def normalize_encoding(text)
        text.encode('windows-1252')
      rescue ::Encoding::InvalidByteSequenceError,
             ::Encoding::UndefinedConversionError

        raise Prawn::Errors::IncompatibleStringEncoding,
          "Your document includes text that's not compatible with the " \
            "Windows-1252 character set.\n" \
            'If you need full UTF-8 support, use external fonts instead of ' \
            "PDF's built-in fonts.\n"
      end

      # Encode text to UTF-8.
      #
      # @param text [String]
      # @return [String]
      def to_utf8(text)
        text.encode('UTF-8')
      end

      # Returns the number of characters in `str` (a WinAnsi-encoded string).
      #
      # @param str [String]
      # @return [Integer]
      def character_count(str)
        str.length
      end

      # Perform any changes to the string that need to happen
      # before it is rendered to the canvas. Returns an array of
      # subset "chunks", where each chunk is an array of two elements.
      # The first element is the font subset number, and the second
      # is either a string or an array (for kerned text).
      #
      # For Adobe fonts, there is only ever a single subset, so
      # the first element of the array is `0`, and the second is
      # the string itself (or an array, if kerning is performed).
      #
      # The `text` argument must be in WinAnsi encoding (cp1252).
      #
      # @param text [String]
      # @param options [Hash{Symbol => any}]
      # @option options :kerning [Boolean]
      # @return [Array<Array(0, (String, Array)>]
      def encode_text(text, options = {})
        [[0, options[:kerning] ? kern(text) : text]]
      end

      # Does this font has a glyph for the character?
      #
      # @param char [String]
      # @return [Boolean]
      def glyph_present?(char)
        !normalize_encoding(char).nil?
      rescue Prawn::Errors::IncompatibleStringEncoding
        false
      end

      private

      def register(_subset)
        font_dict = {
          Type: :Font,
          Subtype: :Type1,
          BaseFont: name.to_sym,
        }

        # Symbolic AFM fonts (Symbol, ZapfDingbats) have their own encodings
        font_dict[:Encoding] = :WinAnsiEncoding unless symbolic?

        @document.ref!(font_dict)
      end

      def symbolic?
        attributes['characterset'] == 'Special'
      end

      def find_font(file)
        self.class.metrics_path.find { |f| File.exist?("#{f}/#{file}") } +
          "/#{file}"
      rescue NoMethodError
        raise Prawn::Errors::UnknownFont,
          "Couldn't find the font: #{file} in any of:\n" +
            self.class.metrics_path.join("\n")
      end

      def parse_afm(file_name)
        data = {
          glyph_widths: {},
          bounding_boxes: {},
          kern_pairs: {},
          attributes: {},
        }
        section = []

        File.foreach(file_name) do |line|
          case line
          when /^Start(\w+)/
            section.push(Regexp.last_match(1))
            next
          when /^End(\w+)/
            section.pop
            next
          end

          case section
          when %w[FontMetrics CharMetrics]
            next unless /^CH?\s/.match?(line)

            name = line[/\bN\s+(\.?\w+)\s*;/, 1]
            data[:glyph_widths][name] = Integer(line[/\bWX\s+(\d+)\s*;/, 1], 10)
            data[:bounding_boxes][name] = line[/\bB\s+([^;]+);/, 1].to_s.rstrip
          when %w[FontMetrics KernData KernPairs]
            next unless line =~ /^KPX\s+(\.?\w+)\s+(\.?\w+)\s+(-?\d+)/

            data[:kern_pairs][[Regexp.last_match(1), Regexp.last_match(2)]] =
              Integer(Regexp.last_match(3), 10)
          when %w[FontMetrics KernData TrackKern],
            %w[FontMetrics Composites]
            next
          else
            parse_generic_afm_attribute(line, data)
          end
        end

        # process data parsed from AFM file to build tables which
        #   will be used when measuring and kerning text
        data[:glyph_table] =
          (0..255).map { |i|
            data[:glyph_widths].fetch(Encoding::WinAnsi::CHARACTERS[i], 0)
          }

        character_hash = Encoding::WinAnsi::CHARACTERS.zip((0..Encoding::WinAnsi::CHARACTERS.size).to_a).to_h
        data[:kern_pair_table] =
          data[:kern_pairs].each_with_object({}) do |p, h|
            h[p[0].map { |n| character_hash[n] }] = p[1]
          end

        data.each_value(&:freeze)
        data.freeze
      end

      def parse_generic_afm_attribute(line, hash)
        line =~ /(^\w+)\s+(.*)/
        key = Regexp.last_match(1).to_s.downcase
        value = Regexp.last_match(2)

        hash[:attributes][key] =
          if hash[:attributes][key]
            Array(hash[:attributes][key]) << value
          else
            value
          end
      end

      # converts a string into an array with spacing offsets
      # between characters that need to be kerned
      #
      # String *must* be encoded as WinAnsi
      #
      def kern(string)
        kerned = [[]]
        last_byte = nil

        string.each_byte do |byte|
          k = last_byte && @kern_pair_table[[last_byte, byte]]
          if k
            kerned << -k << [byte]
          else
            kerned.last << byte
          end
          last_byte = byte
        end

        kerned.map do |e|
          e = e.pack('C*') if e.is_a?(Array)
          if e.respond_to?(:force_encoding)
            e.force_encoding(::Encoding::Windows_1252)
          else
            e
          end
        end
      end

      def unscaled_width_of(string)
        string.bytes.reduce(0) do |s, r|
          s + @glyph_table[r]
        end
      end
    end
  end
end

# frozen_string_literal: true

# prawn/font/ttf.rb : Implements AFM font support for Prawn
#
# Copyright May 2008, Gregory Brown / James Healy / Jamis Buck
# All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.

# frozen_string_literal: true

module Prawn
  module Fonts
    # This class generates ToUnicode CMap for embedde TrueType/OpenType fonts.
    # It's a separate format and is somewhat complicated so it has its own
    # place.
    #
    # @private
    class ToUnicodeCMap
      # mapping is expected to be a hash with keys being character codes (in
      # broad sense, as used in the showing operation strings) and values being
      # Unicode code points.
      def initialize(mapping, code_space_size = nil)
        @mapping = mapping
        @code_space_size = code_space_size
      end

      # Generate CMap.
      #
      # @return [String]
      def generate
        chunks = []

        # Header
        chunks << <<~HEADER.chomp
          /CIDInit /ProcSet findresource begin
          12 dict begin
          begincmap
          /CIDSystemInfo 3 dict dup begin
            /Registry (Adobe) def
            /Ordering (UCS) def
            /Supplement 0 def
          end def
          /CMapName /Adobe-Identity-UCS def
          /CMapType 2 def
        HEADER

        max_glyph_index = mapping.keys.max
        # Range
        code_space_size = (max_glyph_index.bit_length / 8.0).ceil

        used_code_space_size = @code_space_size || code_space_size

        # In CMap codespaces are not sequentional, they're ranges in
        # a multi-dimentional space. Each byte is considered separately. So we
        # have to maximally extend the lower bytes in order to allow for
        # continuos mapping.
        # We only keep the highest byte because usually it's lower than
        # maximally allowed and we don't want to cover that unused space.
        code_space_max = max_glyph_index | ('ff' * (code_space_size - 1)).to_i(16)

        chunks << '1 begincodespacerange'
        chunks << format("<%0#{used_code_space_size * 2}X><%0#{used_code_space_size * 2}X>", 0, code_space_max)
        chunks << 'endcodespacerange'

        # Mapping
        all_spans = mapping_spans(mapping.reject { |gid, cid| gid.zero? || (0xd800..0xdfff).cover?(cid) })

        short_spans, long_spans = all_spans.partition { |span| span[0] == :short }

        long_spans
          .each_slice(100) do |spans|
            chunks << "#{spans.length} beginbfrange"

            spans.each do |type, span|
              # rubocop: disable Lint/FormatParameterMismatch # false positive
              case type
              when :fully_sorted
                chunks << format(
                  "<%0#{code_space_size * 2}X><%0#{code_space_size * 2}X><%s>",
                  span.first[0],
                  span.last[0],
                  span.first[1].chr(::Encoding::UTF_16BE).unpack1('H*'),
                )
              when :index_sorted
                chunks << format(
                  "<%0#{code_space_size * 2}X><%0#{code_space_size * 2}X>[%s]",
                  span.first[0],
                  span.last[0],
                  span.map { |_, cid| "<#{cid.chr(::Encoding::UTF_16BE).unpack1('H*')}>" }.join(''),
                )
              end
              # rubocop: enable Lint/FormatParameterMismatch
            end

            chunks << 'endbfrange'
          end

        short_spans
          .map { |_type, slice| slice.flatten(1) }
          .each_slice(100) do |mapping|
            chunks << "#{mapping.length} beginbfchar"
            chunks.concat(
              mapping.map { |(gid, cid)|
                # rubocop: disable Lint/FormatParameterMismatch # false positive
                format(
                  "<%0#{code_space_size * 2}X><%s>",
                  gid,
                  cid.chr(::Encoding::UTF_16BE).unpack1('H*'),
                )
                # rubocop: enable Lint/FormatParameterMismatch
              },
            )
            chunks << 'endbfchar'
          end

        # Footer
        chunks << <<~FOOTER.chomp
          endcmap
          CMapName currentdict /CMap defineresource pop
          end
          end
        FOOTER

        chunks.join("\n")
      end

      private

      attr_reader :mapping

      attr_reader :cmap
      attr_reader :code_space_size
      attr_reader :code_space_max

      def mapping_spans(mapping)
        mapping
          .sort
          .slice_when { |a, b| (b[0] - a[0]) != 1 } # Slice at key discontinuity
          .flat_map { |slice|
            if slice.length == 1
              [[:short, slice]]
            else
              continuous_slices, discontinuous_slices =
                slice
                  .slice_when { |a, b| b[1] - a[1] != 1 } # Slice at value discontinuity
                  .partition { |subslice| subslice.length > 1 }

              discontinuous_slices
                .flatten(1) # Join together
                .slice_when { |a, b| (b[0] - a[0]) != 1 } # Slice at key discontinuity, again
                .map { |span| span.length > 1 ? [:index_sorted, span] : [:short, slice] } +
                continuous_slices.map { |span| [:fully_sorted, span] }
            end
          } # rubocop: disable Style/MultilineBlockChain
          .sort_by { |span| span[1][0][0] } # Sort span start key
      end
    end
  end
end


module Prawn
  module Fonts
    # TrueType font.
    #
    # @note You shouldn't use this class directly.
    class TTF
      # TrueType font error.
      class Error < StandardError
        # @private
        DEFAULT_MESSAGE = 'TTF font error'

        # @private
        MESSAGE_WITH_FONT = 'TTF font error in font %<font>s'

        def initialize(message = DEFAULT_MESSAGE, font: nil)
          if font && message == DEFAULT_MESSAGE
            super(format(MESSAGE_WITH_FONT, font: font))
          else
            super(message)
          end
        end
      end

      # Signals absence of a Unicode character map in the font.
      class NoUnicodeCMap < Error
        # @private
        DEFAULT_MESSAGE = 'No unicode cmap found in font'

        # @private
        MESSAGE_WITH_FONT = 'No unicode cmap found in font %<font>s'
      end

      # Signals absense of a PostScript font name.
      class NoPostscriptName < Error
        # @private
        DEFAULT_MESSAGE = 'Can not detect a postscript name'

        # @private
        MESSAGE_WITH_FONT = 'Can not detect a postscript name in font %<font>s'
      end

      # TTFunk font.
      # @return [TTFunk::File]
      attr_reader :ttf
      attr_reader :subsets

      # Does this font support Unicode?
      #
      # @return [true]
      def unicode?
        true
      end

      # An adapter for subset collection to represent a full font.
      #
      # @private
      class FullFontSubsetsCollection
        FULL_FONT = Object.new.tap do |obj|
          obj.singleton_class.define_method(:inspect) do
            super().insert(-2, ' FULL_FONT')
          end
        end.freeze

        def initialize(original)
          @original = original

          (@cmap ||= original.cmap.unicode.first) || raise(NoUnicodeCMap.new(font: name))

          @code_space_size =
            case cmap.code_map.keys.max
            when 0..0xff then 1
            when 0x100..0xffff then 2
            when 0x10000..0xffffff then 3
            else
              4
            end

          # Codespaces are not sequentional, they're ranges in
          # a multi-dimentional space. Each byte is considered separately. So we
          # have to maximally extend the lower two bytes in order to allow for
          # continuos Unicode mapping.
          # We only keep the highest byte because Unicode only goes to 1FFFFF
          # and fonts usually cover even less of the space. We don't want to
          # list all those unmapped charac codes here.
          @code_space_max = cmap.code_map.keys.max | ('ff' * (code_space_size - 1)).to_i(16)
        end

        # Encode characters.
        #
        # @return [Array<Array(FULL_FONT, String)>]
        def encode(characters)
          [
            [
              FULL_FONT,
              characters.map { |c|
                check_bounds!(c)
                [cmap[c]].pack('n')
              }.join(''),
            ],
          ]
        end

        private

        attr_reader :cmap
        attr_reader :code_space_size
        attr_reader :code_space_max

        def check_bounds!(num)
          if num > code_space_max
            raise Error, "CID (#{num}) exceedes code space size"
          end
        end
      end

      # @param document [Prawn::Document]
      # @param name [String] font file path
      # @param options [Hash]
      # @option options :family [String]
      # @option options :style [Symbol]
      def initialize(document, name, options = {})
        super

        @ttf = read_ttf_file
        @subsets =
          if full_font_embedding
            FullFontSubsetsCollection.new(@ttf)
          else
            TTFunk::SubsetCollection.new(@ttf)
          end
        @italic_angle = nil

        @attributes = {}
        @bounding_boxes = {}
        @char_widths = {}
        @has_kerning_data = @ttf.kerning.exists? && @ttf.kerning.tables.any?

        @ascender = Integer(@ttf.ascent * scale_factor)
        @descender = Integer(@ttf.descent * scale_factor)
        @line_gap = Integer(@ttf.line_gap * scale_factor)
      end

      # Compute width of a string at the specified size, optionally with kerning
      # applied.
      #
      # @param string [String] *must* be encoded as UTF-8
      # @param options [Hash{Symbol => any}]
      # @option options :size [Number]
      # @option options :kerning [Boolean] (false)
      # @return [Number]
      def compute_width_of(string, options = {})
        scale = (options[:size] || size) / 1000.0
        if options[:kerning]
          kern(string).reduce(0) { |s, r|
            if r.is_a?(Numeric)
              s - r
            else
              r.reduce(s) { |a, e| a + character_width_by_code(e) }
            end
          } * scale
        else
          string.codepoints.reduce(0) { |s, r|
            s + character_width_by_code(r)
          } * scale
        end
      end

      # The font bbox.
      #
      # @return [Array(Number, Number, Number, Number)]
      def bbox
        @bbox ||= @ttf.bbox.map { |i| Integer(i * scale_factor) }
      end

      # Does this font contain kerning data.
      #
      # @return [Boolean]
      def has_kerning_data? # rubocop: disable Naming/PredicateName
        @has_kerning_data
      end

      # Perform any changes to the string that need to happen before it is
      # rendered to the canvas. Returns an array of subset "chunks", where the
      # even-numbered indices are the font subset number, and the following
      # entry element is either a string or an array (for kerned text).
      #
      # @param text [String] must be in UTF-8 encoding
      # @param options [Hash{Symbol => any}]
      # @option options :kerning [Boolean]
      # @return [Array<Array(0, (String, Array)>]
      def encode_text(text, options = {})
        text = text.chomp

        if options[:kerning]
          last_subset = nil
          kern(text).reduce([]) do |result, element|
            if element.is_a?(Numeric)
              unless result.last[1].is_a?(Array)
                result.last[1] = [result.last[1]]
              end
              result.last[1] << element
              result
            else
              encoded = @subsets.encode(element)

              if encoded.first[0] == last_subset
                result.last[1] << encoded.first[1]
                encoded.shift
              end

              if encoded.any?
                last_subset = encoded.last[0]
                result + encoded
              else
                result
              end
            end
          end
        else
          @subsets.encode(text.unpack('U*'))
        end
      end

      # Base name of the font.
      #
      # @return [String]
      def basename
        @basename ||= @ttf.name.postscript_name
      end

      # @devnote not sure how to compute this for true-type fonts...
      #
      # @private
      # @return [Number]
      def stem_v
        0
      end

      # @private
      # @return [Number]
      def italic_angle
        return @italic_angle if @italic_angle

        if @ttf.postscript.exists?
          raw = @ttf.postscript.italic_angle
          hi = raw >> 16
          low = raw & 0xFF
          hi = -((hi ^ 0xFFFF) + 1) if hi & 0x8000 != 0
          @italic_angle = Float("#{hi}.#{low}")
        else
          @italic_angle = 0
        end

        @italic_angle
      end

      # @private
      # @return [Number]
      def cap_height
        @cap_height ||=
          begin
            height = (@ttf.os2.exists? && @ttf.os2.cap_height) || 0
            height.zero? ? @ascender : height
          end
      end

      # @private
      # @return [number]
      def x_height
        # FIXME: seems like if os2 table doesn't exist, we could
        # just find the height of the lower-case 'x' glyph?
        (@ttf.os2.exists? && @ttf.os2.x_height) || 0
      end

      # @private
      # @return [Number]
      def family_class
        @family_class ||= ((@ttf.os2.exists? && @ttf.os2.family_class) || 0) >> 8
      end

      # @private
      # @return [Boolean]
      def serif?
        @serif ||= [1, 2, 3, 4, 5, 7].include?(family_class)
      end

      # @private
      # @return [Boolean]
      def script?
        @script ||= family_class == 10
      end

      # @private
      # @return [Integer]
      def pdf_flags
        @pdf_flags ||=
          begin
            flags = 0
            flags |= 0x0001 if @ttf.postscript.fixed_pitch?
            flags |= 0x0002 if serif?
            flags |= 0x0008 if script?
            flags |= 0x0040 if italic_angle != 0
            # Assume the font contains at least some non-latin characters
            flags | 0x0004
          end
      end

      # Normlize text to a compatible encoding.
      #
      # @param text [String]
      # @return [String]
      def normalize_encoding(text)
        text.encode(::Encoding::UTF_8)
      rescue StandardError
        raise Prawn::Errors::IncompatibleStringEncoding,
          "Encoding #{text.encoding} can not be transparently converted to UTF-8. " \
            'Please ensure the encoding of the string you are attempting to use is set correctly'
      end

      # Encode text to UTF-8.
      #
      # @param text [String]
      # @return [String]
      def to_utf8(text)
        text.encode('UTF-8')
      end

      # Does this font has a glyph for the character?
      #
      # @param char [String]
      # @return [Boolean]
      def glyph_present?(char)
        code = char.codepoints.first
        cmap[code].positive?
      end

      # Returns the number of characters in `str` (a UTF-8-encoded string).
      #
      # @param str [String]
      # @return [Integer]
      def character_count(str)
        str.length
      end

      private

      def cmap
        (@cmap ||= @ttf.cmap.unicode.first) || raise(NoUnicodeCMap.new(font: name))
      end

      # +string+ must be UTF8-encoded.
      #
      # Returns an array. If an element is a numeric, it represents the
      # kern amount to inject at that position. Otherwise, the element
      # is an array of UTF-16 characters.
      def kern(string)
        a = []

        string.each_codepoint do |r|
          if a.empty?
            a << [r]
          elsif (kern = kern_pairs_table[[cmap[a.last.last], cmap[r]]])
            kern *= scale_factor
            a << -kern << [r]
          else
            a.last << r
          end
        end

        a
      end

      def kern_pairs_table
        @kern_pairs_table ||=
          if has_kerning_data?
            @ttf.kerning.tables.first.pairs
          else
            {}
          end
      end

      def hmtx
        @hmtx ||= @ttf.horizontal_metrics
      end

      def character_width_by_code(code)
        return 0 unless cmap[code]

        # Some TTF fonts have nonzero widths for \n (UTF-8 / ASCII code: 10).
        # Patch around this as we'll never be drawing a newline with a width.
        return 0.0 if code == 10

        @char_widths[code] ||= Integer(hmtx.widths[cmap[code]] * scale_factor)
      end

      def scale_factor
        @scale_factor ||= 1000.0 / @ttf.header.units_per_em
      end

      def register(subset)
        temp_name = @ttf.name.postscript_name.delete("\0").to_sym
        ref = @document.ref!(Type: :Font, BaseFont: temp_name)

        # Embed the font metrics in the document after everything has been
        # drawn, just before the document is emitted.
        @document.renderer.before_render { |_doc| embed(ref, subset) }

        ref
      end

      def embed(reference, subset)
        if full_font_embedding
          embed_full_font(reference)
        else
          embed_subset(reference, subset)
        end
      end

      def embed_subset(reference, subset)
        font = TTFunk::File.new(@subsets[subset].encode)
        unicode_mapping = @subsets[subset].to_unicode_map
        embed_simple_font(reference, font, unicode_mapping)
      end

      def embed_simple_font(reference, font, unicode_mapping)
        if font_type(font) == :unknown
          raise Error, %(Simple font embedding is not uspported for font "#{font.name}.")
        end

        true_type = font_type(font) == :true_type
        open_type = font_type(font) == :open_type

        # empirically, it looks like Adobe Reader will not display fonts
        # if their font name is more than 33 bytes long. Strange. But true.
        basename = font.name.postscript_name[0, 33].delete("\0")

        raise NoPostscriptName.new(font: font) if basename.nil?

        fontfile = @document.ref!({})
        fontfile.data[:Length1] = font.contents.size
        fontfile.stream << font.contents.string
        fontfile.stream.compress! if @document.compression_enabled?

        descriptor = @document.ref!(
          Type: :FontDescriptor,
          FontName: basename.to_sym,
          FontBBox: bbox,
          Flags: pdf_flags,
          StemV: stem_v,
          ItalicAngle: italic_angle,
          Ascent: @ascender,
          Descent: @descender,
          CapHeight: cap_height,
          XHeight: x_height,
        )

        first_char, last_char = unicode_mapping.keys.minmax
        hmtx = font.horizontal_metrics
        widths =
          (first_char..last_char).map { |code|
            if unicode_mapping.key?(code)
              gid = font.cmap.tables.first.code_map[code]
              Integer(hmtx.widths[gid] * scale_factor)
            else
              # These characters are not in the document so we don't ever use
              # these values but we need to encode them so let's use as little
              # sapce as possible.
              0
            end
          }

        # It would be nice to have Encoding set for the macroman subsets,
        # and only do a ToUnicode cmap for non-encoded unicode subsets.
        # However, apparently Adobe Reader won't render MacRoman encoded
        # subsets if original font contains unicode characters. (It has to
        # be some flag or something that ttfunk is simply copying over...
        # but I can't figure out which flag that is.)
        #
        # For now, it's simplest to just create a unicode cmap for every font.
        # It offends my inner purist, but it'll do.

        to_unicode = @document.ref!({})
        to_unicode << ToUnicodeCMap.new(unicode_mapping).generate
        to_unicode.stream.compress! if @document.compression_enabled?

        reference.data.update(
          BaseFont: basename.to_sym,
          FontDescriptor: descriptor,
          FirstChar: first_char,
          LastChar: last_char,
          Widths: @document.ref!(widths),
          ToUnicode: to_unicode,
        )

        if true_type
          reference.data.update(Subtype: :TrueType)
          descriptor.data.update(FontFile2: fontfile)
        elsif open_type
          @document.renderer.min_version(1.6)
          reference.data.update(Subtype: :Type1)
          descriptor.data.update(FontFile3: fontfile)
          fontfile.data.update(Subtype: :OpenType)
        end
      end

      def embed_full_font(reference)
        embed_composite_font(reference, @ttf)
      end

      def embed_composite_font(reference, font)
        if font_type(font) == :unknown
          raise Error, %(Composite font embedding is not uspported for font "#{font.name}.")
        end

        true_type = font_type(font) == :true_type
        open_type = font_type(font) == :open_type

        fontfile = @document.ref!({})
        fontfile.data[:Length1] = font.contents.size if true_type
        fontfile.data[:Subtype] = :CIDFontType0C if open_type
        fontfile.stream << font.contents.string
        fontfile.stream.compress! if @document.compression_enabled?

        # empirically, it looks like Adobe Reader will not display fonts
        # if their font name is more than 33 bytes long. Strange. But true.
        basename = font.name.postscript_name[0, 33].delete("\0")

        descriptor = @document.ref!(
          Type: :FontDescriptor,
          FontName: basename.to_sym,
          FontBBox: bbox,
          Flags: pdf_flags,
          StemV: stem_v,
          ItalicAngle: italic_angle,
          Ascent: @ascender,
          Descent: @descender,
          CapHeight: cap_height,
          XHeight: x_height,
        )
        descriptor.data[:FontFile2] = fontfile if true_type
        descriptor.data[:FontFile3] = fontfile if open_type

        to_unicode = @document.ref!({})
        to_unicode << ToUnicodeCMap.new(
          font.cmap.unicode.first
          .code_map
          .reject { |cid, gid| gid.zero? || (0xd800..0xdfff).cover?(cid) }
          .invert
          .sort.to_h,
          2, # Identity-H is a 2-byte encoding
        ).generate
        to_unicode.stream.compress! if @document.compression_enabled?

        widths =
          font.horizontal_metrics.widths.map { |w| (w * scale_factor).round }

        child_font = @document.ref!(
          Type: :Font,
          BaseFont: basename.to_sym,
          CIDSystemInfo: {
            Registry: 'Adobe',
            Ordering: 'Identity',
            Supplement: 0,
          },
          FontDescriptor: descriptor,
          W: [0, widths],
        )
        if true_type
          child_font.data.update(
            Subtype: :CIDFontType2,
            CIDToGIDMap: :Identity,
          )
        end
        if open_type
          child_font.data[:Subtype] = :CIDFontType0
        end

        reference.data.update(
          Subtype: :Type0,
          BaseFont: basename.to_sym,
          Encoding: :'Identity-H',
          DescendantFonts: [child_font],
          ToUnicode: to_unicode,
        )
      end

      def font_type(font)
        if font.directory.tables.key?('glyf')
          :true_type
        elsif font.directory.tables.key?('CFF ')
          :open_type
        else
          :unknown
        end
      end

      def read_ttf_file
        TTFunk::File.open(@name)
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# prawn/font/ttf.rb : Implements AFM font support for Prawn
#
# Copyright May 2008, Gregory Brown / James Healy / Jamis Buck
# All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.

# frozen_string_literal: true

module Prawn
  module Fonts
    # This class generates ToUnicode CMap for embedde TrueType/OpenType fonts.
    # It's a separate format and is somewhat complicated so it has its own
    # place.
    #
    # @private
    class ToUnicodeCMap
      # mapping is expected to be a hash with keys being character codes (in
      # broad sense, as used in the showing operation strings) and values being
      # Unicode code points.
      def initialize(mapping, code_space_size = nil)
        @mapping = mapping
        @code_space_size = code_space_size
      end

      # Generate CMap.
      #
      # @return [String]
      def generate
        chunks = []

        # Header
        chunks << <<~HEADER.chomp
          /CIDInit /ProcSet findresource begin
          12 dict begin
          begincmap
          /CIDSystemInfo 3 dict dup begin
            /Registry (Adobe) def
            /Ordering (UCS) def
            /Supplement 0 def
          end def
          /CMapName /Adobe-Identity-UCS def
          /CMapType 2 def
        HEADER

        max_glyph_index = mapping.keys.max
        # Range
        code_space_size = (max_glyph_index.bit_length / 8.0).ceil

        used_code_space_size = @code_space_size || code_space_size

        # In CMap codespaces are not sequentional, they're ranges in
        # a multi-dimentional space. Each byte is considered separately. So we
        # have to maximally extend the lower bytes in order to allow for
        # continuos mapping.
        # We only keep the highest byte because usually it's lower than
        # maximally allowed and we don't want to cover that unused space.
        code_space_max = max_glyph_index | ('ff' * (code_space_size - 1)).to_i(16)

        chunks << '1 begincodespacerange'
        chunks << format("<%0#{used_code_space_size * 2}X><%0#{used_code_space_size * 2}X>", 0, code_space_max)
        chunks << 'endcodespacerange'

        # Mapping
        all_spans = mapping_spans(mapping.reject { |gid, cid| gid.zero? || (0xd800..0xdfff).cover?(cid) })

        short_spans, long_spans = all_spans.partition { |span| span[0] == :short }

        long_spans
          .each_slice(100) do |spans|
            chunks << "#{spans.length} beginbfrange"

            spans.each do |type, span|
              # rubocop: disable Lint/FormatParameterMismatch # false positive
              case type
              when :fully_sorted
                chunks << format(
                  "<%0#{code_space_size * 2}X><%0#{code_space_size * 2}X><%s>",
                  span.first[0],
                  span.last[0],
                  span.first[1].chr(::Encoding::UTF_16BE).unpack1('H*'),
                )
              when :index_sorted
                chunks << format(
                  "<%0#{code_space_size * 2}X><%0#{code_space_size * 2}X>[%s]",
                  span.first[0],
                  span.last[0],
                  span.map { |_, cid| "<#{cid.chr(::Encoding::UTF_16BE).unpack1('H*')}>" }.join(''),
                )
              end
              # rubocop: enable Lint/FormatParameterMismatch
            end

            chunks << 'endbfrange'
          end

        short_spans
          .map { |_type, slice| slice.flatten(1) }
          .each_slice(100) do |mapping|
            chunks << "#{mapping.length} beginbfchar"
            chunks.concat(
              mapping.map { |(gid, cid)|
                # rubocop: disable Lint/FormatParameterMismatch # false positive
                format(
                  "<%0#{code_space_size * 2}X><%s>",
                  gid,
                  cid.chr(::Encoding::UTF_16BE).unpack1('H*'),
                )
                # rubocop: enable Lint/FormatParameterMismatch
              },
            )
            chunks << 'endbfchar'
          end

        # Footer
        chunks << <<~FOOTER.chomp
          endcmap
          CMapName currentdict /CMap defineresource pop
          end
          end
        FOOTER

        chunks.join("\n")
      end

      private

      attr_reader :mapping

      attr_reader :cmap
      attr_reader :code_space_size
      attr_reader :code_space_max

      def mapping_spans(mapping)
        mapping
          .sort
          .slice_when { |a, b| (b[0] - a[0]) != 1 } # Slice at key discontinuity
          .flat_map { |slice|
            if slice.length == 1
              [[:short, slice]]
            else
              continuous_slices, discontinuous_slices =
                slice
                  .slice_when { |a, b| b[1] - a[1] != 1 } # Slice at value discontinuity
                  .partition { |subslice| subslice.length > 1 }

              discontinuous_slices
                .flatten(1) # Join together
                .slice_when { |a, b| (b[0] - a[0]) != 1 } # Slice at key discontinuity, again
                .map { |span| span.length > 1 ? [:index_sorted, span] : [:short, slice] } +
                continuous_slices.map { |span| [:fully_sorted, span] }
            end
          } # rubocop: disable Style/MultilineBlockChain
          .sort_by { |span| span[1][0][0] } # Sort span start key
      end
    end
  end
end


module Prawn
  module Fonts
    # TrueType font.
    #
    # @note You shouldn't use this class directly.
    class TTF
      # TrueType font error.
      class Error < StandardError
        # @private
        DEFAULT_MESSAGE = 'TTF font error'

        # @private
        MESSAGE_WITH_FONT = 'TTF font error in font %<font>s'

        def initialize(message = DEFAULT_MESSAGE, font: nil)
          if font && message == DEFAULT_MESSAGE
            super(format(MESSAGE_WITH_FONT, font: font))
          else
            super(message)
          end
        end
      end

      # Signals absence of a Unicode character map in the font.
      class NoUnicodeCMap < Error
        # @private
        DEFAULT_MESSAGE = 'No unicode cmap found in font'

        # @private
        MESSAGE_WITH_FONT = 'No unicode cmap found in font %<font>s'
      end

      # Signals absense of a PostScript font name.
      class NoPostscriptName < Error
        # @private
        DEFAULT_MESSAGE = 'Can not detect a postscript name'

        # @private
        MESSAGE_WITH_FONT = 'Can not detect a postscript name in font %<font>s'
      end

      # TTFunk font.
      # @return [TTFunk::File]
      attr_reader :ttf
      attr_reader :subsets

      # Does this font support Unicode?
      #
      # @return [true]
      def unicode?
        true
      end

      # An adapter for subset collection to represent a full font.
      #
      # @private
      class FullFontSubsetsCollection
        FULL_FONT = Object.new.tap do |obj|
          obj.singleton_class.define_method(:inspect) do
            super().insert(-2, ' FULL_FONT')
          end
        end.freeze

        def initialize(original)
          @original = original

          (@cmap ||= original.cmap.unicode.first) || raise(NoUnicodeCMap.new(font: name))

          @code_space_size =
            case cmap.code_map.keys.max
            when 0..0xff then 1
            when 0x100..0xffff then 2
            when 0x10000..0xffffff then 3
            else
              4
            end

          # Codespaces are not sequentional, they're ranges in
          # a multi-dimentional space. Each byte is considered separately. So we
          # have to maximally extend the lower two bytes in order to allow for
          # continuos Unicode mapping.
          # We only keep the highest byte because Unicode only goes to 1FFFFF
          # and fonts usually cover even less of the space. We don't want to
          # list all those unmapped charac codes here.
          @code_space_max = cmap.code_map.keys.max | ('ff' * (code_space_size - 1)).to_i(16)
        end

        # Encode characters.
        #
        # @return [Array<Array(FULL_FONT, String)>]
        def encode(characters)
          [
            [
              FULL_FONT,
              characters.map { |c|
                check_bounds!(c)
                [cmap[c]].pack('n')
              }.join(''),
            ],
          ]
        end

        private

        attr_reader :cmap
        attr_reader :code_space_size
        attr_reader :code_space_max

        def check_bounds!(num)
          if num > code_space_max
            raise Error, "CID (#{num}) exceedes code space size"
          end
        end
      end

      # @param document [Prawn::Document]
      # @param name [String] font file path
      # @param options [Hash]
      # @option options :family [String]
      # @option options :style [Symbol]
      def initialize(document, name, options = {})
        super

        @ttf = read_ttf_file
        @subsets =
          if full_font_embedding
            FullFontSubsetsCollection.new(@ttf)
          else
            TTFunk::SubsetCollection.new(@ttf)
          end
        @italic_angle = nil

        @attributes = {}
        @bounding_boxes = {}
        @char_widths = {}
        @has_kerning_data = @ttf.kerning.exists? && @ttf.kerning.tables.any?

        @ascender = Integer(@ttf.ascent * scale_factor)
        @descender = Integer(@ttf.descent * scale_factor)
        @line_gap = Integer(@ttf.line_gap * scale_factor)
      end

      # Compute width of a string at the specified size, optionally with kerning
      # applied.
      #
      # @param string [String] *must* be encoded as UTF-8
      # @param options [Hash{Symbol => any}]
      # @option options :size [Number]
      # @option options :kerning [Boolean] (false)
      # @return [Number]
      def compute_width_of(string, options = {})
        scale = (options[:size] || size) / 1000.0
        if options[:kerning]
          kern(string).reduce(0) { |s, r|
            if r.is_a?(Numeric)
              s - r
            else
              r.reduce(s) { |a, e| a + character_width_by_code(e) }
            end
          } * scale
        else
          string.codepoints.reduce(0) { |s, r|
            s + character_width_by_code(r)
          } * scale
        end
      end

      # The font bbox.
      #
      # @return [Array(Number, Number, Number, Number)]
      def bbox
        @bbox ||= @ttf.bbox.map { |i| Integer(i * scale_factor) }
      end

      # Does this font contain kerning data.
      #
      # @return [Boolean]
      def has_kerning_data? # rubocop: disable Naming/PredicateName
        @has_kerning_data
      end

      # Perform any changes to the string that need to happen before it is
      # rendered to the canvas. Returns an array of subset "chunks", where the
      # even-numbered indices are the font subset number, and the following
      # entry element is either a string or an array (for kerned text).
      #
      # @param text [String] must be in UTF-8 encoding
      # @param options [Hash{Symbol => any}]
      # @option options :kerning [Boolean]
      # @return [Array<Array(0, (String, Array)>]
      def encode_text(text, options = {})
        text = text.chomp

        if options[:kerning]
          last_subset = nil
          kern(text).reduce([]) do |result, element|
            if element.is_a?(Numeric)
              unless result.last[1].is_a?(Array)
                result.last[1] = [result.last[1]]
              end
              result.last[1] << element
              result
            else
              encoded = @subsets.encode(element)

              if encoded.first[0] == last_subset
                result.last[1] << encoded.first[1]
                encoded.shift
              end

              if encoded.any?
                last_subset = encoded.last[0]
                result + encoded
              else
                result
              end
            end
          end
        else
          @subsets.encode(text.unpack('U*'))
        end
      end

      # Base name of the font.
      #
      # @return [String]
      def basename
        @basename ||= @ttf.name.postscript_name
      end

      # @devnote not sure how to compute this for true-type fonts...
      #
      # @private
      # @return [Number]
      def stem_v
        0
      end

      # @private
      # @return [Number]
      def italic_angle
        return @italic_angle if @italic_angle

        if @ttf.postscript.exists?
          raw = @ttf.postscript.italic_angle
          hi = raw >> 16
          low = raw & 0xFF
          hi = -((hi ^ 0xFFFF) + 1) if hi & 0x8000 != 0
          @italic_angle = Float("#{hi}.#{low}")
        else
          @italic_angle = 0
        end

        @italic_angle
      end

      # @private
      # @return [Number]
      def cap_height
        @cap_height ||=
          begin
            height = (@ttf.os2.exists? && @ttf.os2.cap_height) || 0
            height.zero? ? @ascender : height
          end
      end

      # @private
      # @return [number]
      def x_height
        # FIXME: seems like if os2 table doesn't exist, we could
        # just find the height of the lower-case 'x' glyph?
        (@ttf.os2.exists? && @ttf.os2.x_height) || 0
      end

      # @private
      # @return [Number]
      def family_class
        @family_class ||= ((@ttf.os2.exists? && @ttf.os2.family_class) || 0) >> 8
      end

      # @private
      # @return [Boolean]
      def serif?
        @serif ||= [1, 2, 3, 4, 5, 7].include?(family_class)
      end

      # @private
      # @return [Boolean]
      def script?
        @script ||= family_class == 10
      end

      # @private
      # @return [Integer]
      def pdf_flags
        @pdf_flags ||=
          begin
            flags = 0
            flags |= 0x0001 if @ttf.postscript.fixed_pitch?
            flags |= 0x0002 if serif?
            flags |= 0x0008 if script?
            flags |= 0x0040 if italic_angle != 0
            # Assume the font contains at least some non-latin characters
            flags | 0x0004
          end
      end

      # Normlize text to a compatible encoding.
      #
      # @param text [String]
      # @return [String]
      def normalize_encoding(text)
        text.encode(::Encoding::UTF_8)
      rescue StandardError
        raise Prawn::Errors::IncompatibleStringEncoding,
          "Encoding #{text.encoding} can not be transparently converted to UTF-8. " \
            'Please ensure the encoding of the string you are attempting to use is set correctly'
      end

      # Encode text to UTF-8.
      #
      # @param text [String]
      # @return [String]
      def to_utf8(text)
        text.encode('UTF-8')
      end

      # Does this font has a glyph for the character?
      #
      # @param char [String]
      # @return [Boolean]
      def glyph_present?(char)
        code = char.codepoints.first
        cmap[code].positive?
      end

      # Returns the number of characters in `str` (a UTF-8-encoded string).
      #
      # @param str [String]
      # @return [Integer]
      def character_count(str)
        str.length
      end

      private

      def cmap
        (@cmap ||= @ttf.cmap.unicode.first) || raise(NoUnicodeCMap.new(font: name))
      end

      # +string+ must be UTF8-encoded.
      #
      # Returns an array. If an element is a numeric, it represents the
      # kern amount to inject at that position. Otherwise, the element
      # is an array of UTF-16 characters.
      def kern(string)
        a = []

        string.each_codepoint do |r|
          if a.empty?
            a << [r]
          elsif (kern = kern_pairs_table[[cmap[a.last.last], cmap[r]]])
            kern *= scale_factor
            a << -kern << [r]
          else
            a.last << r
          end
        end

        a
      end

      def kern_pairs_table
        @kern_pairs_table ||=
          if has_kerning_data?
            @ttf.kerning.tables.first.pairs
          else
            {}
          end
      end

      def hmtx
        @hmtx ||= @ttf.horizontal_metrics
      end

      def character_width_by_code(code)
        return 0 unless cmap[code]

        # Some TTF fonts have nonzero widths for \n (UTF-8 / ASCII code: 10).
        # Patch around this as we'll never be drawing a newline with a width.
        return 0.0 if code == 10

        @char_widths[code] ||= Integer(hmtx.widths[cmap[code]] * scale_factor)
      end

      def scale_factor
        @scale_factor ||= 1000.0 / @ttf.header.units_per_em
      end

      def register(subset)
        temp_name = @ttf.name.postscript_name.delete("\0").to_sym
        ref = @document.ref!(Type: :Font, BaseFont: temp_name)

        # Embed the font metrics in the document after everything has been
        # drawn, just before the document is emitted.
        @document.renderer.before_render { |_doc| embed(ref, subset) }

        ref
      end

      def embed(reference, subset)
        if full_font_embedding
          embed_full_font(reference)
        else
          embed_subset(reference, subset)
        end
      end

      def embed_subset(reference, subset)
        font = TTFunk::File.new(@subsets[subset].encode)
        unicode_mapping = @subsets[subset].to_unicode_map
        embed_simple_font(reference, font, unicode_mapping)
      end

      def embed_simple_font(reference, font, unicode_mapping)
        if font_type(font) == :unknown
          raise Error, %(Simple font embedding is not uspported for font "#{font.name}.")
        end

        true_type = font_type(font) == :true_type
        open_type = font_type(font) == :open_type

        # empirically, it looks like Adobe Reader will not display fonts
        # if their font name is more than 33 bytes long. Strange. But true.
        basename = font.name.postscript_name[0, 33].delete("\0")

        raise NoPostscriptName.new(font: font) if basename.nil?

        fontfile = @document.ref!({})
        fontfile.data[:Length1] = font.contents.size
        fontfile.stream << font.contents.string
        fontfile.stream.compress! if @document.compression_enabled?

        descriptor = @document.ref!(
          Type: :FontDescriptor,
          FontName: basename.to_sym,
          FontBBox: bbox,
          Flags: pdf_flags,
          StemV: stem_v,
          ItalicAngle: italic_angle,
          Ascent: @ascender,
          Descent: @descender,
          CapHeight: cap_height,
          XHeight: x_height,
        )

        first_char, last_char = unicode_mapping.keys.minmax
        hmtx = font.horizontal_metrics
        widths =
          (first_char..last_char).map { |code|
            if unicode_mapping.key?(code)
              gid = font.cmap.tables.first.code_map[code]
              Integer(hmtx.widths[gid] * scale_factor)
            else
              # These characters are not in the document so we don't ever use
              # these values but we need to encode them so let's use as little
              # sapce as possible.
              0
            end
          }

        # It would be nice to have Encoding set for the macroman subsets,
        # and only do a ToUnicode cmap for non-encoded unicode subsets.
        # However, apparently Adobe Reader won't render MacRoman encoded
        # subsets if original font contains unicode characters. (It has to
        # be some flag or something that ttfunk is simply copying over...
        # but I can't figure out which flag that is.)
        #
        # For now, it's simplest to just create a unicode cmap for every font.
        # It offends my inner purist, but it'll do.

        to_unicode = @document.ref!({})
        to_unicode << ToUnicodeCMap.new(unicode_mapping).generate
        to_unicode.stream.compress! if @document.compression_enabled?

        reference.data.update(
          BaseFont: basename.to_sym,
          FontDescriptor: descriptor,
          FirstChar: first_char,
          LastChar: last_char,
          Widths: @document.ref!(widths),
          ToUnicode: to_unicode,
        )

        if true_type
          reference.data.update(Subtype: :TrueType)
          descriptor.data.update(FontFile2: fontfile)
        elsif open_type
          @document.renderer.min_version(1.6)
          reference.data.update(Subtype: :Type1)
          descriptor.data.update(FontFile3: fontfile)
          fontfile.data.update(Subtype: :OpenType)
        end
      end

      def embed_full_font(reference)
        embed_composite_font(reference, @ttf)
      end

      def embed_composite_font(reference, font)
        if font_type(font) == :unknown
          raise Error, %(Composite font embedding is not uspported for font "#{font.name}.")
        end

        true_type = font_type(font) == :true_type
        open_type = font_type(font) == :open_type

        fontfile = @document.ref!({})
        fontfile.data[:Length1] = font.contents.size if true_type
        fontfile.data[:Subtype] = :CIDFontType0C if open_type
        fontfile.stream << font.contents.string
        fontfile.stream.compress! if @document.compression_enabled?

        # empirically, it looks like Adobe Reader will not display fonts
        # if their font name is more than 33 bytes long. Strange. But true.
        basename = font.name.postscript_name[0, 33].delete("\0")

        descriptor = @document.ref!(
          Type: :FontDescriptor,
          FontName: basename.to_sym,
          FontBBox: bbox,
          Flags: pdf_flags,
          StemV: stem_v,
          ItalicAngle: italic_angle,
          Ascent: @ascender,
          Descent: @descender,
          CapHeight: cap_height,
          XHeight: x_height,
        )
        descriptor.data[:FontFile2] = fontfile if true_type
        descriptor.data[:FontFile3] = fontfile if open_type

        to_unicode = @document.ref!({})
        to_unicode << ToUnicodeCMap.new(
          font.cmap.unicode.first
          .code_map
          .reject { |cid, gid| gid.zero? || (0xd800..0xdfff).cover?(cid) }
          .invert
          .sort.to_h,
          2, # Identity-H is a 2-byte encoding
        ).generate
        to_unicode.stream.compress! if @document.compression_enabled?

        widths =
          font.horizontal_metrics.widths.map { |w| (w * scale_factor).round }

        child_font = @document.ref!(
          Type: :Font,
          BaseFont: basename.to_sym,
          CIDSystemInfo: {
            Registry: 'Adobe',
            Ordering: 'Identity',
            Supplement: 0,
          },
          FontDescriptor: descriptor,
          W: [0, widths],
        )
        if true_type
          child_font.data.update(
            Subtype: :CIDFontType2,
            CIDToGIDMap: :Identity,
          )
        end
        if open_type
          child_font.data[:Subtype] = :CIDFontType0
        end

        reference.data.update(
          Subtype: :Type0,
          BaseFont: basename.to_sym,
          Encoding: :'Identity-H',
          DescendantFonts: [child_font],
          ToUnicode: to_unicode,
        )
      end

      def font_type(font)
        if font.directory.tables.key?('glyf')
          :true_type
        elsif font.directory.tables.key?('CFF ')
          :open_type
        else
          :unknown
        end
      end

      def read_ttf_file
        TTFunk::File.open(@name)
      end
    end
  end
end


module Prawn
  module Fonts
    # DFONT font. DFONT is a bunch of TrueType fonts in a single file.
    #
    # @note You shouldn't use this class directly.
    class DFont < TTF
      # Returns a list of the names of all named fonts in the given dfont file.
      # Note that fonts are not required to be named in a dfont file, so the
      # list may be empty even if the file does contain fonts. Also, note that
      # the list is returned in no particular order, so the first font in the
      # list is not necessarily the font at index 0 in the file.
      #
      # @param file [String]
      # @return [Array<String>]
      def self.named_fonts(file)
        TTFunk::ResourceFile.open(file) do |f|
          return f.resources_for('sfnt')
        end
      end

      # Returns the number of fonts contained in the dfont file.
      #
      # @param file [String]
      # @return [Integer]
      def self.font_count(file)
        TTFunk::ResourceFile.open(file) do |f|
          return f.map['sfnt'][:list].length
        end
      end

      private

      def read_ttf_file
        TTFunk::File.from_dfont(@name, @options[:font] || 0)
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# prawn/font/ttf.rb : Implements AFM font support for Prawn
#
# Copyright May 2008, Gregory Brown / James Healy / Jamis Buck
# All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.

# frozen_string_literal: true

module Prawn
  module Fonts
    # This class generates ToUnicode CMap for embedde TrueType/OpenType fonts.
    # It's a separate format and is somewhat complicated so it has its own
    # place.
    #
    # @private
    class ToUnicodeCMap
      # mapping is expected to be a hash with keys being character codes (in
      # broad sense, as used in the showing operation strings) and values being
      # Unicode code points.
      def initialize(mapping, code_space_size = nil)
        @mapping = mapping
        @code_space_size = code_space_size
      end

      # Generate CMap.
      #
      # @return [String]
      def generate
        chunks = []

        # Header
        chunks << <<~HEADER.chomp
          /CIDInit /ProcSet findresource begin
          12 dict begin
          begincmap
          /CIDSystemInfo 3 dict dup begin
            /Registry (Adobe) def
            /Ordering (UCS) def
            /Supplement 0 def
          end def
          /CMapName /Adobe-Identity-UCS def
          /CMapType 2 def
        HEADER

        max_glyph_index = mapping.keys.max
        # Range
        code_space_size = (max_glyph_index.bit_length / 8.0).ceil

        used_code_space_size = @code_space_size || code_space_size

        # In CMap codespaces are not sequentional, they're ranges in
        # a multi-dimentional space. Each byte is considered separately. So we
        # have to maximally extend the lower bytes in order to allow for
        # continuos mapping.
        # We only keep the highest byte because usually it's lower than
        # maximally allowed and we don't want to cover that unused space.
        code_space_max = max_glyph_index | ('ff' * (code_space_size - 1)).to_i(16)

        chunks << '1 begincodespacerange'
        chunks << format("<%0#{used_code_space_size * 2}X><%0#{used_code_space_size * 2}X>", 0, code_space_max)
        chunks << 'endcodespacerange'

        # Mapping
        all_spans = mapping_spans(mapping.reject { |gid, cid| gid.zero? || (0xd800..0xdfff).cover?(cid) })

        short_spans, long_spans = all_spans.partition { |span| span[0] == :short }

        long_spans
          .each_slice(100) do |spans|
            chunks << "#{spans.length} beginbfrange"

            spans.each do |type, span|
              # rubocop: disable Lint/FormatParameterMismatch # false positive
              case type
              when :fully_sorted
                chunks << format(
                  "<%0#{code_space_size * 2}X><%0#{code_space_size * 2}X><%s>",
                  span.first[0],
                  span.last[0],
                  span.first[1].chr(::Encoding::UTF_16BE).unpack1('H*'),
                )
              when :index_sorted
                chunks << format(
                  "<%0#{code_space_size * 2}X><%0#{code_space_size * 2}X>[%s]",
                  span.first[0],
                  span.last[0],
                  span.map { |_, cid| "<#{cid.chr(::Encoding::UTF_16BE).unpack1('H*')}>" }.join(''),
                )
              end
              # rubocop: enable Lint/FormatParameterMismatch
            end

            chunks << 'endbfrange'
          end

        short_spans
          .map { |_type, slice| slice.flatten(1) }
          .each_slice(100) do |mapping|
            chunks << "#{mapping.length} beginbfchar"
            chunks.concat(
              mapping.map { |(gid, cid)|
                # rubocop: disable Lint/FormatParameterMismatch # false positive
                format(
                  "<%0#{code_space_size * 2}X><%s>",
                  gid,
                  cid.chr(::Encoding::UTF_16BE).unpack1('H*'),
                )
                # rubocop: enable Lint/FormatParameterMismatch
              },
            )
            chunks << 'endbfchar'
          end

        # Footer
        chunks << <<~FOOTER.chomp
          endcmap
          CMapName currentdict /CMap defineresource pop
          end
          end
        FOOTER

        chunks.join("\n")
      end

      private

      attr_reader :mapping

      attr_reader :cmap
      attr_reader :code_space_size
      attr_reader :code_space_max

      def mapping_spans(mapping)
        mapping
          .sort
          .slice_when { |a, b| (b[0] - a[0]) != 1 } # Slice at key discontinuity
          .flat_map { |slice|
            if slice.length == 1
              [[:short, slice]]
            else
              continuous_slices, discontinuous_slices =
                slice
                  .slice_when { |a, b| b[1] - a[1] != 1 } # Slice at value discontinuity
                  .partition { |subslice| subslice.length > 1 }

              discontinuous_slices
                .flatten(1) # Join together
                .slice_when { |a, b| (b[0] - a[0]) != 1 } # Slice at key discontinuity, again
                .map { |span| span.length > 1 ? [:index_sorted, span] : [:short, slice] } +
                continuous_slices.map { |span| [:fully_sorted, span] }
            end
          } # rubocop: disable Style/MultilineBlockChain
          .sort_by { |span| span[1][0][0] } # Sort span start key
      end
    end
  end
end


module Prawn
  module Fonts
    # TrueType font.
    #
    # @note You shouldn't use this class directly.
    class TTF
      # TrueType font error.
      class Error < StandardError
        # @private
        DEFAULT_MESSAGE = 'TTF font error'

        # @private
        MESSAGE_WITH_FONT = 'TTF font error in font %<font>s'

        def initialize(message = DEFAULT_MESSAGE, font: nil)
          if font && message == DEFAULT_MESSAGE
            super(format(MESSAGE_WITH_FONT, font: font))
          else
            super(message)
          end
        end
      end

      # Signals absence of a Unicode character map in the font.
      class NoUnicodeCMap < Error
        # @private
        DEFAULT_MESSAGE = 'No unicode cmap found in font'

        # @private
        MESSAGE_WITH_FONT = 'No unicode cmap found in font %<font>s'
      end

      # Signals absense of a PostScript font name.
      class NoPostscriptName < Error
        # @private
        DEFAULT_MESSAGE = 'Can not detect a postscript name'

        # @private
        MESSAGE_WITH_FONT = 'Can not detect a postscript name in font %<font>s'
      end

      # TTFunk font.
      # @return [TTFunk::File]
      attr_reader :ttf
      attr_reader :subsets

      # Does this font support Unicode?
      #
      # @return [true]
      def unicode?
        true
      end

      # An adapter for subset collection to represent a full font.
      #
      # @private
      class FullFontSubsetsCollection
        FULL_FONT = Object.new.tap do |obj|
          obj.singleton_class.define_method(:inspect) do
            super().insert(-2, ' FULL_FONT')
          end
        end.freeze

        def initialize(original)
          @original = original

          (@cmap ||= original.cmap.unicode.first) || raise(NoUnicodeCMap.new(font: name))

          @code_space_size =
            case cmap.code_map.keys.max
            when 0..0xff then 1
            when 0x100..0xffff then 2
            when 0x10000..0xffffff then 3
            else
              4
            end

          # Codespaces are not sequentional, they're ranges in
          # a multi-dimentional space. Each byte is considered separately. So we
          # have to maximally extend the lower two bytes in order to allow for
          # continuos Unicode mapping.
          # We only keep the highest byte because Unicode only goes to 1FFFFF
          # and fonts usually cover even less of the space. We don't want to
          # list all those unmapped charac codes here.
          @code_space_max = cmap.code_map.keys.max | ('ff' * (code_space_size - 1)).to_i(16)
        end

        # Encode characters.
        #
        # @return [Array<Array(FULL_FONT, String)>]
        def encode(characters)
          [
            [
              FULL_FONT,
              characters.map { |c|
                check_bounds!(c)
                [cmap[c]].pack('n')
              }.join(''),
            ],
          ]
        end

        private

        attr_reader :cmap
        attr_reader :code_space_size
        attr_reader :code_space_max

        def check_bounds!(num)
          if num > code_space_max
            raise Error, "CID (#{num}) exceedes code space size"
          end
        end
      end

      # @param document [Prawn::Document]
      # @param name [String] font file path
      # @param options [Hash]
      # @option options :family [String]
      # @option options :style [Symbol]
      def initialize(document, name, options = {})
        super

        @ttf = read_ttf_file
        @subsets =
          if full_font_embedding
            FullFontSubsetsCollection.new(@ttf)
          else
            TTFunk::SubsetCollection.new(@ttf)
          end
        @italic_angle = nil

        @attributes = {}
        @bounding_boxes = {}
        @char_widths = {}
        @has_kerning_data = @ttf.kerning.exists? && @ttf.kerning.tables.any?

        @ascender = Integer(@ttf.ascent * scale_factor)
        @descender = Integer(@ttf.descent * scale_factor)
        @line_gap = Integer(@ttf.line_gap * scale_factor)
      end

      # Compute width of a string at the specified size, optionally with kerning
      # applied.
      #
      # @param string [String] *must* be encoded as UTF-8
      # @param options [Hash{Symbol => any}]
      # @option options :size [Number]
      # @option options :kerning [Boolean] (false)
      # @return [Number]
      def compute_width_of(string, options = {})
        scale = (options[:size] || size) / 1000.0
        if options[:kerning]
          kern(string).reduce(0) { |s, r|
            if r.is_a?(Numeric)
              s - r
            else
              r.reduce(s) { |a, e| a + character_width_by_code(e) }
            end
          } * scale
        else
          string.codepoints.reduce(0) { |s, r|
            s + character_width_by_code(r)
          } * scale
        end
      end

      # The font bbox.
      #
      # @return [Array(Number, Number, Number, Number)]
      def bbox
        @bbox ||= @ttf.bbox.map { |i| Integer(i * scale_factor) }
      end

      # Does this font contain kerning data.
      #
      # @return [Boolean]
      def has_kerning_data? # rubocop: disable Naming/PredicateName
        @has_kerning_data
      end

      # Perform any changes to the string that need to happen before it is
      # rendered to the canvas. Returns an array of subset "chunks", where the
      # even-numbered indices are the font subset number, and the following
      # entry element is either a string or an array (for kerned text).
      #
      # @param text [String] must be in UTF-8 encoding
      # @param options [Hash{Symbol => any}]
      # @option options :kerning [Boolean]
      # @return [Array<Array(0, (String, Array)>]
      def encode_text(text, options = {})
        text = text.chomp

        if options[:kerning]
          last_subset = nil
          kern(text).reduce([]) do |result, element|
            if element.is_a?(Numeric)
              unless result.last[1].is_a?(Array)
                result.last[1] = [result.last[1]]
              end
              result.last[1] << element
              result
            else
              encoded = @subsets.encode(element)

              if encoded.first[0] == last_subset
                result.last[1] << encoded.first[1]
                encoded.shift
              end

              if encoded.any?
                last_subset = encoded.last[0]
                result + encoded
              else
                result
              end
            end
          end
        else
          @subsets.encode(text.unpack('U*'))
        end
      end

      # Base name of the font.
      #
      # @return [String]
      def basename
        @basename ||= @ttf.name.postscript_name
      end

      # @devnote not sure how to compute this for true-type fonts...
      #
      # @private
      # @return [Number]
      def stem_v
        0
      end

      # @private
      # @return [Number]
      def italic_angle
        return @italic_angle if @italic_angle

        if @ttf.postscript.exists?
          raw = @ttf.postscript.italic_angle
          hi = raw >> 16
          low = raw & 0xFF
          hi = -((hi ^ 0xFFFF) + 1) if hi & 0x8000 != 0
          @italic_angle = Float("#{hi}.#{low}")
        else
          @italic_angle = 0
        end

        @italic_angle
      end

      # @private
      # @return [Number]
      def cap_height
        @cap_height ||=
          begin
            height = (@ttf.os2.exists? && @ttf.os2.cap_height) || 0
            height.zero? ? @ascender : height
          end
      end

      # @private
      # @return [number]
      def x_height
        # FIXME: seems like if os2 table doesn't exist, we could
        # just find the height of the lower-case 'x' glyph?
        (@ttf.os2.exists? && @ttf.os2.x_height) || 0
      end

      # @private
      # @return [Number]
      def family_class
        @family_class ||= ((@ttf.os2.exists? && @ttf.os2.family_class) || 0) >> 8
      end

      # @private
      # @return [Boolean]
      def serif?
        @serif ||= [1, 2, 3, 4, 5, 7].include?(family_class)
      end

      # @private
      # @return [Boolean]
      def script?
        @script ||= family_class == 10
      end

      # @private
      # @return [Integer]
      def pdf_flags
        @pdf_flags ||=
          begin
            flags = 0
            flags |= 0x0001 if @ttf.postscript.fixed_pitch?
            flags |= 0x0002 if serif?
            flags |= 0x0008 if script?
            flags |= 0x0040 if italic_angle != 0
            # Assume the font contains at least some non-latin characters
            flags | 0x0004
          end
      end

      # Normlize text to a compatible encoding.
      #
      # @param text [String]
      # @return [String]
      def normalize_encoding(text)
        text.encode(::Encoding::UTF_8)
      rescue StandardError
        raise Prawn::Errors::IncompatibleStringEncoding,
          "Encoding #{text.encoding} can not be transparently converted to UTF-8. " \
            'Please ensure the encoding of the string you are attempting to use is set correctly'
      end

      # Encode text to UTF-8.
      #
      # @param text [String]
      # @return [String]
      def to_utf8(text)
        text.encode('UTF-8')
      end

      # Does this font has a glyph for the character?
      #
      # @param char [String]
      # @return [Boolean]
      def glyph_present?(char)
        code = char.codepoints.first
        cmap[code].positive?
      end

      # Returns the number of characters in `str` (a UTF-8-encoded string).
      #
      # @param str [String]
      # @return [Integer]
      def character_count(str)
        str.length
      end

      private

      def cmap
        (@cmap ||= @ttf.cmap.unicode.first) || raise(NoUnicodeCMap.new(font: name))
      end

      # +string+ must be UTF8-encoded.
      #
      # Returns an array. If an element is a numeric, it represents the
      # kern amount to inject at that position. Otherwise, the element
      # is an array of UTF-16 characters.
      def kern(string)
        a = []

        string.each_codepoint do |r|
          if a.empty?
            a << [r]
          elsif (kern = kern_pairs_table[[cmap[a.last.last], cmap[r]]])
            kern *= scale_factor
            a << -kern << [r]
          else
            a.last << r
          end
        end

        a
      end

      def kern_pairs_table
        @kern_pairs_table ||=
          if has_kerning_data?
            @ttf.kerning.tables.first.pairs
          else
            {}
          end
      end

      def hmtx
        @hmtx ||= @ttf.horizontal_metrics
      end

      def character_width_by_code(code)
        return 0 unless cmap[code]

        # Some TTF fonts have nonzero widths for \n (UTF-8 / ASCII code: 10).
        # Patch around this as we'll never be drawing a newline with a width.
        return 0.0 if code == 10

        @char_widths[code] ||= Integer(hmtx.widths[cmap[code]] * scale_factor)
      end

      def scale_factor
        @scale_factor ||= 1000.0 / @ttf.header.units_per_em
      end

      def register(subset)
        temp_name = @ttf.name.postscript_name.delete("\0").to_sym
        ref = @document.ref!(Type: :Font, BaseFont: temp_name)

        # Embed the font metrics in the document after everything has been
        # drawn, just before the document is emitted.
        @document.renderer.before_render { |_doc| embed(ref, subset) }

        ref
      end

      def embed(reference, subset)
        if full_font_embedding
          embed_full_font(reference)
        else
          embed_subset(reference, subset)
        end
      end

      def embed_subset(reference, subset)
        font = TTFunk::File.new(@subsets[subset].encode)
        unicode_mapping = @subsets[subset].to_unicode_map
        embed_simple_font(reference, font, unicode_mapping)
      end

      def embed_simple_font(reference, font, unicode_mapping)
        if font_type(font) == :unknown
          raise Error, %(Simple font embedding is not uspported for font "#{font.name}.")
        end

        true_type = font_type(font) == :true_type
        open_type = font_type(font) == :open_type

        # empirically, it looks like Adobe Reader will not display fonts
        # if their font name is more than 33 bytes long. Strange. But true.
        basename = font.name.postscript_name[0, 33].delete("\0")

        raise NoPostscriptName.new(font: font) if basename.nil?

        fontfile = @document.ref!({})
        fontfile.data[:Length1] = font.contents.size
        fontfile.stream << font.contents.string
        fontfile.stream.compress! if @document.compression_enabled?

        descriptor = @document.ref!(
          Type: :FontDescriptor,
          FontName: basename.to_sym,
          FontBBox: bbox,
          Flags: pdf_flags,
          StemV: stem_v,
          ItalicAngle: italic_angle,
          Ascent: @ascender,
          Descent: @descender,
          CapHeight: cap_height,
          XHeight: x_height,
        )

        first_char, last_char = unicode_mapping.keys.minmax
        hmtx = font.horizontal_metrics
        widths =
          (first_char..last_char).map { |code|
            if unicode_mapping.key?(code)
              gid = font.cmap.tables.first.code_map[code]
              Integer(hmtx.widths[gid] * scale_factor)
            else
              # These characters are not in the document so we don't ever use
              # these values but we need to encode them so let's use as little
              # sapce as possible.
              0
            end
          }

        # It would be nice to have Encoding set for the macroman subsets,
        # and only do a ToUnicode cmap for non-encoded unicode subsets.
        # However, apparently Adobe Reader won't render MacRoman encoded
        # subsets if original font contains unicode characters. (It has to
        # be some flag or something that ttfunk is simply copying over...
        # but I can't figure out which flag that is.)
        #
        # For now, it's simplest to just create a unicode cmap for every font.
        # It offends my inner purist, but it'll do.

        to_unicode = @document.ref!({})
        to_unicode << ToUnicodeCMap.new(unicode_mapping).generate
        to_unicode.stream.compress! if @document.compression_enabled?

        reference.data.update(
          BaseFont: basename.to_sym,
          FontDescriptor: descriptor,
          FirstChar: first_char,
          LastChar: last_char,
          Widths: @document.ref!(widths),
          ToUnicode: to_unicode,
        )

        if true_type
          reference.data.update(Subtype: :TrueType)
          descriptor.data.update(FontFile2: fontfile)
        elsif open_type
          @document.renderer.min_version(1.6)
          reference.data.update(Subtype: :Type1)
          descriptor.data.update(FontFile3: fontfile)
          fontfile.data.update(Subtype: :OpenType)
        end
      end

      def embed_full_font(reference)
        embed_composite_font(reference, @ttf)
      end

      def embed_composite_font(reference, font)
        if font_type(font) == :unknown
          raise Error, %(Composite font embedding is not uspported for font "#{font.name}.")
        end

        true_type = font_type(font) == :true_type
        open_type = font_type(font) == :open_type

        fontfile = @document.ref!({})
        fontfile.data[:Length1] = font.contents.size if true_type
        fontfile.data[:Subtype] = :CIDFontType0C if open_type
        fontfile.stream << font.contents.string
        fontfile.stream.compress! if @document.compression_enabled?

        # empirically, it looks like Adobe Reader will not display fonts
        # if their font name is more than 33 bytes long. Strange. But true.
        basename = font.name.postscript_name[0, 33].delete("\0")

        descriptor = @document.ref!(
          Type: :FontDescriptor,
          FontName: basename.to_sym,
          FontBBox: bbox,
          Flags: pdf_flags,
          StemV: stem_v,
          ItalicAngle: italic_angle,
          Ascent: @ascender,
          Descent: @descender,
          CapHeight: cap_height,
          XHeight: x_height,
        )
        descriptor.data[:FontFile2] = fontfile if true_type
        descriptor.data[:FontFile3] = fontfile if open_type

        to_unicode = @document.ref!({})
        to_unicode << ToUnicodeCMap.new(
          font.cmap.unicode.first
          .code_map
          .reject { |cid, gid| gid.zero? || (0xd800..0xdfff).cover?(cid) }
          .invert
          .sort.to_h,
          2, # Identity-H is a 2-byte encoding
        ).generate
        to_unicode.stream.compress! if @document.compression_enabled?

        widths =
          font.horizontal_metrics.widths.map { |w| (w * scale_factor).round }

        child_font = @document.ref!(
          Type: :Font,
          BaseFont: basename.to_sym,
          CIDSystemInfo: {
            Registry: 'Adobe',
            Ordering: 'Identity',
            Supplement: 0,
          },
          FontDescriptor: descriptor,
          W: [0, widths],
        )
        if true_type
          child_font.data.update(
            Subtype: :CIDFontType2,
            CIDToGIDMap: :Identity,
          )
        end
        if open_type
          child_font.data[:Subtype] = :CIDFontType0
        end

        reference.data.update(
          Subtype: :Type0,
          BaseFont: basename.to_sym,
          Encoding: :'Identity-H',
          DescendantFonts: [child_font],
          ToUnicode: to_unicode,
        )
      end

      def font_type(font)
        if font.directory.tables.key?('glyf')
          :true_type
        elsif font.directory.tables.key?('CFF ')
          :open_type
        else
          :unknown
        end
      end

      def read_ttf_file
        TTFunk::File.open(@name)
      end
    end
  end
end


module Prawn
  module Fonts
    # OpenType font. This class is used mostly to distinguish OTF from TTF.
    # All functionality is in the {Fonts::TTF} class.
    #
    # @note You shouldn't use this class directly.
    class OTF < TTF
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# prawn/font/ttf.rb : Implements AFM font support for Prawn
#
# Copyright May 2008, Gregory Brown / James Healy / Jamis Buck
# All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.

# frozen_string_literal: true

module Prawn
  module Fonts
    # This class generates ToUnicode CMap for embedde TrueType/OpenType fonts.
    # It's a separate format and is somewhat complicated so it has its own
    # place.
    #
    # @private
    class ToUnicodeCMap
      # mapping is expected to be a hash with keys being character codes (in
      # broad sense, as used in the showing operation strings) and values being
      # Unicode code points.
      def initialize(mapping, code_space_size = nil)
        @mapping = mapping
        @code_space_size = code_space_size
      end

      # Generate CMap.
      #
      # @return [String]
      def generate
        chunks = []

        # Header
        chunks << <<~HEADER.chomp
          /CIDInit /ProcSet findresource begin
          12 dict begin
          begincmap
          /CIDSystemInfo 3 dict dup begin
            /Registry (Adobe) def
            /Ordering (UCS) def
            /Supplement 0 def
          end def
          /CMapName /Adobe-Identity-UCS def
          /CMapType 2 def
        HEADER

        max_glyph_index = mapping.keys.max
        # Range
        code_space_size = (max_glyph_index.bit_length / 8.0).ceil

        used_code_space_size = @code_space_size || code_space_size

        # In CMap codespaces are not sequentional, they're ranges in
        # a multi-dimentional space. Each byte is considered separately. So we
        # have to maximally extend the lower bytes in order to allow for
        # continuos mapping.
        # We only keep the highest byte because usually it's lower than
        # maximally allowed and we don't want to cover that unused space.
        code_space_max = max_glyph_index | ('ff' * (code_space_size - 1)).to_i(16)

        chunks << '1 begincodespacerange'
        chunks << format("<%0#{used_code_space_size * 2}X><%0#{used_code_space_size * 2}X>", 0, code_space_max)
        chunks << 'endcodespacerange'

        # Mapping
        all_spans = mapping_spans(mapping.reject { |gid, cid| gid.zero? || (0xd800..0xdfff).cover?(cid) })

        short_spans, long_spans = all_spans.partition { |span| span[0] == :short }

        long_spans
          .each_slice(100) do |spans|
            chunks << "#{spans.length} beginbfrange"

            spans.each do |type, span|
              # rubocop: disable Lint/FormatParameterMismatch # false positive
              case type
              when :fully_sorted
                chunks << format(
                  "<%0#{code_space_size * 2}X><%0#{code_space_size * 2}X><%s>",
                  span.first[0],
                  span.last[0],
                  span.first[1].chr(::Encoding::UTF_16BE).unpack1('H*'),
                )
              when :index_sorted
                chunks << format(
                  "<%0#{code_space_size * 2}X><%0#{code_space_size * 2}X>[%s]",
                  span.first[0],
                  span.last[0],
                  span.map { |_, cid| "<#{cid.chr(::Encoding::UTF_16BE).unpack1('H*')}>" }.join(''),
                )
              end
              # rubocop: enable Lint/FormatParameterMismatch
            end

            chunks << 'endbfrange'
          end

        short_spans
          .map { |_type, slice| slice.flatten(1) }
          .each_slice(100) do |mapping|
            chunks << "#{mapping.length} beginbfchar"
            chunks.concat(
              mapping.map { |(gid, cid)|
                # rubocop: disable Lint/FormatParameterMismatch # false positive
                format(
                  "<%0#{code_space_size * 2}X><%s>",
                  gid,
                  cid.chr(::Encoding::UTF_16BE).unpack1('H*'),
                )
                # rubocop: enable Lint/FormatParameterMismatch
              },
            )
            chunks << 'endbfchar'
          end

        # Footer
        chunks << <<~FOOTER.chomp
          endcmap
          CMapName currentdict /CMap defineresource pop
          end
          end
        FOOTER

        chunks.join("\n")
      end

      private

      attr_reader :mapping

      attr_reader :cmap
      attr_reader :code_space_size
      attr_reader :code_space_max

      def mapping_spans(mapping)
        mapping
          .sort
          .slice_when { |a, b| (b[0] - a[0]) != 1 } # Slice at key discontinuity
          .flat_map { |slice|
            if slice.length == 1
              [[:short, slice]]
            else
              continuous_slices, discontinuous_slices =
                slice
                  .slice_when { |a, b| b[1] - a[1] != 1 } # Slice at value discontinuity
                  .partition { |subslice| subslice.length > 1 }

              discontinuous_slices
                .flatten(1) # Join together
                .slice_when { |a, b| (b[0] - a[0]) != 1 } # Slice at key discontinuity, again
                .map { |span| span.length > 1 ? [:index_sorted, span] : [:short, slice] } +
                continuous_slices.map { |span| [:fully_sorted, span] }
            end
          } # rubocop: disable Style/MultilineBlockChain
          .sort_by { |span| span[1][0][0] } # Sort span start key
      end
    end
  end
end


module Prawn
  module Fonts
    # TrueType font.
    #
    # @note You shouldn't use this class directly.
    class TTF
      # TrueType font error.
      class Error < StandardError
        # @private
        DEFAULT_MESSAGE = 'TTF font error'

        # @private
        MESSAGE_WITH_FONT = 'TTF font error in font %<font>s'

        def initialize(message = DEFAULT_MESSAGE, font: nil)
          if font && message == DEFAULT_MESSAGE
            super(format(MESSAGE_WITH_FONT, font: font))
          else
            super(message)
          end
        end
      end

      # Signals absence of a Unicode character map in the font.
      class NoUnicodeCMap < Error
        # @private
        DEFAULT_MESSAGE = 'No unicode cmap found in font'

        # @private
        MESSAGE_WITH_FONT = 'No unicode cmap found in font %<font>s'
      end

      # Signals absense of a PostScript font name.
      class NoPostscriptName < Error
        # @private
        DEFAULT_MESSAGE = 'Can not detect a postscript name'

        # @private
        MESSAGE_WITH_FONT = 'Can not detect a postscript name in font %<font>s'
      end

      # TTFunk font.
      # @return [TTFunk::File]
      attr_reader :ttf
      attr_reader :subsets

      # Does this font support Unicode?
      #
      # @return [true]
      def unicode?
        true
      end

      # An adapter for subset collection to represent a full font.
      #
      # @private
      class FullFontSubsetsCollection
        FULL_FONT = Object.new.tap do |obj|
          obj.singleton_class.define_method(:inspect) do
            super().insert(-2, ' FULL_FONT')
          end
        end.freeze

        def initialize(original)
          @original = original

          (@cmap ||= original.cmap.unicode.first) || raise(NoUnicodeCMap.new(font: name))

          @code_space_size =
            case cmap.code_map.keys.max
            when 0..0xff then 1
            when 0x100..0xffff then 2
            when 0x10000..0xffffff then 3
            else
              4
            end

          # Codespaces are not sequentional, they're ranges in
          # a multi-dimentional space. Each byte is considered separately. So we
          # have to maximally extend the lower two bytes in order to allow for
          # continuos Unicode mapping.
          # We only keep the highest byte because Unicode only goes to 1FFFFF
          # and fonts usually cover even less of the space. We don't want to
          # list all those unmapped charac codes here.
          @code_space_max = cmap.code_map.keys.max | ('ff' * (code_space_size - 1)).to_i(16)
        end

        # Encode characters.
        #
        # @return [Array<Array(FULL_FONT, String)>]
        def encode(characters)
          [
            [
              FULL_FONT,
              characters.map { |c|
                check_bounds!(c)
                [cmap[c]].pack('n')
              }.join(''),
            ],
          ]
        end

        private

        attr_reader :cmap
        attr_reader :code_space_size
        attr_reader :code_space_max

        def check_bounds!(num)
          if num > code_space_max
            raise Error, "CID (#{num}) exceedes code space size"
          end
        end
      end

      # @param document [Prawn::Document]
      # @param name [String] font file path
      # @param options [Hash]
      # @option options :family [String]
      # @option options :style [Symbol]
      def initialize(document, name, options = {})
        super

        @ttf = read_ttf_file
        @subsets =
          if full_font_embedding
            FullFontSubsetsCollection.new(@ttf)
          else
            TTFunk::SubsetCollection.new(@ttf)
          end
        @italic_angle = nil

        @attributes = {}
        @bounding_boxes = {}
        @char_widths = {}
        @has_kerning_data = @ttf.kerning.exists? && @ttf.kerning.tables.any?

        @ascender = Integer(@ttf.ascent * scale_factor)
        @descender = Integer(@ttf.descent * scale_factor)
        @line_gap = Integer(@ttf.line_gap * scale_factor)
      end

      # Compute width of a string at the specified size, optionally with kerning
      # applied.
      #
      # @param string [String] *must* be encoded as UTF-8
      # @param options [Hash{Symbol => any}]
      # @option options :size [Number]
      # @option options :kerning [Boolean] (false)
      # @return [Number]
      def compute_width_of(string, options = {})
        scale = (options[:size] || size) / 1000.0
        if options[:kerning]
          kern(string).reduce(0) { |s, r|
            if r.is_a?(Numeric)
              s - r
            else
              r.reduce(s) { |a, e| a + character_width_by_code(e) }
            end
          } * scale
        else
          string.codepoints.reduce(0) { |s, r|
            s + character_width_by_code(r)
          } * scale
        end
      end

      # The font bbox.
      #
      # @return [Array(Number, Number, Number, Number)]
      def bbox
        @bbox ||= @ttf.bbox.map { |i| Integer(i * scale_factor) }
      end

      # Does this font contain kerning data.
      #
      # @return [Boolean]
      def has_kerning_data? # rubocop: disable Naming/PredicateName
        @has_kerning_data
      end

      # Perform any changes to the string that need to happen before it is
      # rendered to the canvas. Returns an array of subset "chunks", where the
      # even-numbered indices are the font subset number, and the following
      # entry element is either a string or an array (for kerned text).
      #
      # @param text [String] must be in UTF-8 encoding
      # @param options [Hash{Symbol => any}]
      # @option options :kerning [Boolean]
      # @return [Array<Array(0, (String, Array)>]
      def encode_text(text, options = {})
        text = text.chomp

        if options[:kerning]
          last_subset = nil
          kern(text).reduce([]) do |result, element|
            if element.is_a?(Numeric)
              unless result.last[1].is_a?(Array)
                result.last[1] = [result.last[1]]
              end
              result.last[1] << element
              result
            else
              encoded = @subsets.encode(element)

              if encoded.first[0] == last_subset
                result.last[1] << encoded.first[1]
                encoded.shift
              end

              if encoded.any?
                last_subset = encoded.last[0]
                result + encoded
              else
                result
              end
            end
          end
        else
          @subsets.encode(text.unpack('U*'))
        end
      end

      # Base name of the font.
      #
      # @return [String]
      def basename
        @basename ||= @ttf.name.postscript_name
      end

      # @devnote not sure how to compute this for true-type fonts...
      #
      # @private
      # @return [Number]
      def stem_v
        0
      end

      # @private
      # @return [Number]
      def italic_angle
        return @italic_angle if @italic_angle

        if @ttf.postscript.exists?
          raw = @ttf.postscript.italic_angle
          hi = raw >> 16
          low = raw & 0xFF
          hi = -((hi ^ 0xFFFF) + 1) if hi & 0x8000 != 0
          @italic_angle = Float("#{hi}.#{low}")
        else
          @italic_angle = 0
        end

        @italic_angle
      end

      # @private
      # @return [Number]
      def cap_height
        @cap_height ||=
          begin
            height = (@ttf.os2.exists? && @ttf.os2.cap_height) || 0
            height.zero? ? @ascender : height
          end
      end

      # @private
      # @return [number]
      def x_height
        # FIXME: seems like if os2 table doesn't exist, we could
        # just find the height of the lower-case 'x' glyph?
        (@ttf.os2.exists? && @ttf.os2.x_height) || 0
      end

      # @private
      # @return [Number]
      def family_class
        @family_class ||= ((@ttf.os2.exists? && @ttf.os2.family_class) || 0) >> 8
      end

      # @private
      # @return [Boolean]
      def serif?
        @serif ||= [1, 2, 3, 4, 5, 7].include?(family_class)
      end

      # @private
      # @return [Boolean]
      def script?
        @script ||= family_class == 10
      end

      # @private
      # @return [Integer]
      def pdf_flags
        @pdf_flags ||=
          begin
            flags = 0
            flags |= 0x0001 if @ttf.postscript.fixed_pitch?
            flags |= 0x0002 if serif?
            flags |= 0x0008 if script?
            flags |= 0x0040 if italic_angle != 0
            # Assume the font contains at least some non-latin characters
            flags | 0x0004
          end
      end

      # Normlize text to a compatible encoding.
      #
      # @param text [String]
      # @return [String]
      def normalize_encoding(text)
        text.encode(::Encoding::UTF_8)
      rescue StandardError
        raise Prawn::Errors::IncompatibleStringEncoding,
          "Encoding #{text.encoding} can not be transparently converted to UTF-8. " \
            'Please ensure the encoding of the string you are attempting to use is set correctly'
      end

      # Encode text to UTF-8.
      #
      # @param text [String]
      # @return [String]
      def to_utf8(text)
        text.encode('UTF-8')
      end

      # Does this font has a glyph for the character?
      #
      # @param char [String]
      # @return [Boolean]
      def glyph_present?(char)
        code = char.codepoints.first
        cmap[code].positive?
      end

      # Returns the number of characters in `str` (a UTF-8-encoded string).
      #
      # @param str [String]
      # @return [Integer]
      def character_count(str)
        str.length
      end

      private

      def cmap
        (@cmap ||= @ttf.cmap.unicode.first) || raise(NoUnicodeCMap.new(font: name))
      end

      # +string+ must be UTF8-encoded.
      #
      # Returns an array. If an element is a numeric, it represents the
      # kern amount to inject at that position. Otherwise, the element
      # is an array of UTF-16 characters.
      def kern(string)
        a = []

        string.each_codepoint do |r|
          if a.empty?
            a << [r]
          elsif (kern = kern_pairs_table[[cmap[a.last.last], cmap[r]]])
            kern *= scale_factor
            a << -kern << [r]
          else
            a.last << r
          end
        end

        a
      end

      def kern_pairs_table
        @kern_pairs_table ||=
          if has_kerning_data?
            @ttf.kerning.tables.first.pairs
          else
            {}
          end
      end

      def hmtx
        @hmtx ||= @ttf.horizontal_metrics
      end

      def character_width_by_code(code)
        return 0 unless cmap[code]

        # Some TTF fonts have nonzero widths for \n (UTF-8 / ASCII code: 10).
        # Patch around this as we'll never be drawing a newline with a width.
        return 0.0 if code == 10

        @char_widths[code] ||= Integer(hmtx.widths[cmap[code]] * scale_factor)
      end

      def scale_factor
        @scale_factor ||= 1000.0 / @ttf.header.units_per_em
      end

      def register(subset)
        temp_name = @ttf.name.postscript_name.delete("\0").to_sym
        ref = @document.ref!(Type: :Font, BaseFont: temp_name)

        # Embed the font metrics in the document after everything has been
        # drawn, just before the document is emitted.
        @document.renderer.before_render { |_doc| embed(ref, subset) }

        ref
      end

      def embed(reference, subset)
        if full_font_embedding
          embed_full_font(reference)
        else
          embed_subset(reference, subset)
        end
      end

      def embed_subset(reference, subset)
        font = TTFunk::File.new(@subsets[subset].encode)
        unicode_mapping = @subsets[subset].to_unicode_map
        embed_simple_font(reference, font, unicode_mapping)
      end

      def embed_simple_font(reference, font, unicode_mapping)
        if font_type(font) == :unknown
          raise Error, %(Simple font embedding is not uspported for font "#{font.name}.")
        end

        true_type = font_type(font) == :true_type
        open_type = font_type(font) == :open_type

        # empirically, it looks like Adobe Reader will not display fonts
        # if their font name is more than 33 bytes long. Strange. But true.
        basename = font.name.postscript_name[0, 33].delete("\0")

        raise NoPostscriptName.new(font: font) if basename.nil?

        fontfile = @document.ref!({})
        fontfile.data[:Length1] = font.contents.size
        fontfile.stream << font.contents.string
        fontfile.stream.compress! if @document.compression_enabled?

        descriptor = @document.ref!(
          Type: :FontDescriptor,
          FontName: basename.to_sym,
          FontBBox: bbox,
          Flags: pdf_flags,
          StemV: stem_v,
          ItalicAngle: italic_angle,
          Ascent: @ascender,
          Descent: @descender,
          CapHeight: cap_height,
          XHeight: x_height,
        )

        first_char, last_char = unicode_mapping.keys.minmax
        hmtx = font.horizontal_metrics
        widths =
          (first_char..last_char).map { |code|
            if unicode_mapping.key?(code)
              gid = font.cmap.tables.first.code_map[code]
              Integer(hmtx.widths[gid] * scale_factor)
            else
              # These characters are not in the document so we don't ever use
              # these values but we need to encode them so let's use as little
              # sapce as possible.
              0
            end
          }

        # It would be nice to have Encoding set for the macroman subsets,
        # and only do a ToUnicode cmap for non-encoded unicode subsets.
        # However, apparently Adobe Reader won't render MacRoman encoded
        # subsets if original font contains unicode characters. (It has to
        # be some flag or something that ttfunk is simply copying over...
        # but I can't figure out which flag that is.)
        #
        # For now, it's simplest to just create a unicode cmap for every font.
        # It offends my inner purist, but it'll do.

        to_unicode = @document.ref!({})
        to_unicode << ToUnicodeCMap.new(unicode_mapping).generate
        to_unicode.stream.compress! if @document.compression_enabled?

        reference.data.update(
          BaseFont: basename.to_sym,
          FontDescriptor: descriptor,
          FirstChar: first_char,
          LastChar: last_char,
          Widths: @document.ref!(widths),
          ToUnicode: to_unicode,
        )

        if true_type
          reference.data.update(Subtype: :TrueType)
          descriptor.data.update(FontFile2: fontfile)
        elsif open_type
          @document.renderer.min_version(1.6)
          reference.data.update(Subtype: :Type1)
          descriptor.data.update(FontFile3: fontfile)
          fontfile.data.update(Subtype: :OpenType)
        end
      end

      def embed_full_font(reference)
        embed_composite_font(reference, @ttf)
      end

      def embed_composite_font(reference, font)
        if font_type(font) == :unknown
          raise Error, %(Composite font embedding is not uspported for font "#{font.name}.")
        end

        true_type = font_type(font) == :true_type
        open_type = font_type(font) == :open_type

        fontfile = @document.ref!({})
        fontfile.data[:Length1] = font.contents.size if true_type
        fontfile.data[:Subtype] = :CIDFontType0C if open_type
        fontfile.stream << font.contents.string
        fontfile.stream.compress! if @document.compression_enabled?

        # empirically, it looks like Adobe Reader will not display fonts
        # if their font name is more than 33 bytes long. Strange. But true.
        basename = font.name.postscript_name[0, 33].delete("\0")

        descriptor = @document.ref!(
          Type: :FontDescriptor,
          FontName: basename.to_sym,
          FontBBox: bbox,
          Flags: pdf_flags,
          StemV: stem_v,
          ItalicAngle: italic_angle,
          Ascent: @ascender,
          Descent: @descender,
          CapHeight: cap_height,
          XHeight: x_height,
        )
        descriptor.data[:FontFile2] = fontfile if true_type
        descriptor.data[:FontFile3] = fontfile if open_type

        to_unicode = @document.ref!({})
        to_unicode << ToUnicodeCMap.new(
          font.cmap.unicode.first
          .code_map
          .reject { |cid, gid| gid.zero? || (0xd800..0xdfff).cover?(cid) }
          .invert
          .sort.to_h,
          2, # Identity-H is a 2-byte encoding
        ).generate
        to_unicode.stream.compress! if @document.compression_enabled?

        widths =
          font.horizontal_metrics.widths.map { |w| (w * scale_factor).round }

        child_font = @document.ref!(
          Type: :Font,
          BaseFont: basename.to_sym,
          CIDSystemInfo: {
            Registry: 'Adobe',
            Ordering: 'Identity',
            Supplement: 0,
          },
          FontDescriptor: descriptor,
          W: [0, widths],
        )
        if true_type
          child_font.data.update(
            Subtype: :CIDFontType2,
            CIDToGIDMap: :Identity,
          )
        end
        if open_type
          child_font.data[:Subtype] = :CIDFontType0
        end

        reference.data.update(
          Subtype: :Type0,
          BaseFont: basename.to_sym,
          Encoding: :'Identity-H',
          DescendantFonts: [child_font],
          ToUnicode: to_unicode,
        )
      end

      def font_type(font)
        if font.directory.tables.key?('glyf')
          :true_type
        elsif font.directory.tables.key?('CFF ')
          :open_type
        else
          :unknown
        end
      end

      def read_ttf_file
        TTFunk::File.open(@name)
      end
    end
  end
end


module Prawn
  module Fonts
    # TrueType Collection font. It's an SFNT-based format that contains a bunch
    # of TrueType fonts in a single file.
    #
    # @note You shouldn't use this class directly.
    class TTC < TTF
      # Returns a list of the names of all named fonts in the given ttc file.
      # They are returned in order of their appearance in the file.
      #
      # @param file [String]
      # @return [Array<String>]
      def self.font_names(file)
        TTFunk::Collection.open(file) do |ttc|
          ttc.map { |font| font.name.font_name.first }
        end
      end

      private

      def read_ttf_file
        TTFunk::File.from_ttc(
          @name,
          font_option_to_index(@name, @options[:font]),
        )
      end

      def font_option_to_index(file, option)
        if option.is_a?(Numeric)
          option
        else
          self.class.font_names(file).index { |n| n == option } || 0
        end
      end
    end
  end
end



# frozen_string_literal: true

module Prawn # rubocop: disable Style/Documentation
  # @group Extension API

  # Image handler.
  #
  # @return [ImageHandler]
  def self.image_handler
    @image_handler ||= ImageHandler.new
  end

  # ImageHandler provides a way to register image processors with Prawn.
  class ImageHandler
    # @private
    def initialize
      @handlers = []
    end

    # Register an image handler.
    #
    # @param handler [Object]
    # @return [void]
    def register(handler)
      @handlers.delete(handler)
      @handlers.push(handler)
    end

    # Register an image handler with the highest priority.
    #
    # @param handler [Object]
    # @return [void]
    def register!(handler)
      @handlers.delete(handler)
      @handlers.unshift(handler)
    end

    # Unregister an image handler.
    #
    # @param handler [Object]
    # @return [void]
    def unregister(handler)
      @handlers.reject! { |h| h == handler }
    end

    # Find an image handler for an image.
    #
    # @param image_blob [String]
    # @return [Object]
    # @raise [Prawn::Errors::UnsupportedImageType] If no image handler were
    #   found for the image.
    def find(image_blob)
      handler = @handlers.find { |h| h.can_render?(image_blob) }

      return handler if handler

      raise Prawn::Errors::UnsupportedImageType,
        'image file is an unrecognised format'
    end
  end
end

# frozen_string_literal: true

module Prawn
  # Throughout the Prawn codebase, repeated calculations which can benefit from
  # caching are made.  n some cases, caching and reusing results can not only
  # save CPU cycles but also greatly reduce memory requirements But at the same
  # time, we don't want to throw away thread safety.
  # @private
  class SynchronizedCache
    # As an optimization, this could access the hash directly on VMs with
    # a global interpreter lock (like MRI).
    def initialize
      @cache = {}
      @mutex = Mutex.new
    end

    # Get cache entry.
    #
    # @param key [any]
    # @return [any]
    def [](key)
      @mutex.synchronize { @cache[key] }
    end

    # Set cache entry.
    #
    # @param key [any]
    # @param value [any]
    # @return [void]
    def []=(key, value)
      @mutex.synchronize { @cache[key] = value }
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

# frozen_string_literal: true

module Prawn
  module Text
    module Formatted
      # Implements individual line wrapping of formatted text.
      #
      # @private
      class LineWrap
        # The width of the last wrapped line.
        #
        # @return [Number]
        def width
          @accumulated_width || 0
        end

        # The number of spaces in the last wrapped line.
        # @return [Integer]
        attr_reader :space_count

        # Whether this line is the last line in the paragraph.
        #
        # @return [Boolean]
        def paragraph_finished?
          @newline_encountered || next_string_newline? || @arranger.finished?
        end

        # Break the fragment into tokens.
        #
        # @param fragment [String]
        # @return [Array<String>]
        def tokenize(fragment)
          fragment.scan(scan_pattern(fragment.encoding))
        end

        # Work in conjunction with the {Prawn::Text::Formatted::Arranger}
        # defined in the `:arranger` option to determine what formatted text
        # will fit within the width defined by the `:width` option.
        #
        # @param options [Hash{Symbol => any}]
        # @option options :document [Prawn::Document]
        # @option options :kerning [Boolean]
        # @option options :width [Number]
        # @option options :disable_wrap_by_char [Boolean]
        # @option options :arranger [Prawn::Text::Formatted::Arranger]
        # @return [String]
        def wrap_line(options)
          initialize_line(options)

          # rubocop: disable Lint/AssignmentInCondition
          while fragment = @arranger.next_string
            # rubocop: enable Lint/AssignmentInCondition
            @fragment_output = +''

            fragment.lstrip! if first_fragment_on_this_line?(fragment)
            next if empty_line?(fragment)

            unless apply_font_settings_and_add_fragment_to_line(fragment)
              break
            end
          end
          @arranger.finalize_line
          @accumulated_width = @arranger.line_width
          @space_count = @arranger.space_count
          @arranger.line
        end

        private

        def first_fragment_on_this_line?(fragment)
          line_empty? && fragment != "\n"
        end

        def empty_line?(fragment)
          empty = line_empty? && fragment.empty? && next_string_newline?
          if empty
            @arranger.update_last_string('', '', soft_hyphen(fragment.encoding))
          end
          empty
        end

        def next_string_newline?
          @arranger.preview_next_string == "\n"
        end

        def apply_font_settings_and_add_fragment_to_line(fragment)
          result = nil
          @arranger.apply_font_settings do
            result = add_fragment_to_line(fragment)
          end
          result
        end

        # returns true if all text was printed without running into the end of
        # the line
        #
        def add_fragment_to_line(fragment)
          case fragment
          when ''
            true
          when "\n"
            @newline_encountered = true
            false
          else
            tokenize(fragment).each do |segment|
              segment_width =
                if segment == zero_width_space(segment.encoding)
                  0
                else
                  @document.width_of(segment, kerning: @kerning)
                end

              if @accumulated_width + segment_width <= @width
                @accumulated_width += segment_width
                shy = soft_hyphen(segment.encoding)
                if segment[-1] == shy
                  sh_width = @document.width_of(shy, kerning: @kerning)
                  @accumulated_width -= sh_width
                end
                @fragment_output += segment
              else
                if @accumulated_width.zero? && @line_contains_more_than_one_word
                  @line_contains_more_than_one_word = false
                end
                end_of_the_line_reached(segment)
                fragment_finished(fragment)
                return false
              end
            end

            fragment_finished(fragment)
            true
          end
        end

        # The pattern used to determine chunks of text to place on a given line
        #
        def scan_pattern(encoding = ::Encoding::UTF_8)
          ebc = break_chars(encoding)
          eshy = soft_hyphen(encoding)
          ehy = hyphen(encoding)
          ews = whitespace(encoding)

          patterns = [
            "[^#{ebc}]+#{eshy}",
            "[^#{ebc}]+#{ehy}+",
            "[^#{ebc}]+",
            "[#{ews}]+",
            "#{ehy}+[^#{ebc}]*",
            eshy.to_s,
          ]

          pattern = patterns
            .map { |p| p.encode(encoding) }
            .join('|')

          Regexp.new(pattern)
        end

        # The pattern used to determine whether any word breaks exist on a
        # current line, which in turn determines whether character level
        # word breaking is needed
        #
        def word_division_scan_pattern(encoding = ::Encoding::UTF_8)
          common_whitespaces =
            ["\t", "\n", "\v", "\r", ' '].map { |c|
              c.encode(encoding)
            }

          Regexp.union(
            common_whitespaces +
            [
              zero_width_space(encoding),
              soft_hyphen(encoding),
              hyphen(encoding),
            ].compact,
          )
        end

        def soft_hyphen(encoding = ::Encoding::UTF_8)
          Prawn::Text::SHY.encode(encoding)
        rescue ::Encoding::InvalidByteSequenceError,
               ::Encoding::UndefinedConversionError
          nil
        end

        def break_chars(encoding = ::Encoding::UTF_8)
          [
            whitespace(encoding),
            soft_hyphen(encoding),
            hyphen(encoding),
          ].join('')
        end

        def zero_width_space(encoding = ::Encoding::UTF_8)
          Prawn::Text::ZWSP.encode(encoding)
        rescue ::Encoding::InvalidByteSequenceError,
               ::Encoding::UndefinedConversionError
          nil
        end

        def whitespace(encoding = ::Encoding::UTF_8)
          "\s\t#{zero_width_space(encoding)}".encode(encoding)
        end

        def hyphen(_encoding = ::Encoding::UTF_8)
          '-'
        rescue ::Encoding::InvalidByteSequenceError,
               ::Encoding::UndefinedConversionError
          nil
        end

        def line_empty?
          @line_empty && @accumulated_width.zero?
        end

        def initialize_line(options)
          @document = options[:document]
          @kerning = options[:kerning]
          @width = options[:width]

          @disable_wrap_by_char = options[:disable_wrap_by_char]

          @accumulated_width = 0
          @line_empty = true
          @line_contains_more_than_one_word = false

          @arranger = options[:arranger]
          @arranger.initialize_line

          @newline_encountered = false
          @line_full = false
        end

        def fragment_finished(fragment)
          if fragment == "\n"
            @newline_encountered = true
            @line_empty = false
          else
            update_output_based_on_last_fragment(
              fragment,
              soft_hyphen(fragment.encoding),
            )
            update_line_status_based_on_last_output
            pull_preceding_fragment_to_join_this_one?(fragment)
          end
          remember_this_fragment_for_backward_looking_ops
        end

        def update_output_based_on_last_fragment(
          fragment, normalized_soft_hyphen = nil
        )
          remaining_text =
            fragment.slice(@fragment_output.length..fragment.length)
          if line_finished? && line_empty? && @fragment_output.empty? &&
              !fragment.strip.empty?
            raise Prawn::Errors::CannotFit
          end

          @arranger.update_last_string(
            @fragment_output,
            remaining_text,
            normalized_soft_hyphen,
          )
        end

        def pull_preceding_fragment_to_join_this_one?(current_fragment)
          if @fragment_output.empty? && !current_fragment.empty? &&
              @line_contains_more_than_one_word &&
              !(previous_fragment_ended_with_breakable? ||
                fragment_begins_with_breakable?(current_fragment))
            @fragment_output = @previous_fragment_output_without_last_word
            update_output_based_on_last_fragment(@previous_fragment)
          end
        end

        def remember_this_fragment_for_backward_looking_ops
          @previous_fragment = @fragment_output.dup
          pf = @previous_fragment
          @previous_fragment_ended_with_breakable =
            pf =~ /[#{break_chars(pf.encoding)}]$/
          last_word = pf.slice(/[^#{break_chars(pf.encoding)}]*$/)
          last_word_length = last_word.nil? ? 0 : last_word.length
          @previous_fragment_output_without_last_word =
            pf.slice(0, pf.length - last_word_length)
        end

        def previous_fragment_ended_with_breakable?
          @previous_fragment_ended_with_breakable
        end

        def fragment_begins_with_breakable?(fragment)
          fragment =~ /^[#{break_chars(fragment.encoding)}]/
        end

        def line_finished?
          @line_full || paragraph_finished?
        end

        def update_line_status_based_on_last_output
          if @fragment_output&.match?(word_division_scan_pattern(@fragment_output.encoding))
            @line_contains_more_than_one_word = true
          end
        end

        def end_of_the_line_reached(segment)
          update_line_status_based_on_last_output
          unless @disable_wrap_by_char || @line_contains_more_than_one_word
            wrap_by_char(segment)
          end
          @line_full = true
        end

        def wrap_by_char(segment)
          segment.each_char do |char|
            break unless append_char(char)
          end
        end

        def append_char(char)
          # kerning doesn't make sense in the context of a single character
          char_width = @document.width_of(char)

          if @accumulated_width + char_width <= @width
            @accumulated_width += char_width
            @fragment_output << char
            true
          else
            false
          end
        end
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Text
    module Formatted
      # D data structure for 2-stage processing of lines of formatted text.
      # @private
      class Arranger
        # You're getting this because you're trying to get some information from
        # the arranger before it finished processing text.
        class NotFinalized < StandardError
          # @private
          DEFAULT_MESSAGE = 'Lines must be finalized'

          # @private
          MESSAGE_WITH_METHOD = 'Lines must be finalized before calling #%<method>s'

          def initialize(message = DEFAULT_MESSAGE, method: nil)
            if method && message == DEFAULT_MESSAGE
              super(format(MESSAGE_WITH_METHOD, method: method))
            else
              super(message)
            end
          end
        end

        # You're getting this because a font doesn't have a family name.
        class BadFontFamily < StandardError
          def initialize(message = 'Bad font family')
            super
          end
        end

        attr_reader :max_line_height
        attr_reader :max_descender
        attr_reader :max_ascender
        attr_reader :finalized
        attr_accessor :consumed

        # The following present only for testing purposes
        attr_reader :unconsumed
        attr_reader :fragments
        attr_reader :current_format_state

        def initialize(document, options = {})
          @document = document
          @fragments = []
          @unconsumed = []
          @kerning = options[:kerning]
        end

        # Number of spaces in the text.
        #
        # @return [Integer]
        # @raise [NotFinalized]
        def space_count
          unless finalized
            raise NotFinalized.new(method: 'space_count')
          end

          @fragments.reduce(0) do |sum, fragment|
            sum + fragment.space_count
          end
        end

        # Line width.
        #
        # @return [Number]
        # @raise [NotFinalized]
        def line_width
          unless finalized
            raise raise NotFinalized.new(method: 'line_width')
          end

          @fragments.reduce(0) do |sum, fragment|
            sum + fragment.width
          end
        end

        # Line text.
        #
        # @return [String]
        # @raise [NotFinalized]
        def line
          unless finalized
            raise NotFinalized.new(method: 'line')
          end

          @fragments.map { |fragment|
            begin
              fragment.text.dup.encode(::Encoding::UTF_8)
            rescue ::Encoding::InvalidByteSequenceError, ::Encoding::UndefinedConversionError
              fragment.text.dup.force_encoding(::Encoding::UTF_8)
            end
          }.join
        end

        # Finish laying out current line.
        #
        # @return [void]
        def finalize_line
          @finalized = true

          omit_trailing_whitespace_from_line_width
          @fragments = []
          @consumed.each do |hash|
            text = hash[:text]
            format_state = hash.dup
            format_state.delete(:text)
            fragment = Prawn::Text::Formatted::Fragment.new(
              text,
              format_state,
              @document,
            )
            @fragments << fragment
            self.fragment_measurements = fragment
            self.line_measurement_maximums = fragment
          end
        end

        # Set new fragment array.
        #
        # @param array [Array<Hash>]
        # @return [void]
        def format_array=(array)
          initialize_line
          @unconsumed = []
          array.each do |hash|
            hash[:text].scan(/[^\n]+|\n/) do |line|
              @unconsumed << hash.merge(text: line)
            end
          end
        end

        # Prepare for new line layout.
        #
        # @return [void]
        def initialize_line
          @finalized = false
          @max_line_height = 0
          @max_descender = 0
          @max_ascender = 0

          @consumed = []
          @fragments = []
        end

        # Were all fragments processed?
        #
        # @return [Boolean]
        def finished?
          @unconsumed.empty?
        end

        # Get the next unprocessed string.
        #
        # @return [String, nil]
        # @raise [NotFinalized]
        def next_string
          if finalized
            raise NotFinalized.new(method: 'next_string')
          end

          next_unconsumed_hash = @unconsumed.shift

          if next_unconsumed_hash
            @consumed << next_unconsumed_hash.dup
            @current_format_state = next_unconsumed_hash.dup
            @current_format_state.delete(:text)

            next_unconsumed_hash[:text]
          end
        end

        # Get the next unprocessed string keeping it in the queue.
        #
        # @return [String, nil]
        def preview_next_string
          next_unconsumed_hash = @unconsumed.first

          if next_unconsumed_hash
            next_unconsumed_hash[:text]
          end
        end

        # Apply color and font settings.
        #
        # @param fragment [Prawn::Text::Formatted::Fragment]
        # @yield
        # @return [void]
        def apply_color_and_font_settings(fragment, &block)
          if fragment.color
            original_fill_color = @document.fill_color
            original_stroke_color = @document.stroke_color
            @document.fill_color(*fragment.color)
            @document.stroke_color(*fragment.color)
            apply_font_settings(fragment, &block)
            @document.stroke_color = original_stroke_color
            @document.fill_color = original_fill_color
          else
            apply_font_settings(fragment, &block)
          end
        end

        # Apply font settings.
        #
        # @param fragment [Prawn::Text::Formatted::Fragment]
        # @yield
        # @return [void]
        def apply_font_settings(fragment = nil, &block)
          if fragment.nil?
            font = current_format_state[:font]
            size = current_format_state[:size]
            character_spacing = current_format_state[:character_spacing] ||
              @document.character_spacing
            styles = current_format_state[:styles]
          else
            font = fragment.font
            size = fragment.size
            character_spacing = fragment.character_spacing
            styles = fragment.styles
          end
          font_style = font_style(styles)

          @document.character_spacing(character_spacing) do
            if font || font_style != :normal
              raise BadFontFamily unless @document.font.family

              @document.font(
                font || @document.font.family, style: font_style,
              ) do
                apply_font_size(size, styles, &block)
              end
            else
              apply_font_size(size, styles, &block)
            end
          end
        end

        # Update last fragment's text.
        #
        # @param printed [String]
        # @param unprinted [String]
        # @param normalized_soft_hyphen [Boolean]
        # @return [void]
        def update_last_string(printed, unprinted, normalized_soft_hyphen = nil)
          return if printed.nil?

          if printed.empty?
            @consumed.pop
          else
            @consumed.last[:text] = printed
            if normalized_soft_hyphen
              @consumed.last[:normalized_soft_hyphen] = normalized_soft_hyphen
            end
          end

          unless unprinted.empty?
            @unconsumed.unshift(@current_format_state.merge(text: unprinted))
          end

          load_previous_format_state if printed.empty?
        end

        # Get the next fragment.
        #
        # @return [Prawn::Text::Formatted::Fragment]
        # @raise [NotFinalized]
        def retrieve_fragment
          unless finalized
            raise NotFinalized, 'Lines must be finalized before fragments can be retrieved'
          end

          @fragments.shift
        end

        # Repack remaining fragments.
        #
        # @return [void]
        def repack_unretrieved
          new_unconsumed = []
          # rubocop: disable Lint/AssignmentInCondition
          while fragment = retrieve_fragment
            # rubocop: enable Lint/AssignmentInCondition
            fragment.include_trailing_white_space!
            new_unconsumed << fragment.format_state.merge(text: fragment.text)
          end
          @unconsumed = new_unconsumed.concat(@unconsumed)
        end

        # Get font variant from fragment styles.
        #
        # @param styles [Array<Symbol>]
        # @return [Symbol]
        def font_style(styles)
          styles = Array(styles)
          if styles.include?(:bold) && styles.include?(:italic)
            :bold_italic
          elsif styles.include?(:bold)
            :bold
          elsif styles.include?(:italic)
            :italic
          else
            :normal
          end
        end

        private

        def load_previous_format_state
          if @consumed.empty?
            @current_format_state = {}
          else
            hash = @consumed.last
            @current_format_state = hash.dup
            @current_format_state.delete(:text)
          end
        end

        def apply_font_size(size, styles, &block)
          if subscript?(styles) || superscript?(styles)
            relative_size = 0.583
            size =
              if size.nil?
                @document.font_size * relative_size
              else
                size * relative_size
              end
          end
          if size.nil?
            yield
          else
            @document.font_size(size, &block)
          end
        end

        def subscript?(styles)
          if styles.nil? then false
          else
            styles.include?(:subscript)
          end
        end

        def superscript?(styles)
          if styles.nil? then false
          else
            styles.include?(:superscript)
          end
        end

        def omit_trailing_whitespace_from_line_width
          @consumed.reverse_each do |hash|
            if hash[:text] == "\n"
              break
            elsif hash[:text].strip.empty? && @consumed.length > 1
              # this entire fragment is trailing white space
              hash[:exclude_trailing_white_space] = true
            else
              # this fragment contains the first non-white space we have
              # encountered since the end of the line
              hash[:exclude_trailing_white_space] = true
              break
            end
          end
        end

        def fragment_measurements=(fragment)
          apply_font_settings(fragment) do
            fragment.width = @document.width_of(
              fragment.text,
              kerning: @kerning,
            )
            fragment.line_height = @document.font.height
            fragment.descender = @document.font.descender
            fragment.ascender = @document.font.ascender
          end
        end

        def line_measurement_maximums=(fragment)
          @max_line_height = [
            (@max_line_height) && @max_line_height,
            fragment.line_height,
          ].compact.max
          @max_descender = [
            instance_variable_defined?("@max_descender") && @max_descender,
            fragment.descender,
          ].compact.max
          @max_ascender = [
            instance_variable_defined?("@max_ascender") && @max_ascender,
            fragment.ascender,
          ].compact.max
        end
      end
    end
  end
end


module Prawn
  module Text
    module Formatted
      # Handles text wrapping for for formatted text.
      #
      # @private
      module Wrap
        def initialize(_array, options)
          @line_wrap = Prawn::Text::Formatted::LineWrap.new
          @arranger = Prawn::Text::Formatted::Arranger.new(
            @document,
            kerning: options[:kerning],
          )
          @disable_wrap_by_char = options[:disable_wrap_by_char]
        end

        # See the developer documentation for PDF::Core::Text#wrap
        #
        # Formatted#wrap should set the following variables:
        #   <tt>@line_height</tt>::
        #        the height of the tallest fragment in the last printed line
        #   <tt>@descender</tt>::
        #        the descender height of the tallest fragment in the last
        #        printed line
        #   <tt>@ascender</tt>::
        #        the ascender heigth of the tallest fragment in the last
        #        printed line
        #   <tt>@baseline_y</tt>::
        #       the baseline of the current line
        #   <tt>@nothing_printed</tt>::
        #       set to true until something is printed, then false
        #   <tt>@everything_printed</tt>::
        #       set to false until everything printed, then true
        #
        # Returns any formatted text that was not printed
        #
        def wrap(array)
          initialize_wrap(array)

          stop = false
          until stop
            # wrap before testing if enough height for this line because the
            # height of the highest fragment on this line will be used to
            # determine the line height
            @line_wrap.wrap_line(
              document: @document,
              kerning: @kerning,
              width: available_width,
              arranger: @arranger,
              disable_wrap_by_char: @disable_wrap_by_char,
            )

            if enough_height_for_this_line?
              move_baseline_down
              print_line
            else
              stop = true
            end

            stop ||= @single_line || @arranger.finished?
          end
          @text = @printed_lines.join("\n")
          @everything_printed = @arranger.finished?
          @arranger.unconsumed
        end

        private

        def print_line
          @nothing_printed = false
          printed_fragments = []
          fragments_this_line = []

          word_spacing = word_spacing_for_this_line
          @arranger.fragments.each do |fragment|
            fragment.word_spacing = word_spacing
            if fragment.text == "\n"
              printed_fragments << "\n" if @printed_lines.last == ''
              break
            end
            printed_fragments << fragment.text
            fragments_this_line << fragment
          end
          @arranger.fragments.replace([])

          accumulated_width = 0
          fragments_this_line.reverse! if @direction == :rtl
          fragments_this_line.each do |fragment_this_line|
            fragment_this_line.default_direction = @direction
            format_and_draw_fragment(
              fragment_this_line,
              accumulated_width,
              @line_wrap.width,
              word_spacing,
            )
            accumulated_width += fragment_this_line.width
          end

          @printed_lines << printed_fragments.map { |s|
            s.dup.force_encoding(::Encoding::UTF_8)
          }.join
        end

        def word_spacing_for_this_line
          if @align == :justify && @line_wrap.space_count.positive? &&
              !@line_wrap.paragraph_finished?
            (available_width - @line_wrap.width) / @line_wrap.space_count
          else
            0
          end
        end

        def enough_height_for_this_line?
          @line_height = @arranger.max_line_height
          @descender = @arranger.max_descender
          @ascender = @arranger.max_ascender
          diff =
            if @baseline_y.zero?
              @ascender + @descender
            else
              @descender + @line_height + @leading
            end
          require_relatived_total_height = @baseline_y.abs + diff
          if require_relatived_total_height > @height + 0.0001
            # no room for the full height of this line
            @arranger.repack_unretrieved
            false
          else
            true
          end
        end

        def initialize_wrap(array)
          @text = nil
          @arranger.format_array = array

          # these values will depend on the maximum value within a given line
          @line_height = 0
          @descender = 0
          @ascender = 0
          @baseline_y = 0

          @printed_lines = []
          @nothing_printed = true
          @everything_printed = false
        end

        def format_and_draw_fragment(fragment, accumulated_width, line_width, word_spacing)
          @arranger.apply_color_and_font_settings(fragment) do
            draw_fragment(
              fragment,
              accumulated_width,
              line_width,
              word_spacing,
            )
          end
        end
      end
    end
  end
end


module Prawn
  module Text
    # Fancy pretty text.
    module Formatted
      # @group Stable API

      # Draws the requested formatted text into a box.
      #
      # When the text overflows the rectangle shrink to fit or truncate the
      # text. Text boxes are independent of the document y position.
      #
      # @example
      #   formatted_text_box([{ :text => "hello" },
      #                       { :text => "world",
      #                         :size => 24,
      #                         :styles => [:bold, :italic] }])
      #
      # @param array [Array<Hash{Symbol => any}>]
      #   Formatted text is an array of hashes, where each hash defines text and
      #   format information. The following hash options are supported:
      #
      #   - `:text` --- the text to format according to the other hash options.
      #   - `:styles` --- an array of styles to apply to this text. Available
      #     styles include `:bold`, `:italic`, `:underline`, `:strikethrough`,
      #     `:subscript`, and `:superscript`.
      #   - `:size` ---a number denoting the font size to apply to this text.
      #   - `:character_spacing` --- a number denoting how much to increase or
      #     decrease the default spacing between characters.
      #   - `:font` --- the name of a font. The name must be an AFM font with
      #     the desired faces or must be a font that is already registered using
      #     {Prawn::Document#font_families}.
      #   - `:color` --- anything compatible with
      #     {Prawn::Graphics::Color#fill_color} and
      #     {Prawn::Graphics::Color#stroke_color}.
      #   - :link` --- a URL to which to create a link. A clickable link will be
      #     created to that URL. Note that you must explicitly underline and
      #     color using the appropriate tags if you which to draw attention to
      #     the link.
      #   - `:anchor` --- a destination that has already been or will be
      #     registered using
      #     `PDF::Core::Destinations#add_dest`{:.language-plain}. A clickable
      #     link will be created to that destination. Note that you must
      #     explicitly underline and color using the appropriate tags if you
      #     which to draw attention to the link.
      #   - `:local` --- a file or application to be opened locally. A clickable
      #     link will be created to the provided local file or application. If
      #     the file is another PDF, it will be opened in a new window. Note
      #     that you must explicitly underline and color using the appropriate
      #     options if you which to draw attention to the link.
      #   - `:draw_text_callback` --- if provided, this Proc will be called
      #     instead of {#draw_text!} once per fragment for every low-level
      #     addition of text to the page.
      #   - `:callback` --- an object (or array of such objects) with two
      #     methods: `#render_behind`{:.language-plain} and
      #     `#render_in_front`{:.language-plain}, which are called immediately
      #     prior to and immediately after rendering the text fragment and which
      #     are passed the fragment as an argument.
      # @param options [Hash{Symbol => any}]
      #   Accepts the same options as {Text::Box}.
      #
      # @return [Array<Hash>]
      #   A formatted text array representing any text that did not print under
      #   the current settings.
      #
      # @raise [Prawn::Text::Formatted::Arranger::BadFontFamily]
      #   If no font family is defined for the current font.
      # @raise [Prawn::Errors::CannotFit]
      #   If not wide enough to print any text.
      def formatted_text_box(array, options = {})
        Text::Formatted::Box.new(array, options.merge(document: self)).render
      end
    end
  end
end

# frozen_string_literal: true

# text/formatted/rectangle.rb : Implements text boxes with formatted text
#
# Copyright February 2010, Daniel Nelson. All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.
#

module Prawn
  module Text
    module Formatted
      # Formatted text box.
      #
      # Generally, one would use the {Prawn::Text::Formatted#formatted_text_box}
      # convenience method. However, using `Text::Formatted::Box.new` in
      # conjunction with `#render(dry_run: true)` enables one to do calculations
      # prior to placing text on the page, or to determine how much vertical
      # space was consumed by the printed text
      class Box
        include Prawn::Text::Formatted::Wrap

        # @group Experimental API

        # The text that was successfully printed (or, if `:dry_run` was
        # used, the text that would have been successfully printed).
        # @return [Array<Hash>]
        attr_reader :text

        # True if nothing printed (or, if `:dry_run` was used, nothing would
        # have been successfully printed).
        #
        # @return [Boolean]
        def nothing_printed?
          @nothing_printed
        end

        # True if everything printed (or, if `:dry_run` was used, everything
        # would have been successfully printed).
        #
        # @return [Boolean]
        def everything_printed?
          @everything_printed
        end

        # The upper left corner of the text box.
        # @return [Array(Number, Number)]
        attr_reader :at

        # The line height of the last line printed.
        # @return [Number]
        attr_reader :line_height

        # The height of the ascender of the last line printed.
        # @return [Number]
        attr_reader :ascender

        # The height of the descender of the last line printed.
        # @return [Number]
        attr_reader :descender

        # The leading used during printing.
        # @return [Number]
        attr_reader :leading

        # Gap between adjacent lines of text.
        #
        # @return [Number]
        def line_gap
          line_height - (ascender + descender)
        end

        # See Prawn::Text#text_box for valid options
        #
        # @param formatted_text [Array<Hash{Symbol => any}>]
        #   Formatted text is an array of hashes, where each hash defines text
        #   and format information. The following hash options are supported:
        #
        #   - `:text` --- the text to format according to the other hash
        #     options.
        #   - `:styles` --- an array of styles to apply to this text. Available
        #     styles include `:bold`, `:italic`, `:underline`, `:strikethrough`,
        #     `:subscript`, and `:superscript`.
        #   - `:size` ---a number denoting the font size to apply to this text.
        #   - `:character_spacing` --- a number denoting how much to increase or
        #     decrease the default spacing between characters.
        #   - `:font` --- the name of a font. The name must be an AFM font with
        #     the desired faces or must be a font that is already registered
        #     using {Prawn::Document#font_families}.
        #   - `:color` --- anything compatible with
        #     {Prawn::Graphics::Color#fill_color} and
        #     {Prawn::Graphics::Color#stroke_color}.
        #   - :link` --- a URL to which to create a link. A clickable link will
        #     be created to that URL. Note that you must explicitly underline
        #     and color using the appropriate tags if you which to draw
        #     attention to the link.
        #   - `:anchor` --- a destination that has already been or will be
        #     registered using `PDF::Core::Destinations#add_dest`. A clickable
        #     link will be created to that destination. Note that you must
        #     explicitly underline and color using the appropriate tags if you
        #     which to draw attention to the link.
        #   - `:local` --- a file or application to be opened locally.
        #     A clickable link will be created to the provided local file or
        #     application. If the file is another PDF, it will be opened in
        #     a new window. Note that you must explicitly underline and color
        #     using the appropriate options if you which to draw attention to
        #     the link.
        #   - `:draw_text_callback` --- if provided, this Proc will be called
        #     instead of {Prawn::Document#draw_text!} once per fragment for
        #     every low-level addition of text to the page.
        #   - `:callback` --- an object (or array of such objects) with two
        #     methods: `render_behind` and `render_in_front`, which are called
        #     immediately prior to and immediately after rendering the text
        #     fragment and which are passed the fragment as an argument.
        # @param options [Hash{Symbol => any}]
        # @option options :document [Prawn::Document] Owning document.
        # @option options :kerning [Boolean]
        #   (value of document.default_kerning?)
        #   Whether or not to use kerning (if it is available with the current
        #   font).
        # @option options :size [Number] (current font size)
        #   The font size to use.
        # @option options :character_spacing [Number] (0)
        #   The amount of space to add to or remove from the default character
        #   spacing.
        # @option options :disable_wrap_by_char [Boolean] (false)
        #   Whether or not to prevent mid-word breaks when text does not fit in
        #   box.
        # @option options :mode [Symbol] (:fill)
        #   The text rendering mode. See documentation for
        #   {Prawn::Document#text_rendering_mode} for a list of valid options.
        # @option option :style [Symbol] (current style)
        #   The style to use. The requested style must be part of the current
        #   font family.
        # @option option :at [Array(Number, Number)] (bounds top left corner)
        #   The upper left corner of the box.
        # @option options :width [Number] (bounds.right - at[0])
        #   The width of the box.
        # @option options :height [Number] (default_height())
        #   The height of the box.
        # @option options :direction [:ltr, :rtl]
        #   (value of document.text_direction)
        #   Direction of the text (left-to-right or right-to-left).
        # @option options :fallback_fonts [Array<String>]
        #   An array of font names. Each name must be the name of an AFM font or
        #   the name that was used to register a family of external fonts (see
        #   {Prawn::Document#font_families}). If present, then each glyph will
        #   be rendered using the first font that includes the glyph, starting
        #   with the current font and then moving through `:fallback_fonts`.
        # @option options :align [:left, :center, :right, :justify]
        #   (:left if direction is :ltr, :right if direction is :rtl)
        #   Alignment within the bounding box.
        # @option options :valign [:top, :center, :bottom] (:top)
        #   Vertical alignment within the bounding box.
        # @option options :rotate [Number]
        #   The angle to rotate the text.
        # @option options :rotate_around
        #   [:center, :upper_left, :upper_right, :lower_right, :lower_left]
        #   (:upper_left)
        #   The point around which to rotate the text.
        # @option options :leading [Number] (value of document.default_leading)
        #   Additional space between lines.
        # @option options :single_line [Boolean] (false)
        #   If true, then only the first line will be drawn.
        # @option options :overflow [:truncate, :shrink_to_fit, :expand]
        #   (:truncate)
        #   This controls the behavior when the amount of text exceeds the
        #   available space.
        # @option options :min_font_size [Number] (5)
        #   The minimum font size to use when `:overflow` is set to
        #   `:shrink_to_fit` (that is the font size will not be reduced to less
        #   than this value, even if it means that some text will be cut off).
        def initialize(formatted_text, options = {})
          @inked = false
          Prawn.verify_options(valid_options, options)
          options = options.dup

          self.class.extensions.reverse_each { |e| extend(e) }

          @overflow = options[:overflow] || :truncate
          @disable_wrap_by_char = options[:disable_wrap_by_char]

          self.original_text = formatted_text
          @text = nil

          @document = options[:document]
          @direction = options[:direction] || @document.text_direction
          @fallback_fonts = options[:fallback_fonts] ||
            @document.fallback_fonts
          @at = (
            options[:at] || [@document.bounds.left, @document.bounds.top]
          ).dup
          @width = options[:width] ||
            (@document.bounds.right - @at[0])
          @height = options[:height] || default_height
          @align = options[:align] ||
            (@direction == :rtl ? :right : :left)
          @vertical_align = options[:valign] || :top
          @leading = options[:leading] || @document.default_leading
          @character_spacing = options[:character_spacing] ||
            @document.character_spacing
          @mode = options[:mode] || @document.text_rendering_mode
          @rotate = options[:rotate] || 0
          @rotate_around = options[:rotate_around] || :upper_left
          @single_line = options[:single_line]
          @draw_text_callback = options[:draw_text_callback]

          # if the text rendering mode is :unknown, force it back to :fill
          if @mode == :unknown
            @mode = :fill
          end

          if @overflow == :expand
            # if set to expand, then we simply set the bottom
            # as the bottom of the document bounds, since that
            # is the maximum we should expand to
            @height = default_height
            @overflow = :truncate
          end
          @min_font_size = options[:min_font_size] || 5
          if options[:kerning].nil?
            options[:kerning] = @document.default_kerning?
          end
          @options = {
            kerning: options[:kerning],
            size: options[:size],
            style: options[:style],
          }

          super(formatted_text, options)
        end

        # Render text to the document based on the settings defined in
        # constructor.
        #
        # In order to facilitate look-ahead calculations, this method accepts
        # a `dry_run: true` option. If provided, then everything is executed as
        # if rendering, with the exception that nothing is drawn on the page.
        # Useful for look-ahead computations of height, unprinted text, etc.
        #
        # @param flags [Hash{Symbol => any}]
        # @option flags :dry_run [Boolean] (false)
        #   Do not draw the text. Everything else is done.
        # @return [Array<Hash>]
        #   A formatted text array representing any text that did not print
        #   under the current settings.
        # @raise [Prawn::Text::Formatted::Arranger::BadFontFamily]
        #   If no font family is defined for the current font.
        # @raise [Prawn::Errors::CannotFit]
        #   If not wide enough to print any text.
        def render(flags = {})
          unprinted_text = []

          @document.save_font do
            @document.character_spacing(@character_spacing) do
              @document.text_rendering_mode(@mode) do
                process_options

                text = normalized_text(flags)

                @document.font_size(@font_size) do
                  shrink_to_fit(text) if @overflow == :shrink_to_fit
                  process_vertical_alignment(text)
                  @inked = true unless flags[:dry_run]
                  unprinted_text =
                    if @rotate != 0 && @inked
                      render_rotated(text)
                    else
                      wrap(text)
                    end
                  @inked = false
                end
              end
            end
          end

          unprinted_text.map do |e|
            e.merge(text: @document.font.to_utf8(e[:text]))
          end
        end

        # The width available at this point in the box.
        #
        # @return [Number]
        def available_width
          @width
        end

        # The height actually used during the previous {render}.
        #
        # @return [Number]
        def height
          return 0 if @baseline_y.nil? || @descender.nil?

          (@baseline_y - @descender).abs
        end

        # @private
        # @param fragment [Prawn::Text::Formatted::Fragment]
        # @param accumulated_width [Number]
        # @param line_width [Number]
        # @param word_spacing [Number]
        # @return [void]
        def draw_fragment(
          fragment, accumulated_width = 0, line_width = 0, word_spacing = 0
        )
          case @align
          when :left
            x = @at[0]
          when :center
            x = @at[0] + (@width * 0.5) - (line_width * 0.5)
          when :right
            x = @at[0] + @width - line_width
          when :justify
            x =
              if @direction == :ltr
                @at[0]
              else
                @at[0] + @width - line_width
              end
          else
            raise ArgumentError,
              'align must be one of :left, :right, :center or :justify symbols'
          end

          x += accumulated_width

          y = @at[1] + @baseline_y

          y += fragment.y_offset

          fragment.left = x
          fragment.baseline = y

          if @inked
            draw_fragment_underlays(fragment)

            @document.word_spacing(word_spacing) do
              if @draw_text_callback
                @draw_text_callback.call(
                  fragment.text,
                  at: [x, y],
                  kerning: @kerning,
                )
              else
                @document.draw_text!(
                  fragment.text,
                  at: [x, y],
                  kerning: @kerning,
                )
              end
            end

            draw_fragment_overlays(fragment)
          end
        end

        # @group Extension API

        # Text box extensions.
        #
        # Example:
        #
        # ```ruby
        # module MyWrap
        #   def wrap(array)
        #     initialize_wrap([{ text: 'all your base are belong to us' }])
        #     @line_wrap.wrap_line(
        #       document: @document,
        #       kerning: @kerning,
        #       width: 10000,
        #       arranger: @arranger
        #     )
        #     fragment = @arranger.retrieve_fragment
        #     format_and_draw_fragment(fragment, 0, @line_wrap.width, 0)
        #     []
        #   end
        # end
        #
        # Prawn::Text::Formatted::Box.extensions << MyWrap
        #
        # box = Prawn::Text::Formatted::Box.new('hello world')
        # box.render("why can't I print anything other than" +
        #            '"all your base are belong to us"?')
        # ```
        #
        # See {Prawn::Text::Formatted::Wrap} for what is required of the
        # wrap method if you want to override the default wrapping algorithm.
        #
        # @return [Array<Module>]
        def self.extensions
          @extensions ||= []
        end

        # @private
        def self.inherited(base)
          super
          extensions.each { |e| base.extensions << e }
        end

        # @private
        def valid_options
          PDF::Core::Text::VALID_OPTIONS + %i[
            at
            height width
            align valign
            rotate rotate_around
            overflow min_font_size
            disable_wrap_by_char
            leading character_spacing
            mode single_line
            document
            direction
            fallback_fonts
            draw_text_callback
          ]
        end

        private

        def normalized_text(flags)
          text = normalize_encoding

          text.each { |t| t.delete(:color) } if flags[:dry_run]

          text
        end

        def original_text
          @original_array.map(&:dup)
        end

        def original_text=(formatted_text)
          @original_array = formatted_text
        end

        def normalize_encoding
          formatted_text = original_text

          unless @fallback_fonts.empty?
            formatted_text = process_fallback_fonts(formatted_text)
          end

          formatted_text.each do |hash|
            if hash[:font]
              @document.font(hash[:font]) do
                hash[:text] = @document.font.normalize_encoding(hash[:text])
              end
            else
              hash[:text] = @document.font.normalize_encoding(hash[:text])
            end
          end

          formatted_text
        end

        def process_fallback_fonts(formatted_text)
          modified_formatted_text = []

          formatted_text.each do |hash|
            fragments = analyze_glyphs_for_fallback_font_support(hash)
            modified_formatted_text.concat(fragments)
          end

          modified_formatted_text
        end

        def analyze_glyphs_for_fallback_font_support(hash)
          font_glyph_pairs = []

          original_font = @document.font.family
          fragment_font = hash[:font] || original_font
          fragment_font_options =
            (fragment_font_style = font_style(hash[:styles])) == :normal ? {} : { style: fragment_font_style }

          fallback_fonts = @fallback_fonts.dup
          # always default back to the current font if the glyph is missing from
          # all fonts
          fallback_fonts << fragment_font

          @document.save_font do
            hash[:text].each_char do |char|
              font_glyph_pairs << [
                find_font_for_this_glyph(
                  char,
                  fragment_font,
                  fallback_fonts.dup,
                  fragment_font_options,
                ),
                char,
              ]
            end
          end

          # Don't add a :font to fragments if it wasn't there originally
          if hash[:font].nil?
            font_glyph_pairs.each do |pair|
              pair[0] = nil if pair[0] == original_font
            end
          end

          form_fragments_from_like_font_glyph_pairs(font_glyph_pairs, hash)
        end

        def font_style(styles)
          if styles
            if styles.include?(:bold)
              styles.include?(:italic) ? :bold_italic : :bold
            elsif styles.include?(:italic)
              :italic
            else
              :normal
            end
          else
            :normal
          end
        end

        def find_font_for_this_glyph(char, current_font, fallback_fonts, current_font_options = {})
          @document.font(current_font, current_font_options)
          if fallback_fonts.empty? || @document.font.glyph_present?(char)
            current_font
          else
            find_font_for_this_glyph(char, fallback_fonts.shift, fallback_fonts, current_font_options)
          end
        end

        def form_fragments_from_like_font_glyph_pairs(font_glyph_pairs, hash)
          fragments = []
          fragment = nil
          current_font = nil

          font_glyph_pairs.each do |font, char|
            if font != current_font || fragments.count.zero?
              current_font = font
              fragment = hash.dup
              fragment[:text] = char
              fragment[:font] = font unless font.nil?
              fragments << fragment
            else
              fragment[:text] += char
            end
          end

          fragments
        end

        def move_baseline_down
          if @baseline_y.zero?
            @baseline_y = -@ascender
          else
            @baseline_y -= (@line_height + @leading)
          end
        end

        # Returns the default height to be used if none is provided or if the
        # overflow option is set to :expand. If we are in a stretchy bounding
        # box, assume we can stretch to the bottom of the innermost non-stretchy
        # box.
        #
        def default_height
          # Find the "frame", the innermost non-stretchy bbox.
          frame = @document.bounds
          frame = frame.parent while frame.stretchy? && frame.parent

          @at[1] + @document.bounds.absolute_bottom - frame.absolute_bottom
        end

        def process_vertical_alignment(text)
          # The vertical alignment must only be done once per text box, but
          # we need to wait until render() is called so that the fonts are set
          # up properly for wrapping. So guard with a boolean to ensure this is
          # only run once.
          if instance_variable_defined?("@vertical_alignment_processed") &&
              @vertical_alignment_processed
            return
          end

          @vertical_alignment_processed = true

          return if @vertical_align == :top

          wrap(text)

          case @vertical_align
          when :center
            @at[1] -= (@height - height + @descender) * 0.5
          when :bottom
            @at[1] -= (@height - height)
          else
            raise ArgumentError,
              'valign must be one of :top, :bottom or :center symbols'
          end

          @height = height
        end

        # Decrease the font size until the text fits or the min font
        # size is reached
        def shrink_to_fit(text)
          loop do
            if @disable_wrap_by_char && @font_size > @min_font_size
              begin
                wrap(text)
              rescue Errors::CannotFit
                # Ignore errors while we can still attempt smaller
                # font sizes.
              end
            else
              wrap(text)
            end

            break if @everything_printed || @font_size <= @min_font_size

            @font_size = [@font_size - 0.5, @min_font_size].max
            @document.font_size = @font_size
          end
        end

        def process_options
          # must be performed within a save_font block because
          # document.process_text_options sets the font
          @document.process_text_options(@options)
          @font_size = @options[:size]
          @kerning = @options[:kerning]
        end

        def render_rotated(text)
          unprinted_text = ''

          case @rotate_around
          when :center
            x = @at[0] + (@width * 0.5)
            y = @at[1] - (@height * 0.5)
          when :upper_right
            x = @at[0] + @width
            y = @at[1]
          when :lower_right
            x = @at[0] + @width
            y = @at[1] - @height
          when :lower_left
            x = @at[0]
            y = @at[1] - @height
          else
            x = @at[0]
            y = @at[1]
          end

          @document.rotate(@rotate, origin: [x, y]) do
            unprinted_text = wrap(text)
          end
          unprinted_text
        end

        def draw_fragment_underlays(fragment)
          fragment.callback_objects.each do |obj|
            obj.render_behind(fragment) if obj.respond_to?(:render_behind)
          end
        end

        def draw_fragment_overlays(fragment)
          draw_fragment_overlay_styles(fragment)
          draw_fragment_overlay_link(fragment)
          draw_fragment_overlay_anchor(fragment)
          draw_fragment_overlay_local(fragment)
          fragment.callback_objects.each do |obj|
            obj.render_in_front(fragment) if obj.respond_to?(:render_in_front)
          end
        end

        def draw_fragment_overlay_link(fragment)
          return unless fragment.link

          box = fragment.absolute_bounding_box
          @document.link_annotation(
            box,
            Border: [0, 0, 0],
            A: {
              Type: :Action,
              S: :URI,
              URI: PDF::Core::LiteralString.new(fragment.link),
            },
          )
        end

        def draw_fragment_overlay_anchor(fragment)
          return unless fragment.anchor

          box = fragment.absolute_bounding_box
          @document.link_annotation(
            box,
            Border: [0, 0, 0],
            Dest: fragment.anchor,
          )
        end

        def draw_fragment_overlay_local(fragment)
          return unless fragment.local

          box = fragment.absolute_bounding_box
          @document.link_annotation(
            box,
            Border: [0, 0, 0],
            A: {
              Type: :Action,
              S: :Launch,
              F: PDF::Core::LiteralString.new(fragment.local),
              NewWindow: true,
            },
          )
        end

        def draw_fragment_overlay_styles(fragment)
          if fragment.styles.include?(:underline)
            @document.stroke_line(fragment.underline_points)
          end

          if fragment.styles.include?(:strikethrough)
            @document.stroke_line(fragment.strikethrough_points)
          end
        end
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Text
    module Formatted
      # Implements a bi-directional parser between a subset of html and
      # formatted text arrays.
      class Parser
        # @group Extension API

        # Parser regular expression.
        # @private
        PARSER_REGEX =
          begin
            regex_string =
              "\n|" \
                '<b>|</b>|' \
                '<i>|</i>|' \
                '<u>|</u>|' \
                '<strikethrough>|</strikethrough>|' \
                '<sub>|</sub>|' \
                '<sup>|</sup>|' \
                '<link[^>]*>|</link>|' \
                '<color[^>]*>|</color>|' \
                '<font[^>]*>|</font>|' \
                '<strong>|</strong>|' \
                '<em>|</em>|' \
                '<a[^>]*>|</a>|' \
                "[^<\n]+"
            Regexp.new(regex_string, Regexp::MULTILINE)
          end

        # Escaped characters.
        # @private
        ESCAPE_CHARS = {
          '&' => '&amp;',
          '>' => '&gt;',
          '<' => '&lt;',
        }.freeze

        # @private
        UNESCAPE_CHARS = ESCAPE_CHARS.invert.freeze

        # Parse formatted string.
        #
        # @param string [String]
        # @return [Array<Hash>] Text fragments.
        def self.format(string, *_args)
          tokens = string.gsub(%r{<br\s*/?>}, "\n").scan(PARSER_REGEX)
          array_from_tokens(tokens)
        end

        # Serialize text fragments to an inline format string.
        #
        # @param array [Array<Hash>]
        # @return [String]
        def self.to_string(array)
          prefixes = {
            bold: '<b>',
            italic: '<i>',
            underline: '<u>',
            strikethrough: '<strikethrough>',
            subscript: '<sub>',
            superscript: '<sup>',
          }
          suffixes = {
            bold: '</b>',
            italic: '</i>',
            underline: '</u>',
            strikethrough: '</strikethrough>',
            subscript: '</sub>',
            superscript: '</sup>',
          }
          array
            .map { |hash|
              prefix = ''
              suffix = ''
              hash[:styles]&.each do |style|
                prefix += prefixes[style]
                suffix = suffixes[style] + suffix
              end

              font = hash[:font] ? " name='#{hash[:font]}'" : nil
              size = hash[:size] ? " size='#{hash[:size]}'" : nil
              character_spacing =
                if hash[:character_spacing]
                  " character_spacing='#{hash[:character_spacing]}'"
                end
              if font || size || character_spacing
                prefix += "<font#{font}#{size}#{character_spacing}>"
                suffix = '</font>'
              end

              link = hash[:link] ? " href='#{hash[:link]}'" : nil
              anchor = hash[:anchor] ? " anchor='#{hash[:anchor]}'" : nil
              if link || anchor
                prefix += "<link#{link}#{anchor}>"
                suffix = '</link>'
              end

              if hash[:color]
                prefix +=
                  if hash[:color].is_a?(Array)
                    "<color c='#{hash[:color][0]}' " \
                      "m='#{hash[:color][1]}' " \
                      "y='#{hash[:color][2]}' " \
                      "k='#{hash[:color][3]}'>"
                  else
                    "<color rgb='#{hash[:color]}'>"
                  end
                suffix = '</color>'
              end

              string = escape(hash[:text])
              prefix + string + suffix
            }
            .join
        end

        # Break text into paragraphs.
        #
        # @private
        # @param array [Array<Hash>] Text fragments.
        # @return [Array<Array<Hash>>] Pragraphs of text fragments.
        def self.array_paragraphs(array)
          paragraphs = []
          paragraph = []
          previous_string = "\n"
          scan_pattern = /[^\n]+|\n/
          array.each do |hash|
            hash[:text].scan(scan_pattern).each do |string|
              if string == "\n"
                if previous_string == "\n"
                  paragraph << hash.dup.merge(text: "\n")
                end
                paragraphs << paragraph unless paragraph.empty?
                paragraph = []
              else
                paragraph << hash.dup.merge(text: string)
              end
              previous_string = string
            end
          end
          paragraphs << paragraph unless paragraph.empty?
          paragraphs
        end

        # @private
        # @param tokens [Array<String>]
        # @return [Array<Hash>]
        def self.array_from_tokens(tokens)
          array = []
          styles = []
          colors = []
          link = nil
          anchor = nil
          local = nil
          fonts = []
          sizes = []
          character_spacings = []

          tokens.each do |token|
            case token
            when '<b>', '<strong>'
              styles << :bold
            when '<i>', '<em>'
              styles << :italic
            when '<u>'
              styles << :underline
            when '<strikethrough>'
              styles << :strikethrough
            when '<sub>'
              styles << :subscript
            when '<sup>'
              styles << :superscript
            when '</b>', '</strong>'
              styles.delete(:bold)
            when '</i>', '</em>'
              styles.delete(:italic)
            when '</u>'
              styles.delete(:underline)
            when '</strikethrough>'
              styles.delete(:strikethrough)
            when '</sub>'
              styles.delete(:subscript)
            when '</sup>'
              styles.delete(:superscript)
            when '</link>', '</a>'
              link = nil
              anchor = nil
              local = nil
            when '</color>'
              colors.pop
            when '</font>'
              fonts.pop
              sizes.pop
              character_spacings.pop
            when /^<link[^>]*>$/, /^<a[^>]*>$/
              matches = /href="([^"]*)"/.match(token) ||
                /href='([^']*)'/.match(token)
              link = matches[1] unless matches.nil?

              matches = /anchor="([^"]*)"/.match(token) ||
                /anchor='([^']*)'/.match(token)
              anchor = matches[1] unless matches.nil?

              matches = /local="([^"]*)"/.match(token) ||
                /local='([^']*)'/.match(token)
              local = matches[1] unless matches.nil?
            when /^<color[^>]*>$/
              matches = /rgb="#?([^"]*)"/.match(token) ||
                /rgb='#?([^']*)'/.match(token)
              colors << matches[1] if matches

              match = /c="#?([^"]*)"/.match(token) ||
                /c='#?([^']*)'/.match(token)
              c = Integer(match[1], 10) unless match.nil?
              match = /m="#?([^"]*)"/.match(token) ||
                /m='#?([^']*)'/.match(token)
              m = Integer(match[1], 10) unless match.nil?
              match = /y="#?([^"]*)"/.match(token) ||
                /y='#?([^']*)'/.match(token)
              y = Integer(match[1], 10) unless match.nil?
              match = /k="#?([^"]*)"/.match(token) ||
                /k='#?([^']*)'/.match(token)
              k = Integer(match[1], 10) unless match.nil?
              colors << [c, m, y, k] if [c, m, y, k].all?

              # intend to support rgb="#ffffff" or rgb='#ffffff',
              # r="255" g="255" b="255" or r='255' g='255' b='255',
              # and c="100" m="100" y="100" k="100" or
              # c='100' m='100' y='100' k='100'
              # color = { :rgb => "#ffffff" }
              # color = { :r => 255, :g => 255, :b => 255 }
              # color = { :c => 100, :m => 100, :y => 100, :k => 100 }
            when /^<font[^>]*>$/
              matches = /name="([^"]*)"/.match(token) ||
                /name='([^']*)'/.match(token)
              fonts << matches[1] unless matches.nil?

              matches = /size="([^"]*)"/.match(token) ||
                /size='([^']*)'/.match(token)
              sizes << Float(matches[1]) unless matches.nil?

              matches = /character_spacing="([^"]*)"/.match(token) ||
                /character_spacing='([^']*)'/.match(token)
              character_spacings << Float(matches[1]) unless matches.nil?
            else
              string = unescape(token)
              array << {
                text: string,
                styles: styles.dup,
                color: colors.last,
                local: local,
                link: link,
                anchor: anchor,
                font: fonts.last,
                size: sizes.last,
                character_spacing: character_spacings.last,
              }
            end
          end
          array
        end

        # Escape characters that can interfere with inline format parsing.
        #
        # @param text [String]
        # @return [String]
        def self.escape(text)
          text.gsub(Regexp.union(ESCAPE_CHARS.keys), ESCAPE_CHARS)
        end

        # Unescape characters that can interfere with inline format parsing.
        #
        # @param text [String]
        # @return [String]
        def self.unescape(text)
          text.gsub(Regexp.union(UNESCAPE_CHARS.keys), UNESCAPE_CHARS)
        end
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Text
    module Formatted
      # Prawn::Text::Formatted::Fragment is a state store for a formatted text
      # fragment. It does not render anything.
      #
      # @private
      class Fragment
        attr_reader :format_state
        attr_reader :text
        attr_writer :width
        attr_accessor :line_height
        attr_accessor :descender
        attr_accessor :ascender
        attr_accessor :word_spacing
        attr_accessor :left
        attr_accessor :baseline

        # @param text [String]
        # @param format_state [Hash{Symbol => any}]
        # @param document [Prawn::Documnt]
        def initialize(text, format_state, document)
          @format_state = format_state
          @document = document
          @word_spacing = 0

          # keep the original value of "text", so we can reinitialize @text if
          # formatting parameters like text direction are changed
          @original_text = text
          @text = process_text(@original_text)
        end

        # Width of fragment.
        #
        # @return [Number]
        def width
          if @word_spacing.zero? then @width
          else
            @width + (@word_spacing * space_count)
          end
        end

        # Height of fragment.
        #
        # @return [Number]
        def height
          top - bottom
        end

        # Is this a subscript fragment?
        #
        # @return [Boolean]
        def subscript?
          styles.include?(:subscript)
        end

        # Is this a superscript fragment?
        #
        # @return [Boolean]
        def superscript?
          styles.include?(:superscript)
        end

        # Vertical offset of the fragment.
        #
        # @return [Number]
        def y_offset
          if subscript? then -descender
          elsif superscript? then 0.85 * ascender
          else
            0
          end
        end

        # Fragment bounding box, relative to the containing bounding box.
        #
        # @return [Array(Number, Number, Number, Number)]
        def bounding_box
          [left, bottom, right, top]
        end

        # Fragment bounding box, relative to the containing page.
        #
        # @return [Array(Number, Number, Number, Number)]
        def absolute_bounding_box
          box = bounding_box
          box[0] += @document.bounds.absolute_left
          box[2] += @document.bounds.absolute_left
          box[1] += @document.bounds.absolute_bottom
          box[3] += @document.bounds.absolute_bottom
          box
        end

        # Underline endpoints.
        #
        # @return [Array(Array(Number, Number), Array(Number, Number))]
        def underline_points
          y = baseline - 1.25
          [[left, y], [right, y]]
        end

        # Strikethrough endpoints.
        #
        # @return [Array(Array(Number, Number), Array(Number, Number))]
        def strikethrough_points
          y = baseline + (ascender * 0.3)
          [[left, y], [right, y]]
        end

        # Fragment font styles.
        #
        # @return [Array<Symbol>]
        def styles
          @format_state[:styles] || []
        end

        # Fragment link.
        #
        # @return [String, nil]
        def link
          @format_state[:link]
        end

        # Anchor.
        #
        # @return [PDF::Core::Reference, Array, Hash]
        def anchor
          @format_state[:anchor]
        end

        # Local destination.
        #
        # @return [String]
        def local
          @format_state[:local]
        end

        # Fragment color.
        #
        # @return [Color]
        def color
          @format_state[:color]
        end

        # Fragment font name.
        #
        # @return [String]
        def font
          @format_state[:font]
        end

        # Font size.
        #
        # @return [Number]
        def size
          @format_state[:size]
        end

        # Character spacing.
        #
        # @return [Number]
        def character_spacing
          @format_state[:character_spacing] ||
            @document.character_spacing
        end

        # Text direction.
        #
        # @return [:ltr, :rtl]
        def direction
          @format_state[:direction]
        end

        # Set default text direction.
        #
        # @param direction [:ltr, :rtl]
        # @return [void]
        def default_direction=(direction)
          unless @format_state[:direction]
            @format_state[:direction] = direction
            @text = process_text(@original_text)
          end
        end

        # Keep trailing spaces.
        #
        # @return [void]
        def include_trailing_white_space!
          @format_state.delete(:exclude_trailing_white_space)
          @text = process_text(@original_text)
        end

        # Number of spaces in the text.
        #
        # @return [Integer]
        def space_count
          @text.count(' ')
        end

        # Callbacks.
        #
        # @return [Array]
        def callback_objects
          callback = @format_state[:callback]
          if callback.nil?
            []
          elsif callback.is_a?(Array)
            callback
          else
            [callback]
          end
        end

        # Horizontal coordinate of the right side of the fragment.
        #
        # @return [Number]
        def right
          left + width
        end

        # Vertical coordinate of the top side of the fragment.
        #
        # @return [Number]
        def top
          baseline + ascender
        end

        # Vertical coordinate of the bottom side of the fragment.
        #
        # @return [Number]
        def bottom
          baseline - descender
        end

        # Coordinates of the top left corner of the fragment.
        #
        # @return [Array(Number, Number)]
        def top_left
          [left, top]
        end

        # Coordinates of the top right corner of the fragment.
        #
        # @return [Array(Number, Number)]
        def top_right
          [right, top]
        end

        # Coordinates of the bottom right corner of the fragment.
        #
        # @return [Array(Number, Number)]
        def bottom_right
          [right, bottom]
        end

        # Coordinates of the bottom left corner of the fragment.
        #
        # @return [Array(Number, Number)]
        def bottom_left
          [left, bottom]
        end

        # Absolute horizontal coordinate of the left side of the fragment.
        #
        # @return [Number]
        def absolute_left
          absolute_bounding_box[0]
        end

        # Absolute horizontal coordinate of the right side of the fragment.
        #
        # @return [Number]
        def absolute_right
          absolute_bounding_box[2]
        end

        # Absolute vertical coordinate of the top side of the fragment.
        #
        # @return [Number]
        def absolute_top
          absolute_bounding_box[3]
        end

        # Absolute vertical coordinate of the bottom side of the fragment.
        #
        # @return [Number]
        def absolute_bottom
          absolute_bounding_box[1]
        end

        # Absolute coordinates of the top left corner of the fragment.
        #
        # @return [Array(Number, Number)]
        def absolute_top_left
          [absolute_left, absolute_top]
        end

        # Absolute coordinates of the top right corner of the fragment.
        #
        # @return [Array(Number, Number)]
        def absolute_top_right
          [absolute_right, absolute_top]
        end

        # Absolute coordinates of the bottom left corner of the fragment.
        #
        # @return [Array(Number, Number)]
        def absolute_bottom_left
          [absolute_left, absolute_bottom]
        end

        # Absolute coordinates of the bottom right corner of the fragment.
        #
        # @return [Array(Number, Number)]
        def absolute_bottom_right
          [absolute_right, absolute_bottom]
        end

        private

        def process_text(text)
          string = strip_zero_width_spaces(text)

          if exclude_trailing_white_space?
            string = string.rstrip

            if soft_hyphens_need_processing?(string)
              string = process_soft_hyphens(string[0..-2]) + string[-1..]
            end
          elsif soft_hyphens_need_processing?(string)
            string = process_soft_hyphens(string)
          end

          if direction == :rtl
            string.reverse
          else
            string
          end
        end

        def exclude_trailing_white_space?
          @format_state[:exclude_trailing_white_space]
        end

        def soft_hyphens_need_processing?(string)
          !string.empty? && normalized_soft_hyphen
        end

        def normalized_soft_hyphen
          @format_state[:normalized_soft_hyphen]
        end

        def process_soft_hyphens(string)
          if string.encoding != normalized_soft_hyphen.encoding
            string.force_encoding(normalized_soft_hyphen.encoding)
          end

          string.gsub(normalized_soft_hyphen, '')
        end

        def strip_zero_width_spaces(string)
          if string.encoding == ::Encoding::UTF_8
            string.gsub(Prawn::Text::ZWSP, '')
          else
            string
          end
        end
      end
    end
  end
end


# frozen_string_literal: true

# frozen_string_literal: true

# text/formatted/rectangle.rb : Implements text boxes with formatted text
#
# Copyright February 2010, Daniel Nelson. All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.
#

module Prawn
  module Text
    module Formatted
      # Formatted text box.
      #
      # Generally, one would use the {Prawn::Text::Formatted#formatted_text_box}
      # convenience method. However, using `Text::Formatted::Box.new` in
      # conjunction with `#render(dry_run: true)` enables one to do calculations
      # prior to placing text on the page, or to determine how much vertical
      # space was consumed by the printed text
      class Box
        include Prawn::Text::Formatted::Wrap

        # @group Experimental API

        # The text that was successfully printed (or, if `:dry_run` was
        # used, the text that would have been successfully printed).
        # @return [Array<Hash>]
        attr_reader :text

        # True if nothing printed (or, if `:dry_run` was used, nothing would
        # have been successfully printed).
        #
        # @return [Boolean]
        def nothing_printed?
          @nothing_printed
        end

        # True if everything printed (or, if `:dry_run` was used, everything
        # would have been successfully printed).
        #
        # @return [Boolean]
        def everything_printed?
          @everything_printed
        end

        # The upper left corner of the text box.
        # @return [Array(Number, Number)]
        attr_reader :at

        # The line height of the last line printed.
        # @return [Number]
        attr_reader :line_height

        # The height of the ascender of the last line printed.
        # @return [Number]
        attr_reader :ascender

        # The height of the descender of the last line printed.
        # @return [Number]
        attr_reader :descender

        # The leading used during printing.
        # @return [Number]
        attr_reader :leading

        # Gap between adjacent lines of text.
        #
        # @return [Number]
        def line_gap
          line_height - (ascender + descender)
        end

        # See Prawn::Text#text_box for valid options
        #
        # @param formatted_text [Array<Hash{Symbol => any}>]
        #   Formatted text is an array of hashes, where each hash defines text
        #   and format information. The following hash options are supported:
        #
        #   - `:text` --- the text to format according to the other hash
        #     options.
        #   - `:styles` --- an array of styles to apply to this text. Available
        #     styles include `:bold`, `:italic`, `:underline`, `:strikethrough`,
        #     `:subscript`, and `:superscript`.
        #   - `:size` ---a number denoting the font size to apply to this text.
        #   - `:character_spacing` --- a number denoting how much to increase or
        #     decrease the default spacing between characters.
        #   - `:font` --- the name of a font. The name must be an AFM font with
        #     the desired faces or must be a font that is already registered
        #     using {Prawn::Document#font_families}.
        #   - `:color` --- anything compatible with
        #     {Prawn::Graphics::Color#fill_color} and
        #     {Prawn::Graphics::Color#stroke_color}.
        #   - :link` --- a URL to which to create a link. A clickable link will
        #     be created to that URL. Note that you must explicitly underline
        #     and color using the appropriate tags if you which to draw
        #     attention to the link.
        #   - `:anchor` --- a destination that has already been or will be
        #     registered using `PDF::Core::Destinations#add_dest`. A clickable
        #     link will be created to that destination. Note that you must
        #     explicitly underline and color using the appropriate tags if you
        #     which to draw attention to the link.
        #   - `:local` --- a file or application to be opened locally.
        #     A clickable link will be created to the provided local file or
        #     application. If the file is another PDF, it will be opened in
        #     a new window. Note that you must explicitly underline and color
        #     using the appropriate options if you which to draw attention to
        #     the link.
        #   - `:draw_text_callback` --- if provided, this Proc will be called
        #     instead of {Prawn::Document#draw_text!} once per fragment for
        #     every low-level addition of text to the page.
        #   - `:callback` --- an object (or array of such objects) with two
        #     methods: `render_behind` and `render_in_front`, which are called
        #     immediately prior to and immediately after rendering the text
        #     fragment and which are passed the fragment as an argument.
        # @param options [Hash{Symbol => any}]
        # @option options :document [Prawn::Document] Owning document.
        # @option options :kerning [Boolean]
        #   (value of document.default_kerning?)
        #   Whether or not to use kerning (if it is available with the current
        #   font).
        # @option options :size [Number] (current font size)
        #   The font size to use.
        # @option options :character_spacing [Number] (0)
        #   The amount of space to add to or remove from the default character
        #   spacing.
        # @option options :disable_wrap_by_char [Boolean] (false)
        #   Whether or not to prevent mid-word breaks when text does not fit in
        #   box.
        # @option options :mode [Symbol] (:fill)
        #   The text rendering mode. See documentation for
        #   {Prawn::Document#text_rendering_mode} for a list of valid options.
        # @option option :style [Symbol] (current style)
        #   The style to use. The requested style must be part of the current
        #   font family.
        # @option option :at [Array(Number, Number)] (bounds top left corner)
        #   The upper left corner of the box.
        # @option options :width [Number] (bounds.right - at[0])
        #   The width of the box.
        # @option options :height [Number] (default_height())
        #   The height of the box.
        # @option options :direction [:ltr, :rtl]
        #   (value of document.text_direction)
        #   Direction of the text (left-to-right or right-to-left).
        # @option options :fallback_fonts [Array<String>]
        #   An array of font names. Each name must be the name of an AFM font or
        #   the name that was used to register a family of external fonts (see
        #   {Prawn::Document#font_families}). If present, then each glyph will
        #   be rendered using the first font that includes the glyph, starting
        #   with the current font and then moving through `:fallback_fonts`.
        # @option options :align [:left, :center, :right, :justify]
        #   (:left if direction is :ltr, :right if direction is :rtl)
        #   Alignment within the bounding box.
        # @option options :valign [:top, :center, :bottom] (:top)
        #   Vertical alignment within the bounding box.
        # @option options :rotate [Number]
        #   The angle to rotate the text.
        # @option options :rotate_around
        #   [:center, :upper_left, :upper_right, :lower_right, :lower_left]
        #   (:upper_left)
        #   The point around which to rotate the text.
        # @option options :leading [Number] (value of document.default_leading)
        #   Additional space between lines.
        # @option options :single_line [Boolean] (false)
        #   If true, then only the first line will be drawn.
        # @option options :overflow [:truncate, :shrink_to_fit, :expand]
        #   (:truncate)
        #   This controls the behavior when the amount of text exceeds the
        #   available space.
        # @option options :min_font_size [Number] (5)
        #   The minimum font size to use when `:overflow` is set to
        #   `:shrink_to_fit` (that is the font size will not be reduced to less
        #   than this value, even if it means that some text will be cut off).
        def initialize(formatted_text, options = {})
          @inked = false
          Prawn.verify_options(valid_options, options)
          options = options.dup

          self.class.extensions.reverse_each { |e| extend(e) }

          @overflow = options[:overflow] || :truncate
          @disable_wrap_by_char = options[:disable_wrap_by_char]

          self.original_text = formatted_text
          @text = nil

          @document = options[:document]
          @direction = options[:direction] || @document.text_direction
          @fallback_fonts = options[:fallback_fonts] ||
            @document.fallback_fonts
          @at = (
            options[:at] || [@document.bounds.left, @document.bounds.top]
          ).dup
          @width = options[:width] ||
            (@document.bounds.right - @at[0])
          @height = options[:height] || default_height
          @align = options[:align] ||
            (@direction == :rtl ? :right : :left)
          @vertical_align = options[:valign] || :top
          @leading = options[:leading] || @document.default_leading
          @character_spacing = options[:character_spacing] ||
            @document.character_spacing
          @mode = options[:mode] || @document.text_rendering_mode
          @rotate = options[:rotate] || 0
          @rotate_around = options[:rotate_around] || :upper_left
          @single_line = options[:single_line]
          @draw_text_callback = options[:draw_text_callback]

          # if the text rendering mode is :unknown, force it back to :fill
          if @mode == :unknown
            @mode = :fill
          end

          if @overflow == :expand
            # if set to expand, then we simply set the bottom
            # as the bottom of the document bounds, since that
            # is the maximum we should expand to
            @height = default_height
            @overflow = :truncate
          end
          @min_font_size = options[:min_font_size] || 5
          if options[:kerning].nil?
            options[:kerning] = @document.default_kerning?
          end
          @options = {
            kerning: options[:kerning],
            size: options[:size],
            style: options[:style],
          }

          super(formatted_text, options)
        end

        # Render text to the document based on the settings defined in
        # constructor.
        #
        # In order to facilitate look-ahead calculations, this method accepts
        # a `dry_run: true` option. If provided, then everything is executed as
        # if rendering, with the exception that nothing is drawn on the page.
        # Useful for look-ahead computations of height, unprinted text, etc.
        #
        # @param flags [Hash{Symbol => any}]
        # @option flags :dry_run [Boolean] (false)
        #   Do not draw the text. Everything else is done.
        # @return [Array<Hash>]
        #   A formatted text array representing any text that did not print
        #   under the current settings.
        # @raise [Prawn::Text::Formatted::Arranger::BadFontFamily]
        #   If no font family is defined for the current font.
        # @raise [Prawn::Errors::CannotFit]
        #   If not wide enough to print any text.
        def render(flags = {})
          unprinted_text = []

          @document.save_font do
            @document.character_spacing(@character_spacing) do
              @document.text_rendering_mode(@mode) do
                process_options

                text = normalized_text(flags)

                @document.font_size(@font_size) do
                  shrink_to_fit(text) if @overflow == :shrink_to_fit
                  process_vertical_alignment(text)
                  @inked = true unless flags[:dry_run]
                  unprinted_text =
                    if @rotate != 0 && @inked
                      render_rotated(text)
                    else
                      wrap(text)
                    end
                  @inked = false
                end
              end
            end
          end

          unprinted_text.map do |e|
            e.merge(text: @document.font.to_utf8(e[:text]))
          end
        end

        # The width available at this point in the box.
        #
        # @return [Number]
        def available_width
          @width
        end

        # The height actually used during the previous {render}.
        #
        # @return [Number]
        def height
          return 0 if @baseline_y.nil? || @descender.nil?

          (@baseline_y - @descender).abs
        end

        # @private
        # @param fragment [Prawn::Text::Formatted::Fragment]
        # @param accumulated_width [Number]
        # @param line_width [Number]
        # @param word_spacing [Number]
        # @return [void]
        def draw_fragment(
          fragment, accumulated_width = 0, line_width = 0, word_spacing = 0
        )
          case @align
          when :left
            x = @at[0]
          when :center
            x = @at[0] + (@width * 0.5) - (line_width * 0.5)
          when :right
            x = @at[0] + @width - line_width
          when :justify
            x =
              if @direction == :ltr
                @at[0]
              else
                @at[0] + @width - line_width
              end
          else
            raise ArgumentError,
              'align must be one of :left, :right, :center or :justify symbols'
          end

          x += accumulated_width

          y = @at[1] + @baseline_y

          y += fragment.y_offset

          fragment.left = x
          fragment.baseline = y

          if @inked
            draw_fragment_underlays(fragment)

            @document.word_spacing(word_spacing) do
              if @draw_text_callback
                @draw_text_callback.call(
                  fragment.text,
                  at: [x, y],
                  kerning: @kerning,
                )
              else
                @document.draw_text!(
                  fragment.text,
                  at: [x, y],
                  kerning: @kerning,
                )
              end
            end

            draw_fragment_overlays(fragment)
          end
        end

        # @group Extension API

        # Text box extensions.
        #
        # Example:
        #
        # ```ruby
        # module MyWrap
        #   def wrap(array)
        #     initialize_wrap([{ text: 'all your base are belong to us' }])
        #     @line_wrap.wrap_line(
        #       document: @document,
        #       kerning: @kerning,
        #       width: 10000,
        #       arranger: @arranger
        #     )
        #     fragment = @arranger.retrieve_fragment
        #     format_and_draw_fragment(fragment, 0, @line_wrap.width, 0)
        #     []
        #   end
        # end
        #
        # Prawn::Text::Formatted::Box.extensions << MyWrap
        #
        # box = Prawn::Text::Formatted::Box.new('hello world')
        # box.render("why can't I print anything other than" +
        #            '"all your base are belong to us"?')
        # ```
        #
        # See {Prawn::Text::Formatted::Wrap} for what is required of the
        # wrap method if you want to override the default wrapping algorithm.
        #
        # @return [Array<Module>]
        def self.extensions
          @extensions ||= []
        end

        # @private
        def self.inherited(base)
          super
          extensions.each { |e| base.extensions << e }
        end

        # @private
        def valid_options
          PDF::Core::Text::VALID_OPTIONS + %i[
            at
            height width
            align valign
            rotate rotate_around
            overflow min_font_size
            disable_wrap_by_char
            leading character_spacing
            mode single_line
            document
            direction
            fallback_fonts
            draw_text_callback
          ]
        end

        private

        def normalized_text(flags)
          text = normalize_encoding

          text.each { |t| t.delete(:color) } if flags[:dry_run]

          text
        end

        def original_text
          @original_array.map(&:dup)
        end

        def original_text=(formatted_text)
          @original_array = formatted_text
        end

        def normalize_encoding
          formatted_text = original_text

          unless @fallback_fonts.empty?
            formatted_text = process_fallback_fonts(formatted_text)
          end

          formatted_text.each do |hash|
            if hash[:font]
              @document.font(hash[:font]) do
                hash[:text] = @document.font.normalize_encoding(hash[:text])
              end
            else
              hash[:text] = @document.font.normalize_encoding(hash[:text])
            end
          end

          formatted_text
        end

        def process_fallback_fonts(formatted_text)
          modified_formatted_text = []

          formatted_text.each do |hash|
            fragments = analyze_glyphs_for_fallback_font_support(hash)
            modified_formatted_text.concat(fragments)
          end

          modified_formatted_text
        end

        def analyze_glyphs_for_fallback_font_support(hash)
          font_glyph_pairs = []

          original_font = @document.font.family
          fragment_font = hash[:font] || original_font
          fragment_font_options =
            (fragment_font_style = font_style(hash[:styles])) == :normal ? {} : { style: fragment_font_style }

          fallback_fonts = @fallback_fonts.dup
          # always default back to the current font if the glyph is missing from
          # all fonts
          fallback_fonts << fragment_font

          @document.save_font do
            hash[:text].each_char do |char|
              font_glyph_pairs << [
                find_font_for_this_glyph(
                  char,
                  fragment_font,
                  fallback_fonts.dup,
                  fragment_font_options,
                ),
                char,
              ]
            end
          end

          # Don't add a :font to fragments if it wasn't there originally
          if hash[:font].nil?
            font_glyph_pairs.each do |pair|
              pair[0] = nil if pair[0] == original_font
            end
          end

          form_fragments_from_like_font_glyph_pairs(font_glyph_pairs, hash)
        end

        def font_style(styles)
          if styles
            if styles.include?(:bold)
              styles.include?(:italic) ? :bold_italic : :bold
            elsif styles.include?(:italic)
              :italic
            else
              :normal
            end
          else
            :normal
          end
        end

        def find_font_for_this_glyph(char, current_font, fallback_fonts, current_font_options = {})
          @document.font(current_font, current_font_options)
          if fallback_fonts.empty? || @document.font.glyph_present?(char)
            current_font
          else
            find_font_for_this_glyph(char, fallback_fonts.shift, fallback_fonts, current_font_options)
          end
        end

        def form_fragments_from_like_font_glyph_pairs(font_glyph_pairs, hash)
          fragments = []
          fragment = nil
          current_font = nil

          font_glyph_pairs.each do |font, char|
            if font != current_font || fragments.count.zero?
              current_font = font
              fragment = hash.dup
              fragment[:text] = char
              fragment[:font] = font unless font.nil?
              fragments << fragment
            else
              fragment[:text] += char
            end
          end

          fragments
        end

        def move_baseline_down
          if @baseline_y.zero?
            @baseline_y = -@ascender
          else
            @baseline_y -= (@line_height + @leading)
          end
        end

        # Returns the default height to be used if none is provided or if the
        # overflow option is set to :expand. If we are in a stretchy bounding
        # box, assume we can stretch to the bottom of the innermost non-stretchy
        # box.
        #
        def default_height
          # Find the "frame", the innermost non-stretchy bbox.
          frame = @document.bounds
          frame = frame.parent while frame.stretchy? && frame.parent

          @at[1] + @document.bounds.absolute_bottom - frame.absolute_bottom
        end

        def process_vertical_alignment(text)
          # The vertical alignment must only be done once per text box, but
          # we need to wait until render() is called so that the fonts are set
          # up properly for wrapping. So guard with a boolean to ensure this is
          # only run once.
          if instance_variable_defined?("@vertical_alignment_processed") &&
              @vertical_alignment_processed
            return
          end

          @vertical_alignment_processed = true

          return if @vertical_align == :top

          wrap(text)

          case @vertical_align
          when :center
            @at[1] -= (@height - height + @descender) * 0.5
          when :bottom
            @at[1] -= (@height - height)
          else
            raise ArgumentError,
              'valign must be one of :top, :bottom or :center symbols'
          end

          @height = height
        end

        # Decrease the font size until the text fits or the min font
        # size is reached
        def shrink_to_fit(text)
          loop do
            if @disable_wrap_by_char && @font_size > @min_font_size
              begin
                wrap(text)
              rescue Errors::CannotFit
                # Ignore errors while we can still attempt smaller
                # font sizes.
              end
            else
              wrap(text)
            end

            break if @everything_printed || @font_size <= @min_font_size

            @font_size = [@font_size - 0.5, @min_font_size].max
            @document.font_size = @font_size
          end
        end

        def process_options
          # must be performed within a save_font block because
          # document.process_text_options sets the font
          @document.process_text_options(@options)
          @font_size = @options[:size]
          @kerning = @options[:kerning]
        end

        def render_rotated(text)
          unprinted_text = ''

          case @rotate_around
          when :center
            x = @at[0] + (@width * 0.5)
            y = @at[1] - (@height * 0.5)
          when :upper_right
            x = @at[0] + @width
            y = @at[1]
          when :lower_right
            x = @at[0] + @width
            y = @at[1] - @height
          when :lower_left
            x = @at[0]
            y = @at[1] - @height
          else
            x = @at[0]
            y = @at[1]
          end

          @document.rotate(@rotate, origin: [x, y]) do
            unprinted_text = wrap(text)
          end
          unprinted_text
        end

        def draw_fragment_underlays(fragment)
          fragment.callback_objects.each do |obj|
            obj.render_behind(fragment) if obj.respond_to?(:render_behind)
          end
        end

        def draw_fragment_overlays(fragment)
          draw_fragment_overlay_styles(fragment)
          draw_fragment_overlay_link(fragment)
          draw_fragment_overlay_anchor(fragment)
          draw_fragment_overlay_local(fragment)
          fragment.callback_objects.each do |obj|
            obj.render_in_front(fragment) if obj.respond_to?(:render_in_front)
          end
        end

        def draw_fragment_overlay_link(fragment)
          return unless fragment.link

          box = fragment.absolute_bounding_box
          @document.link_annotation(
            box,
            Border: [0, 0, 0],
            A: {
              Type: :Action,
              S: :URI,
              URI: PDF::Core::LiteralString.new(fragment.link),
            },
          )
        end

        def draw_fragment_overlay_anchor(fragment)
          return unless fragment.anchor

          box = fragment.absolute_bounding_box
          @document.link_annotation(
            box,
            Border: [0, 0, 0],
            Dest: fragment.anchor,
          )
        end

        def draw_fragment_overlay_local(fragment)
          return unless fragment.local

          box = fragment.absolute_bounding_box
          @document.link_annotation(
            box,
            Border: [0, 0, 0],
            A: {
              Type: :Action,
              S: :Launch,
              F: PDF::Core::LiteralString.new(fragment.local),
              NewWindow: true,
            },
          )
        end

        def draw_fragment_overlay_styles(fragment)
          if fragment.styles.include?(:underline)
            @document.stroke_line(fragment.underline_points)
          end

          if fragment.styles.include?(:strikethrough)
            @document.stroke_line(fragment.strikethrough_points)
          end
        end
      end
    end
  end
end


module Prawn
  module Text # rubocop: disable Style/Documentation
    # @group Stable API

    # Draws the requested text into a box.
    #
    # When the text overflows the rectangle, you shrink to fit, or truncate the
    # text. Text boxes are independent of the document y position.
    #
    # #### Encoding
    #
    # Note that strings passed to this function should be encoded as UTF-8. If
    # you get unexpected characters appearing in your rendered document, check
    # this.
    #
    # If the current font is a built-in one, although the string must be encoded
    # as UTF-8, only characters that are available in WinAnsi are allowed.
    #
    # If an empty box is rendered to your PDF instead of the character you
    # wanted it usually means the current font doesn't include that character.
    #
    # @param string [String]
    # @param options [Hash{Symbol => any}]
    # @option options :kerning [Boolean] (value of document.default_kerning?)
    #   Whether or not to use kerning (if it is available with the current
    #   font).
    # @option options :size [Number] (current font size)
    #   The font size to use.
    # @option options :character_spacing [Number] (0)
    #   The amount of space to add to or remove from the default character
    #   spacing.
    # @option options :disable_wrap_by_char [Boolean] (false)
    #   Whether or not to prevent mid-word breaks when text does not fit in box.
    # @option options :mode [Symbol] (:fill)
    #   The text rendering mode. See documentation for
    #   {Prawn::Document#text_rendering_mode} for a list of valid options.
    # @option option :style [Symbol] (current style)
    #   The style to use. The requested style must be part of the current font
    #   family.
    # @option option :at [Array(Number, Number)] (bounds top left corner)
    #   The upper left corner of the box.
    # @option options :width [Number] (bounds.right - at[0])
    #   The width of the box.
    # @option options :height [Number] (default_height())
    #   The height of the box.
    # @option options :direction [:ltr, :rtl] (value of document.text_direction)
    #   Direction of the text (left-to-right or right-to-left).
    # @option options :fallback_fonts [Array<String>]
    #   An array of font names. Each name must be the name of an AFM font or the
    #   name that was used to register a family of external fonts (see
    #   {Prawn::Document#font_families}). If present, then each glyph will be
    #   rendered using the first font that includes the glyph, starting with the
    #   current font and then moving through `:fallback_fonts`.
    # @option options :align [:left, :center, :right, :justify]
    #   (:left if direction is :ltr, :right if direction is :rtl)
    #   Alignment within the bounding box.
    # @option options :valign [:top, :center, :bottom] (:top)
    #   Vertical alignment within the bounding box.
    # @option options :rotate [Number]
    #   The angle to rotate the text.
    # @option options :rotate_around
    #   [:center, :upper_left, :upper_right, :lower_right, :lower_left]
    #   (:upper_left)
    #   The point around which to rotate the text.
    # @option options :leading [Number] (value of document.default_leading)
    #   Additional space between lines.
    # @option options :single_line [Boolean] (false)
    #   If true, then only the first line will be drawn.
    # @option options :overflow [:truncate, :shrink_to_fit, :expand] (:truncate)
    #   This controls the behavior when the amount of text exceeds the available
    #   space.
    # @option options :min_font_size [Number] (5)
    #   The minimum font size to use when `:overflow` is set to `:shrink_to_fit`
    #   (that is the font size will not be reduced to less than this value, even
    #   if it means that some text will be cut off).
    # @return [String] Any text that did not print under the current settings.
    # @raise [Prawn::Errors::CannotFit]
    #   If not wide enough to print any text.
    def text_box(string, options = {})
      options = options.dup
      options[:document] = self

      box =
        if options[:inline_format]
          p = options.delete(:inline_format)
          p = [] unless p.is_a?(Array)
          array = text_formatter.format(string, *p)
          Text::Formatted::Box.new(array, options)
        else
          Text::Box.new(string, options)
        end

      box.render
    end

    # @group Experimental API

    # Text box.
    #
    # Generally, one would use the {Prawn::Text#text_box} convenience method.
    # However, using {Prawn::Text::Box#initialize Box.new} in conjunction with
    # `render(dry_run: true)` enables one to do calculations prior to placing
    # text on the page, or to determine how much vertical space was consumed by
    # the printed text.
    class Box < Prawn::Text::Formatted::Box
      # @param string [String]
      # @param options [Hash{Symbol => any}]
      # @option options :document [Prawn::Document] Owning document.
      # @option options :kerning [Boolean] (value of document.default_kerning?)
      #   Whether or not to use kerning (if it is available with the current
      #   font).
      # @option options :size [Number] (current font size)
      #   The font size to use.
      # @option options :character_spacing [Number] (0)
      #   The amount of space to add to or remove from the default character
      #   spacing.
      # @option options :disable_wrap_by_char [Boolean] (false)
      #   Whether or not to prevent mid-word breaks when text does not fit in box.
      # @option options :mode [Symbol] (:fill)
      #   The text rendering mode. See documentation for
      #   {Prawn::Document#text_rendering_mode} for a list of valid options.
      # @option option :style [Symbol] (current style)
      #   The style to use. The requested style must be part of the current font
      #   family.
      # @option option :at [Array(Number, Number)] (bounds top left corner)
      #   The upper left corner of the box.
      # @option options :width [Number] (bounds.right - at[0])
      #   The width of the box.
      # @option options :height [Number] (default_height())
      #   The height of the box.
      # @option options :direction [:ltr, :rtl] (value of document.text_direction)
      #   Direction of the text (left-to-right or right-to-left).
      # @option options :fallback_fonts [Array<String>]
      #   An array of font names. Each name must be the name of an AFM font or the
      #   name that was used to register a family of external fonts (see
      #   {Prawn::Document#font_families}). If present, then each glyph will be
      #   rendered using the first font that includes the glyph, starting with the
      #   current font and then moving through `:fallback_fonts`.
      # @option options :align [:left, :center, :right, :justify]
      #   (:left if direction is :ltr, :right if direction is :rtl)
      #   Alignment within the bounding box.
      # @option options :valign [:top, :center, :bottom] (:top)
      #   Vertical alignment within the bounding box.
      # @option options :rotate [Number]
      #   The angle to rotate the text.
      # @option options :rotate_around
      #   [:center, :upper_left, :upper_right, :lower_right, :lower_left]
      #   (:upper_left)
      #   The point around which to rotate the text.
      # @option options :leading [Number] (value of document.default_leading)
      #   Additional space between lines.
      # @option options :single_line [Boolean] (false)
      #   If true, then only the first line will be drawn.
      # @option options :overflow [:truncate, :shrink_to_fit, :expand] (:truncate)
      #   This controls the behavior when the amount of text exceeds the available
      #   space.
      # @option options :min_font_size [Number] (5)
      #   The minimum font size to use when `:overflow` is set to `:shrink_to_fit`
      #   (that is the font size will not be reduced to less than this value, even
      #   if it means that some text will be cut off).
      def initialize(string, options = {})
        super([{ text: string }], options)
      end

      # Render text to the document based on the settings defined in
      # constructor.
      #
      # In order to facilitate look-ahead calculations, this method accepts
      # a `dry_run: true` option. If provided, then everything is executed as if
      # rendering, with the exception that nothing is drawn on the page.  Useful
      # for look-ahead computations of height, unprinted text, etc.
      #
      # @param flags [Hash{Symbol => any}]
      # @option flags :dry_run [Boolean] (false)
      #   Do not draw the text. Everything else is done.
      # @return [String]
      #   Any text that did not print under the current settings.
      # @raise [Prawn::Text::Formatted::Arranger::BadFontFamily]
      #   If no font family is defined for the current font.
      # @raise [Prawn::Errors::CannotFit]
      #   If not wide enough to print any text.
      def render(flags = {})
        leftover = super(flags)
        leftover.map { |hash| hash[:text] }.join
      end
    end
  end
end


module Prawn
  # PDF text primitives.
  module Text
    include PDF::Core::Text
    include Prawn::Text::Formatted

    # No-Break Space
    NBSP = "\u00A0"

    # Zero Width Space (indicate word boundaries without a space)
    ZWSP = "\u200B"

    # Soft Hyphen (invisible, except when causing a line break)
    SHY = "\u00AD"

    # @group Stable API

    # Draws text on the page.
    #
    # If you want text to flow onto a new page or between columns, this is the
    # method to use. If, instead, you want to place bounded text outside of the
    # flow of a document (for captions, labels, charts, etc.), use {Text::Box}
    # or its convenience method {text_box}.
    #
    # Prawn attempts to wrap the text to fit within your current bounding box
    # (or `margin_box` if no bounding box is being used).  Text will flow onto
    # the next page when it reaches the bottom of the bounding box. Text wrap in
    # Prawn does not re-flow line breaks, so if you want fully automated text
    # wrapping, be sure to remove newlines before attempting to draw your
    # string.
    #
    # #### Examples
    #
    # ```ruby
    # pdf.text "Will be wrapped when it hits the edge of your bounding box"
    # pdf.text "This will be centered", align: :center
    # pdf.text "This will be right aligned", align: :right
    # pdf.text "This <i>includes <b>inline</b></i> <font size='24'>formatting</font>", inline_format: true
    # ```
    #
    # If your font contains kerning pair data that Prawn can parse, the text
    # will be kerned by default. You can disable kerning by including a `false`
    # `:kerning` option. If you want to disable kerning on an entire document,
    # set `default_kerning = false` for that document.
    #
    # #### Text Positioning Details
    #
    # The text is positioned at `font.ascender` below the baseline, making it
    # easy to use this method within bounding boxes and spans.
    #
    # #### Encoding
    #
    # Note that strings passed to this function should be encoded as UTF-8. If
    # you get unexpected characters appearing in your rendered document, check
    # this.
    #
    # If the current font is a built-in one, although the string must be encoded
    # as UTF-8, only characters that are available in WinAnsi are allowed.
    #
    # If an empty box is rendered to your PDF instead of the character you
    # wanted it usually means the current font doesn't include that character.
    #
    # @param string [String]
    # @param options [Hash{Symbol => any}]
    # @option options :inline_format [Boolean]
    #   If `true`, then the string parameter is interpreted as a HTML-esque
    #   string that recognizes the following tags (assuming the default text
    #   formatter is used):
    #   - `<b></b>`{:.language-html} --- bold style.
    #   - `<i></i>`{:.language-html} --- italic style.
    #   - `<u></u>`{:.language-html} --- underline.
    #   - `<strikethrough></strikethrough>`{:.language-html} --- strikethrough.
    #   - `<sub></sub>`{:.language-html} --- subscript.
    #   - `<sup></sup>`{:.language-html} --- superscript.
    #   - `<font></font>`{:.language-html} --- with the following attributes
    #     (using double or single quotes):
    #     - `name="Helvetica"`{:.language-html} --- the font. The font name must
    #       be an AFM font with the desired faces or must be a font that is
    #       already registered using {Prawn::Document#font_families}.
    #     - `size="24"`{:.language-html} --- attribute for setting size.
    #     - `character_spacing="2.5"`{:.language-html} --- character spacing.
    #   - `<color></color>`{:.language-html} --- text color
    #     - `rgb="ffffff"`{:.language-html} or `rgb="#ffffff"`{:.language-html}
    #       --- RGB color
    #     - `c="100" m="100" y="100" k="100"`{:.language-html} --- CMYK color
    #   - `<link></link>`{:.language-html} - link, with the following
    #     attributes:
    #     - `href="http://example.com"`{:.language-html} --- an external link.
    #       Note that you must explicitly underline and color using the
    #       appropriate tags if you which to draw attention to the link.
    # @option options :kerning [Boolean] (value of document.default_kerning?)
    #   Whether or not to use kerning (if it is available with the current
    #   font).
    # @option options :size [Number] (current ofnt size) The font size to use.
    # @option options :color [Color]
    # @option options :character_spacing [Number] (0)
    #   The amount of space to add to or remove from the default character
    #   spacing.
    # @option options :style [Symbol] (current style)
    #   The style to use. The requested style must be part of the current font
    #   family.
    # @option options :indent_paragraphs [Number]
    #   The amount to indent the first line of each paragraph. Omit this option
    #   if you do not want indenting.
    # @option options :direction [:ltr, :rtl] (value of document.text_direction)
    #   Direction of the text.
    # @option options :fallback_fonts [Array<String>]
    #   An array of font names. Each name must be the name of an AFM font or the
    #   name that was used to register a family of TTF fonts (see
    #   {Prawn::Document#font_families}). If present, then each glyph will be
    #   rendered using the first font that includes the glyph, starting with the
    #   current font and then moving through `:fallback_fonts`.
    # @option option :align [:left, :center, :right, :justify]
    #   (:left if direction is :ltr, :right if direction is :rtl)
    #   Alignment within the bounding box.
    # @option options :valign [:top, :center, :bottom] (:top)
    #   Vertical alignment within the bounding box.
    # @option options :leading (Number) (value of document.default_leading)
    #   Additional space between lines.
    # @option options :final_gap [Boolean] (true)
    #   If `true`, then the space between each line is included below the last
    #   line; otherwise, {Document.y} is placed just below the descender of the
    #   last line printed.
    # @option options :mode [Symbol] (:fill)
    #   The text rendering mode to use. Use this to specify if the text should
    #   render with the fill color, stroke color or both.
    #   * `:fill` - fill text (default)
    #   * `:stroke` - stroke text
    #   * `:fill_stroke` - fill, then stroke text
    #   * `:invisible` - invisible text
    #   * `:fill_clip` - fill text then add to path for clipping
    #   * `:stroke_clip` - stroke text then add to path for clipping
    #   * `:fill_stroke_clip` - fill then stroke text, then add to path for
    #     clipping
    #   * `:clip` - add text to path for clipping
    #
    # @return [void]
    #
    # @raise [ArgumentError] if `:at` option included
    # @raise [Prawn::Errrors::CannotFit] if not wide enough to print any text
    #
    # @see PDF::Core::Text#text_rendering_mode()
    #   for a list of valid text rendering modes.
    def text(string, options = {})
      return false if string.nil?

      # we modify the options. don't change the user's hash
      options = options.dup

      p = options[:inline_format]
      if p
        p = [] unless p.is_a?(Array)
        options.delete(:inline_format)
        array = text_formatter.format(string, *p)
      else
        array = [{ text: string }]
      end

      formatted_text(array, options)
    end

    # Draws formatted text to the page.
    #
    # Formatted text is an array of hashes, where each hash defines text and
    # format information.
    #
    # @example
    #   text([{ :text => "hello" },
    #         { :text => "world",
    #           :size => 24,
    #           :styles => [:bold, :italic] }])
    #
    # @param array [Array<Hash>] array of text fragments. See
    #   {Text::Formatted#formatted_text_box} for more information on the
    #   structure of this array.
    # @param options [Hash{Symbol => any}]
    # @option options :inline_format [Boolean]
    #   If `true`, then the string parameter is interpreted as a HTML-esque
    #   string that recognizes the following tags (assuming the default text
    #   formatter is used):
    #   - `<b></b>`{:.language-html} --- bold style.
    #   - `<i></i>`{:.language-html} --- italic style.
    #   - `<u></u>`{:.language-html} --- underline.
    #   - `<strikethrough></strikethrough>`{:.language-html} --- strikethrough.
    #   - `<sub></sub>`{:.language-html} --- subscript.
    #   - `<sup></sup>`{:.language-html} --- superscript.
    #   - `<font></font>`{:.language-html} --- with the following attributes
    #     (using double or single quotes):
    #     - `name="Helvetica"`{:.language-html} --- the font. The font name must
    #       be an AFM font with the desired faces or must be a font that is
    #       already registered using {Prawn::Document#font_families}.
    #     - `size="24"`{:.language-html} --- attribute for setting size.
    #     - `character_spacing="2.5"`{:.language-html} --- character spacing.
    #   - `<color></color>`{:.language-html} --- text color
    #     - `rgb="ffffff"`{:.language-html} or `rgb="#ffffff"`{:.language-html}
    #       --- RGB color
    #     - `c="100" m="100" y="100" k="100"`{:.language-html} --- CMYK color
    #   - `<link></link>`{:.language-html} - link, with the following
    #     attributes:
    #     - `href="http://example.com"`{:.language-html} --- an external link.
    #       Note that you must explicitly underline and color using the
    #       appropriate tags if you which to draw attention to the link.
    # @option options :kerning [Boolean] (value of document.default_kerning?)
    #   Whether or not to use kerning (if it is available with the current
    #   font).
    # @option options :size [Number] (current ofnt size) The font size to use.
    # @option options :color [Color]
    # @option options :character_spacing [Number] (0)
    #   The amount of space to add to or remove from the default character
    #   spacing.
    # @option options :style [Symbol] (current style)
    #   The style to use. The requested style must be part of the current font
    #   family.
    # @option options :indent_paragraphs [Number]
    #   The amount to indent the first line of each paragraph. Omit this option
    #   if you do not want indenting.
    # @option options :direction [:ltr, :rtl] (value of document.text_direction)
    #   Direction of the text.
    # @option options :fallback_fonts [Array<String>]
    #   An array of font names. Each name must be the name of an AFM font or the
    #   name that was used to register a family of TTF fonts (see
    #   {Prawn::Document#font_families}). If present, then each glyph will be
    #   rendered using the first font that includes the glyph, starting with the
    #   current font and then moving through `:fallback_fonts`.
    # @option option :align [:left, :center, :right, :justify]
    #   (:left if direction is :ltr, :right if direction is :rtl)
    #   Alignment within the bounding box.
    # @option options :valign [:top, :center, :bottom] (:top)
    #   Vertical alignment within the bounding box.
    # @option options :leading (Number) (value of document.default_leading)
    #   Additional space between lines.
    # @option options :final_gap [Boolean] (true)
    #   If `true`, then the space between each line is included below the last
    #   line; otherwise, {Document.y} is placed just below the descender of the
    #   last line printed.
    # @option options :mode [Symbol] (:fill)
    #   The text rendering mode to use. Use this to specify if the text should
    #   render with the fill color, stroke color or both.
    #   * `:fill` - fill text (default)
    #   * `:stroke` - stroke text
    #   * `:fill_stroke` - fill, then stroke text
    #   * `:invisible` - invisible text
    #   * `:fill_clip` - fill text then add to path for clipping
    #   * `:stroke_clip` - stroke text then add to path for clipping
    #   * `:fill_stroke_clip` - fill then stroke text, then add to path for
    #     clipping
    #   * `:clip` - add text to path for clipping
    #
    # @return [void]
    #
    # @raise [ArgumentError] if `:at` option included
    # @raise [Prawn::Errrors::CannotFit] if not wide enough to print any text
    #
    # @see PDF::Core::Text#text_rendering_mode()
    #   for a list of valid text rendering modes.
    def formatted_text(array, options = {})
      options = inspect_options_for_text(options.dup)

      color = options.delete(:color)
      if color
        array =
          array.map { |fragment|
            fragment[:color] ? fragment : fragment.merge(color: color)
          }
      end

      if @indent_paragraphs
        text_formatter.array_paragraphs(array).each do |paragraph|
          remaining_text = draw_indented_formatted_line(paragraph, options)

          if @no_text_printed && !@all_text_printed
            @bounding_box.move_past_bottom
            remaining_text = draw_indented_formatted_line(paragraph, options)
          end

          unless @all_text_printed
            remaining_text = fill_formatted_text_box(remaining_text, options)
            draw_remaining_formatted_text_on_new_pages(remaining_text, options)
          end
        end
      else
        remaining_text = fill_formatted_text_box(array, options)
        draw_remaining_formatted_text_on_new_pages(remaining_text, options)
      end
    end

    # Draws text on the page, beginning at the point specified by the `:at`
    # option the string is assumed to be pre-formatted to properly fit the page.
    #
    # ```ruby
    # pdf.draw_text "Hello World", at: [100, 100]
    # pdf.draw_text "Goodbye World", at: [50,50], size: 16
    # ```
    #
    # If your font contains kerning pair data that Prawn can parse, the
    # text will be kerned by default. You can disable kerning by including
    # a `false` `:kerning` option. If you want to disable kerning on an
    # entire document, set `default_kerning = false` for that document
    #
    # #### Text Positioning Details
    #
    # Prawn will position your text by the left-most edge of its baseline, and
    # flow along a single line. (This means that `:align` will not work)
    #
    # #### Rotation
    #
    # Text can be rotated before it is placed on the canvas by specifying the
    # `:rotate` option with a given angle. Rotation occurs counter-clockwise.
    #
    # #### Encoding
    #
    # Note that strings passed to this function should be encoded as UTF-8. If
    # you get unexpected characters appearing in your rendered document, check
    # this.
    #
    # If the current font is a built-in one, although the string must be encoded
    # as UTF-8, only characters that are available in WinAnsi are allowed.
    #
    # If an empty box is rendered to your PDF instead of the character you
    # wanted it usually means the current font doesn't include that character.
    #
    # @param text [String]
    # @param options [Hash{Symbol => any}]
    # @option options :at [Array(Number, Number)] **Required**.
    #   The position at which to start the text.
    # @option options :kerning [Boolean] (value of default_kerning?)
    #   Whether or not to use kerning (if it is available with the current
    #   font).
    # @option options :size [Number] (current font size)
    #   The font size to use.
    # @option options :style [Symbol] (current style)
    #   The style to use. The requested style must be part of the current font
    #   family.
    # @option options :rotate [Number] The angle to which to rotate text.
    # @return [void]
    # @raise [ArgumentError]
    #   If `:at` option is omitted or `:align</tt> option is included.
    def draw_text(text, options)
      options = inspect_options_for_draw_text(options.dup)

      # dup because normalize_encoding changes the string
      text = text.to_s.dup
      save_font do
        process_text_options(options)
        text = font.normalize_encoding(text)
        font_size(options[:size]) { draw_text!(text, options) }
      end
    end

    # Low level text placement method.
    #
    # All font and size alterations should already be set.
    #
    # @param text [String]
    # @param options [Hash{Symbol => any}]
    # @option options :at [Array(Number, Number)]
    #   The position at which to start the text.
    # @option options :kerning [Boolean]
    #   Whether or not to use kerning (if it is available with the current
    #   font).
    # @option options :size [Number]
    #   The font size to use.
    # @option options :style [Symbol]
    #   The style to use. The requested style must be part of the current font
    #   family.
    # @option options :rotate [Number] The angle to which to rotate text.
    # @return [void]
    def draw_text!(text, options)
      unless font.unicode? || font.class.hide_m17n_warning || text.ascii_only?
        warn(
          "PDF's built-in fonts have very limited support for " \
            "internationalized text.\nIf you need full UTF-8 support, " \
            "consider using an external font instead.\n\nTo disable this " \
            "warning, add the following line to your code:\n" \
            "Prawn::Fonts::AFM.hide_m17n_warning = true\n",
        )

        font.class.hide_m17n_warning = true
      end

      x, y = map_to_absolute(options[:at])
      add_text_content(text, x, y, options)
    end

    # Gets height of text in PDF points.
    #
    # @note This method takes the same options as {#text}, _except_
    #   `:indent_paragraphs`.
    #
    # @example
    #   text_height = height_of("hello\nworld")
    #
    # @param string [String]
    # @param options [Hash{Symbol => any}]
    # @option options :inline_format [Boolean]
    #   If `true`, then the string parameter is interpreted as a HTML-esque
    #   string that recognizes the following tags (assuming the default text
    #   formatter is used):
    #   - `<b></b>`{:.language-html} --- bold style.
    #   - `<i></i>`{:.language-html} --- italic style.
    #   - `<u></u>`{:.language-html} --- underline.
    #   - `<strikethrough></strikethrough>`{:.language-html} --- strikethrough.
    #   - `<sub></sub>`{:.language-html} --- subscript.
    #   - `<sup></sup>`{:.language-html} --- superscript.
    #   - `<font></font>`{:.language-html} --- with the following attributes
    #     (using double or single quotes):
    #     - `name="Helvetica"`{:.language-html} --- the font. The font name must
    #       be an AFM font with the desired faces or must be a font that is
    #       already registered using {Prawn::Document#font_families}.
    #     - `size="24"`{:.language-html} --- attribute for setting size.
    #     - `character_spacing="2.5"`{:.language-html} --- character spacing.
    #   - `<color></color>`{:.language-html} --- text color
    #     - `rgb="ffffff"`{:.language-html} or `rgb="#ffffff"`{:.language-html}
    #       --- RGB color
    #     - `c="100" m="100" y="100" k="100"`{:.language-html} --- CMYK color
    #   - `<link></link>`{:.language-html} - link, with the following
    #     attributes:
    #     - `href="http://example.com"`{:.language-html} --- an external link.
    #       Note that you must explicitly underline and color using the
    #       appropriate tags if you which to draw attention to the link.
    # @option options :kerning [Boolean] (value of document.default_kerning?)
    #   Whether or not to use kerning (if it is available with the current
    #   font).
    # @option options :size [Number] (current ofnt size) The font size to use.
    # @option options :color [Color]
    # @option options :character_spacing [Number] (0)
    #   The amount of space to add to or remove from the default character
    #   spacing.
    # @option options :style [Symbol] (current style)
    #   The style to use. The requested style must be part of the current font
    #   family.
    # @option options :direction [:ltr, :rtl] (value of document.text_direction)
    #   Direction of the text.
    # @option options :fallback_fonts [Array<String>]
    #   An array of font names. Each name must be the name of an AFM font or the
    #   name that was used to register a family of TTF fonts (see
    #   {Prawn::Document#font_families}). If present, then each glyph will be
    #   rendered using the first font that includes the glyph, starting with the
    #   current font and then moving through `:fallback_fonts`.
    # @option option :align [:left, :center, :right, :justify]
    #   (:left if direction is :ltr, :right if direction is :rtl)
    #   Alignment within the bounding box.
    # @option options :valign [:top, :center, :bottom] (:top)
    #   Vertical alignment within the bounding box.
    # @option options :leading (Number) (value of document.default_leading)
    #   Additional space between lines.
    # @option options :final_gap [Boolean] (true)
    #   If `true`, then the space between each line is included below the last
    #   line; otherwise, {Document.y} is placed just below the descender of the
    #   last line printed.
    # @option options :mode [Symbol] (:fill)
    #   The text rendering mode to use. Use this to specify if the text should
    #   render with the fill color, stroke color or both.
    #   * `:fill` - fill text (default)
    #   * `:stroke` - stroke text
    #   * `:fill_stroke` - fill, then stroke text
    #   * `:invisible` - invisible text
    #   * `:fill_clip` - fill text then add to path for clipping
    #   * `:stroke_clip` - stroke text then add to path for clipping
    #   * `:fill_stroke_clip` - fill then stroke text, then add to path for
    #     clipping
    #   * `:clip` - add text to path for clipping
    #
    # @return [void]
    #
    # @raise [ArgumentError] if `:at` option included
    # @raise [Prawn::Errrors::CannotFit] if not wide enough to print any text
    # @raise [NotImplementedError] if `:indent_paragraphs` option included.
    #
    # @see PDF::Core::Text#text_rendering_mode()
    #   for a list of valid text rendering modes.
    # @see height_of_formatted
    def height_of(string, options = {})
      height_of_formatted([{ text: string }], options)
    end

    # Gets height of formatted text in PDF points.
    #
    # @note This method takes the same options as {#text}, _except_
    #   `:indent_paragraphs`.
    #
    # @example
    #   height_of_formatted([{ :text => "hello" },
    #                        { :text => "world",
    #                          :size => 24,
    #                          :styles => [:bold, :italic] }])
    #
    # @param array [Array<Hash>] text fragments.
    # @param options [Hash{Symbol => any}]
    # @option options :inline_format [Boolean]
    #   If `true`, then the string parameter is interpreted as a HTML-esque
    #   string that recognizes the following tags (assuming the default text
    #   formatter is used):
    #   - `<b></b>`{:.language-html} --- bold style.
    #   - `<i></i>`{:.language-html} --- italic style.
    #   - `<u></u>`{:.language-html} --- underline.
    #   - `<strikethrough></strikethrough>`{:.language-html} --- strikethrough.
    #   - `<sub></sub>`{:.language-html} --- subscript.
    #   - `<sup></sup>`{:.language-html} --- superscript.
    #   - `<font></font>`{:.language-html} --- with the following attributes
    #     (using double or single quotes):
    #     - `name="Helvetica"`{:.language-html} --- the font. The font name must
    #       be an AFM font with the desired faces or must be a font that is
    #       already registered using {Prawn::Document#font_families}.
    #     - `size="24"`{:.language-html} --- attribute for setting size.
    #     - `character_spacing="2.5"`{:.language-html} --- character spacing.
    #   - `<color></color>`{:.language-html} --- text color
    #     - `rgb="ffffff"`{:.language-html} or `rgb="#ffffff"`{:.language-html}
    #       --- RGB color
    #     - `c="100" m="100" y="100" k="100"`{:.language-html} --- CMYK color
    #   - `<link></link>`{:.language-html} - link, with the following
    #     attributes:
    #     - `href="http://example.com"`{:.language-html} --- an external link.
    #       Note that you must explicitly underline and color using the
    #       appropriate tags if you which to draw attention to the link.
    # @option options :kerning [Boolean] (value of document.default_kerning?)
    #   Whether or not to use kerning (if it is available with the current
    #   font).
    # @option options :size [Number] (current ofnt size) The font size to use.
    # @option options :color [Color]
    # @option options :character_spacing [Number] (0)
    #   The amount of space to add to or remove from the default character
    #   spacing.
    # @option options :style [Symbol] (current style)
    #   The style to use. The requested style must be part of the current font
    #   family.
    # @option options :direction [:ltr, :rtl] (value of document.text_direction)
    #   Direction of the text.
    # @option options :fallback_fonts [Array<String>]
    #   An array of font names. Each name must be the name of an AFM font or the
    #   name that was used to register a family of TTF fonts (see
    #   {Prawn::Document#font_families}). If present, then each glyph will be
    #   rendered using the first font that includes the glyph, starting with the
    #   current font and then moving through `:fallback_fonts`.
    # @option option :align [:left, :center, :right, :justify]
    #   (:left if direction is :ltr, :right if direction is :rtl)
    #   Alignment within the bounding box.
    # @option options :valign [:top, :center, :bottom] (:top)
    #   Vertical alignment within the bounding box.
    # @option options :leading (Number) (value of document.default_leading)
    #   Additional space between lines.
    # @option options :final_gap [Boolean] (true)
    #   If `true`, then the space between each line is included below the last
    #   line; otherwise, {Document.y} is placed just below the descender of the
    #   last line printed.
    # @option options :mode [Symbol] (:fill)
    #   The text rendering mode to use. Use this to specify if the text should
    #   render with the fill color, stroke color or both.
    #   * `:fill` - fill text (default)
    #   * `:stroke` - stroke text
    #   * `:fill_stroke` - fill, then stroke text
    #   * `:invisible` - invisible text
    #   * `:fill_clip` - fill text then add to path for clipping
    #   * `:stroke_clip` - stroke text then add to path for clipping
    #   * `:fill_stroke_clip` - fill then stroke text, then add to path for
    #     clipping
    #   * `:clip` - add text to path for clipping
    #
    # @return [void]
    #
    # @raise [ArgumentError] if `:at` option included
    # @raise [Prawn::Errrors::CannotFit] if not wide enough to print any text
    # @raise [NotImplementedError] if `:indent_paragraphs` option included.
    #
    # @see PDF::Core::Text#text_rendering_mode()
    #   for a list of valid text rendering modes.
    # @see height_of
    def height_of_formatted(array, options = {})
      if options[:indent_paragraphs]
        raise NotImplementedError,
          ':indent_paragraphs option not available with height_of'
      end
      process_final_gap_option(options)
      box = Text::Formatted::Box.new(
        array,
        options.merge(height: 100_000_000, document: self),
      )
      box.render(dry_run: true)

      height = box.height
      height += box.line_gap + box.leading if @final_gap
      height
    end

    private

    def draw_remaining_formatted_text_on_new_pages(remaining_text, options)
      until remaining_text.empty?
        @bounding_box.move_past_bottom
        previous_remaining_text = remaining_text
        remaining_text = fill_formatted_text_box(remaining_text, options)
        break if remaining_text == previous_remaining_text
      end
    end

    def draw_indented_formatted_line(string, options)
      gap =
        if options.fetch(:direction, text_direction) == :ltr
          [@indent_paragraphs, 0]
        else
          [0, @indent_paragraphs]
        end

      indent(*gap) do
        fill_formatted_text_box(string, options.dup.merge(single_line: true))
      end
    end

    def fill_formatted_text_box(text, options)
      merge_text_box_positioning_options(options)
      box = Text::Formatted::Box.new(text, options)
      remaining_text = box.render
      @no_text_printed = box.nothing_printed?
      @all_text_printed = box.everything_printed?

      self.y -= box.height

      # If there's no remaining_text we don't really want to treat this line
      # in a special way, we printed everything we wanted so the special
      # single_line logic should not be triggered here.
      if @final_gap || (options[:single_line] && !@all_text_printed)
        self.y -= box.line_gap + box.leading
      end

      remaining_text
    end

    def merge_text_box_positioning_options(options)
      bottom =
        if @bounding_box.stretchy?
          @margin_box.absolute_bottom
        else
          @bounding_box.absolute_bottom
        end

      options[:height] = y - bottom
      options[:width] = bounds.width
      options[:at] = [
        @bounding_box.left_side - @bounding_box.absolute_left,
        y - @bounding_box.absolute_bottom,
      ]
    end

    def inspect_options_for_draw_text(options)
      if options[:at].nil?
        raise ArgumentError, 'The :at option is required for draw_text'
      elsif options[:align]
        raise ArgumentError, 'The :align option does not work with draw_text'
      end

      if options[:kerning].nil?
        options[:kerning] = default_kerning?
      end
      valid_options = PDF::Core::Text::VALID_OPTIONS + %i[at rotate]
      Prawn.verify_options(valid_options, options)
      options
    end

    def inspect_options_for_text(options)
      if options[:at]
        raise ArgumentError,
          ':at is no longer a valid option with text.' \
            'use draw_text or text_box instead'
      end
      process_final_gap_option(options)
      process_indent_paragraphs_option(options)
      options[:document] = self
      options
    end

    def process_final_gap_option(options)
      @final_gap = options[:final_gap].nil? || options[:final_gap]
      options.delete(:final_gap)
    end

    def process_indent_paragraphs_option(options)
      @indent_paragraphs = options[:indent_paragraphs]
      options.delete(:indent_paragraphs)
    end

    def move_text_position(amount)
      bottom =
        if @bounding_box.stretchy?
          @margin_box.absolute_bottom
        else
          @bounding_box.absolute_bottom
        end

      @bounding_box.move_past_bottom if (y - amount) < bottom

      self.y -= amount
    end
  end
end

# frozen_string_literal: true

# graphics.rb : Implements PDF drawing primitives
#
# Copyright April 2008, Gregory Brown.  All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.

# frozen_string_literal: true

module Prawn
  module Graphics
    # The {Prawn::BlendMode} module is used to change the way two graphic
    # objects are blended together.
    module BlendMode
      # @group Stable API

      # Set blend mode. If a block is passed blend mode is restored afterwards.
      #
      # Passing an array of blend modes is allowed. PDF viewers should blend
      # layers based on the first recognized blend mode.
      #
      # Valid blend modes since PDF 1.4 include `:Normal`, `:Multiply`, `:Screen`,
      # `:Overlay`, `:Darken`, `:Lighten`, `:ColorDodge`, `:ColorBurn`,
      # `:HardLight`, `:SoftLight`, `:Difference`, `:Exclusion`, `:Hue`,
      # `:Saturation`, `:Color`, and `:Luminosity`.
      #
      # @example
      #   pdf.fill_color('0000ff')
      #   pdf.fill_rectangle([x, y + 25], 50, 50)
      #   pdf.blend_mode(:Multiply) do
      #     pdf.fill_color('ff0000')
      #     pdf.fill_circle([x, y], 25)
      #   end
      #
      # @param blend_mode [Symbol, Array<Symbol>]
      # @yield
      # @return [void]
      def blend_mode(blend_mode = :Normal)
        renderer.min_version(1.4)

        save_graphics_state if block_given?
        renderer.add_content("/#{blend_mode_dictionary_name(blend_mode)} gs")
        if block_given?
          yield
          restore_graphics_state
        end
      end

      private

      def blend_mode_dictionary_registry
        @blend_mode_dictionary_registry ||= {}
      end

      def blend_mode_dictionary_name(blend_mode)
        key = Array(blend_mode).join('')
        dictionary_name = "BM#{key}"

        dictionary = blend_mode_dictionary_registry[dictionary_name] ||= ref!(
          Type: :ExtGState,
          BM: blend_mode,
        )

        page.ext_gstates[dictionary_name] = dictionary
        dictionary_name
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Graphics
    # Implements color handling.
    module Color
      # @group Stable API

      # Sets or returns the fill color.
      #
      # @overload fill_color
      #   Returns the current fill color.
      #
      #   @return [String, Array<Number>]
      #
      # @overload fill_color(color)
      #   Sets the fill color.
      #
      #   If a single argument is provided, it should be a 6 digit HTML color
      #   code.
      #
      #   ```ruby
      #   pdf.fill_color "f0ffc1"
      #   ```
      #
      #   If 4 arguments are provided, the color is assumed to be a CMYK value.
      #   Values range is 0–100.
      #
      #   ```ruby
      #   pdf.fill_color 0, 99, 95, 0
      #   ```
      #
      #   @param color [String, Array<Number>]
      #   @return [void]
      def fill_color(*color)
        return current_fill_color if color.empty?

        self.current_fill_color = process_color(*color)
        set_fill_color
      end

      alias fill_color= fill_color

      # Sets or returns the line stroking color.
      #
      # @overload stroke_color
      #   When called with no argument, it returns the current stroking color.
      #
      #   @return [String, Array<Number>]
      #
      # @overload stroke_color(color)
      #   Sets the stroking color.
      #
      #   @param color [String, Array<Number>] new stroking color:
      #     - In String form it should be a 6 digit HTML color code.
      #
      #       ```ruby
      #       pdf.stroke_color "f0ffc1"
      #       ```
      #     - If 4 arguments are provided, the color is assumed to be a CMYK
      #       value. Values range from 0 to 100.
      #
      #       ```ruby
      #       pdf.stroke_color 0, 99, 95, 0
      #       ```
      #   @return [void]
      def stroke_color(*color)
        return current_stroke_color if color.empty?

        color = process_color(*color)
        self.current_stroke_color = color
        set_stroke_color(color)
      end

      alias stroke_color= stroke_color

      module_function

      # Converts RGB value array to hex string suitable for use with
      # {fill_color} and {stroke_color}.
      #
      # @example
      #   Prawn::Graphics::Color.rgb2hex([255, 120, 8])
      #   #=> "ff7808"
      #
      # @param rgb [Array(Number, Number, Number)]
      #   Each component has to be in the range from 0 to 255.
      # @return [String]
      def rgb2hex(rgb)
        rgb.map { |e| format('%<value>02x', value: e) }.join
      end

      # Converts hex string into RGB value array.
      #
      # @example
      #   Prawn::Graphics::Color.hex2rgb("ff7808")
      #   #=> [255, 120, 8]
      #
      # @param hex [String] must be 6-digits long.
      # @return [Array(Integer, Integer, Integer)]
      def hex2rgb(hex)
        r = hex[0..1]
        g = hex[2..3]
        b = hex[4..5]
        [r, g, b].map { |e| e.to_i(16) }
      end

      private

      def process_color(*color)
        case color.size
        when 1
          color[0]
        when 4
          color
        else
          raise ArgumentError, 'wrong number of arguments supplied'
        end
      end

      def color_type(color)
        case color
        when String
          if /\A\h{6}\z/.match?(color)
            :RGB
          else
            raise ArgumentError, "Unknown type of color: #{color.inspect}"
          end
        when Array
          case color.length
          when 3
            :RGB
          when 4
            :CMYK
          else
            raise ArgumentError, "Unknown type of color: #{color.inspect}"
          end
        end
      end

      def normalize_color(color)
        case color_type(color)
        when :RGB
          r, g, b = hex2rgb(color)
          [r / 255.0, g / 255.0, b / 255.0]
        when :CMYK
          c, m, y, k = *color
          [c / 100.0, m / 100.0, y / 100.0, k / 100.0]
        end
      end

      def color_to_s(color)
        PDF::Core.real_params(normalize_color(color))
      end

      def color_space(color)
        case color_type(color)
        when :RGB
          :DeviceRGB
        when :CMYK
          :DeviceCMYK
        end
      end

      COLOR_SPACES = %i[DeviceRGB DeviceCMYK Pattern].freeze

      def set_color_space(type, color_space)
        # don't set the same color space again
        if current_color_space(type) == color_space &&
            !state.page.in_stamp_stream?
          return
        end

        set_current_color_space(color_space, type)

        unless COLOR_SPACES.include?(color_space)
          raise ArgumentError, "unknown color space: '#{color_space}'"
        end

        operator =
          case type
          when :fill
            'cs'
          when :stroke
            'CS'
          else
            raise ArgumentError, "unknown type '#{type}'"
          end

        renderer.add_content("/#{color_space} #{operator}")
      end

      def set_color(type, color, options = {})
        operator =
          case type
          when :fill
            'scn'
          when :stroke
            'SCN'
          else
            raise ArgumentError, "unknown type '#{type}'"
          end

        if options[:pattern]
          set_color_space(type, :Pattern)
          renderer.add_content("/#{color} #{operator}")
        else
          set_color_space(type, color_space(color))
          color = color_to_s(color)
          write_color(color, operator)
        end
      end

      def set_fill_color(color = nil)
        set_color(:fill, color || current_fill_color)
      end

      def set_stroke_color(color = nil)
        set_color(:stroke, color || current_stroke_color)
      end

      def update_colors
        set_fill_color
        set_stroke_color
      end

      def current_color_space(type)
        graphic_state.color_space[type]
      end

      def set_current_color_space(color_space, type)
        save_graphics_state if graphic_state.nil?
        graphic_state.color_space[type] = color_space
      end

      def current_fill_color
        graphic_state.fill_color
      end

      def current_fill_color=(color)
        graphic_state.fill_color = color
      end

      def current_stroke_color
        graphic_state.stroke_color
      end

      def current_stroke_color=(color)
        graphic_state.stroke_color = color
      end

      def write_color(color, operator)
        renderer.add_content("#{color} #{operator}")
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Graphics
    # Implements stroke dashing.
    module Dash
      # @group Stable API

      # Get or set stroke dash pattern.
      #
      # @overload dash()
      #   Returns the current dash pattern.
      #
      #   @return [Hash{:dash => Number, Array<Number>, :space => Number, nil, :phase => Number}]
      #
      # @overload dash(length, options ={})
      #   Sets the dash pattern for stroked lines and curves.
      #
      #   Integers or Floats may be used for length and the option values.
      #   Dash units are in PDF points (1/72 inch).
      #
      #   @param length [Number, Array<Number>]
      #     * If `length` is a Number (Integer or Float), it specifies the
      #       length of the dash and of the gap. The length of the gap can be
      #       customized by setting the `:space` option.
      #
      #       Examples:
      #
      #       length = 3
      #       : 3 on, 3 off, 3 on, 3 off, ...
      #
      #       length = 3, :space = 2
      #       : 3 on, 2 off, 3 on, 2 off, ...
      #
      #     * If `length` is an array, it specifies the lengths of alternating
      #       dashes and gaps. The numbers must be non-negative and not all
      #       zero. The `:space` option is ignored in this case.
      #
      #       Examples:
      #
      #       length = [2, 1]
      #       : 2 on, 1 off, 2 on, 1 off, ...
      #
      #       length = [3, 1, 2, 3]
      #       : 3 on, 1 off, 2 on, 3 off, 3 on, 1 off, ...
      #
      #       length = [3, 0, 1]
      #       : 3 on, 0 off, 1 on, 3 off, 0 on, 1 off, ...
      #   @param options [Hash{Symbol => any}]
      #   @option options :space [Number]
      #     The space between the dashes (only used when `length` is not an
      #     array).
      #   @option options :phase [Number] (0)
      #     The distance into the dash pattern at which to start the dash. For
      #     example, a phase of 0 starts at the beginning of the dash; whereas,
      #     if the phase is equal to the length of the dash, then stroking will
      #     begin at the beginning of the space.
      #   @return [void]
      def dash(length = nil, options = {})
        return current_dash_state if length.nil?

        length = Array(length)

        if length.all?(&:zero?)
          raise ArgumentError,
            'Zero length dashes are invalid. Call #undash to disable dashes.'
        elsif length.any?(&:negative?)
          raise ArgumentError,
            'Negative numbers are not allowed for dash lengths.'
        end

        length = length.first if length.length == 1

        self.current_dash_state = {
          dash: length,
          space: length.is_a?(Array) ? nil : options[:space] || length,
          phase: options[:phase] || 0,
        }

        write_stroke_dash
      end

      alias dash= dash

      # Stops dashing, restoring solid stroked lines and curves.
      #
      # @return [void]
      def undash
        self.current_dash_state = undashed_setting
        write_stroke_dash
      end

      # Returns `true` when stroke is dashed, `false` otherwise.
      #
      # @return [Boolean]
      def dashed?
        current_dash_state != undashed_setting
      end

      private

      def write_stroke_dash
        renderer.add_content(dash_setting)
      end

      def undashed_setting
        { dash: nil, space: nil, phase: 0 }
      end

      def current_dash_state=(dash_options)
        graphic_state.dash = dash_options
      end

      def current_dash_state
        graphic_state.dash
      end

      def dash_setting
        graphic_state.dash_setting
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Graphics
    # Implements stroke cap styling
    module CapStyle
      # @group Stable API

      # @private
      CAP_STYLES = { butt: 0, round: 1, projecting_square: 2 }.freeze

      # Sets the cap style for stroked lines and curves.
      #
      # @overload cap_style(style)
      #   @param style [:butt, :round, :projecting_square] (:butt)
      #   @return [void]
      # @overload cap_style()
      #   @return [Symbol]
      def cap_style(style = nil)
        return current_cap_style || :butt if style.nil?

        self.current_cap_style = style

        write_stroke_cap_style
      end

      alias cap_style= cap_style

      private

      def current_cap_style
        graphic_state.cap_style
      end

      def current_cap_style=(style)
        graphic_state.cap_style = style
      end

      def write_stroke_cap_style
        renderer.add_content("#{CAP_STYLES[current_cap_style]} J")
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Graphics
    # Implements stroke join styling.
    module JoinStyle
      # @private
      JOIN_STYLES = { miter: 0, round: 1, bevel: 2 }.freeze

      # @group Stable API

      # Get or set the join style for stroked lines and curves.
      #
      # @overload join_style
      #   Get current join style.
      #
      #   @return [:miter, :round, :bevel]
      #
      # @overload join_style(style)
      #   Set join style.
      #
      #   @note If this method is never called, `:miter` will be used for join
      #     style throughout the document.
      #
      #   @param style [:miter, :round, :bevel]
      #   @return [void]
      #
      #
      def join_style(style = nil)
        return current_join_style || :miter if style.nil?

        self.current_join_style = style

        unless JOIN_STYLES.key?(current_join_style)
          raise Prawn::Errors::InvalidJoinStyle,
            "#{style} is not a recognized join style. Valid styles are " +
              JOIN_STYLES.keys.join(', ')
        end

        write_stroke_join_style
      end

      alias join_style= join_style

      private

      def current_join_style
        graphic_state.join_style
      end

      def current_join_style=(style)
        graphic_state.join_style = style
      end

      def write_stroke_join_style
        renderer.add_content("#{JOIN_STYLES[current_join_style]} j")
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Graphics
    # This module is used to place transparent content on the page. It has the
    # capacity for separate transparency values for stroked content and all
    # other content.
    module Transparency
      # @group Stable API

      # Set opacity.
      #
      # @example Both the fill and stroke will be at 50% opacity.
      #   pdf.transparent(0.5) do
      #     pdf.text("hello world")
      #     pdf.fill_and_stroke_circle([x, y], 25)
      #   end
      #
      # @example The fill will be at 50% opacity, but the stroke will be at 75% opacity.
      #   pdf.transparent(0.5, 0.75) do
      #     pdf.text("hello world")
      #     pdf.fill_and_stroke_circle([x, y], 25)
      #   end
      #
      # @param opacity [Number] Fill opacity. Clipped to the 0.0 to 1.0 range.
      # @param stroke_opacity [Number] Stroke opacity. Clipped to the
      #   0.0 to 1.0 range.
      # @yield
      # @return [void]
      def transparent(opacity, stroke_opacity = opacity)
        renderer.min_version(1.4)

        opacity = opacity.clamp(0.0, 1.0)
        stroke_opacity = stroke_opacity.clamp(0.0, 1.0)

        save_graphics_state
        renderer.add_content(
          "/#{opacity_dictionary_name(opacity, stroke_opacity)} gs",
        )
        yield
        restore_graphics_state
      end

      private

      def opacity_dictionary_registry
        @opacity_dictionary_registry ||= {}
      end

      def next_opacity_dictionary_id
        opacity_dictionary_registry.length + 1
      end

      def opacity_dictionary_name(opacity, stroke_opacity)
        key = "#{opacity}_#{stroke_opacity}"

        if opacity_dictionary_registry[key]
          dictionary = opacity_dictionary_registry[key][:obj]
          dictionary_name = opacity_dictionary_registry[key][:name]
        else
          dictionary = ref!(
            Type: :ExtGState,
            CA: stroke_opacity,
            ca: opacity,
          )

          dictionary_name = "Tr#{next_opacity_dictionary_id}"
          opacity_dictionary_registry[key] = {
            name: dictionary_name,
            obj: dictionary,
          }
        end

        page.ext_gstates[dictionary_name] = dictionary
        dictionary_name
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Graphics
    # Implements user-space coordinate transformation.
    module Transformation
      # @group Stable API

      # Rotate the user space. If a block is not provided, then you must save
      # and restore the graphics state yourself.
      #
      # @example
      #   save_graphics_state
      #   rotate 30
      #   text "rotated text"
      #   restore_graphics_state
      #
      # @example Rotating a rectangle around its upper-left corner
      #   x = 300
      #   y = 300
      #   width = 150
      #   height = 200
      #   angle = 30
      #   pdf.rotate(angle, :origin => [x, y]) do
      #     pdf.stroke_rectangle([x, y], width, height)
      #   end
      #
      # @param angle [Number] Angle in degrees.
      # @param options [Hash{Symbol => any}]
      # @option options :origin [Array(Number, Number)] Rotation origin point.
      #   A block must be provided if specified.
      # @yield
      # @raise [Prawn::Errors::BlockRequired] if an `:origin` option is
      #   provided, but no block is given.
      # @return [void]
      def rotate(angle, options = {}, &block)
        Prawn.verify_options(:origin, options)
        rad = degree_to_rad(angle)
        cos = Math.cos(rad)
        sin = Math.sin(rad)
        if options[:origin].nil?
          transformation_matrix(cos, sin, -sin, cos, 0, 0, &block)
        else
          raise Prawn::Errors::BlockRequired unless block

          x = options[:origin][0] + bounds.absolute_left
          y = options[:origin][1] + bounds.absolute_bottom
          x_prime = (x * cos) - (y * sin)
          y_prime = (x * sin) + (y * cos)
          translate(x - x_prime, y - y_prime) do
            transformation_matrix(cos, sin, -sin, cos, 0, 0, &block)
          end
        end
      end

      # Translate the user space. If a block is not provided, then you must
      # save and restore the graphics state yourself.
      #
      # @example Move the text up and over 10
      #   save_graphics_state
      #   translate(10, 10)
      #   text "scaled text"
      #   restore_graphics_state
      #
      # @example draw a rectangle with its upper-left corner at x + 10, y + 10
      #   x = 300
      #   y = 300
      #   width = 150
      #   height = 200
      #   pdf.translate(10, 10) do
      #     pdf.stroke_rectangle([x, y], width, height)
      #   end
      #
      # @param x [Number]
      # @param y [Number]
      # @yield
      # @return [void]
      def translate(x, y, &block)
        transformation_matrix(1, 0, 0, 1, x, y, &block)
      end

      # Scale the user space. If a block is not provided, then you must save
      # and restore the graphics state yourself.
      #
      # @example
      #   save_graphics_state
      #   scale 1.5
      #   text "scaled text"
      #   restore_graphics_state
      #
      # @example Scale a rectangle from its upper-left corner
      #   x = 300
      #   y = 300
      #   width = 150
      #   height = 200
      #   factor = 1.5
      #   pdf.scale(angle, :origin => [x, y]) do
      #     pdf.stroke_rectangle([x, y], width, height)
      #   end
      #
      # @param factor [Number] Scale factor.
      # @param options [Hash{Symbol => any}]
      # @option options :origin [Array(Number, Number)] The point from which to
      #   scale. A block must be provided if specified.
      # @yield
      # @raise [Prawn::Errors::BlockRequired] If an `:origin` option is
      #   provided, but no block is given.
      # @return [void]
      def scale(factor, options = {}, &block)
        Prawn.verify_options(:origin, options)
        if options[:origin].nil?
          transformation_matrix(factor, 0, 0, factor, 0, 0, &block)
        else
          raise Prawn::Errors::BlockRequired unless block

          x = options[:origin][0] + bounds.absolute_left
          y = options[:origin][1] + bounds.absolute_bottom
          x_prime = factor * x
          y_prime = factor * y
          translate(x - x_prime, y - y_prime) do
            transformation_matrix(factor, 0, 0, factor, 0, 0, &block)
          end
        end
      end

      # The following definition of skew would only work in a clearly
      # predicatable manner when if the document had no margin. don't provide
      # this shortcut until it behaves in a clearly understood manner
      #
      # def skew(a, b, &block)
      #   transformation_matrix(1,
      #                         Math.tan(degree_to_rad(a)),
      #                         Math.tan(degree_to_rad(b)),
      #                         1, 0, 0, &block)
      # end

      # Transform the user space (see notes for rotate regarding graphics state)
      # Generally, one would use the {rotate}, {scale}, and {translate}
      # convenience methods instead of calling transformation_matrix directly
      #
      # @param matrix [Array(Number, Number, Number, Number, Number, Number)]
      #   Transformation matrix.
      #
      #   The six elements correspond to the following elements of the
      #   transformation matrix:
      #
      #   ```plain
      #   a b 0
      #   c d 0
      #   e f 0
      #   ```
      # @yield
      # @return [void]
      def transformation_matrix(*matrix)
        if matrix.length != 6
          raise ArgumentError,
            'Transformation matrix must have exacty 6 elements'
        end
        save_graphics_state if block_given?

        add_to_transformation_stack(*matrix)

        values = PDF::Core.real_params(matrix)
        renderer.add_content("#{values} cm")
        if block_given?
          yield
          restore_graphics_state
        end
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Graphics
    # Implements axial & radial gradients.
    module Patterns
      # Gradient color stop.
      # @private
      GradientStop = Struct.new(:position, :color)

      # @private
      Gradient = Struct.new(
        :type, :apply_transformations, :stops, :from, :to, :r1, :r2,
      )

      # @group Stable API

      # Sets the fill gradient.
      #
      # @overload fill_gradient(from, to, color1, color2, apply_margin_options: false)
      #   Set an axial (linear) fill gradient.
      #
      #   @param from [Array(Number, Number)]
      #     Starting point of the gradient.
      #   @param to [Array(Number, Number)] ending point of the gradient.
      #   @param color1 [Color] starting color of the gradient.
      #   @param color2 [Color] ending color of the gradient.
      #   @param apply_transformations [Boolean] (false)
      #     If set `true`, will transform the gradient's co-ordinate space so it
      #     matches the current co-ordinate space of the document. This option
      #     will be the default from Prawn v3, and is default `true` if you use
      #     the all-keyword version of this method. The default for the
      #     positional arguments version (this one), `false`, will mean if you
      #     (for example) scale your document by 2 and put a gradient inside,
      #     you will have to manually multiply your co-ordinates by 2 so the
      #     gradient is correctly positioned.
      #   @return [void]
      #
      # @overload fill_gradient(from, r1, to, r2, color1, color2, apply_margin_options: false)
      #   Set a radial fill gradient.
      #
      #   @param from [Array(Number, Number)]
      #     Starting point of the gradient.
      #   @param r1 [Number]
      #     Radius of the starting circle of a radial gradient.  The circle is
      #     centered at `from`.
      #   @param to [Array(Number, Number)]
      #     Ending point of the gradient.
      #   @param r2 [Number]
      #     Radius of the ending circle of a radial gradient.  The circle is
      #     centered at `to`.
      #   @param color1 [Color]
      #     Starting color.
      #   @param color2 [Color]
      #     Ending color.
      #   @param apply_transformations [Boolean] (false)
      #     If set `true`, will transform the gradient's co-ordinate space so it
      #     matches the current co-ordinate space of the document. This option
      #     will be the default from Prawn v3, and is default `true` if you use
      #     the all-keyword version of this method. The default for the
      #     positional arguments version (this one), `false`, will mean if you
      #     (for example) scale your document by 2 and put a gradient inside,
      #     you will have to manually multiply your co-ordinates by 2 so the
      #     gradient is correctly positioned.
      #   @return [void]
      #
      # @overload fill_gradient(from:, to:, r1: nil, r2: nil, stops:, apply_margin_options: true)
      #   Set the fill gradient.
      #
      #   @example Draw a horizontal axial gradient that starts at red on the left and ends at blue on the right
      #     fill_gradient from: [0, 0], to: [100, 0], stops: ['ff0000', '0000ff']
      #
      #   @example Draw a horizontal radial gradient that starts at red, is green 80% through, and finishes blue
      #     fill_gradient from: [0, 0], r1: 0, to: [100, 0], r2: 180,
      #       stops: { 0 => 'ff0000', 0.8 => '00ff00', 1 => '0000ff' }
      #
      #   @param from [Array(Number, Number)]
      #     Starting point of the gradient.
      #   @param r1 [Number, nil]
      #     Radius of the starting circle of a radial gradient. The circle is
      #     centered at `from`. If omitted a linear gradient will be produced.
      #   @param to [Array(Number, Number)]
      #     Ending point of the gradient.
      #   @param r2 [Number, nil]
      #     Radius of the ending circle of a radial gradient.  The circle is
      #     centered at `to`.
      #   @param stops [Array<Color>, Hash{Number => Color}]
      #     Color stops. Each stop is either just a color, in which case the
      #     stops will be evenly distributed across the gradient, or a hash
      #     where the key is a position between 0 and 1 indicating what distance
      #     through the gradient the color should change, and the value is
      #     a color.
      #   @param apply_transformations [Boolean] (true)
      #     If set `true`, will transform the gradient's co-ordinate space so it
      #     matches the current co-ordinate space of the document. This option
      #     will be the default from Prawn v3, and is default `true` if you use
      #     the all-keyword version of this method (this one). The default for
      #     the old arguments format, `false`, will mean if you (for example)
      #     scale your document by 2 and put a gradient inside, you will have to
      #     manually multiply your co-ordinates by 2 so the gradient is
      #     correctly positioned.
      #   @return [void]
      def fill_gradient(*args, **kwargs)
        set_gradient(:fill, *args, **kwargs)
      end

      # Sets the stroke gradient.
      #
      # @overload fill_gradient(from, to, color1, color2, apply_margin_options: false)
      #   Set an axial (linear) stroke gradient.
      #
      #   @param from [Array(Number, Number)]
      #     Starting point of the gradient.
      #   @param to [Array(Number, Number)] ending point of the gradient.
      #   @param color1 [Color] starting color of the gradient.
      #   @param color2 [Color] ending color of the gradient.
      #   @param apply_transformations [Boolean] (false)
      #     If set `true`, will transform the gradient's co-ordinate space so it
      #     matches the current co-ordinate space of the document. This option
      #     will be the default from Prawn v3, and is default `true` if you use
      #     the all-keyword version of this method. The default for the
      #     positional arguments version (this one), `false`, will mean if you
      #     (for example) scale your document by 2 and put a gradient inside,
      #     you will have to manually multiply your co-ordinates by 2 so the
      #     gradient is correctly positioned.
      #   @return [void]
      #
      # @overload fill_gradient(from, r1, to, r2, color1, color2, apply_margin_options: false)
      #   Set a radial stroke gradient.
      #
      #   @param from [Array(Number, Number)]
      #     Starting point of the gradient.
      #   @param r1 [Number]
      #     Radius of the starting circle of a radial gradient.  The circle is
      #     centered at `from`.
      #   @param to [Array(Number, Number)]
      #     Ending point of the gradient.
      #   @param r2 [Number]
      #     Radius of the ending circle of a radial gradient.  The circle is
      #     centered at `to`.
      #   @param color1 [Color]
      #     Starting color.
      #   @param color2 [Color]
      #     Ending color.
      #   @param apply_transformations [Boolean] (false)
      #     If set `true`, will transform the gradient's co-ordinate space so it
      #     matches the current co-ordinate space of the document. This option
      #     will be the default from Prawn v3, and is default `true` if you use
      #     the all-keyword version of this method. The default for the
      #     positional arguments version (this one), `false`, will mean if you
      #     (for example) scale your document by 2 and put a gradient inside,
      #     you will have to manually multiply your co-ordinates by 2 so the
      #     gradient is correctly positioned.
      #   @return [void]
      #
      # @overload fill_gradient(from:, to:, r1: nil, r2: nil, stops:, apply_margin_options: true)
      #   Set the stroke gradient.
      #
      #   @example Draw a horizontal axial gradient that starts at red on the left and ends at blue on the right
      #     stroke_gradient from: [0, 0], to: [100, 0], stops: ['ff0000', '0000ff']
      #
      #   @example Draw a horizontal radial gradient that starts at red, is green 80% through, and finishes blue
      #     stroke_gradient from: [0, 0], r1: 0, to: [100, 0], r2: 180,
      #       stops: { 0 => 'ff0000', 0.8 => '00ff00', 1 => '0000ff' }
      #
      #   @param from [Array(Number, Number)]
      #     Starting point of the gradient.
      #   @param r1 [Number, nil]
      #     Radius of the starting circle of a radial gradient. The circle is
      #     centered at `from`. If omitted a linear gradient will be produced.
      #   @param to [Array(Number, Number)]
      #     Ending point of the gradient.
      #   @param r2 [Number, nil]
      #     Radius of the ending circle of a radial gradient.  The circle is
      #     centered at `to`.
      #   @param stops [Array<Color>, Hash{Number => Color}]
      #     Color stops. Each stop is either just a color, in which case the
      #     stops will be evenly distributed across the gradient, or a hash
      #     where the key is a position between 0 and 1 indicating what distance
      #     through the gradient the color should change, and the value is
      #     a color.
      #   @param apply_transformations [Boolean] (true)
      #     If set `true`, will transform the gradient's co-ordinate space so it
      #     matches the current co-ordinate space of the document. This option
      #     will be the default from Prawn v3, and is default `true` if you use
      #     the all-keyword version of this method (this one). The default for
      #     the old arguments format, `false`, will mean if you (for example)
      #     scale your document by 2 and put a gradient inside, you will have to
      #     manually multiply your co-ordinates by 2 so the gradient is
      #     correctly positioned.
      #   @return [void]
      def stroke_gradient(*args, **kwargs)
        set_gradient(:stroke, *args, **kwargs)
      end

      private

      def set_gradient(type, *grad, **kwargs)
        gradient = parse_gradient_arguments(*grad, **kwargs)

        patterns = page.resources[:Pattern] ||= {}

        registry_key = gradient_registry_key(gradient)

        unless patterns.key?("SP#{registry_key}")
          shading = gradient_registry[registry_key]
          unless shading
            shading = create_gradient_pattern(gradient)
            gradient_registry[registry_key] = shading
          end

          patterns["SP#{registry_key}"] = shading
        end

        operator =
          case type
          when :fill
            'scn'
          when :stroke
            'SCN'
          else
            raise ArgumentError, "unknown type '#{type}'"
          end

        set_color_space(type, :Pattern)
        renderer.add_content("/SP#{registry_key} #{operator}")
      end

      # rubocop: disable Metrics/ParameterLists
      def parse_gradient_arguments(
        *arguments, from: nil, to: nil, r1: nil, r2: nil, stops: nil,
        apply_transformations: nil
      )

        case arguments.length
        when 0
          apply_transformations = true if apply_transformations.nil?
        when 4
          from, to, *stops = arguments
        when 6
          from, r1, to, r2, *stops = arguments
        else
          raise ArgumentError, "Unknown type of gradient: #{arguments.inspect}"
        end

        if stops.length < 2
          raise ArgumentError, 'At least two stops must be specified'
        end

        stops =
          stops.map.with_index { |stop, index|
            case stop
            when Array, Hash
              position, color = stop
            else
              position = index / (Float(stops.length) - 1)
              color = stop
            end

            unless (0..1).cover?(position)
              raise ArgumentError, 'position must be between 0 and 1'
            end

            GradientStop.new(position, normalize_color(color))
          }

        if stops.first.position != 0
          raise ArgumentError, 'The first stop must have a position of 0'
        end
        if stops.last.position != 1
          raise ArgumentError, 'The last stop must have a position of 1'
        end

        if stops.map { |stop| color_type(stop.color) }.uniq.length > 1
          raise ArgumentError, 'All colors must be of the same color space'
        end

        Gradient.new(
          r1 ? :radial : :axial,
          apply_transformations,
          stops,
          from,
          to,
          r1,
          r2,
        )
      end
      # rubocop: enable Metrics/ParameterLists

      def gradient_registry_key(gradient)
        _x1, _y1, x2, y2, transformation = gradient_coordinates(gradient)

        key = [
          gradient.type.to_s,
          transformation,
          x2, y2,
          gradient.r1 || -1, gradient.r2 || -1,
          gradient.stops.length,
          gradient.stops.map { |s| [s.position, s.color] },
        ].flatten
        Digest::SHA1.hexdigest(key.join(','))
      end

      def gradient_registry
        @gradient_registry ||= {}
      end

      def create_gradient_pattern(gradient)
        if gradient.apply_transformations.nil? &&
            current_transformation_matrix_with_translation(0, 0) !=
                [1, 0, 0, 1, 0, 0]
          warn(
            'Gradients in Prawn 2.x and lower are not correctly positioned ' \
              'when a transformation has been made to the document. ' \
              "Pass 'apply_transformations: true' to correctly transform the " \
              'gradient, or see ' \
              'https://github.com/prawnpdf/prawn/wiki/Gradient-Transformations ' \
              'for more information.',
          )
        end

        shader_stops =
          gradient.stops.each_cons(2).map { |first, second|
            ref!(
              FunctionType: 2,
              Domain: [0.0, 1.0],
              C0: first.color,
              C1: second.color,
              N: 1.0,
            )
          }

        # If there's only two stops, we can use the single shader.
        # Otherwise we stitch the multiple shaders together.
        shader =
          if shader_stops.length == 1
            shader_stops.first
          else
            ref!(
              FunctionType: 3, # stitching function
              Domain: [0.0, 1.0],
              Functions: shader_stops,
              Bounds: gradient.stops[1..-2].map(&:position),
              Encode: [0.0, 1.0] * shader_stops.length,
            )
          end

        x1, y1, x2, y2, transformation = gradient_coordinates(gradient)

        coords =
          if gradient.type == :axial
            [0, 0, x2 - x1, y2 - y1]
          else
            [0, 0, gradient.r1, x2 - x1, y2 - y1, gradient.r2]
          end

        shading = ref!(
          ShadingType: gradient.type == :axial ? 2 : 3,
          ColorSpace: color_space(gradient.stops.first.color),
          Coords: coords,
          Function: shader,
          Extend: [true, true],
        )

        ref!(
          PatternType: 2, # shading pattern
          Shading: shading,
          Matrix: transformation,
        )
      end

      def gradient_coordinates(gradient)
        x1, y1 = map_to_absolute(gradient.from)
        x2, y2 = map_to_absolute(gradient.to)

        transformation =
          if gradient.apply_transformations
            current_transformation_matrix_with_translation(x1, y1)
          else
            [1, 0, 0, 1, x1, y1]
          end

        [x1, y1, x2, y2, transformation]
      end
    end
  end
end


module Prawn
  # Implements the drawing facilities for {Prawn::Document}.
  # Use this to draw the most beautiful imaginable things.
  module Graphics
    include BlendMode
    include Color
    include Dash
    include CapStyle
    include JoinStyle
    include Transparency
    include Transformation
    include Patterns

    # @group Stable API

    #######################################################################
    # Low level drawing operations must map the point to absolute coords! #
    #######################################################################

    # Moves the drawing position to a given point. The point can be specified as
    # a tuple or a flattened argument list.
    #
    # @example
    #   pdf.move_to [100, 50]
    #   pdf.move_to(100, 50)
    #
    # @overload move_to(point)
    #   @param point [Array(Number, Number)]
    #   @return [void]
    # @overload move_to(x, y)
    #   @param x [Number]
    #   @param y [Number]
    #   @return [void]
    def move_to(*point)
      xy = PDF::Core.real_params(map_to_absolute(point))
      renderer.add_content("#{xy} m")
    end

    # Draws a line from the current drawing position to the specified point.
    # The destination may be described as a tuple or a flattened list:
    #
    # @example
    #   pdf.line_to [50, 50]
    #   pdf.line_to(50, 50)
    #
    # @overload line_to(point)
    #   @param point [Array(Number, Number)]
    #   @return [void]
    # @overload line_to(x, y)
    #   @param x [Number]
    #   @param y [Number]
    #   @return [void]
    def line_to(*point)
      xy = PDF::Core.real_params(map_to_absolute(point))
      renderer.add_content("#{xy} l")
    end

    # Draws a Bezier curve from the current drawing position to the
    # specified point, bounded by two additional points.
    #
    # @example
    #   pdf.curve_to [100, 100], bounds: [[90, 90], [75, 75]]
    #
    # @param dest [Array(Number, Number)]
    # @param options [Hash]
    # @option options :bounds [Array(Array(Number, Number), Array(Number, Number))]
    # @return [void]
    def curve_to(dest, options = {})
      options[:bounds] || raise(
        Prawn::Errors::InvalidGraphicsPath,
        'Bounding points for bezier curve must be specified as :bounds => [[x1,y1],[x2,y2]]',
      )

      curve_points = PDF::Core.real_params(
        (options[:bounds] << dest).flat_map { |e| map_to_absolute(e) },
      )

      renderer.add_content("#{curve_points} c")
    end

    # Draws a rectangle given `point`, `width and `height`. The rectangle is
    # bounded by its upper-left corner.
    #
    # @example
    #    pdf.rectangle [300, 300], 100, 200
    #
    # @param point [Array(Number, Number)]
    # @param width [Number]
    # @param height [Number]
    # @return [void]
    def rectangle(point, width, height)
      x, y = map_to_absolute(point)
      box = PDF::Core.real_params([x, y - height, width, height])

      renderer.add_content("#{box} re")
    end

    # Draws a rounded rectangle given `point`, `width`, `height`, and `radius`
    # for the rounded corner. The rectangle is bounded by its upper-left corner.
    #
    # @example
    #    pdf.rounded_rectangle [300, 300], 100, 200, 10
    #
    # @param point [Array(Number, Number)]
    # @param width [Number]
    # @param height [Number]
    # @param radius [Number]
    # @return [void]
    def rounded_rectangle(point, width, height, radius)
      x, y = point
      rounded_polygon(
        radius, point, [x + width, y], [x + width, y - height], [x, y - height],
      )
    end

    ###########################################################
    #  Higher level functions: May use relative coords        #
    ###########################################################

    # Sets line thickness to the `width` specified.
    #
    # @param width [Number]
    # @return [void]
    def line_width=(width)
      self.current_line_width = width
      write_line_width
    end

    # When called without an argument, returns the current line thickness.
    # When called with an argument, sets the line thickness to the specified
    # value (in PDF points).
    #
    # @example
    #   pdf.line_width #=> 1
    #   pdf.line_width(5)
    #   pdf.line_width #=> 5
    #
    # @overload line_width()
    #   @return [Number]
    # @overload line_width(width)
    #   @param width [Number]
    #   @return [void]
    def line_width(width = nil)
      if width
        self.line_width = width
      else
        current_line_width
      end
    end

    # Draws a line from one point to another. Points may be specified as
    # tuples or flattened argument list.
    #
    # @example
    #   pdf.line [100, 100], [200, 250]
    #   pdf.line(100, 100, 200, 250)
    #
    # @overload line(point1, point2)
    #   @param point1 [Array(Number, Number)]
    #   @param point2 [Array(Number, Number)]
    #   @return [void]
    # @overload line(x1, y1, x2, y2)
    #   @param x1 [Number]
    #   @param y1 [Number]
    #   @param x2 [Number]
    #   @param y2 [Number]
    #   @return [void]
    def line(*points)
      x0, y0, x1, y1 = points.flatten
      move_to(x0, y0)
      line_to(x1, y1)
    end

    # Draws a horizontal line from `x1` to `x2` at the current {Document#y}
    # position, or the position specified by the `:at` option.
    #
    # @example Draw a line from `[25, 75]` to `[100, 75]`
    #  horizontal_line 25, 100, at: 75
    #
    # @param x1 [Number]
    # @param x2 [Number]
    # @param options [Hash]
    # @option options :at [Number]
    # @return [void]
    def horizontal_line(x1, x2, options = {})
      y1 = options[:at] || (y - bounds.absolute_bottom)

      line(x1, y1, x2, y1)
    end

    # Draws a horizontal line from the left border to the right border of the
    # bounding box at the current {Document#y} position.
    #
    # @return [void]
    def horizontal_rule
      horizontal_line(bounds.left, bounds.right)
    end

    # Draws a vertical line at the x coordinate given by `:at` from `y1` to
    # `y2`.
    #
    # @example Draw a line from `[25, 100]` to `[25, 300]`
    #   vertical_line 100, 300, at: 25
    #
    # @param y1 [Number]
    # @param y2 [Number]
    # @param params [Hash]
    # @option params :at [Number]
    # @return [void]
    def vertical_line(y1, y2, params)
      line(params[:at], y1, params[:at], y2)
    end

    # Draws a Bezier curve between two points, bounded by two additional
    # points
    #
    # @example
    #    pdf.curve [50, 100], [100, 100], bounds: [[90, 90], [75, 75]]
    #
    # @param origin [Array(Number, Number)]
    # @param dest [Array(Number, Number)]
    # @param options [Hash]
    # @option options :bounds [Array(Array(Number, Number), Array(Number, Number))]
    # @return [void]
    def curve(origin, dest, options = {})
      move_to(*origin)
      curve_to(dest, options)
    end

    # This constant is used to approximate a symmetrical arc using a cubic
    # Bezier curve.
    KAPPA = 4.0 * ((Math.sqrt(2) - 1.0) / 3.0)

    # Draws a circle of radius `radius` with the centre-point at
    # `point` as a complete subpath. The drawing point will be moved to
    # the centre-point upon completion of the drawing the circle.
    #
    # @example
    #    pdf.circle [100, 100], 25
    #
    # @param center [Array(Number, Number)]
    # @param radius [Number]
    # @return [void]
    def circle(center, radius)
      ellipse(center, radius, radius)
    end

    # Draws an ellipse of `x` radius `radius1` and `y` radius `radius2` with the
    # centre-point at `point` as a complete subpath. The drawing point will be
    # moved to the centre-point upon completion of the drawing the ellipse.
    #
    # @example Draws an ellipse with x-radius 25 and y-radius 50
    #    pdf.ellipse [100, 100], 25, 50
    #
    # @param point [Array(Number, Number)]
    # @param radius1 [Number]
    # @param radius2 [Number]
    # @return [void]
    def ellipse(point, radius1, radius2 = radius1)
      x, y = point
      l1 = radius1 * KAPPA
      l2 = radius2 * KAPPA

      move_to(x + radius1, y)

      # Upper right hand corner
      curve_to(
        [x, y + radius2],
        bounds: [[x + radius1, y + l2], [x + l1, y + radius2]],
      )

      # Upper left hand corner
      curve_to(
        [x - radius1, y],
        bounds: [[x - l1, y + radius2], [x - radius1, y + l2]],
      )

      # Lower left hand corner
      curve_to(
        [x, y - radius2],
        bounds: [[x - radius1, y - l2], [x - l1, y - radius2]],
      )

      # Lower right hand corner
      curve_to(
        [x + radius1, y],
        bounds: [[x + l1, y - radius2], [x + radius1, y - l2]],
      )

      move_to(x, y)
    end

    # Draws a polygon from the specified points.
    #
    # @example Draws a snazzy triangle
    #    pdf.polygon [100,100], [100,200], [200,200]
    #
    # @param points [Array<Array(Number, Number)>]
    # @return [void]
    def polygon(*points)
      move_to(points[0])
      (points[1..] << points[0]).each do |point|
        line_to(*point)
      end
      # close the path
      renderer.add_content('h')
    end

    # Draws a rounded polygon from specified points using the radius to define
    # bezier curves.
    #
    # @example Draws a rounded filled in polygon
    #   pdf.fill_and_stroke_rounded_polygon(
    #     10, [100, 250], [200, 300], [300, 250], [300, 150], [200, 100],
    #     [100, 150]
    #   )
    #
    # @param radius [Number]
    # @param points [Array<Array(Number, Number)>]
    # @return [void]
    def rounded_polygon(radius, *points)
      move_to(point_on_line(radius, points[1], points[0]))
      sides = points.size
      points << points[0] << points[1]
      sides.times do |i|
        rounded_vertex(radius, points[i], points[i + 1], points[i + 2])
      end
      # close the path
      renderer.add_content('h')
    end

    # Creates a rounded vertex for a line segment used for building a rounded
    # polygon requires a radius to define bezier curve and three points. The
    # first two points define the line segment and the third point helps define
    # the curve for the vertex.
    #
    # @param radius [Number]
    # @param points [Array(Array(Number, Number), Array(Number, Number), Array(Number, Number))]
    # @return [void]
    def rounded_vertex(radius, *points)
      radial_point1 = point_on_line(radius, points[0], points[1])
      bezier_point1 = point_on_line(
        (radius - (radius * KAPPA)),
        points[0],
        points[1],
      )
      radial_point2 = point_on_line(radius, points[2], points[1])
      bezier_point2 = point_on_line(
        (radius - (radius * KAPPA)),
        points[2],
        points[1],
      )
      line_to(radial_point1)
      curve_to(radial_point2, bounds: [bezier_point1, bezier_point2])
    end

    # Strokes the current path. If a block is provided, yields to the block
    # before closing the path. See {Graphics::Color} for color details.
    #
    # @yield
    # @return [void]
    def stroke
      yield if block_given?
      renderer.add_content('S')
    end

    # Closes and strokes the current path. If a block is provided, yields to the
    # block before closing the path. See {Graphics::Color} for color details.
    #
    # @yield
    # @return [void]
    def close_and_stroke
      yield if block_given?
      renderer.add_content('s')
    end

    # Draws and strokes a rectangle represented by the current bounding box.
    #
    # @return [void]
    def stroke_bounds
      stroke_rectangle(bounds.top_left, bounds.width, bounds.height)
    end

    # Draws and strokes X and Y axes rulers beginning at the current bounding
    # box origin (or at a custom location).
    #
    # @param options [Hash]
    # @option options :at [Array(Number, Number)] ([0, 0], origin of the bounding box)
    #   Origin of the X and Y axes.
    # @option options :width [Number] (width of the bounding box)
    #   Length of the X axis.
    # @option options :height [Number] (height of the bounding box)
    #   Length of the Y axis.
    # @option options :step_length [Number] (100)
    #   Length of the step between markers.
    # @option options :negative_axes_length [Number] (20)
    #   Length of the negative parts of the axes.
    # @option options :color [String, Array<Number>]
    #   The color of the axes and the text.
    # @return [void]
    def stroke_axis(options = {})
      options = {
        at: [0, 0],
        height: bounds.height - (options[:at] || [0, 0])[1],
        width: bounds.width - (options[:at] || [0, 0])[0],
        step_length: 100,
        negative_axes_length: 20,
        color: '000000',
      }.merge(options)

      # Prawn.verify_options(
      #   %i[at width height step_length negative_axes_length color],
      #   options,
      # )

      save_graphics_state do
        fill_color(options[:color])
        stroke_color(options[:color])

        dash(1, space: 4)
        stroke_horizontal_line(
          options[:at][0] - options[:negative_axes_length],
          options[:at][0] + options[:width],
          at: options[:at][1],
        )
        stroke_vertical_line(
          options[:at][1] - options[:negative_axes_length],
          options[:at][1] + options[:height],
          at: options[:at][0],
        )
        undash

        fill_circle(options[:at], 1)

        (options[:step_length]..options[:width])
          .step(options[:step_length]) do |point|
          fill_circle([options[:at][0] + point, options[:at][1]], 1)
          draw_text(
            point,
            at: [options[:at][0] + point - 5, options[:at][1] - 10],
            size: 7,
          )
        end

        (options[:step_length]..options[:height])
          .step(options[:step_length]) do |point|
          fill_circle([options[:at][0], options[:at][1] + point], 1)
          draw_text(
            point,
            at: [options[:at][0] - 17, options[:at][1] + point - 2],
            size: 7,
          )
        end
      end
    end

    # Closes and fills the current path. See {Graphics::Color} for color details.
    #
    # If the option `fill_rule: :even_odd` is specified, Prawn will use the
    # even-odd rule to fill the path. Otherwise, the nonzero winding number rule
    # will be used. See the PDF reference, "Graphics -> Path Construction and
    # Painting -> Clipping Path Operators" for details on the difference.
    #
    # @param options [Hash]
    # @option options :fill_rule [Symbol]
    # @yield
    # @return [void]
    def fill(options = {})
      yield if block_given?
      renderer.add_content(options[:fill_rule] == :even_odd ? 'f*' : 'f')
    end

    # Closes, fills, and strokes the current path. If a block is provided,
    # yields to the block before closing the path. See {Graphics::Color} for
    # color details.
    #
    # If the option `fill_rule: :even_odd` is specified, Prawn will use the
    # even-odd rule to fill the path. Otherwise, the nonzero winding number rule
    # will be used. See the PDF reference, "Graphics -> Path Construction and
    # Painting -> Clipping Path Operators" for details on the difference.
    #
    # @param options [Hash]
    # @option options :fill_rule [Symbol]
    # @yield
    # @return [void]
    def fill_and_stroke(options = {})
      yield if block_given?
      renderer.add_content(options[:fill_rule] == :even_odd ? 'b*' : 'b')
    end

    # Closes the current path.
    #
    def close_path
      renderer.add_content('h')
    end

    # @!method fill_rectangle(point, width, height)
    #   Draws and fills a rectangle given `point`, `width`, and `height`. The
    #   rectangle is bounded by its upper-left corner.
    #
    #   @param point [Array(Number, Number)]
    #   @param width [Number]
    #   @param height [Number]
    #   @return [void]

    # @!method stroke_rectangle(point, width, height)
    #   Draws and strokes a rectangle given `point`, `width`, and `height`. The
    #   rectangle is bounded by its upper-left corner.
    #
    #   @param point [Array(Number, Number)]
    #   @param width [Number]
    #   @param height [Number]
    #   @return [void]

    # @!method fill_and_stroke_rectangle(point, width, height)
    #   Draws, fills, and strokes a rectangle given `point`, `width`, and
    #   `height`. The rectangle is bounded by its upper-left corner.
    #
    #   @param point [Array(Number, Number)]
    #   @param width [Number]
    #   @param height [Number]
    #   @return [void]

    # @!method fill_rounded_rectangle(point, width, height, radius)
    #
    #   Draws and fills a rounded rectangle given `point`, `width` and `height`,
    #   and `radius` for the rounded corner. The rectangle is bounded by its
    #   upper-left corner.
    #
    #   @param point [Array(Number, Number)]
    #   @param width [Number]
    #   @param height [Number]
    #   @param radius [Number]
    #   @return [void]

    # @!method stroke_rounded_rectangle(point, width, height, radius)
    #   Draws and strokes a rounded rectangle given `point`, `width` and
    #   `height`, and `radius` for the rounded corner. The rectangle is bounded
    #   by its upper-left corner.
    #
    #   @param point [Array(Number, Number)]
    #   @param width [Number]
    #   @param height [Number]
    #   @param radius [Number]
    #   @return [void]

    # @!method fill_and_stroke_rounded_rectangle(point, width, height, radius)
    #
    #   Draws, fills, and strokes a rounded rectangle given `point`, `width`,
    #   and `height` and `radius` for the rounded corner. The rectangle is
    #   bounded by its upper-left corner.
    #
    #   @param point [Array(Number, Number)]
    #   @param width [Number]
    #   @param height [Number]
    #   @param radius [Number]
    #   @return [void]

    # @!method stroke_line(*points)
    #
    #   Strokes a line from one point to another. Points may be specified as
    #   tuples or flattened argument list.
    #
    #   @overload line(point1, point2)
    #     @param point1 [Array(Number, Number)]
    #     @param point2 [Array(Number, Number)]
    #     @return [void]
    #   @overload line(x1, y1, x2, y2)
    #     @param x1 [Number]
    #     @param y1 [Number]
    #     @param x2 [Number]
    #     @param y2 [Number]
    #     @return [void]

    # @!method stroke_horizontal_line(x1, x2, options = {})
    #
    #   Strokes a horizontal line from `x1` to `x2` at the current y position,
    #   or the position specified by the :at option.
    #
    #   @param x1 [Number]
    #   @param x2 [Number]
    #   @param options [Hash]
    #   @option options :at [Number]
    #   @return [void]

    # @!method stroke_horizontal_rule
    #
    #   Strokes a horizontal line from the left border to the right border of
    #   the bounding box at the current y position.
    #
    #   @return [void]

    # @!method stroke_vertical_line(y1, y2, params)
    #
    #   Strokes a vertical line at the x coordinate given by `:at` from `y1` to
    #   `y2`.
    #
    #   @param y1 [Number]
    #   @param y2 [Number]
    #   @param params [Hash]
    #   @option params :at [Number]
    #   @return [void]

    # @!method stroke_curve(origin, dest, options = {})
    #
    #   Strokes a Bezier curve between two points, bounded by two additional
    #   points.
    #
    #   @param origin [Array(Number, Number)]
    #   @param dest [Array(Number, Number)]
    #   @param options [Hash]
    #   @option options :bounds [Array(Array(Number, Number), Array(Number, Number))]
    #   @return [void]

    # @!method: stroke_circle(center, radius)
    #
    #   Draws and strokes a circle of radius `radius` with the centre-point at
    #   `point`.
    #
    #   @param center [Array(Number, Number)]
    #   @param radius [Number]
    #   @return [void]

    # @!method fill_circle(center, radius)
    #
    #   Draws and fills a circle of radius `radius` with the centre-point at
    #   `point`.
    #
    #   @param center [Array(Number, Number)]
    #   @param radius [Number]
    #   @return [void]

    # @!method fill_and_stroke_circle(center, radius)
    #
    #   Draws, strokes, and fills a circle of radius `radius` with the
    #   centre-point at `point`.
    #
    #   @param center [Array(Number, Number)]
    #   @param radius [Number]
    #   @return [void]

    # @!method stroke_ellipse(point, radius1, radius2 = radius1)
    #
    #   Draws and strokes an ellipse of x radius `r1` and y radius `r2` with the
    #   centre-point at `point`.
    #
    #   @param point [Array(Number, Number)]
    #   @param radius1 [Number]
    #   @param radius2 [Number]
    #   @return [void]

    # @!method fill_ellipse(point, radius1, radius2 = radius1)
    #
    #   Draws and fills an ellipse of x radius `r1` and y radius `r2` with the
    #   centre-point at `point`.
    #
    #   @param point [Array(Number, Number)]
    #   @param radius1 [Number]
    #   @param radius2 [Number]
    #   @return [void]

    # @!method fill_and_stroke_ellipse(point, radius1, radius2 = radius1)
    #
    #   Draws, strokes, and fills an ellipse of x radius `r1` and y radius `r2`
    #   with the centre-point at `point`.
    #
    #   @param point [Array(Number, Number)]
    #   @param radius1 [Number]
    #   @param radius2 [Number]
    #   @return [void]

    # @!method stroke_polygon(*points)
    #
    # Draws and strokes a polygon from the specified points.
    #
    #   @param points [Array<Array(Number, Number)>]
    #   @return [void]

    # @!method fill_polygon(*points)
    #
    #   Draws and fills a polygon from the specified points.
    #
    #   @param points [Array<Array(Number, Number)>]
    #   @return [void]

    # @!method fill_and_stroke_polygon(*points)
    #
    #   Draws, strokes, and fills a polygon from the specified points.
    #
    #   @param points [Array<Array(Number, Number)>]
    #   @return [void]

    # @!method stroke_rounded_polygon(radius, *points)
    #
    #   Draws and strokes a rounded polygon from specified points, using
    #   `radius` to define Bezier curves.
    #
    #   @param radius [Number]
    #   @param points [Array<Array(Number, Number)>]
    #   @return [void]

    # @!method fill_rounded_polygon(radius, *points)
    #
    #   Draws and fills a rounded polygon from specified points, using `radius`
    #   to define Bezier curves.
    #
    #   @param radius [Number]
    #   @param points [Array<Array(Number, Number)>]
    #   @return [void]

    # @!method fill_and_stroke_rounded_polygon(radius, *points)
    #
    #   Draws, strokes, and fills a rounded polygon from specified points, using
    #   `radius` to define Bezier curves.
    #
    #   @param radius [Number]
    #   @param points [Array<Array(Number, Number)>]
    #   @return [void]

    ops = %w[fill stroke fill_and_stroke]
    shapes = %w[
      line_to curve_to rectangle rounded_rectangle line horizontal_line
      horizontal_rule vertical_line curve circle_at circle ellipse_at ellipse
      polygon rounded_polygon rounded_vertex
    ]

    ops.product(shapes).each do |operation, shape|
      class_eval <<-METHOD, __FILE__, __LINE__ + 1
        def #{operation}_#{shape}(*args)    # def fill_polygon(*args)
          #{shape}(*args)                   #   polygon(*args)
          #{operation}                      #   fill
        end                                 # end
      METHOD
    end

    private

    def current_line_width
      graphic_state.line_width
    end

    def current_line_width=(width)
      graphic_state.line_width = width
    end

    def write_line_width
      renderer.add_content("#{current_line_width} w")
    end

    def map_to_absolute(*point)
      x, y = point.flatten
      [@bounding_box.absolute_left + x, @bounding_box.absolute_bottom + y]
    end

    def map_to_absolute!(point)
      point.replace(map_to_absolute(point))
    end

    def degree_to_rad(angle)
      angle * Math::PI / 180
    end

    # Returns the coordinates for a point on a line that is a given distance
    # away from the second point defining the line segement
    def point_on_line(distance_from_end, *points)
      x0, y0, x1, y1 = points.flatten
      length = Math.sqrt(((x1 - x0)**2) + ((y1 - y0)**2))
      p = (length - distance_from_end) / length
      xr = x0 + (p * (x1 - x0))
      yr = y0 + (p * (y1 - y0))
      [xr, yr]
    end
  end
end

# encoding: ASCII-8BIT
# frozen_string_literal: true

module Prawn
  # PDF image embedding.
  module Images
    # @group Stable API

    # Add the image at `file` to the current page. Currently only JPG and
    # PNG files are supported. (Note that processing PNG images with alpha
    # channels can be processor and memory intensive.)
    #
    # If only one of `:width` or `:height` are provided, the image will be
    # scaled proportionally. When both are provided, the image will be stretched
    # to fit the dimensions without maintaining the aspect ratio.
    #
    # @example
    #   Prawn::Document.generate("image2.pdf", page_layout: :landscape) do
    #     pigs = "#{Prawn::DATADIR}/images/pigs.jpg"
    #     image pigs, at: [50,450], width: 450
    #
    #     dice = "#{Prawn::DATADIR}/images/dice.png"
    #     image dice, at: [50, 450], scale: 0.75
    #   end
    #
    # @param file [String, IO]
    #   Path to file or an object that responds to `#read` and `#rewind`.
    # @param options [Hash{Symbol => any}]
    # @option options :at [Array(Number, Number)]
    #   The location of the top left corner of the image. If provided,
    #   the image will be place in the current page but the text position will
    #   not be changed.
    # @option options :position [:left, :center, :right, Number]
    #   Horizontal position relative to the current bounding box.
    # @option options :vposition [:top, :center, :bottom, Number]
    #   Vertical position relative to the current bounding box.
    # @option options :height [Number] (actual height of the image)
    #   The height of the image.
    # @option options :width [Number] (actual width of the image)
    #   The width of the image.
    # @option options :scale [Number]
    #   Scale the dimensions of the image proportionally.
    # @option options :fit [Array(Number, Number)]
    #   Scale the dimensions of the image proportionally to fit
    #   inside the rectangle of specified size (width, height).
    # @return [Prawn::Images::Image]
    #   An image handler. All image handlers provided by Prawn are subclasses of
    #   {Prawn::Images::Image}. This object can be used to check the image
    #   dimensions and get other format-specific information.
    #
    # @see Prawn::Images::PNG
    # @see Prawn::Images::JPG
    def image(file, options = {})
      # Prawn.verify_options(
      #   %i[at position vposition height width scale fit],
      #   options,
      # )

      puts ["whoa"]
      pdf_obj, info = build_image_object(file)
      puts "got it"
      embed_image(pdf_obj, info, options)
      puts ["hey"]
      info
    end

    # Builds an info object (Prawn::Images::*) and a PDF reference representing
    # the given image. Return a pair: [pdf_obj, info].
    #
    # @private
    def build_image_object(file)
      image_content = verify_and_read_image(file)
      puts "brefore #{SHA1.methods}"
      image_sha1 = SHA1.sha1_hex(image_content)
      puts "afte #{image_sha1} #{image_registry}"
      # if this image has already been embedded, just reuse it
      if image_registry[image_sha1]

        info = image_registry[image_sha1][:info]
        image_obj = image_registry[image_sha1][:obj]
      else

        # Build the image object
        info = Prawn.image_handler.find(image_content).new(image_content)
                        puts "build pdf"

        # Bump PDF version if the image requires it
        if info.respond_to?(:min_pdf_version)
          renderer.min_version(info.min_pdf_version)
        end

        # Add the image to the PDF and register it in case we see it again.
        image_obj = info.build_pdf_object(self)
        image_registry[image_sha1] = { obj: image_obj, info: info }
      end

      [image_obj, info]
    end

    # Given a PDF image resource `pdf_obj` that has been added to the page's
    # resources and an `info` object (the pair returned from
    # {build_image_object}), embed the image according to the `options` given.
    #
    # @private
    def embed_image(pdf_obj, info, options)
      # find where the image will be placed and how big it will be
      w, h = info.calc_image_dimensions(options)

      if options[:at]

        x, y = map_to_absolute(options[:at])

      else

        x, y = image_position(w, h, options)

        move_text_position(h)
      end

      # add a reference to the image object to the current page
      # resource list and give it a label
      label = "I#{next_image_id}"
      state.page.xobjects[label] = pdf_obj

      cm_params = PDF::Core.real_params([w, 0, 0, h, x, y - h])

      renderer.add_content("\nq\n#{cm_params} cm\n/#{label} Do\nQ")
    end

    private

    def verify_and_read_image(io_or_path)
      # File or IO
      if io_or_path.respond_to?(:rewind)
        io = io_or_path
        # Rewind if the object we're passed is an IO, so that multiple embeds of
        # the same IO object will work
        io.rewind
        # read the file as binary so the size is calculated correctly
        # guard binmode because some objects acting io-like don't implement it
        io.binmode if io.respond_to?(:binmode)
        return io
      end
      # String or Pathname
      io_or_path = Pathname.new(io_or_path)
      raise ArgumentError, "#{io_or_path} not found" unless File.file?(io_or_path.to_s)

      File.read(io_or_path.to_s)
    end

    def image_position(width, height, options)
      options[:position] ||= :left

      y =
        case options[:vposition]
        when :top
          bounds.absolute_top
        when :center
          bounds.absolute_top - ((bounds.height - height) / 2.0)
        when :bottom
          bounds.absolute_bottom + height
        when Numeric
          bounds.absolute_top - options[:vposition]
        else
          determine_y_with_page_flow(height)
        end

      x =
        case options[:position]
        when :left
          bounds.left_side
        when :center
          bounds.left_side + ((bounds.width - width) / 2.0)
        when :right
          bounds.right_side - width
        when Numeric
          options[:position] + bounds.left_side
        end

      [x, y]
    end

    def determine_y_with_page_flow(height)
      if overruns_page?(height)
        bounds.move_past_bottom
      end
      y
    end

    def overruns_page?(height)
      (y - height) < reference_bounds.absolute_bottom
    end

    def image_registry
      @image_registry ||= {}
    end

    def next_image_id
      @image_counter ||= 0
      @image_counter += 1
    end
  end
end

# frozen_string_literal: true

module Prawn
  module Images
    # Base class for image info objects
    # @abstract
    class Image
      # @group Extension API

      # Calculate the final image dimensions from provided options.
      # @private
      def calc_image_dimensions(options)
        w = options[:width] || width
        h = options[:height] || height

        if options[:width] && !options[:height]
          wp = w / Float(width)
          w = width * wp
          h = height * wp
        elsif options[:height] && !options[:width]
          hp = h / Float(height)
          w = width * hp
          h = height * hp
        elsif options[:scale]
          w = width * options[:scale]
          h = height * options[:scale]
        elsif options[:fit]
          bw, bh = options[:fit]
          bp = bw / Float(bh)
          ip = width / Float(height)
          if ip > bp
            w = bw
            h = bw / ip
          else
            h = bh
            w = bh * ip
          end
        end
        self.scaled_width = w
        self.scaled_height = h

        [w, h]
      end
    end
  end
end

# encoding: ASCII-8BIT
# frozen_string_literal: true

module Prawn
  module Images # rubocop: disable Style/Documentation
    # A convenience class that wraps the logic for extracting the parts of a JPG
    # image that we need to embed them in a PDF.
    class JPG < Image
      # Signals an issue with the image format. The image is probably corrupted
      # if you're getting this.
      class FormatError < StandardError; end

      # @group Extension API

      # Image width in pixels.
      # @return [Integer]
      attr_reader :width

      # Image height in pixels.
      # @return [Integer]
      attr_reader :height

      # Sample Precision in bits.
      # @return [Integer]
      attr_reader :bits

      # Number of image components (channels).
      # @return [Integer]
      attr_reader :channels

      # Scaled width of the image in PDF points.
      # @return [Number]
      attr_accessor :scaled_width

      # Scaled height of the image in PDF points.
      # @return [Number]
      attr_accessor :scaled_height

      # @private
      JPEG_SOF_BLOCKS = [
        0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE,
        0xCF,
      ].freeze

      # Can this image handler process this image?
      #
      # @param image_blob [String]
      # @return [Boolean]
      def self.can_render?(image_blob)
        image_blob[0, 3].unpack('C*') == [255, 216, 255]
      end

      # Process a new JPG image.
      #
      # @param data [String] A binary string of JPEG data.
      def initialize(data)
        super()
        @data = data
        d = @data
        d.binmode

        c_marker = 0xff # Section marker.
        d.seek(2) # Skip the first two bytes of JPEG identifier.
        loop do
          marker, code, length = d.read(4).unpack('CCn')
          raise FormatError, 'JPEG marker not found!' if marker != c_marker

          if JPEG_SOF_BLOCKS.include?(code)
            @bits, @height, @width, @channels = d.read(6).unpack('CnnC')
            break
          end

          d.seek(length - 2, IO::SEEK_CUR)
        end
      end

      # Build a PDF object representing this image in `document`, and return
      # a Reference to it.
      #
      # @param document [Prawn::Document]
      # @return [PDF::Core::Reference]
      def build_pdf_object(document)
        color_space =
          case channels
          when 1
            :DeviceGray
          when 3
            :DeviceRGB
          when 4
            :DeviceCMYK
          else
            raise ArgumentError, 'JPG uses an unsupported number of channels'
          end

        obj = document.ref!(
          Type: :XObject,
          Subtype: :Image,
          ColorSpace: color_space,
          BitsPerComponent: bits,
          Width: width,
          Height: height,
        )

        # add extra decode params for CMYK images. By swapping the
        # min and max values from the default, we invert the colours. See
        # section 4.8.4 of the spec.
        if color_space == :DeviceCMYK
          obj.data[:Decode] = [1.0, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0]
        end

        obj.stream << @data
        obj.stream.filters << :DCTDecode
        obj
      end
    end

    Prawn.image_handler.register(Prawn::Images::JPG)
  end
end

# encoding: ASCII-8BIT
# frozen_string_literal: true

module Prawn
  module Images # rubocop: disable Style/Documentation
    # A convenience class that wraps the logic for extracting the parts of a PNG
    # image that we need to embed them in a PDF.
    class PNG < Image
      # @group Extension API

      # Palette data.
      # @return [String]
      attr_reader :palette

      # Image data.
      # @return [String]
      attr_reader :img_data

      # Transparency data.
      # @return [Hash{Symbol => String}]
      attr_reader :transparency

      # Image width in pixels.
      # @return [Integer]
      attr_reader :width

      # Image height in pixels.
      # @return [Integer]
      attr_reader :height

      # Bits per sample or per palette index.
      # @return [Integer]
      attr_reader :bits

      # Color type.
      # @return [Integer]
      attr_reader :color_type

      # Compression method.
      # @return [Integer]
      attr_reader :compression_method

      # Filter method.
      # @return [Integer]
      attr_reader :filter_method

      # Interlace method.
      # @return [Integer]
      attr_reader :interlace_method

      # Extracted alpha-channel.
      # @return [String, nil]
      attr_reader :alpha_channel

      # Scaled width of the image in PDF points.
      # @return [Number]
      attr_accessor :scaled_width

      # Scaled height of the image in PDF points.
      # @return [Number]
      attr_accessor :scaled_height

      # Can this image handler process this image?
      #
      # @param image_blob [String]
      # @return [Boolean]
      def self.can_render?(image_blob)
        image_blob[0, 8].unpack('C*') == [137, 80, 78, 71, 13, 10, 26, 10]
      end

      # Process a new PNG image
      #
      # @param data [String] A binary string of PNG data.
      def initialize(data)
        super()
        len = data.length
        data = StringIO.new(data.dup)

        data.read(8) # Skip the default header

        @palette = +''
        @img_data = +''
        @transparency = {}

        loop do

          chunk_size = data.read(4).unpack1('N')
          section = data.read(4)
          case section
          when 'IHDR'
            # we can grab other interesting values from here (like width,
            # height, etc)
            values = data.read(chunk_size).unpack('NNCCCCC')

            @width = values[0]
            @height = values[1]
            @bits = values[2]
            @color_type = values[3]
            @compression_method = values[4]
            @filter_method = values[5]
            @interlace_method = values[6]
          when 'PLTE'
            @palette << data.read(chunk_size)
          when 'IDAT'
            @img_data << data.read(chunk_size)
          when 'tRNS'
            # This chunk can only occur once and it must occur after the
            # PLTE chunk and before the IDAT chunk
            @transparency = {}
            case @color_type
            when 3
              @transparency[:palette] = data.read(chunk_size).unpack('C*')
            when 0
              # Greyscale. Corresponding to entries in the PLTE chunk.
              # Grey is two bytes, range 0 .. (2 ^ bit-depth) - 1
              grayval = data.read(chunk_size).unpack1('n')
              @transparency[:grayscale] = grayval
            when 2
              # True colour with proper alpha channel.
              @transparency[:rgb] = data.read(chunk_size).unpack('nnn')
            end
          when 'IEND'
            # we've got everything we need, exit the loop
            break
          else
            # unknown (or un-important) section, skip over it
            data.seek(data.pos + chunk_size)
          end

          data.read(4) # Skip the CRC
        end

        @img_data = ZLib.uncompress(data.size * 2000, @img_data)
      end

      # Number of color components to each pixel.
      #
      # @return [Integer]
      def colors
        case color_type
        when 0, 3, 4
          1
        when 2, 6
          3
        end
      end

      # Split the alpha channel data from the raw image data in images where
      # it's required.
      #
      # @private
      # @return [void]
      def split_alpha_channel!
        if alpha_channel?
          if color_type == 3
            generate_alpha_channel
          else
            split_image_data
          end
        end
      end

      # Is there an alpha-channel in this image?
      #
      # @return [Boolean]
      def alpha_channel?
        return true if color_type == 4 || color_type == 6
        return @transparency.any? if color_type == 3

        false
      end

      # Build a PDF object representing this image in `document`, and return
      # a Reference to it.
      #
      # @param document [Prawn::Document]
      # @return [PDF::Core::Reference]
      def build_pdf_object(document)
        if compression_method != 0
          raise Errors::UnsupportedImageType,
            'PNG uses an unsupported compression method'
        end

        if filter_method != 0
          raise Errors::UnsupportedImageType,
            'PNG uses an unsupported filter method'
        end

        if interlace_method != 0
          raise Errors::UnsupportedImageType,
            'PNG uses unsupported interlace method'
        end

        # some PNG types store the colour and alpha channel data together,
        # which the PDF spec doesn't like, so split it out.
        split_alpha_channel!

        case colors
        when 1
          color = :DeviceGray
        when 3
          color = :DeviceRGB
        else
          raise Errors::UnsupportedImageType,
            "PNG uses an unsupported number of colors (#{png.colors})"
        end

        # build the image dict
        obj = document.ref!(
          Type: :XObject,
          Subtype: :Image,
          Height: height,
          Width: width,
          BitsPerComponent: bits,
        )

        # append the actual image data to the object as a stream
        obj << img_data

        obj.stream.filters << {
          FlateDecode: {
            Predictor: 15,
            Colors: colors,
            BitsPerComponent: bits,
            Columns: width,
          },
        }

        # sort out the colours of the image
        if palette.empty?
          obj.data[:ColorSpace] = color
        else
          # embed the colour palette in the PDF as a object stream
          palette_obj = document.ref!
          palette_obj << palette

          # build the color space array for the image
          obj.data[:ColorSpace] = [
            :Indexed,
            :DeviceRGB,
            (palette.size / 3) - 1,
            palette_obj,
          ]
        end

        # *************************************
        # add transparency data if necessary
        # *************************************

        # For PNG color types 0, 2 and 3, the transparency data is stored in
        # a dedicated PNG chunk, and is exposed via the transparency attribute
        # of the PNG class.
        if transparency[:grayscale]
          # Use Color Key Masking (spec section 4.8.5)
          # - An array with N elements, where N is two times the number of color
          #   components.
          val = transparency[:grayscale]
          obj.data[:Mask] = [val, val]
        elsif transparency[:rgb]
          # Use Color Key Masking (spec section 4.8.5)
          # - An array with N elements, where N is two times the number of color
          #   components.
          rgb = transparency[:rgb]
          obj.data[:Mask] = rgb.map { |x| [x, x] }.flatten
        end

        # For PNG color types 4 and 6, the transparency data is stored as
        # a alpha channel mixed in with the main image data. The PNG class
        # separates it out for us and makes it available via the alpha_channel
        # attribute
        if alpha_channel?
          smask_obj = document.ref!(
            Type: :XObject,
            Subtype: :Image,
            Height: height,
            Width: width,
            BitsPerComponent: bits,
            ColorSpace: :DeviceGray,
            Decode: [0, 1],
          )
          smask_obj.stream << alpha_channel

          smask_obj.stream.filters << {
            FlateDecode: {
              Predictor: 15,
              Colors: 1,
              BitsPerComponent: bits,
              Columns: width,
            },
          }
          obj.data[:SMask] = smask_obj
        end

        puts "yooooo"
        obj
      end

      # Returns the minimum PDF version required to support this image.
      #
      # @return [Float]
      def min_pdf_version
        if bits > 8
          # 16-bit color only supported in 1.5+ (ISO 32000-1:2008 8.9.5.1)
          1.5
        elsif alpha_channel?
          # Need transparency for SMask
          1.4
        else
          1.0
        end
      end

      private

      def split_image_data
        alpha_bytes = bits / 8
        color_bytes = colors * bits / 8

        scanline_length = ((color_bytes + alpha_bytes) * width) + 1
        scanlines = @img_data.bytesize / scanline_length
        pixels = width * height

        data = StringIO.new(@img_data)
        # data.binmode

        color_data = [0x00].pack('C') * ((pixels * color_bytes) + scanlines)
        color = StringIO.new(color_data)
        # color.binmode

        @alpha_channel = [0x00].pack('C') * ((pixels * alpha_bytes) + scanlines)
        alpha = StringIO.new(@alpha_channel)
        # alpha.binmode

        scanlines.times do |line|
          data.seek(line * scanline_length)

          filter = data.getc

          color.print(filter)
          alpha.print(filter)


          puts "HEY"
          width.times do
            color.write(data.read(color_bytes))
            alpha.write(data.read(alpha_bytes))
          end
        end

        puts "HO"
        @img_data = color_data
      end

      def generate_alpha_channel
        alpha_palette = Hash.new(0xff)
        0.upto(palette.bytesize / 3) do |n|
          alpha_palette[n] = @transparency[:palette][n] || 0xff
        end

        scanline_length = width + 1
        scanlines = @img_data.bytesize / scanline_length
        pixels = width * height

        data = StringIO.new(@img_data)
        # data.binmode

        @alpha_channel = [0x00].pack('C') * (pixels + scanlines)
        alpha = StringIO.new(@alpha_channel)
        # alpha.binmode

        scanlines.times do |line|
          data.seek(line * scanline_length)

          filter = data.getc

          alpha.print(filter)

          width.times do
            color = data.read(1).unpack1('C')
            alpha.print(alpha_palette[color])
          end
        end
      end
    end

    Prawn.image_handler.register(Prawn::Images::PNG)
  end
end

# frozen_string_literal: true

module Prawn
  # This module is used to create content that will be included multiple times
  # in a document. Using a stamp has three advantages over creating content anew
  # each time it is placed on the page:
  # * Faster document creation.
  # * Smaller final document.
  # * Faster display on subsequent displays of the repeated element because the
  #   viewer application can cache the rendered results.
  #
  # @example
  #   pdf.create_stamp("my_stamp") {
  #     pdf.fill_circle([10, 15], 5)
  #     pdf.draw_text("hello world", at: [20, 10])
  #   }
  #   pdf.stamp("my_stamp")
  module Stamp
    # @group Stable API

    # Renders the stamp.
    #
    # @example
    #   pdf.create_stamp("my_stamp") {
    #     pdf.fill_circle([10, 15], 5)
    #     pdf.text("hello world", at: [20, 10])
    #   }
    #   pdf.stamp("my_stamp")
    #
    # @param name [String]
    # @return [void]
    # @raise [Prawn::Errors::InvalidName] if name is empty.
    # @raise [Prawn::Errors::UndefinedObjectName] if no stamp has been created
    #   with this name.
    def stamp(name)
      dictionary_name, dictionary = stamp_dictionary(name)
      renderer.add_content("/#{dictionary_name} Do")
      update_annotation_references(dictionary.data[:Annots])
      state.page.xobjects.merge!(dictionary_name => dictionary)
    end

    # Renders the stamp at a position offset from the initial coords at which
    # the elements of the stamp was created.
    #
    # @example
    #   pdf.create_stamp("circle") do
    #     pdf.fill_circle([0, 0], 25)
    #   end
    #   # draws a circle at 100, 100
    #   pdf.stamp_at("circle", [100, 100])
    #
    # @param name [String]
    # @param point [Array(Number, Number)]
    # @return [void]
    # @see [stamp] for exceptions that might be raised.
    def stamp_at(name, point)
      translate(point[0], point[1]) { stamp(name) }
    end

    # Creates a re-usable stamp.
    #
    # @example
    #   pdf.create_stamp("my_stamp") {
    #     pdf.fill_circle([10, 15], 5)
    #     pdf.draw_text("hello world", at: [20, 10])
    #   }
    #
    # @param name [String] Stamp name.
    # @yield Stamp content.
    # @return [void]
    # @raise [Prawn::Errors::NameTaken]
    #   if a stamp already exists in this document with this name.
    # @raise [Prawn::Errors::InvalidName] if name is empty.
    def create_stamp(name, &block)
      dictionary = create_stamp_dictionary(name)

      state.page.stamp_stream(dictionary, &block)
    end

    private

    def stamp_dictionary_registry
      @stamp_dictionary_registry ||= {}
    end

    def next_stamp_dictionary_id
      stamp_dictionary_registry.length + 1
    end

    def stamp_dictionary(name)
      raise Prawn::Errors::InvalidName if name.empty?
      if stamp_dictionary_registry[name].nil?
        raise Prawn::Errors::UndefinedObjectName
      end

      dict = stamp_dictionary_registry[name]

      dictionary_name = dict[:stamp_dictionary_name]
      dictionary = dict[:stamp_dictionary]
      [dictionary_name, dictionary]
    end

    def create_stamp_dictionary(name)
      raise Prawn::Errors::InvalidName if name.empty?
      raise Prawn::Errors::NameTaken unless stamp_dictionary_registry[name].nil?

      # BBox origin is the lower left margin of the page, so we need
      # it to be the full dimension of the page, or else things that
      # should appear near the top or right margin are invisible
      dictionary = ref!(
        Type: :XObject,
        Subtype: :Form,
        BBox: [
          0, 0,
          state.page.dimensions[2], state.page.dimensions[3],
        ],
      )

      dictionary_name = "Stamp#{next_stamp_dictionary_id}"

      stamp_dictionary_registry[name] = {
        stamp_dictionary_name: dictionary_name,
        stamp_dictionary: dictionary,
      }
      dictionary
    end

    # Referencing annotations from a stamp XObject doesn't result
    # in a working link. Instead, the references must be appended
    # to the /Annot dictionary of the object that contains the
    # call to the stamp object.
    def update_annotation_references(annots)
      if annots&.any?
        state.page.dictionary.data[:Annots] ||= []
        state.page.dictionary.data[:Annots] |= annots
      end
    end

    def freeze_stamp_graphics
      update_colors
      write_line_width
      write_stroke_cap_style
      write_stroke_join_style
      write_stroke_dash
    end
  end
end

# frozen_string_literal: true

module Prawn
  # This module is used to create arbitrary transparency in document. Using
  # a soft mask allows creating more visually rich documents.
  module SoftMask
    # @group Stable API

    # Apply soft mask.
    #
    # You must group soft mask and graphics it's applied to under
    # `save_graphics_state` because soft mask is a part of graphic state in PDF.
    #
    # Note that soft mask is applied only to the following content in the
    # graphic state. Anything that comes before `soft_mask` is drawn without
    # mask.
    #
    # Conceptually, soft mask is an alpha channel. Luminosity of the drawing in
    # the soft mask defines the transparency of the drawing the mask is applied
    # to. 0.0 mask luminosity ("black") results in a fully opaque target image and
    # 1.0 mask luminosity ("white") results in a fully transparent target image.
    # Grey values result in some semi-transparent target image.
    #
    # Note: you can use color in mask drawings but it makes harder to reason
    # about the resulting value of alpha channel as it requires an additional
    # luminosity calculation. However, this also allows achieving some advanced
    # artistic effects (e.g. full-color photos in masks to get an effect similar
    # to double exposure).
    #
    # @example
    #   pdf.save_graphics_state do
    #     pdf.soft_mask do
    #       pdf.fill_color "444444"
    #       pdf.fill_polygon [0, 40], [60, 10], [120, 40], [60, 68]
    #     end
    #     pdf.fill_color '000000'
    #     pdf.fill_rectangle [0, 50], 120, 68
    #   end
    #
    # @yield Mask content.
    # @return [void]
    def soft_mask(&block)
      renderer.min_version(1.4)

      group_attrs = ref!(
        Type: :Group,
        S: :Transparency,
        CS: :DeviceRGB,
        I: false,
        K: false,
      )

      group = ref!(
        Type: :XObject,
        Subtype: :Form,
        BBox: state.page.dimensions,
        Group: group_attrs,
      )

      state.page.stamp_stream(group, &block)

      mask = ref!(
        Type: :Mask,
        S: :Luminosity,
        G: group,
      )

      g_state = ref!(
        Type: :ExtGState,
        SMask: mask,

        AIS: false,
        BM: :Normal,
        OP: false,
        op: false,
        OPM: 1,
        SA: true,
      )

      registry_key = {
        bbox: state.page.dimensions,
        mask: [group.stream.filters.normalized, group.stream.filtered_stream],
        page: state.page_count,
      }.hash

      if soft_mask_registry[registry_key]
        renderer.add_content("/#{soft_mask_registry[registry_key]} gs")
      else
        masks = page.resources[:ExtGState] ||= {}
        id = masks.empty? ? 'GS1' : masks.keys.max.succ
        masks[id] = g_state

        soft_mask_registry[registry_key] = id

        renderer.add_content("/#{id} gs")
      end
    end

    private

    def soft_mask_registry
      @soft_mask_registry ||= {}
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

# Implementation of the "ARCFOUR" algorithm ("alleged RC4 (tm)"). Implemented
# as described at:
# http://www.mozilla.org/projects/security/pki/nss/draft-kaukonen-cipher-arcfour-03.txt
#
# "RC4" is a trademark of RSA Data Security, Inc.
#
# @private
class Arcfour
  def initialize(key)
    # Convert string key to Array of integers
    key = key.unpack('c*') if key.is_a?(String)

    # 1. Allocate an 256 element array of 8 bit bytes to be used as an S-box
    # 2. Initialize the S-box.  Fill each entry first with it's index
    @sbox = (0..255).to_a

    # 3. Fill another array of the same size (256) with the key, repeating
    #    bytes as necessary.
    s2 = []
    while s2.length < 256
      s2 += key
    end
    s2 = s2[0, 256]

    # 4. Set j to zero and initialize the S-box
    j = 0
    (0..255).each do |i|
      j = (j + @sbox[i] + s2[i]) % 256
      @sbox[i], @sbox[j] = @sbox[j], @sbox[i]
    end

    @i = @j = 0
  end

  # Encrypt string.
  #
  # @param string [String]
  # @return [String]
  def encrypt(string)
    string.unpack('c*').map { |byte| byte ^ key_byte }.pack('c*')
  end

  private

  # Produces the next byte of key material in the stream (3.2 Stream Generation)
  def key_byte
    @i = (@i + 1) % 256
    @j = (@j + @sbox[@i]) % 256
    @sbox[@i], @sbox[@j] = @sbox[@j], @sbox[@i]
    @sbox[(@sbox[@i] + @sbox[@j]) % 256]
  end
end


module Prawn
  class Document
    # Implements PDF encryption (password protection and permissions) as
    # specified in the PDF Reference, version 1.3, section 3.5 "Encryption".
    module Security
      # @group Experimental API

      # Encrypts the document, to protect confidential data or control
      # modifications to the document. The encryption algorithm used is detailed
      # in the PDF Reference 1.3, section 3.5 "Encryption", and it is
      # implemented by all major PDF readers.
      #
      # #### Examples
      #
      # Deny printing to everyone, but allow anyone to open without a password:
      #
      # ```ruby
      # encrypt_document permissions: { print_document: false },
      #   owner_password: :random
      # ```
      #
      # Set a user and owner password on the document, with full permissions for
      # both the user and the owner:
      #
      # ```ruby
      # encrypt_document user_password: 'foo', owner_password: 'bar'
      # ```
      #
      # Set no passwords, grant all permissions (This is useful because the
      # default in some readers, if no permissions are specified, is "deny"):
      #
      # ```ruby
      # encrypt_document
      # ```
      #
      # #### Caveats
      #
      # * The encryption used is weak; the key is password-derived and is
      #   limited to 40 bits, due to US export controls in effect at the time
      #   the PDF standard was written.
      # * There is nothing technologically requiring PDF readers to respect the
      #   permissions embedded in a document. Many PDF readers do not.
      # * In short, you have **no security at all** against a moderately
      #   motivated person. Don't use this for anything super-serious. This is
      #   not a limitation of Prawn, but is rather a built-in limitation of the
      #   PDF format.
      #
      # @param options [Hash{Symbol => any}]
      # @option options :user_password [String]
      #   Password required to open the document. If this is omitted or empty,
      #   no password will be required. The document will still be encrypted,
      #   but anyone can read it.
      # @option options :owner_password [String, :random]
      #   Password required to make modifications to the document or change or
      #   override its permissions. If this is set to `:random`, a random
      #   password will be used; this can be useful if you never want users to
      #   be able to override the document permissions.
      # @option options :permissions [Hash{Symbol => Boolean}]
      #   A hash mapping permission symbols (see below) to `true` or `false`.
      #   `true` means "permitted", and `false` means "not permitted". All
      #   permissions default to `true`.
      #
      #   The following permissions can be specified:
      #
      #   - `:print_document` -- Print document.
      #   - `:modify_contents` -- Modify contents of document (other than text
      #     annotations and interactive form fields).
      #   - `:copy_contents` -- Copy text and graphics from document.
      #   - `:modify_annotations` -- Add or modify text annotations and
      #     interactive form fields.
      # @return [void]
      def encrypt_document(options = {})
        Prawn.verify_options(%i[user_password owner_password permissions], options)
        @user_password = options.delete(:user_password) || ''

        @owner_password = options.delete(:owner_password) || @user_password
        if @owner_password == :random
          # Generate a completely ridiculous password
          @owner_password = (1..32).map { rand(256) }.pack('c*')
        end

        self.permissions = options.delete(:permissions) || {}

        # Shove the necessary entries in the trailer and enable encryption.
        state.trailer[:Encrypt] = encryption_dictionary
        state.encrypt = true
        state.encryption_key = user_encryption_key
      end

      # Encrypts the given string under the given key, also requiring the object
      # ID and generation number of the reference.
      #
      # See Algorithm 3.1.
      #
      # @param str [String]
      # @param key [String]
      # @param id [Integer]
      # @param gen [Integer]
      # @return [String]
      def self.encrypt_string(str, key, id, gen)
        # Convert ID and Gen number into little-endian truncated byte strings
        id = [id].pack('V')[0, 3]
        gen = [gen].pack('V')[0, 2]
        extended_key = "#{key}#{id}#{gen}"

        # Compute the RC4 key from the extended key and perform the encryption
        rc4_key = Digest::MD5.digest(extended_key)[0, 10]
        Arcfour.new(rc4_key).encrypt(str)
      end

      private

      # Provides the values for the trailer encryption dictionary.
      def encryption_dictionary
        {
          Filter: :Standard, # default PDF security handler
          V: 1, # "Algorithm 3.1", PDF reference 1.3
          R: 2, # Revision 2 of the algorithm
          O: PDF::Core::ByteString.new(owner_password_hash),
          U: PDF::Core::ByteString.new(user_password_hash),
          P: permissions_value,
        }
      end

      # Flags in the permissions word, numbered as LSB = 1
      PERMISSIONS_BITS = {
        print_document: 3,
        modify_contents: 4,
        copy_contents: 5,
        modify_annotations: 6,
      }.freeze

      FULL_PERMISSIONS = 0b1111_1111_1111_1111_1111_1111_1111_1111

      def permissions=(perms = {})
        @permissions ||= FULL_PERMISSIONS
        perms.each do |key, value|
          unless PERMISSIONS_BITS[key]
            raise(
              ArgumentError,
              "Unknown permission :#{key}. Valid options: " +
                PERMISSIONS_BITS.keys.map(&:inspect).join(', '),
            )
          end

          # 0-based bit number, from LSB
          bit_position = PERMISSIONS_BITS[key] - 1

          if value # set bit
            @permissions |= (1 << bit_position)
          else # clear bit
            @permissions &= ~(1 << bit_position)
          end
        end
      end

      def permissions_value
        @permissions || FULL_PERMISSIONS
      end

      PASSWORD_PADDING =
        '28BF4E5E4E758A4164004E56FFFA01082E2E00B6D0683E802F0CA9FE6453697A'
          .scan(/../).map { |x| x.to_i(16) }.pack('c*')

      # Pads or truncates a password to 32 bytes as per Alg 3.2.
      def pad_password(password)
        password = password[0, 32]
        password + PASSWORD_PADDING[0, 32 - password.length]
      end

      def user_encryption_key
        @user_encryption_key ||=
          begin
            md5 = Digest::MD5.new
            md5 << pad_password(@user_password)
            md5 << owner_password_hash
            md5 << [permissions_value].pack('V')
            md5.digest[0, 5]
          end
      end

      # The O (owner) value in the encryption dictionary. Algorithm 3.3.
      def owner_password_hash
        @owner_password_hash ||=
          begin
            key = Digest::MD5.digest(pad_password(@owner_password))[0, 5]
            Arcfour.new(key).encrypt(pad_password(@user_password))
          end
      end

      # The U (user) value in the encryption dictionary. Algorithm 3.4.
      def user_password_hash
        Arcfour.new(user_encryption_key).encrypt(PASSWORD_PADDING)
      end
    end
  end
end

# @private
module PDF
  module Core # rubocop: disable Style/Documentation
    module_function

    # Like pdf_object, but returns an encrypted result if required.
    # For direct objects, requires the object identifier and generation number
    # from the indirect object referencing obj.
    #
    # @private
    def encrypted_pdf_object(obj, key, id, gen, in_content_stream = false)
      case obj
      when Array
        array_content = obj.map { |e|
          encrypted_pdf_object(e, key, id, gen, in_content_stream)
        }.join(' ')
        "[#{array_content}]"
      when LiteralString
        obj =
          ByteString.new(
            Prawn::Document::Security.encrypt_string(obj, key, id, gen),
          ).gsub(/[\\\r()]/, STRING_ESCAPE_MAP)
        "(#{obj})"
      when Time
        obj = "#{obj.strftime('D:%Y%m%d%H%M%S%z').chop.chop}'00'"
        obj =
          ByteString.new(
            Prawn::Document::Security.encrypt_string(obj, key, id, gen),
          ).gsub(/[\\\r()]/, STRING_ESCAPE_MAP)
        "(#{obj})"
      when String
        pdf_object(
          ByteString.new(
            Prawn::Document::Security.encrypt_string(obj, key, id, gen),
          ),
          in_content_stream,
        )
      when ::Hash
        hash_content = obj.map { |k, v|
          unless k.is_a?(String) || k.is_a?(Symbol)
            raise PDF::Core::Errors::FailedObjectConversion,
              'A PDF Dictionary must be keyed by names'
          end
          "#{pdf_object(k.to_sym, in_content_stream)} #{encrypted_pdf_object(v, key, id, gen, in_content_stream)}\n"
        }.join('')
        "<< #{hash_content}>>"
      when NameTree::Value
        "#{pdf_object(obj.name)} #{encrypted_pdf_object(obj.value, key, id, gen, in_content_stream)}"
      when PDF::Core::OutlineRoot, PDF::Core::OutlineItem
        encrypted_pdf_object(obj.to_hash, key, id, gen, in_content_stream)
      else # delegate back to pdf_object
        pdf_object(obj, in_content_stream)
      end
    end

    # @private
    class Stream
      # Encrypt stream.
      #
      # @param key [String]
      # @param id [Integer]
      # @param gen [Integer]
      # @return [String]
      def encrypted_object(key, id, gen)
        if filtered_stream
          "stream\n#{
            Prawn::Document::Security.encrypt_string(
              filtered_stream, key, id, gen,
            )
          }\nendstream\n"
        else
          ''
        end
      end
    end

    # @private
    class Reference
      # Returns the object definition for the object this references, keyed from
      # `key`.
      #
      # @param key [String]
      # @return [String]
      def encrypted_object(key)
        @on_encode&.call(self)

        output = +"#{@identifier} #{gen} obj\n"
        if @stream.empty?
          output <<
            PDF::Core.encrypted_pdf_object(data, key, @identifier, gen) << "\n"
        else
          output << PDF::Core.encrypted_pdf_object(
            data.merge(@stream.data), key, @identifier, gen,
          ) << "\n" <<
            @stream.encrypted_object(key, @identifier, gen)
        end

        output << "endobj\n"
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  # Stores the transformations that have been applied to the document.
  # @private
  module TransformationStack
    # rubocop: disable Metrics/ParameterLists, Naming/MethodParameterName

    # Add transformation to the stack.
    #
    # @param a [Number]
    # @param b [Number]
    # @param c [Number]
    # @param d [Number]
    # @param e [Number]
    # @param f [Number]
    # @return [void]
    def add_to_transformation_stack(a, b, c, d, e, f)
      @transformation_stack ||= [[]]
      @transformation_stack.last.push([a, b, c, d, e, f].map { |i| Float(i) })
    end

    # Save transformation stack.
    #
    # @return [void]
    def save_transformation_stack
      @transformation_stack ||= [[]]
      @transformation_stack.push(@transformation_stack.last.dup)
    end

    # Restore previous transformation.
    #
    # Effectively pops the last transformation off of the transformation stack.
    #
    # @return [void]
    def restore_transformation_stack
      @transformation_stack&.pop
    end

    # Get current transformation matrix. It's a result of multiplication of the
    # whole transformation stack with additional translation.
    #
    # @param x [Number]
    # @param y [Number]
    # @return [Array(Number, Number, Number, Number, Number, Number)]
    def current_transformation_matrix_with_translation(x = 0, y = 0)
      transformations = (@transformation_stack || [[]]).last

      matrix = Matrix.identity(3)

      transformations.each do |a, b, c, d, e, f|
        matrix *= Matrix[[a, c, e], [b, d, f], [0, 0, 1]]
      end

      matrix *= Matrix[[1, 0, x], [0, 1, y], [0, 0, 1]]

      matrix.to_a[0..1].transpose.flatten
    end
    # rubocop: enable Metrics/ParameterLists, Naming/MethodParameterName
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module Prawn
  class Document # rubocop: disable Style/Documentation
    # @group Stable API

    # A bounding box serves two important purposes:
    # * Provide bounds for flowing text, starting at a given point
    # * Translate the origin (0, 0) for graphics primitives
    #
    # #### Positioning
    #
    # Bounding boxes are positioned relative to their top left corner and
    # the width measurement is towards the right and height measurement is
    # downwards.
    #
    # Usage:
    #
    # * Bounding box 100pt×100pt in the absolute bottom left of the
    #   containing box:
    #
    #   ```ruby
    #   pdf.bounding_box([0, 100], width: 100, height: 100)
    #     stroke_bounds
    #   end
    #   ```
    #
    # * Bounding box 200pt×400pt high in the center of the page:
    #
    #   ```ruby
    #   x_pos = ((bounds.width / 2) - 150)
    #   y_pos = ((bounds.height / 2) + 200)
    #   pdf.bounding_box([x_pos, y_pos], width: 300, height: 400) do
    #     stroke_bounds
    #   end
    #   ```
    #
    # #### Flowing Text
    #
    # When flowing text, the usage of a bounding box is simple. Text will
    # begin at the point specified, flowing the width of the bounding box.
    # After the block exits, the cursor position will be moved to
    # the bottom of the bounding box (y - height). If flowing text exceeds
    # the height of the bounding box, the text will be continued on the next
    # page, starting again at the top-left corner of the bounding box.
    #
    # Usage:
    #
    # ```ruby
    # pdf.bounding_box([100, 500], width: 100, height: 300) do
    #   pdf.text "This text will flow in a very narrow box starting" +
    #    "from [100, 500]. The pointer will then be moved to [100, 200]" +
    #    "and return to the margin_box"
    # end
    # ```
    #
    # Note, this is a low level tool and is designed primarily for building
    # other abstractions. If you just need to flow text on the page, you
    # will want to look at {span} and {text_box} instead.
    #
    # #### Translating Coordinates
    #
    # When translating coordinates, the idea is to allow the user to draw
    # relative to the origin, and then translate their drawing to a specified
    # area of the document, rather than adjust all their drawing coordinates
    # to match this new region.
    #
    # Take for example two triangles which share one point, drawn from the
    # origin:
    #
    # ```ruby
    # pdf.polygon [0, 250], [0, 0], [150, 100]
    # pdf.polygon [100, 0], [150, 100], [200, 0]
    # ```
    #
    # It would be easy enough to translate these triangles to another point,
    # e.g `[200, 200]`
    #
    # ```ruby
    # pdf.polygon [200, 450], [200, 200], [350, 300]
    # pdf.polygon [300, 200], [350, 300], [400, 200]
    # ```
    #
    # However, each time you want to move the drawing, you'd need to alter
    # every point in the drawing calls, which as you might imagine, can become
    # tedious.
    #
    # If instead, we think of the drawing as being bounded by a box, we can
    # see that the image is 200 points wide by 250 points tall.
    #
    # To translate it to a new origin, we simply select a point at
    # (x, y + height).
    #
    # Using the [200, 200] example:
    #
    # ```ruby
    # pdf.bounding_box([200, 450], width: 200, height: 250) do
    #   pdf.stroke do
    #     pdf.polygon [0, 250], [0, 0], [150, 100]
    #     pdf.polygon [100, 0], [150, 100], [200, 0]
    #   end
    # end
    # ```
    #
    # Notice that the drawing is still relative to the origin. If we want to
    # move this drawing around the document, we simply need to recalculate the
    # top-left corner of the rectangular bounding-box, and all of our graphics
    # calls remain unmodified.
    #
    # #### Nesting Bounding Boxes
    #
    # At the top level, bounding boxes are specified relative to the document's
    # margin_box (which is itself a bounding box). You can also nest bounding
    # boxes, allowing you to build components which are relative to each other
    #
    # Usage:
    #
    # ```ruby
    # pdf.bounding_box([200, 450], width: 200, height: 250) do
    #   pdf.stroke_bounds   # Show the containing bounding box
    #   pdf.bounding_box([50, 200], width: 50, height: 50) do
    #     # a 50x50 bounding box that starts 50 pixels left and 50 pixels down
    #     # the parent bounding box.
    #     pdf.stroke_bounds
    #   end
    # end
    # ```
    #
    # #### Stretchiness
    #
    # If you do not specify a height to a bounding box, it will become stretchy
    # and its height will be calculated automatically as you stretch the box
    # downwards.
    #
    #  pdf.bounding_box([100, 400], width: 400) do
    #    pdf.text("The height of this box is #{pdf.bounds.height}")
    #    pdf.text('this is some text')
    #    pdf.text('this is some more text')
    #    pdf.text('and finally a bit more')
    #    pdf.text("Now the height of this box is #{pdf.bounds.height}")
    #  end
    #
    # #### Absolute Positioning
    #
    # If you wish to position the bounding boxes at absolute coordinates rather
    # than relative to the margins or other bounding boxes, you can use canvas()
    #
    # ```ruby
    # pdf.bounding_box([50, 500], width: 200, height: 300) do
    #   pdf.stroke_bounds
    #   pdf.canvas do
    #     Positioned outside the containing box at the 'real' (300, 450)
    #     pdf.bounding_box([300, 450], width: 200, height: 200) do
    #       pdf.stroke_bounds
    #     end
    #   end
    # end
    # ```
    #
    # Of course, if you use canvas, you will be responsible for ensuring that
    # you remain within the printable area of your document.
    #
    # @overload bounding_box(point, options = {}, &block)
    #   @param point [Array(Number, Number)]
    #     top left corner of the new bounding box
    #   @param options [Hash{Symbol => any}]
    #   @option options :width [Number]
    #     width of the new bounding box, must be specified.
    #   @option options :height [Number]
    #     height of the new bounding box, stretchy box if omitted.
    #   @yieldparam parent_box [BoundingBox] parent bounding box
    #   @yieldreturn [void]
    #   @return [void]
    def bounding_box(point, *args, &block)
      init_bounding_box(block) do |parent_box|
        point = map_to_absolute(point)
        @bounding_box = BoundingBox.new(self, parent_box, point, *args)
      end
    end

    # A shortcut to produce a bounding box which is mapped to the document's
    # absolute coordinates, regardless of how things are nested or margin sizes.
    #
    # @example
    #   pdf.canvas do
    #     pdf.line pdf.bounds.bottom_left, pdf.bounds.top_right
    #   end
    #
    # @yieldreturn [void]
    # @return [void]
    def canvas(&block)
      init_bounding_box(block, hold_position: true) do |_|
        # Canvas bbox acts like margin_box in that its parent bounds are unset.
        @bounding_box = BoundingBox.new(
          self,
          nil,
          [0, page.dimensions[3]],
          width: page.dimensions[2],
          height: page.dimensions[3],
        )
      end
    end

    private

    def init_bounding_box(user_block, options = {})
      unless user_block
        raise ArgumentError,
          'bounding boxes require a block to be drawn within the box'
      end

      parent_box = @bounding_box

      original_ypos = y

      yield(parent_box)

      self.y = @bounding_box.absolute_top
      user_block.call

      # If the user actions did not modify the y position
      # restore the original y position before the bounding
      # box was created.

      if y == @bounding_box.absolute_top
        self.y = original_ypos
      end

      unless options[:hold_position] || @bounding_box.stretchy?
        self.y = @bounding_box.absolute_bottom
      end

      created_box = @bounding_box
      @bounding_box = parent_box

      created_box
    end

    # Low level layout helper that simplifies coordinate math.
    #
    # See {Prawn::Document#bounding_box} for a description of what this class
    # is used for.
    class BoundingBox
      # Indicates absence of a reference bounding box of a fixed height.
      class NoReferenceBounds < StandardError
        def initialize(message = "Can't find reference bounds: my parent is unset")
          super
        end
      end

      # @private
      # @param document [Prawn::Document] ownding document
      # @param parent [BoundingBox?] parent bounding box
      # @param point [Array(Number, Number)] coordinates of the top left corner
      # @param options [Hash{Symbol => any}]
      # @option options :width [Number] width
      # @option options :height [Number] optional height
      def initialize(document, parent, point, options = {})
        unless options[:width]
          raise ArgumentError, 'BoundingBox needs the :width option to be set'
        end

        @document = document
        @parent = parent
        @x, @y = point
        @width = options[:width]
        @height = options[:height]
        @total_left_padding = 0
        @total_right_padding = 0
        @stretched_height = nil
      end

      # Owning document.
      #
      # @private
      # @return [Prawn::Document]
      attr_reader :document

      # Parent bounding box.
      #
      # @private
      # @return [BoundingBox?]
      attr_reader :parent

      # The current indentation of the left side of the bounding box.
      #
      # @private
      # @return [Number]
      attr_reader :total_left_padding

      # The current indentation of the right side of the bounding box.
      #
      # @private
      # @return [Number]
      attr_reader :total_right_padding

      # The translated origin (x, y - height) which describes the location of
      # the bottom left corner of the bounding box.
      #
      # @private
      # @return [Array(Number, Number)]
      def anchor
        [@x, @y - height]
      end

      # Relative left x-coordinate of the bounding box. Always 0.
      #
      # @example Position some text 3 pts from the left of the containing box
      #   draw_text('hello', at: [(bounds.left + 3), 0])
      #
      # @return [Number]
      def left
        0
      end

      # Temporarily adjust the x coordinate to allow for left padding
      #
      # @example
      #   indent 20 do
      #     text "20 points in"
      #     indent 30 do
      #       text "50 points in"
      #     end
      #   end
      #
      #   indent 20, 20 do
      #     text "indented on both sides"
      #   end
      #
      # @private
      # @param left_padding [Number]
      # @param right_padding [Number]
      # @return [void]
      def indent(left_padding, right_padding = 0)
        add_left_padding(left_padding)
        add_right_padding(right_padding)
        yield
      ensure
        @document.bounds.subtract_left_padding(left_padding)
        @document.bounds.subtract_right_padding(right_padding)
      end

      # Increase the left padding of the bounding box.
      #
      # @private
      # @param left_padding [Number]
      # @return [void]
      def add_left_padding(left_padding)
        @total_left_padding += left_padding
        @x += left_padding
        @width -= left_padding
      end

      # Decrease the left padding of the bounding box.
      #
      # @private
      # @param left_padding [Number]
      # @return [void]
      def subtract_left_padding(left_padding)
        @total_left_padding -= left_padding
        @x -= left_padding
        @width += left_padding
      end

      # Increase the right padding of the bounding box.
      #
      # @private
      # @param right_padding [Number]
      # @return [void]
      def add_right_padding(right_padding)
        @total_right_padding += right_padding
        @width -= right_padding
      end

      # Decrease the right padding of the bounding box.
      #
      # @private
      # @param right_padding [Number]
      # @return [void]
      def subtract_right_padding(right_padding)
        @total_right_padding -= right_padding
        @width += right_padding
      end

      # Relative right x-coordinate of the bounding box. Equal to the box width.
      #
      # @example Position some text 3 pts from the right of the containing box
      #   draw_text('hello', at: [(bounds.right - 3), 0])
      #
      # @return [Number]
      def right
        @width
      end

      # Relative top y-coordinate of the bounding box. Equal to the box height.
      #
      # @example Position some text 3 pts from the top of the containing box
      #   draw_text('hello', at: [0, (bounds.top - 3)])
      #
      # @return [Number]
      def top
        height
      end

      # Relative bottom y-coordinate of the bounding box. Always 0.
      #
      # @example Position some text 3 pts from the bottom of the containing box
      #   draw_text('hello', at: [0, (bounds.bottom + 3)])
      #
      # @return [Number]
      def bottom
        0
      end

      # Relative top-left point of the bounding_box.
      #
      # @example Draw a line from the top left of the box diagonally to the bottom right
      #   stroke do
      #     line(bounds.top_left, bounds.bottom_right)
      #   end
      #
      # @return [Array(Number, Number)]
      def top_left
        [left, top]
      end

      # Relative top-right point of the bounding box.
      #
      # @example Draw a line from the top_right of the box diagonally to the bottom left
      #   stroke do
      #     line(bounds.top_right, bounds.bottom_left)
      #   end
      #
      # @return [Array(Number, Number)]
      def top_right
        [right, top]
      end

      # Relative bottom-right point of the bounding box.
      #
      # @example Draw a line along the right hand side of the page
      #   stroke do
      #     line(bounds.bottom_right, bounds.top_right)
      #   end
      #
      # @return [Array(Number, Number)]
      def bottom_right
        [right, bottom]
      end

      # Relative bottom-left point of the bounding box.
      #
      # @example Draw a line along the left hand side of the page
      #   stroke do
      #     line(bounds.bottom_left, bounds.top_left)
      #   end
      #
      # @return [Array(Number, Number)]
      def bottom_left
        [left, bottom]
      end

      # Absolute left x-coordinate of the bounding box.
      #
      # @return [Number]
      def absolute_left
        @x
      end

      # Absolute right x-coordinate of the bounding box.
      #
      # @return [Number]
      def absolute_right
        @x + width
      end

      # Absolute top y-coordinate of the bounding box.
      #
      # @return [Number]
      def absolute_top
        @y
      end

      # Absolute bottom y-coordinate of the bottom box.
      #
      # @return [Number]
      def absolute_bottom
        @y - height
      end

      # Absolute top-left point of the bounding box.
      #
      # @return [Array(Number, Number)]
      def absolute_top_left
        [absolute_left, absolute_top]
      end

      # Absolute top-right point of the bounding box.
      #
      # @return [Array(Number, Number)]
      def absolute_top_right
        [absolute_right, absolute_top]
      end

      # Absolute bottom-left point of the bounding box.
      #
      # @return [Array(Number, Number)]
      def absolute_bottom_left
        [absolute_left, absolute_bottom]
      end

      # Absolute bottom-left point of the bounding box.
      #
      # @return [Array(Number, Number)]
      def absolute_bottom_right
        [absolute_right, absolute_bottom]
      end

      # Width of the bounding box.
      #
      # @return [Number]
      attr_reader :width

      # Height of the bounding box. If the box is 'stretchy' (unspecified
      # height attribute), height is calculated as the distance from the top of
      # the box to the current drawing position.
      #
      # @return [Number]
      def height
        return @height if @height

        @stretched_height = [
          (absolute_top - @document.y),
          Float(@stretched_height || 0.0),
        ].max
      end

      # An alias for {absolute_left}.
      #
      # @private
      # @return [Number]
      def left_side
        absolute_left
      end

      # An alias for {absolute_right}.
      #
      # @private
      # @return [Number]
      def right_side
        absolute_right
      end

      # @group Extension API

      # Moves to the top of the next page of the document, starting a new page
      # if necessary.
      #
      # @return [void]
      def move_past_bottom
        if @document.page_number == @document.page_count
          @document.start_new_page
        else
          @document.go_to_page(@document.page_number + 1)
        end
      end

      # Returns `false` when the box has a defined height, `true` when the
      # height is being calculated on the fly based on the current vertical
      # position.
      #
      # @return [Boolean]
      def stretchy?
        !@height
      end

      # Returns the innermost non-stretchy bounding box.
      #
      # @return [BoundingBox]
      # @raise [NoReferenceBounds]
      def reference_bounds
        if stretchy?
          raise NoReferenceBounds unless @parent

          @parent.reference_bounds
        else
          self
        end
      end

      alias update_height height

      # Returns a deep copy of these bounds (including all parent bounds but
      # not copying the reference to the Document).
      #
      # @private
      # @return [BoundingBox]
      def deep_copy
        copy = dup
        # Deep-copy the parent bounds
        copy.instance_variable_set(
          :@parent,
          if @parent.is_a?(BoundingBox)
            @parent.deep_copy
          end,
        )
        copy.instance_variable_set(:@document, nil)
        copy
      end

      # Restores a copy of the bounds taken by {BoundingBox#deep_copy} in the
      # context of the given `document`. Does *not* set the bounds of the
      # document to the resulting {BoundingBox}, only returns it.
      #
      # @private
      # @param bounds [BoundingBox]
      # @param document [Prawn::Document]
      # @return [BoundingBox]
      def self.restore_deep_copy(bounds, document)
        bounds.instance_variable_set(:@document, document)
        bounds
      end
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module Prawn
  class Document # rubocop: disable Style/Documentation
    # @group Stable API

    # A bounding box serves two important purposes:
    # * Provide bounds for flowing text, starting at a given point
    # * Translate the origin (0, 0) for graphics primitives
    #
    # #### Positioning
    #
    # Bounding boxes are positioned relative to their top left corner and
    # the width measurement is towards the right and height measurement is
    # downwards.
    #
    # Usage:
    #
    # * Bounding box 100pt×100pt in the absolute bottom left of the
    #   containing box:
    #
    #   ```ruby
    #   pdf.bounding_box([0, 100], width: 100, height: 100)
    #     stroke_bounds
    #   end
    #   ```
    #
    # * Bounding box 200pt×400pt high in the center of the page:
    #
    #   ```ruby
    #   x_pos = ((bounds.width / 2) - 150)
    #   y_pos = ((bounds.height / 2) + 200)
    #   pdf.bounding_box([x_pos, y_pos], width: 300, height: 400) do
    #     stroke_bounds
    #   end
    #   ```
    #
    # #### Flowing Text
    #
    # When flowing text, the usage of a bounding box is simple. Text will
    # begin at the point specified, flowing the width of the bounding box.
    # After the block exits, the cursor position will be moved to
    # the bottom of the bounding box (y - height). If flowing text exceeds
    # the height of the bounding box, the text will be continued on the next
    # page, starting again at the top-left corner of the bounding box.
    #
    # Usage:
    #
    # ```ruby
    # pdf.bounding_box([100, 500], width: 100, height: 300) do
    #   pdf.text "This text will flow in a very narrow box starting" +
    #    "from [100, 500]. The pointer will then be moved to [100, 200]" +
    #    "and return to the margin_box"
    # end
    # ```
    #
    # Note, this is a low level tool and is designed primarily for building
    # other abstractions. If you just need to flow text on the page, you
    # will want to look at {span} and {text_box} instead.
    #
    # #### Translating Coordinates
    #
    # When translating coordinates, the idea is to allow the user to draw
    # relative to the origin, and then translate their drawing to a specified
    # area of the document, rather than adjust all their drawing coordinates
    # to match this new region.
    #
    # Take for example two triangles which share one point, drawn from the
    # origin:
    #
    # ```ruby
    # pdf.polygon [0, 250], [0, 0], [150, 100]
    # pdf.polygon [100, 0], [150, 100], [200, 0]
    # ```
    #
    # It would be easy enough to translate these triangles to another point,
    # e.g `[200, 200]`
    #
    # ```ruby
    # pdf.polygon [200, 450], [200, 200], [350, 300]
    # pdf.polygon [300, 200], [350, 300], [400, 200]
    # ```
    #
    # However, each time you want to move the drawing, you'd need to alter
    # every point in the drawing calls, which as you might imagine, can become
    # tedious.
    #
    # If instead, we think of the drawing as being bounded by a box, we can
    # see that the image is 200 points wide by 250 points tall.
    #
    # To translate it to a new origin, we simply select a point at
    # (x, y + height).
    #
    # Using the [200, 200] example:
    #
    # ```ruby
    # pdf.bounding_box([200, 450], width: 200, height: 250) do
    #   pdf.stroke do
    #     pdf.polygon [0, 250], [0, 0], [150, 100]
    #     pdf.polygon [100, 0], [150, 100], [200, 0]
    #   end
    # end
    # ```
    #
    # Notice that the drawing is still relative to the origin. If we want to
    # move this drawing around the document, we simply need to recalculate the
    # top-left corner of the rectangular bounding-box, and all of our graphics
    # calls remain unmodified.
    #
    # #### Nesting Bounding Boxes
    #
    # At the top level, bounding boxes are specified relative to the document's
    # margin_box (which is itself a bounding box). You can also nest bounding
    # boxes, allowing you to build components which are relative to each other
    #
    # Usage:
    #
    # ```ruby
    # pdf.bounding_box([200, 450], width: 200, height: 250) do
    #   pdf.stroke_bounds   # Show the containing bounding box
    #   pdf.bounding_box([50, 200], width: 50, height: 50) do
    #     # a 50x50 bounding box that starts 50 pixels left and 50 pixels down
    #     # the parent bounding box.
    #     pdf.stroke_bounds
    #   end
    # end
    # ```
    #
    # #### Stretchiness
    #
    # If you do not specify a height to a bounding box, it will become stretchy
    # and its height will be calculated automatically as you stretch the box
    # downwards.
    #
    #  pdf.bounding_box([100, 400], width: 400) do
    #    pdf.text("The height of this box is #{pdf.bounds.height}")
    #    pdf.text('this is some text')
    #    pdf.text('this is some more text')
    #    pdf.text('and finally a bit more')
    #    pdf.text("Now the height of this box is #{pdf.bounds.height}")
    #  end
    #
    # #### Absolute Positioning
    #
    # If you wish to position the bounding boxes at absolute coordinates rather
    # than relative to the margins or other bounding boxes, you can use canvas()
    #
    # ```ruby
    # pdf.bounding_box([50, 500], width: 200, height: 300) do
    #   pdf.stroke_bounds
    #   pdf.canvas do
    #     Positioned outside the containing box at the 'real' (300, 450)
    #     pdf.bounding_box([300, 450], width: 200, height: 200) do
    #       pdf.stroke_bounds
    #     end
    #   end
    # end
    # ```
    #
    # Of course, if you use canvas, you will be responsible for ensuring that
    # you remain within the printable area of your document.
    #
    # @overload bounding_box(point, options = {}, &block)
    #   @param point [Array(Number, Number)]
    #     top left corner of the new bounding box
    #   @param options [Hash{Symbol => any}]
    #   @option options :width [Number]
    #     width of the new bounding box, must be specified.
    #   @option options :height [Number]
    #     height of the new bounding box, stretchy box if omitted.
    #   @yieldparam parent_box [BoundingBox] parent bounding box
    #   @yieldreturn [void]
    #   @return [void]
    def bounding_box(point, *args, &block)
      init_bounding_box(block) do |parent_box|
        point = map_to_absolute(point)
        @bounding_box = BoundingBox.new(self, parent_box, point, *args)
      end
    end

    # A shortcut to produce a bounding box which is mapped to the document's
    # absolute coordinates, regardless of how things are nested or margin sizes.
    #
    # @example
    #   pdf.canvas do
    #     pdf.line pdf.bounds.bottom_left, pdf.bounds.top_right
    #   end
    #
    # @yieldreturn [void]
    # @return [void]
    def canvas(&block)
      init_bounding_box(block, hold_position: true) do |_|
        # Canvas bbox acts like margin_box in that its parent bounds are unset.
        @bounding_box = BoundingBox.new(
          self,
          nil,
          [0, page.dimensions[3]],
          width: page.dimensions[2],
          height: page.dimensions[3],
        )
      end
    end

    private

    def init_bounding_box(user_block, options = {})
      unless user_block
        raise ArgumentError,
          'bounding boxes require a block to be drawn within the box'
      end

      parent_box = @bounding_box

      original_ypos = y

      yield(parent_box)

      self.y = @bounding_box.absolute_top
      user_block.call

      # If the user actions did not modify the y position
      # restore the original y position before the bounding
      # box was created.

      if y == @bounding_box.absolute_top
        self.y = original_ypos
      end

      unless options[:hold_position] || @bounding_box.stretchy?
        self.y = @bounding_box.absolute_bottom
      end

      created_box = @bounding_box
      @bounding_box = parent_box

      created_box
    end

    # Low level layout helper that simplifies coordinate math.
    #
    # See {Prawn::Document#bounding_box} for a description of what this class
    # is used for.
    class BoundingBox
      # Indicates absence of a reference bounding box of a fixed height.
      class NoReferenceBounds < StandardError
        def initialize(message = "Can't find reference bounds: my parent is unset")
          super
        end
      end

      # @private
      # @param document [Prawn::Document] ownding document
      # @param parent [BoundingBox?] parent bounding box
      # @param point [Array(Number, Number)] coordinates of the top left corner
      # @param options [Hash{Symbol => any}]
      # @option options :width [Number] width
      # @option options :height [Number] optional height
      def initialize(document, parent, point, options = {})
        unless options[:width]
          raise ArgumentError, 'BoundingBox needs the :width option to be set'
        end

        @document = document
        @parent = parent
        @x, @y = point
        @width = options[:width]
        @height = options[:height]
        @total_left_padding = 0
        @total_right_padding = 0
        @stretched_height = nil
      end

      # Owning document.
      #
      # @private
      # @return [Prawn::Document]
      attr_reader :document

      # Parent bounding box.
      #
      # @private
      # @return [BoundingBox?]
      attr_reader :parent

      # The current indentation of the left side of the bounding box.
      #
      # @private
      # @return [Number]
      attr_reader :total_left_padding

      # The current indentation of the right side of the bounding box.
      #
      # @private
      # @return [Number]
      attr_reader :total_right_padding

      # The translated origin (x, y - height) which describes the location of
      # the bottom left corner of the bounding box.
      #
      # @private
      # @return [Array(Number, Number)]
      def anchor
        [@x, @y - height]
      end

      # Relative left x-coordinate of the bounding box. Always 0.
      #
      # @example Position some text 3 pts from the left of the containing box
      #   draw_text('hello', at: [(bounds.left + 3), 0])
      #
      # @return [Number]
      def left
        0
      end

      # Temporarily adjust the x coordinate to allow for left padding
      #
      # @example
      #   indent 20 do
      #     text "20 points in"
      #     indent 30 do
      #       text "50 points in"
      #     end
      #   end
      #
      #   indent 20, 20 do
      #     text "indented on both sides"
      #   end
      #
      # @private
      # @param left_padding [Number]
      # @param right_padding [Number]
      # @return [void]
      def indent(left_padding, right_padding = 0)
        add_left_padding(left_padding)
        add_right_padding(right_padding)
        yield
      ensure
        @document.bounds.subtract_left_padding(left_padding)
        @document.bounds.subtract_right_padding(right_padding)
      end

      # Increase the left padding of the bounding box.
      #
      # @private
      # @param left_padding [Number]
      # @return [void]
      def add_left_padding(left_padding)
        @total_left_padding += left_padding
        @x += left_padding
        @width -= left_padding
      end

      # Decrease the left padding of the bounding box.
      #
      # @private
      # @param left_padding [Number]
      # @return [void]
      def subtract_left_padding(left_padding)
        @total_left_padding -= left_padding
        @x -= left_padding
        @width += left_padding
      end

      # Increase the right padding of the bounding box.
      #
      # @private
      # @param right_padding [Number]
      # @return [void]
      def add_right_padding(right_padding)
        @total_right_padding += right_padding
        @width -= right_padding
      end

      # Decrease the right padding of the bounding box.
      #
      # @private
      # @param right_padding [Number]
      # @return [void]
      def subtract_right_padding(right_padding)
        @total_right_padding -= right_padding
        @width += right_padding
      end

      # Relative right x-coordinate of the bounding box. Equal to the box width.
      #
      # @example Position some text 3 pts from the right of the containing box
      #   draw_text('hello', at: [(bounds.right - 3), 0])
      #
      # @return [Number]
      def right
        @width
      end

      # Relative top y-coordinate of the bounding box. Equal to the box height.
      #
      # @example Position some text 3 pts from the top of the containing box
      #   draw_text('hello', at: [0, (bounds.top - 3)])
      #
      # @return [Number]
      def top
        height
      end

      # Relative bottom y-coordinate of the bounding box. Always 0.
      #
      # @example Position some text 3 pts from the bottom of the containing box
      #   draw_text('hello', at: [0, (bounds.bottom + 3)])
      #
      # @return [Number]
      def bottom
        0
      end

      # Relative top-left point of the bounding_box.
      #
      # @example Draw a line from the top left of the box diagonally to the bottom right
      #   stroke do
      #     line(bounds.top_left, bounds.bottom_right)
      #   end
      #
      # @return [Array(Number, Number)]
      def top_left
        [left, top]
      end

      # Relative top-right point of the bounding box.
      #
      # @example Draw a line from the top_right of the box diagonally to the bottom left
      #   stroke do
      #     line(bounds.top_right, bounds.bottom_left)
      #   end
      #
      # @return [Array(Number, Number)]
      def top_right
        [right, top]
      end

      # Relative bottom-right point of the bounding box.
      #
      # @example Draw a line along the right hand side of the page
      #   stroke do
      #     line(bounds.bottom_right, bounds.top_right)
      #   end
      #
      # @return [Array(Number, Number)]
      def bottom_right
        [right, bottom]
      end

      # Relative bottom-left point of the bounding box.
      #
      # @example Draw a line along the left hand side of the page
      #   stroke do
      #     line(bounds.bottom_left, bounds.top_left)
      #   end
      #
      # @return [Array(Number, Number)]
      def bottom_left
        [left, bottom]
      end

      # Absolute left x-coordinate of the bounding box.
      #
      # @return [Number]
      def absolute_left
        @x
      end

      # Absolute right x-coordinate of the bounding box.
      #
      # @return [Number]
      def absolute_right
        @x + width
      end

      # Absolute top y-coordinate of the bounding box.
      #
      # @return [Number]
      def absolute_top
        @y
      end

      # Absolute bottom y-coordinate of the bottom box.
      #
      # @return [Number]
      def absolute_bottom
        @y - height
      end

      # Absolute top-left point of the bounding box.
      #
      # @return [Array(Number, Number)]
      def absolute_top_left
        [absolute_left, absolute_top]
      end

      # Absolute top-right point of the bounding box.
      #
      # @return [Array(Number, Number)]
      def absolute_top_right
        [absolute_right, absolute_top]
      end

      # Absolute bottom-left point of the bounding box.
      #
      # @return [Array(Number, Number)]
      def absolute_bottom_left
        [absolute_left, absolute_bottom]
      end

      # Absolute bottom-left point of the bounding box.
      #
      # @return [Array(Number, Number)]
      def absolute_bottom_right
        [absolute_right, absolute_bottom]
      end

      # Width of the bounding box.
      #
      # @return [Number]
      attr_reader :width

      # Height of the bounding box. If the box is 'stretchy' (unspecified
      # height attribute), height is calculated as the distance from the top of
      # the box to the current drawing position.
      #
      # @return [Number]
      def height
        return @height if @height

        @stretched_height = [
          (absolute_top - @document.y),
          Float(@stretched_height || 0.0),
        ].max
      end

      # An alias for {absolute_left}.
      #
      # @private
      # @return [Number]
      def left_side
        absolute_left
      end

      # An alias for {absolute_right}.
      #
      # @private
      # @return [Number]
      def right_side
        absolute_right
      end

      # @group Extension API

      # Moves to the top of the next page of the document, starting a new page
      # if necessary.
      #
      # @return [void]
      def move_past_bottom
        if @document.page_number == @document.page_count
          @document.start_new_page
        else
          @document.go_to_page(@document.page_number + 1)
        end
      end

      # Returns `false` when the box has a defined height, `true` when the
      # height is being calculated on the fly based on the current vertical
      # position.
      #
      # @return [Boolean]
      def stretchy?
        !@height
      end

      # Returns the innermost non-stretchy bounding box.
      #
      # @return [BoundingBox]
      # @raise [NoReferenceBounds]
      def reference_bounds
        if stretchy?
          raise NoReferenceBounds unless @parent

          @parent.reference_bounds
        else
          self
        end
      end

      alias update_height height

      # Returns a deep copy of these bounds (including all parent bounds but
      # not copying the reference to the Document).
      #
      # @private
      # @return [BoundingBox]
      def deep_copy
        copy = dup
        # Deep-copy the parent bounds
        copy.instance_variable_set(
          :@parent,
          if @parent.is_a?(BoundingBox)
            @parent.deep_copy
          end,
        )
        copy.instance_variable_set(:@document, nil)
        copy
      end

      # Restores a copy of the bounds taken by {BoundingBox#deep_copy} in the
      # context of the given `document`. Does *not* set the bounds of the
      # document to the resulting {BoundingBox}, only returns it.
      #
      # @private
      # @param bounds [BoundingBox]
      # @param document [Prawn::Document]
      # @return [BoundingBox]
      def self.restore_deep_copy(bounds, document)
        bounds.instance_variable_set(:@document, document)
        bounds
      end
    end
  end
end


module Prawn
  class Document # rubocop: disable Style/Documentation
    # @group Experimental API

    # A column box is a bounding box with the additional property that when
    # text flows past the bottom, it will wrap first to another column on the
    # same page, and only flow to the next page when all the columns are
    # filled.
    #
    # `column_box` accepts the same parameters as {bounding_box}, as well as the
    # number of `:columns` and a `:spacer` (in points) between columns. If
    # resetting the top margin is desired on a new page (e.g. to allow for
    # initial page wide column titles) the option `reflow_margins: true` can be
    # set.
    #
    # @overload column_box(point, options = {})
    #   @param point [Array(Number, Number)]
    #   @param options [Hash{Symbol => any}]
    #   @option options :width [Number]
    #     width of the new column box, must be specified.
    #   @option options :height [Number]
    #     height of the new column box, stretchy box if omitted.
    #   @option options :hold_position [Boolean]
    #     whether to put cursor at the bottom of the column box.
    #   @option options :columns [Integer] (3)
    #   @option options :spacer [Number] (font_size)
    #   @option options :reflow_margins [Boolean] (false)
    #   @yieldparam parent_box [BoundingBox] parent bounding box
    #   @return [void]
    def column_box(*args, &block)
      init_column_box(block) do |parent_box|
        map_to_absolute!(args[0])
        @bounding_box = ColumnBox.new(self, parent_box, *args)
      end
    end

    private

    def init_column_box(user_block, options = {})
      parent_box = @bounding_box

      yield(parent_box)

      self.y = @bounding_box.absolute_top
      user_block.call
      self.y = @bounding_box.absolute_bottom unless options[:hold_position]

      @bounding_box = parent_box
    end

    # Implements the necessary functionality to allow {Document#column_box} to
    # work.
    #
    class ColumnBox < BoundingBox
      # @param point [Array(Number, Number)]
      # @param options [Hash{Symbol => any}]
      # @option options :width [Number]
      #   width of the new column box, must be specified.
      # @option options :height [Number]
      #   height of the new column box, stretchy box if omitted.
      # @option options :columns [Integer] (3)
      # @option options :spacer [Number] (font_size)
      # @option options :reflow_margins [Boolean] (false)
      def initialize(document, parent, point, options = {})
        super
        @columns = options[:columns] || 3
        @spacer = options[:spacer] || @document.font_size
        @current_column = 0
        @reflow_margins = options[:reflow_margins]
      end

      # The column width, not the width of the whole box, before left and/or
      # right padding.
      #
      # @return [Number]
      def bare_column_width
        (@width - (@spacer * (@columns - 1))) / @columns
      end

      # The column width after padding. Used to calculate how long a line of
      # text can be.
      #
      # @return [Number]
      def width
        bare_column_width - (@total_left_padding + @total_right_padding)
      end

      # Column width including the spacer.
      #
      # @return [Number]
      def width_of_column
        bare_column_width + @spacer
      end

      # x coordinate of the left edge of the current column.
      #
      # @return [Number]
      def left_side
        absolute_left + (width_of_column * @current_column)
      end

      # Relative position of the left edge of the current column.
      #
      # @return [Number]
      def left
        width_of_column * @current_column
      end

      # x coordinate of the right edge of the current column.
      #
      # @return [Number]
      def right_side
        columns_from_right = @columns - (1 + @current_column)
        absolute_right - (width_of_column * columns_from_right)
      end

      # Relative position of the right edge of the current column.
      #
      # @return [Number]
      def right
        left + width
      end

      # Moves to the next column or starts a new page if currently positioned at
      # the rightmost column.
      #
      # @return [void]
      def move_past_bottom
        @current_column = (@current_column + 1) % @columns
        @document.y = @y
        if @current_column.zero?
          if @reflow_margins
            @y = @parent.absolute_top
          end
          @document.start_new_page
        end
      end

      # Override the padding functions so as not to split the padding amount
      # between all columns on the page.

      # @private
      # @param left_padding [Number]
      # @return [void]
      def add_left_padding(left_padding)
        @total_left_padding += left_padding
        @x += left_padding
      end

      # @private
      # @param left_padding [Number]
      # @return [void]
      def subtract_left_padding(left_padding)
        @total_left_padding -= left_padding
        @x -= left_padding
      end

      # @private
      # @param right_padding [Number]
      # @return [void]
      def add_right_padding(right_padding)
        @total_right_padding += right_padding
      end

      # @private
      # @param right_padding [Number]
      # @return [void]
      def subtract_right_padding(right_padding)
        @total_right_padding -= right_padding
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  class Document
    # This module exposes a few low-level PDF features for those who want
    # to extend Prawn's core functionality.  If you are not comfortable with
    # low level PDF functionality as defined by Adobe's specification, chances
    # are you won't need anything you find here.
    #
    # @private
    module Internals
      def graphic_state
        renderer.graphic_state
      end

      def on_page_create
        renderer.on_page_create
      end

      # Save current graphics state.
      #
      # @yield Restores graphic state after the block.
      # @return [void]
      def save_graphics_state(state = nil, &block)
        save_transformation_stack
        renderer.save_graphics_state(state, &block)
        restore_transformation_stack if block
      end

      # Restore graphic state.
      #
      # @return [void]
      def restore_graphics_state
        restore_transformation_stack
        renderer.restore_graphics_state
      end

      # @devnote
      #   FIXME: This is a circular reference, because in theory Prawn should be
      #   passing instances of renderer to PDF::Core::Page, but it's passing
      #   Prawn::Document objects instead.
      #
      # A proper design would probably not require Prawn to directly instantiate
      # PDF::Core::Page objects at all!
      def compression_enabled?
        renderer.compression_enabled?
      end

      # @devnote
      #   FIXME: More circular references in PDF::Core::Page.
      def ref(data)
        renderer.ref(data)
      end

      def ref!(data)
        renderer.ref!(data)
      end

      def deref(data)
        renderer.deref(data)
      end 
  

      # @devnote
      #   FIXME: Another circular reference, because we mix in a module from
      #   PDF::Core to provide destinations, which in theory should not rely on
      #   a Prawn::Document object but is currently wired up that way.

      def names
        renderer.names
      end

      # @devnote
      #   FIXME: Circular reference because we mix PDF::Core::Text into
      #   Prawn::Document. PDF::Core::Text should either be split up or moved in
      #   its entirety back up into Prawn.
      def add_content(*args)
        renderer.add_content(*args)
      end

      # Document renderer.
      #
      # @return [PDF::Core::Renderer]
      def renderer
        @renderer ||= PDF::Core::Renderer.new(state)
      end
    end
  end
end

# frozen_string_literal: true

# span.rb : Implements text columns
#
# Copyright September 2008, Gregory Brown. All Rights Reserved.
#
# This is free software. Please see the LICENSE and COPYING files for details.

module Prawn
  class Document # rubocop: disable Style/Documentation
    # @group Stable API

    # A span is a special purpose bounding box that allows a column of elements
    # to be positioned relative to the margin_box.
    #
    # This method is typically used for flowing a column of text from one page
    # to the next.
    #
    # @example
    #   span(350, position: :center) do
    #     text "Here's some centered text in a 350 point column. " * 100
    #   end
    #
    # @param width [Number] The width of the column in PDF points
    # @param options [Hash{Symbol => any }]
    # @option options :position [:left, :center, :right, Number]
    #   position of the span relative to the page margins.
    # @yield
    # @return [void]
    # @raise [ArgumentError] For unsupported `:position` value.
    def span(width, options = {})
      Prawn.verify_options([:position], options)
      original_position = y

      # FIXME: Any way to move this upstream?
      left_boundary =
        case options.fetch(:position, :left)
        when :left
          margin_box.absolute_left
        when :center
          margin_box.absolute_left + (margin_box.width / 2.0) - (width / 2.0)
        when :right
          margin_box.absolute_right - width
        when Numeric
          margin_box.absolute_left + options[:position]
        else
          raise ArgumentError, 'Invalid option for :position'
        end

      # we need to bust out of whatever nested bounding boxes we're in.
      canvas do
        bounding_box(
          [
            left_boundary,
            margin_box.absolute_top,
          ],
          width: width,
        ) do
          self.y = original_position
          yield
        end
      end
    end
  end
end


module Prawn
  # The `Prawn::Document` class is how you start creating a PDF document.
  #
  # There are three basic ways you can instantiate PDF Documents in Prawn, they
  # are through assignment, implicit block or explicit block. Below is an
  # example of each type, each example does exactly the same thing, makes a PDF
  # document with all the defaults and puts in the default font "Hello There"
  # and then saves it to the current directory as _example.pdf_.
  #
  # For example, assignment can be like this:
  #
  # ```ruby
  # pdf = Prawn::Document.new
  # pdf.text "Hello There"
  # pdf.render_file "example.pdf"
  # ```
  #
  # Or you can do an implied block form:
  #
  # ```ruby
  # Prawn::Document.generate "example.pdf" do
  #   text "Hello There"
  # end
  # ```
  #
  # Or if you need to access a variable outside the scope of the block, the
  # explicit block form:
  #
  # ```ruby
  # words = "Hello There"
  # Prawn::Document.generate "example.pdf" do |pdf|
  #   pdf.text words
  # end
  # ```
  #
  # Usually, the block forms are used when you are simply creating a PDF
  # document that you want to immediately save or render out.
  #
  # See the {#initialize new} and {.generate generate} methods for further
  # details on the above.
  class Document
    include Prawn::Document::Internals
    include PDF::Core::Annotations
    include PDF::Core::Destinations
    include Prawn::Document::Security
    include Prawn::Text
    include Prawn::Graphics
    include Prawn::Images
    include Prawn::Stamp
    include Prawn::SoftMask
    include Prawn::TransformationStack

    alias inspect to_s

    # @group Extension API

    # NOTE: We probably need to rethink the options validation system, but this
    # constant temporarily allows for extensions to modify the list.

    # List of recognised options.
    VALID_OPTIONS = %i[
      page_size page_layout margin left_margin
      right_margin top_margin bottom_margin skip_page_creation
      compress background info
      text_formatter print_scaling
    ].freeze

    # Any module added to this array will be included into instances of
    # {Prawn::Document} at the per-object level.  These will also be inherited
    # by any subclasses.
    #
    # @example
    #   module MyFancyModule
    #     def party!
    #       text "It's a big party!"
    #     end
    #   end
    #
    #   Prawn::Document.extensions << MyFancyModule
    #
    #   Prawn::Document.generate("foo.pdf") do
    #     party!
    #   end
    #
    # @return [Array<Module>]
    def self.extensions
      @extensions ||= []
    end

    # @private
    def self.inherited(base)
      super
      extensions.each { |e| base.extensions << e }
    end

    # @group Stable Attributes

    # Current margin box.
    # @return [Prawn::Document::BoundingBox]
    attr_accessor :margin_box

    # Current page margins.
    # @return [{:left, :top, :right, :bottom => Number}]
    attr_reader :margins

    # Absolute cursor position.
    # @return [Number]
    attr_reader :y

    # Current page number.
    # @return [Integer]
    attr_accessor :page_number

    # @group Extension Attributes

    # Current text formatter. By default it's {Text::Formatted::Parser}
    # @return [Object]
    attr_accessor :text_formatter

    # @group Stable API

    # Creates and renders a PDF document.
    #
    # When using the implicit block form, Prawn will evaluate the block
    # within an instance of {Prawn::Document}, simplifying your syntax.
    # However, please note that you will not be able to reference variables
    # from the enclosing scope within this block.
    #
    # ```ruby
    # # Using implicit block form and rendering to a file
    # Prawn::Document.generate "example.pdf" do
    #   # self here is set to the newly instantiated Prawn::Document
    #   # and so any variables in the outside scope are unavailable
    #   font "Times-Roman"
    #   draw_text "Hello World", at: [200,720], size: 32
    # end
    # ```
    #
    # If you need to access your local and instance variables, use the explicit
    # block form shown below. In this case, Prawn yields an instance of
    # {Prawn::Document} and the block is an ordinary closure:
    #
    # ```ruby
    # # Using explicit block form and rendering to a file
    # content = "Hello World"
    # Prawn::Document.generate "example.pdf" do |pdf|
    #   # self here is left alone
    #   pdf.font "Times-Roman"
    #   pdf.draw_text content, at: [200,720], size: 32
    # end
    # ```
    def self.generate(filename, options = {}, &block)
      pdf = new(options, &block)
      puts "Whaa #{filename}"
      pdf.render_file(filename)
    end

    # Creates a new PDF Document.
    #
    # Setting e.g. the `:margin` to 100 points and the `:left_margin` to 50 will
    # result in margins of 100 points on every side except for the left, where
    # it will be 50.
    #
    # The `:margin` can also be an array much like CSS shorthand:
    #
    # ```ruby
    # # Top and bottom are 20, left and right are 100.
    # margin: [20, 100]
    # # Top is 50, left and right are 100, bottom is 20.
    # margin: [50, 100, 20]
    # # Top is 10, right is 20, bottom is 30, left is 40.
    # margin: [10, 20, 30, 40]
    # ```
    #
    # Additionally, `:page_size` can be specified as a simple two value array
    # giving the width and height of the document you need in PDF Points.
    #
    # @example New document, US Letter paper, portrait orientation
    #   pdf = Prawn::Document.new
    #
    # @example New document, A4 paper, landscaped
    #   pdf = Prawn::Document.new(page_size: "A4", page_layout: :landscape)
    #
    # @example New document, Custom size
    #   pdf = Prawn::Document.new(page_size: [200, 300])
    #
    # @example New document, with background
    #   pdf = Prawn::Document.new(
    #     background: "#{Prawn::DATADIR}/images/pigs.jpg"
    #   )
    #
    # @param options [Hash{Symbol => any}]
    # @option options :page_size [String, Array(Number, Number)] (LETTER)
    #   One of the `PDF::Core::PageGeometry` sizes.
    # @option options :page_layout [:portrait, :landscape]
    #   Page orientation.
    # @option options :margin [Number, Array<Number>] ([32])
    #   Sets the margin on all sides in points.
    # @option options :left_margin [Number] (32)
    #   Sets the left margin in points.
    # @option options :right_margin [Number] (32)
    #   Sets the right margin in points.
    # @option options :top_margin [Number] (32)
    #   Sets the top margin in points.
    # @option options :bottom_margin [Number] (32)
    #   Sets the bottom margin in points.
    # @option options :skip_page_creation [Boolean] (false)
    #   Creates a document without starting the first page.
    # @option options :compress [Boolean] (false)
    #   Compresses content streams before rendering them.
    # @option options :background [String?] (nil)
    #   An image path to be used as background on all pages.
    # @option options :background_scale [Number?] (1)
    #   Background image scale.
    # @option options :info [Hash{Symbol => any}?] (nil)
    #   Generic hash allowing for custom metadata properties.
    # @option options :text_formatter [Object] (Prawn::Text::Formatted::Parser)
    #  The text formatter to use for `:inline_format`ted text.
    def initialize(options = {}, &block)
      options = options.dup

      # Prawn.verify_options(VALID_OPTIONS, options)

      # need to fix, as the refactoring breaks this
      # raise NotImplementedError if options[:skip_page_creation]

      self.class.extensions.reverse_each { |e| extend(e) }
      self.state = PDF::Core::DocumentState.new(options)

      state.populate_pages_from_store(self)

      renderer.min_version(state.store.min_version) if state.store.min_version

      renderer.min_version(1.6) if options[:print_scaling] == :none

      @background = options[:background]
      @background_scale = options[:background_scale] || 1
      @font_size = 12

      @bounding_box = nil
      @margin_box = nil

      @page_number = 0

      @text_formatter = options.delete(:text_formatter) ||
        Text::Formatted::Parser

      options[:size] = options.delete(:page_size)
      options[:layout] = options.delete(:page_layout)

      initialize_first_page(options)
                          puts "WHOA"

      @bounding_box = @margin_box

      if block

        block.arity < 1 ? instance_eval(&block) : block[self]
      end
    end

    # @group Stable API

    # Creates and advances to a new page in the document.
    #
    # Page size, margins, and layout can also be set when generating a
    # new page. These values will become the new defaults for page creation.
    #
    # @example
    #   pdf.start_new_page #=> Starts new page keeping current values
    #   pdf.start_new_page(size: "LEGAL", :layout => :landscape)
    #   pdf.start_new_page(left_margin: 50, right_margin: 50)
    #   pdf.start_new_page(margin: 100)
    #
    # @param options [Hash]
    # @option options :margins [Hash{:left, :right, :top, :bottom => Number}, nil]
    #   ({ left: 0, right: 0, top: 0, bottom: 0 }) Page margins
    # @option options :crop [Hash{:left, :right, :top, :bottom => Number}, nil] (PDF::Core::Page::ZERO_INDENTS)
    #   Page crop box
    # @option options :bleed [Hash{:left, :right, :top, :bottom => Number},  nil] (PDF::Core::Page::ZERO_INDENTS)
    #   Page bleed box
    # @option options :trims [Hash{:left, :right, :top, :bottom => Number}, nil] (PDF::Core::Page::ZERO_INDENTS)
    #   Page trim box
    # @option options :art_indents [Hash{:left, :right, :top, :bottom => Number}, nil] (PDF::Core::Page::ZERO_INDENTS)
    #   Page art box indents.
    # @option options :graphic_state [PDF::Core::GraphicState, nil] (nil)
    #   Initial graphic state
    # @option options :size [String, Array<Number>, nil] ('LETTER')
    #   Page size. A string identifies a named page size defined in
    #   `PDF::Core::PageGeometry`. An array must be a two element array
    #   specifying width and height in points.
    # @option options :layout [:portrait, :landscape, nil] (:portrait)
    #   Page orientation.
    # @return [void]
    def start_new_page(options = {})
      last_page = state.page
      if last_page
        last_page_size = last_page.size
        last_page_layout = last_page.layout
        last_page_margins = last_page.margins.dup
      end

      page_options = {
        size: options[:size] || last_page_size,
        layout: options[:layout] || last_page_layout,
        margins: last_page_margins,
      }
      if last_page
        if last_page.graphic_state
          new_graphic_state = last_page.graphic_state.dup
        end

        # erase the color space so that it gets reset on new page for fussy
        # pdf-readers
        new_graphic_state&.color_space = {}

        page_options[:graphic_state] = new_graphic_state
      end

      state.page = PDF::Core::Page.new(self, page_options)

      apply_margin_options(options)
      generate_margin_box

      # Reset the bounding box if the new page has different size or layout
      if last_page && (last_page.size != state.page.size ||
                       last_page.layout != state.page.layout)
        @bounding_box = @margin_box
      end

      use_graphic_settings

      unless options[:orphan]
        state.insert_page(state.page, @page_number)
        @page_number += 1

        if @background
          canvas do
            image(@background, scale: @background_scale, at: bounds.top_left)
          end
        end
        @y = @bounding_box.absolute_top

        float do
          state.on_page_create_action(self)
        end
      end
    end

    # Remove page of the document by index.
    #
    # @example
    #   pdf = Prawn::Document.new
    #   pdf.page_count #=> 1
    #   3.times { pdf.start_new_page }
    #   pdf.page_count #=> 4
    #   pdf.delete_page(-1)
    #   pdf.page_count #=> 3
    #
    # @param index [Integer]
    # @return [Boolean]
    def delete_page(index)
      return false if index.abs > (state.pages.count - 1)

      state.pages.delete_at(index)

      state.store.pages.data[:Kids].delete_at(index)
      state.store.pages.data[:Count] -= 1
      @page_number -= 1
      true
    end

    # Number of pages in the document.
    #
    # @example
    #   pdf = Prawn::Document.new
    #   pdf.page_count #=> 1
    #   3.times { pdf.start_new_page }
    #   pdf.page_count #=> 4
    #
    # @return [Integer]
    def page_count
      state.page_count
    end

    # Re-opens the page with the given (1-based) page number so that you can
    # draw on it.
    #
    # @param page_number [Integer]
    # @return [void]
    def go_to_page(page_number)
      @page_number = page_number
      state.page = state.pages[page_number - 1]
      generate_margin_box
      @y = @bounding_box.absolute_top
    end

    # Set cursor absolute position.
    #
    # @param new_y [Number]
    # @return [new_y]
    def y=(new_y)
      @y = new_y
      bounds.update_height
    end

    # The current y drawing position relative to the innermost bounding box,
    # or to the page margins at the top level.
    #
    # @return [Number]
    def cursor
      y - bounds.absolute_bottom
    end

    # Moves to the specified y position in relative terms to the bottom margin.
    #
    # @param new_y [Number]
    # @return [void]
    def move_cursor_to(new_y)
      self.y = new_y + bounds.absolute_bottom
    end

    # Executes a block and then restores the original y position. If new pages
    # were created during this block, it will teleport back to the original
    # page when done.
    #
    # @example
    #   pdf.text "A"
    #
    #   pdf.float do
    #     pdf.move_down 100
    #     pdf.text "C"
    #   end
    #
    #   pdf.text "B"
    #
    # @return [void]
    def float
      original_page = page_number
      original_y = y
      yield
      go_to_page(original_page) unless page_number == original_page
      self.y = original_y
    end

    # Renders the PDF document to string.
    # Pass an open file descriptor to render to file.
    #
    # @overload render(output = nil)
    #   @param output [#<<]
    #   @return [String]
    def render(*arguments)
      (1..page_count).each do |i|
        go_to_page(i)
        repeaters.each { |r| r.run(i) }
      end

      puts "doc render #{arguments}"
      renderer.render(*arguments)
    end

    # Renders the PDF document to file.
    #
    # @example
    #   pdf.render_file "foo.pdf"
    #
    # @param filename [String]
    # @return [void]
    def render_file(filename)
      puts "start render file"
      File.open(filename, 'wb') { |f| render(f) }
    end

    # The bounds method returns the current bounding box you are currently in,
    # which is by default the box represented by the margin box on the
    # document itself. When called from within a created `bounding_box`
    # block, the box defined by that call will be returned instead of the
    # document margin box.
    #
    # Another important point about bounding boxes is that all x and
    # y measurements within a bounding box code block are relative to the bottom
    # left corner of the bounding box.
    #
    # @example
    #  Prawn::Document.new do
    #    # In the default "margin box" of a Prawn document of 0.5in along each
    #    # edge
    #
    #    # Draw a border around the page (the manual way)
    #    stroke do
    #      line(bounds.bottom_left, bounds.bottom_right)
    #      line(bounds.bottom_right, bounds.top_right)
    #      line(bounds.top_right, bounds.top_left)
    #      line(bounds.top_left, bounds.bottom_left)
    #    end
    #
    #    # Draw a border around the page (the easy way)
    #    stroke_bounds
    #  end
    #
    # @return [Prawn::Document::BoundingBox]
    def bounds
      @bounding_box
    end

    # Returns the innermost non-stretchy bounding box.
    #
    # @private
    # @return [Prawn::Document::BoundingBox]
    def reference_bounds
      @bounding_box.reference_bounds
    end

    # Sets {Document#bounds} to the {BoundingBox} provided. See {#bounds} for
    # a brief description of what a bounding box is. This function is useful if
    # you really need to change the bounding box manually, but usually, just
    # entering and exiting bounding box code blocks is good enough.
    #
    # @param bounding_box [Prawn::Document::BoundingBox]
    # @return [bounding_box]
    def bounds=(bounding_box)
      @bounding_box = bounding_box
    end

    # Moves up the document by n points relative to the current position inside
    # the current bounding box.
    #
    # @param amount [Number]
    # @return [void]
    def move_up(amount)
      self.y += amount
    end

    # Moves down the document by n points relative to the current position
    # inside the current bounding box.
    #
    # @param amount [Number]
    # @return [void]
    def move_down(amount)
      self.y -= amount
    end

    # Moves down the document and then executes a block.
    #
    # @example
    #   pdf.text "some text"
    #   pdf.pad_top(100) do
    #     pdf.text "This is 100 points below the previous line of text"
    #   end
    #   pdf.text "This text appears right below the previous line of text"
    #
    # @param y [Number]
    # @return [void]
    # @yield
    def pad_top(y)
      move_down(y)
      yield
    end

    # Executes a block then moves down the document
    #
    # @example
    #   pdf.text "some text"
    #   pdf.pad_bottom(100) do
    #     pdf.text "This text appears right below the previous line of text"
    #   end
    #   pdf.text "This is 100 points below the previous line of text"
    #
    # @param y [Number]
    # @return [void]
    # @yield
    def pad_bottom(y)
      yield
      move_down(y)
    end

    # Moves down the document by y, executes a block, then moves down the
    # document by y again.
    #
    # @example
    #   pdf.text "some text"
    #   pdf.pad(100) do
    #     pdf.text "This is 100 points below the previous line of text"
    #   end
    #   pdf.text "This is 100 points below the previous line of text"
    #
    # @param y [Number]
    # @return [void]
    # @yield
    def pad(y)
      move_down(y)
      yield
      move_down(y)
    end

    # Indents the specified number of PDF points for the duration of the block
    #
    # @example
    #  pdf.text "some text"
    #  pdf.indent(20) do
    #    pdf.text "This is indented 20 points"
    #  end
    #  pdf.text "This starts 20 points left of the above line " +
    #           "and is flush with the first line"
    #  pdf.indent 20, 20 do
    #    pdf.text "This line is indented on both sides."
    #  end
    #
    # @param left [Number]
    # @param right [Number]
    # @yield
    # @return [void]
    def indent(left, right = 0, &block)
      bounds.indent(left, right, &block)
    end

    # Places a text box on specified pages for page numbering.  This should be
    # called towards the end of document creation, after all your content is
    # already in place. In your template string, `<page>` refers to the current
    # page, and `<total>` refers to the total amount of pages in the document.
    # Page numbering should occur at the end of your {Prawn::Document.generate}
    # block because the method iterates through existing pages after they are
    # created.
    #
    # Please refer to {Prawn::Text#text_box} for additional options concerning
    # text formatting and placement.
    #
    # @example Print page numbers on every page except for the first. Start counting from five.
    #   Prawn::Document.generate("page_with_numbering.pdf") do
    #     number_pages "<page> in a total of <total>", {
    #       start_count_at: 5,
    #       page_filter: lambda { |pg| pg != 1 },
    #       at: [bounds.right - 50, 0],
    #       align: :right,
    #       size: 14
    #     }
    #   end
    #
    # @param string [String] Template string for page number wording.
    #   Should include `<page>` and, optionally, `<total>`.
    # @param options [Hash{Symbol => any}] A hash for page numbering and text box options.
    # @option options :page_filter []
    #   A filter to specify which pages to place page numbers on. Refer to the method {#page_match?}
    # @option options :start_count_at [Integer]
    #   The starting count to increment pages from.
    # @option options :total_pages [Integer]
    #   If provided, will replace `<total>` with the value given. Useful to
    #   override the total number of pages when using the start_count_at option.
    # @option options :color [String, Array<Number>] Text fill color.
    def number_pages(string, options = {})
      opts = options.dup
      start_count_at = opts.delete(:start_count_at)

      page_filter =
        if opts.key?(:page_filter)
          opts.delete(:page_filter)
        else
          :all
        end

      total_pages = opts.delete(:total_pages)
      txtcolor = opts.delete(:color)
      # An explicit height so that we can draw page numbers in the margins
      opts[:height] = 50 unless opts.key?(:height)

      start_count = false
      pseudopage = 0
      (1..page_count).each do |p|
        unless start_count
          pseudopage =
            case start_count_at
            when String
              Integer(start_count_at, 10)
            when (1..)
              Integer(start_count_at)
            else
              1
            end
        end
        if page_match?(page_filter, p)
          go_to_page(p)
          # have to use fill_color here otherwise text reverts back to default
          # fill color
          fill_color(txtcolor) unless txtcolor.nil?
          total_pages = page_count if total_pages.nil?
          str = string.gsub('<page>', pseudopage.to_s)
            .gsub('<total>', total_pages.to_s)
          text_box(str, opts)
          start_count = true # increment page count as soon as first match found
        end
        pseudopage += 1 if start_count
      end
    end

    # @group Experimental API

    # @private
    def group(*_arguments)
      raise NotImplementedError,
        'Document#group has been disabled because its implementation ' \
          'lead to corrupted documents whenever a page boundary was ' \
          'crossed. We will try to work on reimplementing it in a ' \
          'future release'
    end

    # @private
    def transaction
      raise NotImplementedError,
        'Document#transaction has been disabled because its implementation ' \
          'lead to corrupted documents whenever a page boundary was ' \
          'crossed. We will try to work on reimplementing it in a ' \
          'future release'
    end

    # Provides a way to execute a block of code repeatedly based on a
    # page_filter.
    #
    # Available page filters are:
    #   :all         repeats on every page
    #   :odd         repeats on odd pages
    #
    # @param page_filter [:all, :odd, :even, Array<Number>, Range, Proc]
    #   * `:all`: repeats on every page
    #   * `:odd`: repeats on odd pages
    #   * `:even`: repeats on even pages
    #   * array: repeats on every page listed in the array
    #   * range: repeats on every page included in the range
    #   * lambda: yields page number and repeats for true return values
    # @param page_number [Integer]
    # @return [Boolean]
    def page_match?(page_filter, page_number)
      case page_filter
      when :all
        true
      when :odd
        page_number.odd?
      when :even
        page_number.even?
      when Range, Array
        page_filter.include?(page_number)
      when Proc
        page_filter.call(page_number)
      end
    end

    # @private
    def mask(*fields)
      # Stores the current state of the named attributes, executes the block,
      # and then restores the original values after the block has executed.
      # -- I will remove the nodoc if/when this feature is a little less hacky
      stored = {}
      fields.each { |f| stored[f] = public_send(f) }
      yield
      fields.each { |f| public_send(:"#{f}=", stored[f]) }
    end

    # @group Extension API

    # Initializes the first page in a new document.
    # This methods allows customisation of this process in extensions such as
    # Prawn::Template.
    #
    # @param options [Hash]
    # @return [void]
    def initialize_first_page(options)
      if options[:skip_page_creation]
        start_new_page(options.merge(orphan: true))
      else
        start_new_page(options)
      end
    end

    ## Internals. Don't depend on them!

    # @private
    attr_accessor :state

    # @private
    def page
      state.page
    end

    private

    # setting override_settings to true ensures that a new graphic state does
    # not end up using previous settings.
    def use_graphic_settings(override_settings = false)
      set_fill_color if current_fill_color != '000000' || override_settings
      set_stroke_color if current_stroke_color != '000000' || override_settings
      write_line_width if line_width != 1 || override_settings
      write_stroke_cap_style if cap_style != :butt || override_settings
      write_stroke_join_style if join_style != :miter || override_settings
      write_stroke_dash if dashed? || override_settings
    end

    def generate_margin_box
      old_margin_box = @margin_box
      page = state.page

      @margin_box = BoundingBox.new(
        self,
        nil, # margin box has no parent
        [page.margins[:left], page.dimensions[-1] - page.margins[:top]],
        width: page.dimensions[-2] -
          (page.margins[:left] + page.margins[:right]),
        height: page.dimensions[-1] -
          (page.margins[:top] + page.margins[:bottom]),
      )

      # This check maintains indentation settings across page breaks
      if old_margin_box
        @margin_box.add_left_padding(old_margin_box.total_left_padding)
        @margin_box.add_right_padding(old_margin_box.total_right_padding)
      end

      # we must update bounding box if not flowing from the previous page
      #
      @bounding_box = @margin_box unless @bounding_box&.parent
    end

    def apply_margin_options(options)
      sides = %i[top right bottom left]
      margin = Array(options[:margin])

      # Treat :margin as CSS shorthand with 1-4 values.
      positions = {
        4 => [0, 1, 2, 3],
        3 => [0, 1, 2, 1],
        2 => [0, 1, 0, 1],
        1 => [0, 0, 0, 0],
        0 => [],
      }[margin.length]

      sides.zip(positions).each do |side, pos|
        new_margin = options[:"#{side}_margin"] || (margin[pos] if pos)
        state.page.margins[side] = new_margin if new_margin
      end
    end

    def font_metric_cache # :nodoc:
      @font_metric_cache ||= FontMetricCache.new(self)
    end
  end
end

# frozen_string_literal: true

# frozen_string_literal: true

module Prawn
  # Cache used internally by {Prawn::Document} instances to calculate the width
  # of various strings for layout purposes.
  #
  # @private
  class FontMetricCache
    CacheEntry = Struct.new(:font, :font_size, :options, :string)

    def initialize(document)
      @document = document

      @cache = {}
    end

    # Get width of string.
    #
    # @param string [String]
    # @param options [Hash{Symbol => any}]
    # @option options :style [Symbol]
    # @option options :size [Number]
    # @option options :kerning [Boolean] (false)
    # @return [Number]
    def width_of(string, options)
      f =
        if options[:style]
          # override style with :style => :bold
          @document.find_font(@document.font.family, style: options[:style])
        else
          @document.font
        end

      encoded_string = f.normalize_encoding(string)

      key = CacheEntry.new(f, @document.font_size, options, encoded_string)

      @cache[key] ||= f.compute_width_of(encoded_string, options)

      length = @cache[key]

      character_count = @document.font.character_count(encoded_string)
      if character_count.positive?
        length += @document.character_spacing * (character_count - 1)
      end

      length
    end
  end
end


module Prawn
  class Document # rubocop: disable Style/Documentation
    # @group Stable API

    # Default empty options.
    DEFAULT_OPTS = {}.freeze

    # Without arguments, this returns the currently selected font. Otherwise, it
    # sets the current font. When a block is used, the font is applied
    # transactionally and is rolled back when the block exits.
    #
    # ```ruby
    # Prawn::Document.generate("font.pdf") do
    #   text "Default font is Helvetica"
    #
    #   font "Times-Roman"
    #   text "Now using Times-Roman"
    #
    #   font("DejaVuSans.ttf") do
    #     text "Using TTF font from file DejaVuSans.ttf"
    #     font "Courier", style: :bold
    #     text "You see this in bold Courier"
    #   end
    #
    #   text "Times-Roman, again"
    # end
    # ```
    #
    # The `name` parameter must be a string. It can be one of the 14 built-in
    # fonts supported by PDF, or the location of a TTF file. The
    # {Fonts::AFM::BUILT_INS} array specifies the valid built in font names.
    #
    # If a TTF/OTF font is specified, the glyphs necessary to render your
    # document will be embedded in the rendered PDF. This should be your
    # preferred option in most cases. It will increase the size of the resulting
    # file, but also make it more portable.
    #
    # The options parameter is an optional hash providing size and style. To use
    # the :style option you need to map those font styles to their respective
    # font files.
    #
    # @param name [String] font name. It can be:
    #   - One of 14 PDF built-in fonts.
    #   - A font file path.
    #   - A font name defined in {font_families}
    # @param options [Hash{Symbol => any}]
    # @option options :style [Symbol] font style
    # @yield
    # @return [Font]
    # @see #font_families
    # @see Font::AFM::BUILT_INS
    def font(name = nil, options = DEFAULT_OPTS)
      return((instance_variable_defined?("@font") && @font) || font('Helvetica')) if name.nil?

      if state.pages.empty? && !state.page.in_stamp_stream?
        raise Prawn::Errors::NotOnPage
      end

      new_font = find_font(name.to_s, options)

      if block_given?
        save_font do
          set_font(new_font, options[:size])
          yield
        end
      else
        set_font(new_font, options[:size])
      end

      @font
    end

    # When called with no argument, returns the current font size.
    #
    # When called with a single argument but no block, sets the current font
    # size. When a block is used, the font size is applied transactionally and
    # is rolled back when the block exits. You may still change the font size
    # within a transactional block for individual text segments, or nested calls
    # to `font_size`.
    #
    # @example
    #   Prawn::Document.generate("font_size.pdf") do
    #     font_size 16
    #     text "At size 16"
    #
    #     font_size(10) do
    #       text "At size 10"
    #       text "At size 6", size: 6
    #       text "At size 10"
    #     end
    #
    #     text "At size 16"
    #   end
    #
    # @overload font_size()
    #   @return [Number] vurrent font size
    # @overload font_size(points)
    #   @param points [Number] new font size
    #   @yield if block is provided font size is set only for the duration of
    #    the block
    #   @return [void]
    def font_size(points = nil)
      return @font_size unless points

      size_before_yield = @font_size
      @font_size = points
      block_given? ? yield : return
      @font_size = size_before_yield
    end

    # Sets the font size.
    #
    # @param size [Number]
    # @return [Number]
    def font_size=(size)
      font_size(size)
    end

    # Returns the width of the given string using the given font. If `:size` is
    # not specified as one of the options, the string is measured using the
    # current font size. You can also pass `:kerning` as an option to indicate
    # whether kerning should be used when measuring the width (defaults to
    # `false`).
    #
    # Note that the string _must_ be encoded properly for the font being used.
    # For AFM fonts, this is WinAnsi. For TTF/OTF, make sure the font is encoded
    # as UTF-8. You can use the Font#normalize_encoding method to make sure
    # strings are in an encoding appropriate for the current font.
    #
    # @devnote
    #   For the record, this method used to be a method of Font (and still
    #   delegates to width computations on Font). However, having the primary
    #   interface for calculating string widths exist on Font made it tricky to
    #   write extensions for Prawn in which widths are computed differently
    #   (e.g., taking formatting tags into account, or the like).
    #
    #   By putting width_of here, on Document itself, extensions may easily
    #   override it and redefine the width calculation behavior.
    #
    # @param string [String]
    # @param options [Hash{Symbol => any}]
    # @option options :inline_format [Boolean] (false)
    # @option options :kerning [Boolean] (false)
    # @option options :style [Symbol]
    # @return [Number]
    def width_of(string, options = {})
      if options.key?(:inline_format)
        p = options[:inline_format]
        p = [] unless p.is_a?(Array)

        # Build up an Arranger with the entire string on one line, finalize it,
        # and find its width.
        arranger = Prawn::Text::Formatted::Arranger.new(self, options)
        arranger.consumed = text_formatter.format(string, *p)
        arranger.finalize_line

        arranger.line_width
      else
        width_of_string(string, options)
      end
    end

    # Hash that maps font family names to their styled individual font
    # definitions.
    #
    # To add support for another font family, append to this hash, e.g:
    #
    # ```ruby
    # pdf.font_families.update(
    #   "MyTrueTypeFamily" => {
    #     bold: "foo-bold.ttf",
    #     italic: "foo-italic.ttf",
    #     bold_italic: "foo-bold-italic.ttf",
    #     normal: "foo.ttf",
    #   }
    # )
    # ```
    #
    # This will then allow you to use the fonts like so:
    #
    # ```ruby
    # pdf.font("MyTrueTypeFamily", style: :bold)
    # pdf.text "Some bold text"
    # pdf.font("MyTrueTypeFamily")
    # pdf.text "Some normal text"
    # ```
    #
    # This assumes that you have appropriate TTF/OTF fonts for each style you
    # wish to support.
    #
    # By default the styles `:bold`, `:italic`, `:bold_italic`, and `:normal`
    # are defined for fonts "Courier", "Times-Roman" and "Helvetica". When
    # defining your own font families, you can map any or all of these styles to
    # whatever font files you'd like.
    #
    # Font definition can be either a hash or just a string.
    #
    # A hash font definition can specify a number of options:
    #
    # - `:file` -- path to the font file (required)
    # - `:subset` -- whether to subset the font (default false). Only
    #   applicable to TrueType and OpenType fonts (includnig DFont and TTC).
    #
    # A string font definition is equivalent to hash definition with only
    # `:file` being specified.
    #
    # @return [Hash{String => Hash{Symbol => String, Hash{Symbol => String}}}]
    def font_families
      @font_families ||= {}.merge!(
        'Courier' => {
          bold: 'Courier-Bold',
          italic: 'Courier-Oblique',
          bold_italic: 'Courier-BoldOblique',
          normal: 'Courier',
        },

        'Times-Roman' => {
          bold: 'Times-Bold',
          italic: 'Times-Italic',
          bold_italic: 'Times-BoldItalic',
          normal: 'Times-Roman',
        },

        'Helvetica' => {
          bold: 'Helvetica-Bold',
          italic: 'Helvetica-Oblique',
          bold_italic: 'Helvetica-BoldOblique',
          normal: 'Helvetica',
        },
      )
    end

    # @group Experimental API

    # Sets the font directly, given an actual {Font} object and size.
    #
    # @private
    # @param font [Font]
    # @param size [Number]
    # @return [void]
    def set_font(font, size = nil)
      @font = font
      @font_size = size if size
    end

    # Saves the current font, and then yields. When the block finishes, the
    # original font is restored.
    #
    # @yield
    # @return [void]
    def save_font
      @font ||= find_font('Helvetica')
      original_font = @font
      original_size = @font_size

      yield
    ensure
      set_font(original_font, original_size) if original_font
    end

    # Looks up the given font using the given criteria. Once a font has been
    # found by that matches the criteria, it will be cached to subsequent
    # lookups for that font will return the same object.
    #
    # @devnote
    #   Challenges involved: the name alone is not sufficient to uniquely
    #   identify a font (think dfont suitcases that can hold multiple different
    #   fonts in a single file). Thus, the `:name` key is included in the cache
    #   key.
    #
    #   It is further complicated, however, since fonts in some formats (like
    #   the dfont suitcases) can be identified either by numeric index, OR by
    #   their name within the suitcase, and both should hash to the same font
    #   object (to avoid the font being embedded multiple times). This is not
    #   yet implemented, which means if someone selects a font both by name, and
    #   by index, the font will be embedded twice. Since we do font subsetting,
    #   this double embedding won't be catastrophic, just annoying.
    #
    # @private
    # @param name [String]
    # @param options [Hash]
    # @option options :style [Symbol]
    # @option options :file [String]
    # @option options :font [Integer, String] index or name of the font in
    #   a font suitcase/collection
    # @return [Font]
    def find_font(name, options = {}) # :nodoc:
      if font_families.key?(name)
        family = name
        name = font_families[name][options[:style] || :normal]
        if name.is_a?(::Hash)
          options = options.merge(name)
          name = options[:file]
        end
      end
      key = "#{family}:#{name}:#{options[:font] || 0}"

      if name.is_a?(Prawn::Font)
        font_registry[key] = name
      else
        font_registry[key] ||=
          Font.load(self, name, options.merge(family: family))
      end
    end

    # Hash of Font objects keyed by names.
    #
    # @private
    # @return [Hash{String => Font}]
    def font_registry
      @font_registry ||= {}
    end

    private

    def width_of_inline_formatted_string(string, options = {})
      # Build up an Arranger with the entire string on one line, finalize it,
      # and find its width.
      arranger = Prawn::Text::Formatted::Arranger.new(self, options)
      arranger.consumed = Text::Formatted::Parser.format(string)
      arranger.finalize_line

      arranger.line_width
    end

    def width_of_string(string, options = {})
      font_metric_cache.width_of(string, options)
    end
  end

  # Provides font information and helper functions.
  #
  # @abstract
  class Font
    # @deprecated
    AFM = Prawn::Fonts::AFM

    # @deprecated
    TTF = Fonts::TTF

    # @deprecated
    DFont = Fonts::DFont

    # @deprecated
    TTC = Fonts::TTC

    # The font name.
    # @return [String]
    attr_reader :name

    # The font family.
    # @return [String]
    attr_reader :family

    # The options hash used to initialize the font.
    # @return [Hash]
    attr_reader :options

    # Shortcut interface for constructing a font object. Filenames of the form
    # `*.ttf` will call {Fonts::TTF#initialize TTF.new}, `*.otf` calls
    # {Fonts::OTF#initialize OTF.new}, `*.dfont` calls {Fonts::DFont#initialize
    # DFont.new}, `*.ttc` goes to {Fonts::TTC#initialize TTC.new}, and anything
    # else will be passed through to {Prawn::Fonts::AFM#initialize AFM.new}.
    #
    # @param document [Prawn::Document] owning document
    # @param src [String] font file path
    # @param options [Hash]
    # @option options :family [String]
    # @option options :style [Symbol]
    # @return [Prawn::Fonts::Font]
    def self.load(document, src, options = {})
      case font_format(src, options)
      when 'ttf' then TTF.new(document, src, options)
      when 'otf' then Fonts::OTF.new(document, src, options)
      when 'dfont' then DFont.new(document, src, options)
      when 'ttc' then TTC.new(document, src, options)
      else AFM.new(document, src, options)
      end
    end

    # Guesses font format.
    #
    # @private
    # @param src [String, IO]
    # @param options [Hash]
    # @option options :format [String]
    # @return [String]
    def self.font_format(src, options)
      return options.fetch(:format, 'ttf') if src.respond_to?(:read)

      case src.to_s
      when /\.ttf$/i then 'ttf'
      when /\.otf$/i then 'otf'
      when /\.dfont$/i then 'dfont'
      when /\.ttc$/i then 'ttc'
      else 'afm'
      end
    end

    # @private
    # @param document [Prawn::Document]
    # @param name [String]
    # @param options [Hash{Symbol => any}]
    # @option options :family [String]
    # @option options :subset [Boolean] (true)
    def initialize(document, name, options = {})
      @document = document
      @name = name
      @options = options

      @family = options[:family]

      @identifier = generate_unique_id

      @references = {}
      @subset_name_cache = {}

      @full_font_embedding = options.key?(:subset) && !options[:subset]
    end

    # The size of the font ascender in PDF points.
    #
    # @return [Number]
    def ascender
      @ascender / 1000.0 * size
    end

    # The size of the font descender in PDF points.
    #
    # @return [Number]
    def descender
      -@descender / 1000.0 * size
    end

    # The size of the recommended gap between lines of text in PDF points
    #
    # @return [Number]
    def line_gap
      @line_gap / 1000.0 * size
    end

    # Normalizes the encoding of the string to an encoding supported by the
    # font. The string is expected to be UTF-8 going in. It will be re-encoded
    # and the new string will be returned.
    #
    # @abstract
    # @!parse def normalize_encoding(string); end
    # @param string [String]
    # @return [String]
    def normalize_encoding(_string)
      raise NotImplementedError,
        'subclasses of Prawn::Font must implement #normalize_encoding'
    end

    # Destructive version of {normalize_encoding}; normalizes the encoding of a
    # string in place.
    #
    # @note This method doesn't mutate its argument any more.
    #
    # @deprecated
    # @param str [String]
    # @return [String]
    def normalize_encoding!(str)
      warn('Font#normalize_encoding! is deprecated. Please use non-mutating version Font#normalize_encoding instead.')
      str.dup.replace(normalize_encoding(str))
    end

    # Gets height of font in PDF points at the given font size.
    #
    # @param size [Number]
    # @return [Number]
    def height_at(size)
      @normalized_height ||= (@ascender - @descender + @line_gap) / 1000.0
      @normalized_height * size
    end

    # Gets height of current font in PDF points at current font size.
    #
    # @return [Number]
    def height
      height_at(size)
    end

    # Registers the given subset of the current font with the current PDF
    # page. This is safe to call multiple times for a given font and subset,
    # as it will only add the font the first time it is called.
    #
    # @param subset [Integer]
    # @return [void]
    def add_to_current_page(subset)
      @references[subset] ||= register(subset)
      @document.state.page.fonts[identifier_for(subset)] = @references[subset]
    end

    # @private
    # @param subset [Integer]
    # @return [Symbol]
    def identifier_for(subset)
      @subset_name_cache[subset] ||=
        if full_font_embedding
          @identifier.to_sym
        else
          :"#{@identifier}.#{subset}"
        end
    end

    # Returns a string containing a human-readable representation of this font.
    #
    # @return [String]
    def inspect
      "#{self.class.name}< #{name}: #{size} >"
    end

    # Return a hash (as in `Object#hash`) for the font. This is required since
    # font objects are used as keys in hashes that cache certain values.
    #
    # @return [Integer]
    def hash
      [self.class, name, family].hash
    end

    # Compliments the {#hash} implementation.
    #
    # @param other [Object]
    # @return [Boolean]
    def eql?(other)
      self.class == other.class && name == other.name &&
        family == other.family && size == other.size
    end

    private

    attr_reader :full_font_embedding

    # generate a font identifier that hasn't been used on the current page yet
    #
    def generate_unique_id
      key = nil
      font_count = @document.font_registry.size + 1
      loop do
        key = :"F#{font_count}"
        break if key_is_unique?(key)

        font_count += 1
      end
      key
    end

    def key_is_unique?(test_key)
      @document.state.page.fonts.keys.none? do |key|
        key.to_s.start_with?("#{test_key}.")
      end
    end

    protected

    def size
      @document.font_size
    end
  end
end

# frozen_string_literal: true

# rubocop: disable Naming/MethodParameterName
module Prawn
  # @group Stable API

  # Distance unit conversions between metric, imperial, and PDF.
  module Measurements
    # metric conversions

    # Convert centimeter to millimeters.
    #
    # @param cm [Number]
    # @return [Number]
    def cm2mm(cm)
      cm * 10
    end

    # Convert decimeters to millimeters.
    #
    # @param dm [Number]
    # @return [Number]
    def dm2mm(dm)
      dm * 100
    end

    # Convert meters to millimeters.
    #
    # @param m [Number]
    # @return [Number]
    def m2mm(m)
      m * 1000
    end

    # imperial conversions
    # from http://en.wikipedia.org/wiki/Imperial_units

    # Convert feet to inches.
    #
    # @param ft [Number]
    # @return [Number]
    def ft2in(ft)
      ft * 12
    end

    # Convert yards to inches.
    #
    # @param yd [Number]
    # @return [Number]
    def yd2in(yd)
      yd * 36
    end

    # PostscriptPoint-converisons

    # Convert points to points. For completeness.
    #
    # @param pt [Number]
    # @return [Number]
    def pt2pt(pt)
      pt
    end

    # Convert inches to points.
    #
    # @param inch [Number]
    # @return [Number]
    def in2pt(inch)
      inch * 72
    end

    # Convert feet to points.
    #
    # @param ft [Number]
    # @return [Number]
    def ft2pt(ft)
      in2pt(ft2in(ft))
    end

    # Convert yards to points.
    #
    # @param yd [Number]
    # @return [Number]
    def yd2pt(yd)
      in2pt(yd2in(yd))
    end

    # Convert millimeters to points.
    #
    # @param mm [Number]
    # @return [Number]
    def mm2pt(mm)
      mm * (72 / 25.4)
    end

    # Convert centimeters to points.
    #
    # @param cm [Number]
    # @return [Number]
    def cm2pt(cm)
      mm2pt(cm2mm(cm))
    end

    # Convert decimeters to points.
    #
    # @param dm [Number]
    # @return [Number]
    def dm2pt(dm)
      mm2pt(dm2mm(dm))
    end

    # Convert meters to points.
    #
    # @param m [Number]
    # @return [Number]
    def m2pt(m)
      mm2pt(m2mm(m))
    end

    # Convert points to millimeters.
    #
    # @param pt [Number]
    # @return [Number]
    def pt2mm(pt)
      pt * 1 / mm2pt(1) # (25.4 / 72)
    end
  end
end
# rubocop: enable Naming/MethodParameterName

# frozen_string_literal: true

module Prawn
  class Document # rubocop: disable Style/Documentation
    # A list of all repeaters in the document.
    # See {repeat} for details.
    #
    # @private
    # @return [Array]
    def repeaters
      @repeaters ||= []
    end

    # @group Experimental API

    # Provides a way to execute a block of code repeatedly based on
    # a `page_filter`. Since Stamp is used under the hood, this method is very
    # space efficient.
    #
    # Also accepts an optional second argument for dynamic content which
    # executes the code in the context of the filtered pages without using
    # a Stamp.
    #
    # @example
    #   Prawn::Document.generate("repeat.pdf", skip_page_creation: true) do
    #     repeat :all do
    #       draw_text "ALLLLLL", at: bounds.top_left
    #     end
    #
    #     repeat :odd do
    #       draw_text "ODD", at: [0, 0]
    #     end
    #
    #     repeat :even do
    #       draw_text "EVEN", at: [0, 0]
    #     end
    #
    #     repeat [1, 2] do
    #       draw_text "[1, 2]", at: [100, 0]
    #     end
    #
    #     repeat 2..4 do
    #       draw_text "2..4", at: [200, 0]
    #     end
    #
    #     repeat(lambda { |pg| pg % 3 == 0 }) do
    #       draw_text "Every third", at: [250, 20]
    #     end
    #
    #     10.times do
    #       start_new_page
    #       draw_text "A wonderful page", at: [400, 400]
    #     end
    #
    #     repeat(:all, dynamic: true) do
    #       text page_number, at: [500, 0]
    #     end
    #   end
    #
    # @param page_filter [:all, :odd, :even, Array<Integer>, Range, Proc]
    #   Pages to draw the repeater content on.
    #
    #   Available page filters are:
    #
    #   - `:all` -- repeats on every page.
    #   - `:odd` -- repeats on odd pages.
    #   - `:even` -- repeats on even pages.
    #   - Array of Integers -- repeats on every page listed in the array.
    #   - Range -- repeats on every page included in the range.
    #   - Proc -- yields page number and repeats for true return values.
    # @param options [Hash]
    # @option options :dynamic [Boolean] (false)
    #   A dynamic repeater executes block on every matched page. A static
    #   repeater uses {stamp} to prepare the content (runs the block once) and
    #   puts it on every matched page.
    # @return [void]
    def repeat(page_filter, options = {}, &block)
      dynamic = options.fetch(:dynamic, false)
      repeaters << Prawn::Repeater.new(
        self, page_filter, dynamic, &block
      )
    end
  end

  # Repeater object.
  #
  # @private
  class Repeater
    class << self
      attr_writer :count

      # Repeater counter.
      #
      # It's not an exact number of repeaters but a counter used to generate
      # unique repeater stamp names.
      #
      # @return [Integer]
      def count
        @count ||= 0
      end
    end

    attr_reader :name

    def initialize(document, page_filter, dynamic = false, &block)
      @document = document
      @page_filter = page_filter
      @dynamic = dynamic
      @stamp_name = "prawn_repeater(#{Repeater.count})"
      @document.create_stamp(@stamp_name, &block) unless dynamic
      @block = block if dynamic
      @graphic_state = document.state.page.graphic_state.dup

      Repeater.count += 1
    end

    # Should this repeater run on this page?
    #
    # @param page_number [Integer]
    # @return [Boolean]
    def match?(page_number)
      @document.page_match?(@page_filter, page_number)
    end

    # Run repeater.
    #
    # @param page_number [Integer]
    # @return [void]
    def run(page_number)
      if !@dynamic
        @document.stamp(@stamp_name) if match?(page_number)
      elsif @block && match?(page_number)
        @document.save_graphics_state(@graphic_state) do
          @document.__send__(:freeze_stamp_graphics)
          @block.call
        end
      end
    end
  end
end

# frozen_string_literal: true

module Prawn
  class Document # rubocop: disable Style/Documentation
    # @group Stable API

    # Lazily instantiates a Prawn::Outline object for document. This is used as
    # point of entry to methods to build the outline tree for a document's table
    # of contents.
    #
    # @return [Prawn::Outline]
    def outline
      @outline ||= Outline.new(self)
    end
  end

  # The Outline class organizes the outline tree items for the document. Note
  # that the {prev} and {parent} are adjusted while navigating through the
  # nested blocks. These attributes along with the presence or absence of blocks
  # are the primary means by which the relations for the various
  # `PDF::Core::OutlineItem`s and the `PDF::Core::OutlineRoot` are set.
  #
  # Some ideas for the organization of this class were gleaned from `name_tree`.
  # In particular the way in which the `PDF::Core::OutlineItem`s are finally
  # rendered into document objects through a hash.
  class Outline
    # @private
    attr_accessor :parent, :prev, :document, :items

    # @param document [Prawn::Document]
    def initialize(document)
      @document = document
      @parent = root
      @prev = nil
      @items = {}
    end

    # @group Stable API

    # Returns the current page number of the document.
    #
    # @return [Integer]
    def page_number
      @document.page_number
    end

    # Defines/Updates an outline for the document.
    #
    # The outline is an optional nested index that appears on the side of a PDF
    # document usually with direct links to pages. The outline DSL is defined by
    # nested blocks involving two methods: {section} and {page}. Note that one
    # can also use {update} to add more sections to the end of the outline tree
    # using the same syntax and scope.
    #
    # The syntax is best illustrated with an example:
    #
    # ```ruby
    # Prawn::Document.generate('outlined_document.pdf') do
    #   text "Page 1. This is the first Chapter. "
    #   start_new_page
    #   text "Page 2. More in the first Chapter. "
    #   start_new_page
    #   outline.define do
    #     section 'Chapter 1', destination: 1, closed: true do
    #       page destination: 1, title: 'Page 1'
    #       page destination: 2, title: 'Page 2'
    #     end
    #   end
    #   start_new_page do
    #   outline.update do
    #     section 'Chapter 2', destination: 2, do
    #       page destination: 3, title: 'Page 3'
    #     end
    #   end
    # end
    # ```
    #
    # @yield
    # @return [void]
    def define(&block)
      instance_eval(&block) if block
    end

    alias update define

    # Inserts an outline section to the outline tree (see {define}).
    #
    # Although you will probably choose to exclusively use {define} so that your
    # outline tree is contained and easy to manage, this method gives you the
    # option to insert sections to the outline tree at any point during document
    # generation. This method allows you to add a child subsection to any other
    # item at any level in the outline tree. Currently the only way to locate
    # the place of entry is with the title for the item. If your title names are
    # not unique consider using {define}.
    #
    # Consider using this method instead of {update} if you want to have the
    # outline object to be scoped as self (see {insert_section_after} example).
    #
    # ```ruby
    # go_to_page 2
    # start_new_page
    # text "Inserted Page"
    # outline.add_subsection_to title: 'Page 2', :first do
    #   outline.page destination: page_number, title: "Inserted Page"
    # end
    # ```
    #
    # @param title [String] An outline title to add the subsection to.
    # @param position [:first, :last] (:last)
    #   Where the subsection will be placed relative to other child elements. If
    #   you need to position your subsection in between other elements then
    #   consider using {insert_section_after}.
    # @yield Uses the same DSL syntax as {define}
    # @return [void]
    def add_subsection_to(title, position = :last, &block)
      @parent = items[title]
      unless @parent
        raise Prawn::Errors::UnknownOutlineTitle,
          "\n No outline item with title: '#{title}' exists in the outline tree"
      end
      @prev = position == :first ? nil : @parent.data.last
      nxt = position == :first ? @parent.data.first : nil
      insert_section(nxt, &block)
    end

    # Inserts an outline section to the outline tree (see {define}).
    #
    # Although you will probably choose to exclusively use {define} so that your
    # outline tree is contained and easy to manage, this method gives you the
    # option to insert sections to the outline tree at any point during document
    # generation. Unlike {add_subsection_to}, this method allows you to enter
    # a section after any other item at any level in the outline tree.
    # Currently the only way to locate the place of entry is with the title for
    # the item. If your title names are not unique consider using
    # {define}.
    #
    # @example
    #   go_to_page 2
    #   start_new_page
    #   text "Inserted Page"
    #   update_outline do
    #     insert_section_after :title => 'Page 2' do
    #       page :destination => page_number, :title => "Inserted Page"
    #     end
    #   end
    #
    # @param title [String]
    #   The title of other section or page to insert new section after.
    # @yield Uses the same DSL syntax as {define}.
    # @return [void]
    def insert_section_after(title, &block)
      @prev = items[title]
      unless @prev
        raise Prawn::Errors::UnknownOutlineTitle,
          "\n No outline item with title: '#{title}' exists in the outline tree"
      end
      @parent = @prev.data.parent
      nxt = @prev.data.next
      insert_section(nxt, &block)
    end

    # Adds an outline section to the outline tree.
    #
    # Although you will probably choose to exclusively use {define} so that your
    # outline tree is contained and easy to manage, this method gives you the
    # option to add sections to the outline tree at any point during document
    # generation. When not being called from within another {section} block the
    # section will be added at the top level after the other root elements of
    # the outline. For more flexible placement try using {insert_section_after}
    # and/or {add_subsection_to}.
    #
    # @example
    #   outline.section 'Added Section', destination: 3 do
    #     outline.page destionation: 3, title: 'Page 3'
    #   end
    #
    # @param title [String] The outline text that appears for the section.
    # @param options [Hash{Symbol => any}]
    # @option options :destination [Integer, Array]
    #   - Optional page number for a destination link to the top of the page
    #     (using a `:FIT` destination).
    #   - An array with a custom destination (see the `#dest_*` methods of the
    #     `PDF::Core::Destination` module).
    # @option options :closed [Boolean] (false)
    #   Whether the section should show its nested outline elements.
    # @yield More nested subsections and/or page blocks.
    # @return [void]
    def section(title, options = {}, &block)
      add_outline_item(title, options, &block)
    end

    # Adds a page to the outline.
    #
    # Although you will probably choose to exclusively use {define} so that your
    # outline tree is contained and easy to manage, this method also gives you
    # the option to add pages to the root of outline tree at any point during
    # document generation. Note that the page will be added at the top level
    # after the other root outline elements. For more flexible placement try
    # using {insert_section_after} and/or {add_subsection_to}.
    #
    # @note This method is almost identical to {section} except that it does not
    #   accept a block thereby defining the outline item as a leaf on the
    #   outline tree structure.
    #
    # @example
    #   outline.page title: "Very Last Page"
    #
    # @param options [Hash{Symbol => any}]
    # @option options :title [String] REQUIRED.
    #   The outline text that appears for the page.
    # @option options :destination [Integer, Array]
    #   - The page number for a destination link to the top of the page (using
    #     a `:FIT` destination).
    #   - An array with a custom destination (see the `#dest_*` methods of the
    #     `PDF::Core::Destination` module).
    # @option options :closed [Boolean] (false)
    #   Whether the section should show its nested outline elements.
    # @return [void]
    def page(options = {})
      if options[:title]
        title = options[:title]
      else
        raise Prawn::Errors::RequiredOption,
          "\nTitle is a required option for page"
      end
      add_outline_item(title, options)
    end

    private

    # The Outline dictionary (12.3.3) for this document.  It is
    # lazily initialized, so that documents that do not have an outline
    # do not incur the additional overhead.
    def root
      document.state.store.root.data[:Outlines] ||=
        document.ref!(PDF::Core::OutlineRoot.new)
    end

    def add_outline_item(title, options, &block)
      outline_item = create_outline_item(title, options)
      establish_relations(outline_item)
      increase_count
      set_variables_for_block(outline_item, block)
      yield if block
      reset_parent(outline_item)
    end

    def create_outline_item(title, options)
      outline_item = PDF::Core::OutlineItem.new(title, parent, options)

      case options[:destination]
      when Integer
        page_index = options[:destination] - 1
        outline_item.dest = [document.state.pages[page_index].dictionary, :Fit]
      when Array
        outline_item.dest = options[:destination]
      end

      outline_item.prev = prev if @prev
      items[title] = document.ref!(outline_item)
    end

    def establish_relations(outline_item)
      prev.data.next = outline_item if prev
      parent.data.first = outline_item unless prev
      parent.data.last = outline_item
    end

    def increase_count
      counting_parent = parent
      while counting_parent
        counting_parent.data.count += 1
        counting_parent =
          if counting_parent == root
            nil
          else
            counting_parent.data.parent
          end
      end
    end

    def set_variables_for_block(outline_item, block)
      self.prev = block ? nil : outline_item
      self.parent = outline_item if block
    end

    def reset_parent(outline_item)
      if parent == outline_item
        self.prev = outline_item
        self.parent = outline_item.data.parent
      end
    end

    def insert_section(nxt, &block)
      last = @parent.data.last
      if block
        yield
      end
      adjust_relations(nxt, last)
      reset_root_positioning
    end

    def adjust_relations(nxt, last)
      if nxt
        nxt.data.prev = @prev
        @prev.data.next = nxt
        @parent.data.last = last
      end
    end

    def reset_root_positioning
      @parent = root
      @prev = root.data.last
    end
  end
end

# frozen_string_literal: true

module Prawn
  class Document # rubocop: disable Style/Documentation
    # @group Experimental API

    # Defines the grid system for a particular document. Takes the number of
    # rows and columns and the width to use for the gutter as the
    # keys :rows, :columns, :gutter, :row_gutter, :column_gutter
    #
    # @note A completely new grid object is built each time `define_grid`
    #   is called. This means that all subsequent calls to grid() will use
    #   the newly defined Grid object -- grids are not nestable like
    #   bounding boxes are.
    #
    # @param options [Hash{Symbol => any}]
    # @option options :columns [Integer] Number of columns in the grid.
    # @option options :rows [Integer] Number of rows in the grid.
    # @option options :gutter [Number] Gutter size. `:row_gutter` and
    #   `:column_gutter` are ignored if specified.
    # @option options :row_gutter [Number] Row gutter size.
    # @option options :column_gutter [Number] Column gutter size.
    # @return [Grid]
    def define_grid(options = {})
      @boxes = nil
      @grid = Grid.new(self, options)
    end

    # A method that can either be used to access a particular grid on the page
    # or work with the grid system directly.
    #
    # @overload grid
    #   Get current grid.
    #
    #   @return [Grid]
    #
    # @overload grid(row, column)
    #   Get a grid box.
    #
    #   @param row [Integer]
    #   @param column [Integer]
    #   @return [GridBox]
    #
    # @overload grid(box1, box2)
    #   Get a grid multi-box.
    #
    #   @param box1 [Array(Integer, Integer)] Start box coordinates.
    #   @param box2 [Array(Integer, Integer)] End box coordinates.
    #   @return [MultiBox]
    def grid(*args)
      @boxes ||= {}
      @boxes[args] ||=
        if args.empty?
          @grid
        else
          g1, g2 = args

          if g1.is_a?(Array) && g2.is_a?(Array) &&
              g1.length == 2 && g2.length == 2
            multi_box(single_box(*g1), single_box(*g2))
          else
            single_box(g1, g2)
          end
        end
    end

    # A Grid represents the entire grid system of a Page and calculates
    # the column width and row height of the base box.
    #
    # @group Experimental API
    class Grid
      # @private
      # @return [Prawn::Document]
      attr_reader :pdf

      # Number of columns in the grid.
      # @return [Integer]
      attr_reader :columns

      # Number of rows in the grid.
      # @return [Integer]
      attr_reader :rows

      # Gutter size.
      # @return [Number]
      attr_reader :gutter

      # Row gutter size.
      # @return [Number]
      attr_reader :row_gutter

      # Column gutter size.
      # @return [Number]
      attr_reader :column_gutter

      # @param pdf [Prawn::Document]
      # @param options [Hash{Symbol => any}]
      # @option options :columns [Integer] Number of columns in the grid.
      # @option options :rows [Integer] Number of rows in the grid.
      # @option options :gutter [Number] Gutter size. `:row_gutter` and
      #   `:column_gutter` are ignored if specified.
      # @option options :row_gutter [Number] Row gutter size.
      # @option options :column_gutter [Number] Column gutter size.
      def initialize(pdf, options = {})
        valid_options = %i[columns rows gutter row_gutter column_gutter]
        Prawn.verify_options(valid_options, options)

        @pdf = pdf
        @columns = options[:columns]
        @rows = options[:rows]
        apply_gutter(options)
      end

      # Calculates the base width of boxes.
      #
      # @return [Float]
      def column_width
        @column_width ||= subdivide(pdf.bounds.width, columns, column_gutter)
      end

      # Calculates the base height of boxes.
      #
      # @return [Float]
      def row_height
        @row_height ||= subdivide(pdf.bounds.height, rows, row_gutter)
      end

      # Diagnostic tool to show all of the grid boxes.
      #
      # @param color [Color]
      # @return [void]
      def show_all(color = 'CCCCCC')
        rows.times do |row|
          columns.times do |column|
            pdf.grid(row, column).show(color)
          end
        end
      end

      private

      def subdivide(total, num, gutter)
        (Float(total) - (gutter * Float((num - 1)))) / Float(num)
      end

      def apply_gutter(options)
        if options.key?(:gutter)
          @gutter = Float(options[:gutter])
          @row_gutter = @gutter
          @column_gutter = @gutter
        else
          @row_gutter = Float(options[:row_gutter])
          @column_gutter = Float(options[:column_gutter])
          @gutter = 0
        end
      end
    end

    # A Box is a class that represents a bounded area of a page.
    # A Grid object has methods that allow easy access to the coordinates of
    # its corners, which can be plugged into most existing Prawn methods.
    #
    # @group Experimental API
    class GridBox
      # @private
      attr_reader :pdf

      def initialize(pdf, rows, columns)
        @pdf = pdf
        @rows = rows
        @columns = columns
      end

      # Mostly diagnostic method that outputs the name of a box as
      # col_num, row_num
      #
      # @return [String]
      def name
        "#{@rows},#{@columns}"
      end

      # @private
      def total_height
        Float(pdf.bounds.height)
      end

      # Width of a box.
      #
      # @return [Float]
      def width
        Float(grid.column_width)
      end

      # Height of a box.
      #
      # @return [Float]
      def height
        Float(grid.row_height)
      end

      # Width of the gutter.
      #
      # @return [Float]
      def gutter
        Float(grid.gutter)
      end

      # x-coordinate of left side.
      #
      # @return [Float]
      def left
        @left ||= (width + grid.column_gutter) * Float(@columns)
      end

      # x-coordinate of right side.
      #
      # @return [Float]
      def right
        @right ||= left + width
      end

      # y-coordinate of the top.
      #
      # @return [Float]
      def top
        @top ||= total_height - ((height + grid.row_gutter) * Float(@rows))
      end

      # y-coordinate of the bottom.
      #
      # @return [Float]
      def bottom
        @bottom ||= top - height
      end

      # x,y coordinates of top left corner.
      #
      # @return [Array(Float, Float)]
      def top_left
        [left, top]
      end

      # x,y coordinates of top right corner.
      #
      # @return [Array(Float, Float)]
      def top_right
        [right, top]
      end

      # x,y coordinates of bottom left corner.
      #
      # @return [Array(Float, Float)]
      def bottom_left
        [left, bottom]
      end

      # x,y coordinates of bottom right corner.
      #
      # @return [Array(Float, Float)]
      def bottom_right
        [right, bottom]
      end

      # Creates a standard bounding box based on the grid box.
      #
      # @yield
      # @return [void]
      def bounding_box(&blk)
        pdf.bounding_box(top_left, width: width, height: height, &blk)
      end

      # Drawn the box. Diagnostic method.
      #
      # @param grid_color [Color]
      # @return [void]
      def show(grid_color = 'CCCCCC')
        bounding_box do
          original_stroke_color = pdf.stroke_color

          pdf.stroke_color = grid_color
          pdf.text(name)
          pdf.stroke_bounds

          pdf.stroke_color = original_stroke_color
        end
      end

      private

      def grid
        pdf.grid
      end
    end

    # A MultiBox is specified by 2 Boxes and spans the areas between.
    #
    # @group Experimental API
    class MultiBox
      def initialize(pdf, box1, box2)
        @pdf = pdf
        @boxes = [box1, box2]
      end

      # @private
      attr_reader :pdf

      # Mostly diagnostic method that outputs the name of a box.
      #
      # @return [String]
      def name
        @boxes.map(&:name).join(':')
      end

      # @private
      def total_height
        @boxes[0].total_height
      end

      # Width of a box.
      #
      # @return [Float]
      def width
        right_box.right - left_box.left
      end

      # Height of a box.
      #
      # @return [Float]
      def height
        top_box.top - bottom_box.bottom
      end

      # Width of the gutter.
      #
      # @return [Float]
      def gutter
        @boxes[0].gutter
      end

      # x-coordinate of left side.
      #
      # @return [Float]
      def left
        left_box.left
      end

      # x-coordinate of right side.
      #
      # @return [Float]
      def right
        right_box.right
      end

      # y-coordinate of the top.
      #
      # @return [Float]
      def top
        top_box.top
      end

      # y-coordinate of the bottom.
      #
      # @return [Float]
      def bottom
        bottom_box.bottom
      end

      # x,y coordinates of top left corner.
      #
      # @return [Array(Float, Float)]
      def top_left
        [left, top]
      end

      # x,y coordinates of top right corner.
      #
      # @return [Array(Float, Float)]
      def top_right
        [right, top]
      end

      # x,y coordinates of bottom left corner.
      #
      # @return [Array(Float, Float)]
      def bottom_left
        [left, bottom]
      end

      # x,y coordinates of bottom right corner.
      #
      # @return [Array(Float, Float)]
      def bottom_right
        [right, bottom]
      end

      # Creates a standard bounding box based on the grid box.
      #
      # @yield
      # @return [void]
      def bounding_box(&blk)
        pdf.bounding_box(top_left, width: width, height: height, &blk)
      end

      # Drawn the box. Diagnostic method.
      #
      # @param grid_color [Color]
      # @return [void]
      def show(grid_color = 'CCCCCC')
        bounding_box do
          original_stroke_color = pdf.stroke_color

          pdf.stroke_color = grid_color
          pdf.text(name)
          pdf.stroke_bounds

          pdf.stroke_color = original_stroke_color
        end
      end

      private

      def left_box
        @left_box ||= @boxes.min_by(&:left)
      end

      def right_box
        @right_box ||= @boxes.max_by(&:right)
      end

      def top_box
        @top_box ||= @boxes.max_by(&:top)
      end

      def bottom_box
        @bottom_box ||= @boxes.min_by(&:bottom)
      end
    end

    private

    def single_box(rows, columns)
      GridBox.new(self, rows, columns)
    end

    def multi_box(box1, box2)
      MultiBox.new(self, box1, box2)
    end
  end
end

# frozen_string_literal: true

module Prawn
  # This mixin allows you to create modular Prawn code without the
  # need to create subclasses of {Prawn::Document}.
  #
  # ```ruby
  # class Greeter
  #   include Prawn::View
  #
  #   # Optional override: allows you to set document options or even use
  #   # a custom document class
  #   def document
  #     @document ||= Prawn::Document.new(page_size: 'A4')
  #   end
  #
  #   def initialize(name)
  #     @name = name
  #   end
  #
  #   def say_hello
  #     text "Hello, #{@name}!"
  #   end
  #
  #   def say_goodbye
  #     font("Courier") do
  #       text "Goodbye, #{@name}!"
  #     end
  #   end
  # end
  #
  # greeter = Greeter.new("Gregory")
  #
  # greeter.say_hello
  # greeter.say_goodbye
  #
  # greeter.save_as("greetings.pdf")
  # ```
  #
  # The short story about why you should use this mixin rather than creating
  # subclasses of `Prawn::Document` is that it helps prevent accidental
  # conflicts between your code and Prawn's code.
  #
  # Here's the slightly longer story...
  #
  # By using composition rather than inheritance under the hood, this mixin
  # allows you to keep your state separate from `Prawn::Document`'s state, and
  # also will prevent unexpected method name collisions due to late binding
  # effects.
  #
  # This mixin is mostly meant for extending Prawn's functionality with your own
  # additions, but you can also use it to replace or wrap existing Prawn
  # methods. Calling `super` will still work as expected, and alternatively you
  # can explicitly call `document.some_method` to delegate to Prawn where
  # needed.
  module View
    # @group Experimental API

    # Lazily instantiates a `Prawn::Document` object.
    #
    # You can also redefine this method in your own classes to use
    # a custom document class.
    #
    # @return [Prawn::Dcoument]
    def document
      @document ||= Prawn::Document.new
    end

    # Delegates all unhandled calls to object returned by {document} method.
    #
    # @param method_name [Symbol]
    # @param args [Array] Positional arguments.
    # @param kwargs [Hash] Keyword arguments.
    # @param block [Proc]
    def method_missing(method_name, *args, **kwargs, &block)
      return super unless document.respond_to?(method_name)

      document.public_send(method_name, *args, **kwargs, &block)
    end

    # Does this object respond to the specified message?
    #
    # @param method_name [Symbol]
    # @param _include_all [Boolean]
    # @return [Boolean]
    def respond_to_missing?(method_name, _include_all = false)
      document.respond_to?(method_name) || super
    end

    # Syntactic sugar that uses `instance_eval` under the hood to provide
    # a block-based DSL.
    #
    # @example
    #   greeter.update do
    #     say_hello
    #     say_goodbye
    #   end
    #
    # @yield
    # @return [void]
    def update(&block)
      instance_eval(&block)
    end

    # Syntatic sugar that calls `document.render_file` under the hood.
    #
    # @example
    #   greeter.save_as("greetings.pdf")
    #
    # @param filename [String]
    # @return [void]
    def save_as(filename)
      document.render_file(filename)
    end
  end
end

