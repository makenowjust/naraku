# frozen_string_literal: true

module Unicode
  # A perfect hash of normalized names (CHD, "compress, hash and displace"),
  # for the tables of the names of the properties
  # (rakelib/generators/unicode_tables.rb) and of the characters
  # (rakelib/generators/char_names.rb). The lookup in C is
  # `include/naraku/internal/name_hash.h`.
  #
  # A name is hashed by words of 8 bytes (the first byte the lowest): each
  # full word and the last one (the rest of the bytes, with the length in its
  # top byte) are mixed into the hash (`mix`), which is finished by the
  # finalizer of MurmurHash3 (`fmix64`). The high half of the hash chooses a
  # bucket; the displacement of the bucket (16 bits), mixed with the low half
  # (`fmix32`), chooses the slot. The generator chooses the displacements so
  # that every name has a slot of its own; a name looked up is then compared
  # with the name of its slot.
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

    # `(x * n) >> 32`: a number in 0...n from a number of 32 bits.
    def reduce(value, count) = (value * count) >> 32

    def slot_of(hash, displacement, slot_count)
      reduce(fmix32((hash & MASK32) ^ ((displacement * 0x9E3779B9) & MASK32)), slot_count)
    end

    # Chooses the displacements of `bucket_count` buckets for the names of
    # `hashes` (name => hash) in `slot_count` slots (at least as many as the
    # names; the others are empty): returns [displacements, slots] (the name
    # of each slot, or nil), or nil when some bucket has no displacement.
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
