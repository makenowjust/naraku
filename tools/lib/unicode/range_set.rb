# frozen_string_literal: true

module Unicode
  # A set of code points as a sorted array of non-overlapping ranges, each
  # including its end.
  class RangeSet
    def initialize(*ranges)
      @ranges = []

      ranges.each { |range| self << range }
    end

    def size
      @ranges.reduce(0) { |sum, r| sum + (r.end - r.begin + 1) }
    end

    def range_size = @ranges.size

    def empty? = size.zero?

    def ascii_only?
      @ranges.empty? || (@ranges.last.end <= 0x7F)
    end

    def ascii_8bit_only?
      @ranges.empty? || (@ranges.last.end <= 0xFF)
    end

    def <<(range)
      range = range..range unless range.is_a?(Range)
      range = range.begin..(range.end - 1) if range.exclude_end?
      return self if range.begin > range.end

      new_start = range.begin
      new_end = range.end

      insert_idx = @ranges.bsearch_index { |r| r.begin >= new_start } || @ranges.size

      start_idx = insert_idx
      if insert_idx.positive? && @ranges[insert_idx - 1].end + 1 >= new_start
        start_idx = insert_idx - 1
        new_start = [@ranges[insert_idx - 1].begin, new_start].min
      end

      end_idx = start_idx
      while end_idx < @ranges.length && @ranges[end_idx].begin <= new_end + 1
        new_end = [@ranges[end_idx].end, new_end].max
        end_idx += 1
      end

      @ranges[start_idx...end_idx] = [new_start..new_end]

      self
    end

    def delete(range)
      range = range..range unless range.is_a?(Range)
      range = range.begin..(range.end - 1) if range.exclude_end?
      return self if range.begin > range.end

      del_start = range.begin
      del_end = range.end

      start_idx = @ranges.bsearch_index { |r| r.end >= del_start }
      return self unless start_idx

      i = start_idx
      i += 1 while i < @ranges.size && @ranges[i].begin <= del_end

      (i - 1).downto(start_idx) do |idx|
        existing = @ranges[idx]

        if existing.begin < del_start && existing.end > del_end
          @ranges[idx] = (existing.begin..(del_start - 1))
          @ranges.insert(idx + 1, (del_end + 1)..existing.end)
        elsif existing.begin < del_start && existing.end >= del_start
          @ranges[idx] = (existing.begin..(del_start - 1))
        elsif existing.begin <= del_end && existing.end > del_end
          @ranges[idx] = ((del_end + 1)..existing.end)
        else
          @ranges.delete_at(idx)
        end
      end

      self
    end

    # A range is included when all of it is.
    def include?(range)
      if range.is_a?(Integer)
        found = @ranges.bsearch { |r| range <= r.end }
        return !found.nil? && found.begin <= range
      end

      range = range..range unless range.is_a?(Range)
      range = range.begin..(range.end - 1) if range.exclude_end?
      raise ArgumentError, "Invalid range: #{range}" if range.begin > range.end

      cp = range.begin
      idx = @ranges.bsearch_index { |r| cp <= r.end }
      return false unless idx

      @ranges[idx].include?(cp) && @ranges[idx].include?(range.end)
    end

    def subset_of?(other)
      each_range.all? { |r| other.include?(r) }
    end

    def |(other)
      result = self.class.new(*each_range)
      other.each_range { |r| result << r }
      result
    end

    def ~@
      result = self.class.new
      prev_end = -1

      each_range do |range|
        result << ((prev_end + 1)..(range.begin - 1)) if range.begin > prev_end + 1
        prev_end = range.end
      end

      result << ((prev_end + 1)..0x10FFFF) if prev_end < 0x10FFFF

      result
    end

    def &(other)
      ~(~self | ~other)
    end

    def -(other)
      self & ~other
    end

    def each_range(&)
      return enum_for(:each_range) unless block_given?

      @ranges.each(&)
      self
    end

    def dup
      self.class.new(*each_range)
    end
  end
end
