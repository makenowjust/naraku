# frozen_string_literal: true

module Optcarrot
  class PPU
    # The four logical nametables alias two physical banks on NROM.
    class Bank
      # @rbs @bytes: Array[u32]
      attr_reader :id #: u32

      #: (u32 index) -> u32
      def [](index) = @bytes[index]

      #: (u32 index, u32 data) -> void
      def []=(index, data)
        @bytes[index] = data
      end
    end

    class UpdateTable
      # @rbs @banks: Array[Array[updates]]

      #: (Bank bank) -> Array[updates]
      def [](bank) = @banks[bank.id]
    end

    # @kikyo fields: address tiles shift
    class Attribute
      # @rbs @address: u32
      # @rbs @tiles: Array[tile]
      # @rbs @shift: u32
    end

    class AttributeTable
      # @rbs @indices: Array[u16]
      # @rbs @entries: Array[Attribute]

      #: (u32 index) -> attribute_row
      def [](index)
        entry = @entries[@indices[index]]
        [entry[0], entry[1], entry[2]]
      end
    end
  end
end
