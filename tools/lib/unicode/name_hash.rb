# frozen_string_literal: true

module Unicode
  # A CHD perfect hash of normalized names. It must agree with the lookup in
  # `include/naraku/internal/name_hash.h`.
  #
  # The high half of the hash chooses a bucket; the displacement of the bucket,
  # mixed with the low half, chooses the slot.
  module NameHash
    MASK64 = (1 << 64) - 1
    MASK32 = (1 << 32) - 1

    module_function

    def mix(hash, word)
      hash = ((hash ^ word) * 0x9E3779B97F4A7C15) & MASK64
      hash ^ (hash >> 32)
    end

    def fmix64(hash)
      hash ^= hash >> 33
      hash = (hash * 0xFF51AFD7ED558CCD) & MASK64
      hash ^= hash >> 33
      hash = (hash * 0xC4CEB9FE1A85EC53) & MASK64
      hash ^ (hash >> 33)
    end

    def fmix32(hash)
      hash ^= hash >> 16
      hash = (hash * 0x85EBCA6B) & MASK32
      hash ^= hash >> 13
      hash = (hash * 0xC2B2AE35) & MASK32
      hash ^ (hash >> 16)
    end

    def name_hash(name)
      hash = 0
      word = 0
      name.each_byte.with_index(1) do |byte, i|
        word |= byte << (8 * ((i - 1) % 8))
        if (i % 8).zero?
          hash = mix(hash, word)
          word = 0
        end
      end
      fmix64(mix(hash, word ^ (name.bytesize << 56)))
    end

    def reduce(value, count) = (value * count) >> 32

    def slot_of(hash, displacement, slot_count)
      reduce(fmix32((hash & MASK32) ^ ((displacement * 0x9E3779B9) & MASK32)), slot_count)
    end

    # Returns [displacements, slots], or nil when some bucket has no
    # displacement.
    def displace(hashes, bucket_count, slot_count = hashes.size)
      buckets = Array.new(bucket_count) { [] }
      hashes.each { |name, hash| buckets[reduce(hash >> 32, bucket_count)] << [name, hash] }
      slots = Array.new(slot_count)
      displacements = Array.new(bucket_count, 0)
      order = (0...bucket_count).sort_by { |b| [-buckets[b].size, b] }
      order.each do |b|
        next if buckets[b].empty?

        found = (0..0xFFFF).find do |d|
          chosen = buckets[b].map { |_, hash| slot_of(hash, d, slot_count) }
          chosen.uniq.size == chosen.size && chosen.none? { slots[it] }
        end
        return nil unless found

        displacements[b] = found
        buckets[b].each { |name, hash| slots[slot_of(hash, found, slot_count)] = name }
      end
      [displacements, slots]
    end
  end
end
