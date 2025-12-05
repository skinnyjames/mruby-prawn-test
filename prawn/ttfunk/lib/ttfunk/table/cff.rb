# frozen_string_literal: true
      
      require_relative './cff/header'
      require_relative './cff/index'
require_relative './cff/charset'
      require_relative './cff/charsets'
      require_relative './cff/charstring'
      require_relative './cff/charstrings_index'
      require_relative './cff/dict'
      require_relative './cff/encoding'
      require_relative './cff/encodings'
      require_relative './cff/fd_selector'
      require_relative './cff/font_dict'
      require_relative './cff/font_index'

      require_relative './cff/one_based_index'
      require_relative './cff/path'
      require_relative './cff/private_dict'
      require_relative './cff/subr_index'
      require_relative './cff/top_dict'
      require_relative './cff/top_index'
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
