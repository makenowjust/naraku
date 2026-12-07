# frozen_string_literal: true

module Unicode
  # A three-stage table of an integer value per key, for a lookup with a
  # constant number of reads (as fast as Onigmo's tables). Equal blocks are
  # shared, and the sizes of the blocks are chosen to make the tables the
  # smallest.
  class Trie
    CODE_LIMIT = 0x110000

    attr_reader :b2, :b3, :stage1, :stage2, :stage3

    # `value_bytes` is the size of an entry of the third stage when the caller
    # emits it as other values, for the choice of the sizes of the blocks.
    def initialize(values, default: 0, limit: CODE_LIMIT, value_bytes: nil)
      dense = Array.new(limit, default)
      values.each { |code, value| dense[code] = value }
      @dense = dense

      best = nil
      (2..8).each do |b3|
        stage3, refs3 = share_blocks(dense, 1 << b3)
        (2..8).each do |b2|
          next if limit % (1 << (b2 + b3)) != 0

          stage2, refs2 = share_blocks(refs3, 1 << b2)
          size = (value_bytes ? stage3.size * value_bytes : bytes(stage3)) + bytes(stage2) + bytes(refs2)
          best = [size, b2, b3, refs2, stage2, stage3] if best.nil? || size < best[0]
        end
      end
      _, @b2, @b3, @stage1, @stage2, @stage3 = best
    end

    def size = bytes(@stage1) + bytes(@stage2) + bytes(@stage3)

    def lookup(code)
      @stage3[@stage2[@stage1[code >> (@b2 + @b3)] + ((code >> @b3) & ((1 << @b2) - 1))] + (code & ((1 << @b3) - 1))]
    end

    def emit(io, name, function)
      emit_tables(io, name, linkage: 'static ')
      emit_lookup(io, name, function)
    end

    def stage_type(i) = c_type([@stage1, @stage2, @stage3].fetch(i - 1))

    def emit_tables(io, name, linkage: '', stages: 1..3)
      { 1 => @stage1, 2 => @stage2, 3 => @stage3 }.slice(*stages).each do |i, array|
        io.puts "#{linkage}const #{c_type(array)} #{name}_STAGE#{i}[] = {"
        array.each_slice(16) { |slice| io.puts "  #{slice.join(', ')}," }
        io.puts '};'
        io.puts
      end
    end

    def emit_lookup(io, name, function)
      io.puts "static inline #{c_type(@stage3)} #{function}(uint32_t code) {"
      io.puts "  return #{name}_STAGE3[#{name}_STAGE2[#{name}_STAGE1[code >> #{@b2 + @b3}] + " \
              "((code >> #{@b3}) & #{(1 << @b2) - 1})] + (code & #{(1 << @b3) - 1})];"
      io.puts '}'
    end

    private

    # Returns the concatenated distinct blocks of `n` and the offset of each
    # block of `array`.
    def share_blocks(array, n)
      offsets = {}
      blocks = []
      refs = array.each_slice(n).map do |block|
        offsets[block] ||= begin
          offset = blocks.size
          blocks.concat(block)
          offset
        end
      end
      [blocks, refs]
    end

    def bytes(array) = array.size * c_size(array.max)

    def c_size(max)
      if max < 0x100 then 1
      elsif max < 0x10000 then 2
      else 4
      end
    end

    def c_type(array) = "uint#{c_size(array.max) * 8}_t"
  end
end
