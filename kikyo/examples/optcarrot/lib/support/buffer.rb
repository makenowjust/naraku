# frozen_string_literal: true

module Optcarrot
  class Buffer
    # @rbs @items: Array[i32]
    # @rbs @count: u32
    # @rbs @invalid: bool

    #: () -> void
    def clear
      @count = 0
    end

    #: () -> u32
    def size = @count

    #: (u32 index) -> i32
    def [](index) = @items[index]

    #: (i32 value) -> void
    def <<(value) = push(value)

    #: (i32 value) -> void
    def push(value)
      if @count >= @items.size
        @invalid = true
        return
      end
      @items[@count] = value
      @count += 1
    end

    #: (Buffer other) -> void
    def concat(other)
      other.size.times { |i| push(other[i]) }
    end
  end
end
