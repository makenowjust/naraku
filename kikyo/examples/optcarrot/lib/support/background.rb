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

    class AttributeTable
      # @rbs @indices: Array[u16]
      # @rbs @entries: Array[attribute]

      #: (u32 index) -> attribute
      def [](index) = @entries[@indices[index]]
    end
  end
end
