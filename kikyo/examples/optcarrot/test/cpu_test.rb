# frozen_string_literal: true

require_relative 'test_helper'

class CPUTest < OptcarrotTest
  def test_instructions
    with_native_nes do |nes, native|
      cpu = nes.cpu
      # Stop the clock loop after a single instruction. Addressing modes use
      # mirrored RAM, including page crossings and zero-page wraparound.
      [0, 255].each do |seed|
        256.times do |opcode|
          cpu.ram.fill(2)
          cpu.ram[0x200, 3] = [opcode, 0x81, 2]
          state = [0x200, seed, seed, seed, seed, seed & 1, seed & 0x80, 0xfd, 4, 0,
                   0, 0, 0, 0, 0xffffffff, 0xffffffff, 0, false, 0]
          NativeNES::CPU.zip(state) { |name, value| cpu.instance_variable_set("@#{name}", value) }
          cpu.next_frame_clock = 1
          native.run_cpu(nes) do |expected, actual|
            assert_equal expected, actual, format('opcode %02x, seed %d', opcode, seed)
          end
        end
      end
    end
  end

  def test_controller_reads
    with_native_nes do |nes, native|
      pads = nes.instance_variable_get(:@pads).instance_variable_get(:@pads)
      pads[0].buttons = 0x59
      pads[1].buttons = 0xb6
      cpu = nes.cpu
      # Read once with the strobe high, then shift past the eight button bits.
      code = [0xa9, 1, 0x8d, 0x16, 0x40, 0xad, 0x16, 0x40, 0x85, 0xef, 0xa9, 0, 0x8d, 0x16, 0x40]
      20.times { |i| code.push(0xad, 0x16 + (i % 2), 0x40, 0x85, 0xc0 + i) }
      cpu.ram[0, code.size + 3] = code + [0x4c, code.size, 0]
      cpu.instance_variable_set(:@_pc, 0)
      cpu.instance_variable_set(:@clk, 0)
      cpu.next_frame_clock = 180 * Optcarrot::CPU::CLK_1
      native.run_cpu(nes) { |expected, actual| assert_equal expected, actual }
    end
  end

  # Replay the native bus tags against spies to check handler and channel identity.
  def test_bus_mapping
    nes = UPSTREAM.new(['--headless', ROM])
    cpu = nes.cpu
    nes.reset
    maps = { fetch: cpu.instance_variable_get(:@peeks).keys,
             store: cpu.instance_variable_get(:@pokes).keys.compact + [Optcarrot::CPU.method(:poke_nop)] }
    reads = cpu.instance_variable_get(:@fetch)
    writes = cpu.instance_variable_get(:@store)
    targets = Hash.new { |h, receiver| h[receiver] = Object.new }.compare_by_identity
    observed = nil
    maps.values.flatten(1).grep(Method).uniq.each do |handler|
      next if handler.receiver.equal?(cpu.ram) || handler.name == :poke_nop

      targets[handler.receiver].define_singleton_method(handler.name) { |*args| observed = [handler, args] }
    end
    memory = (0...2048).map { cpu.fetch(it) } + (32_768...65_536).map { cpu.fetch(it) }
    2048.times { |i| cpu.store(i, (i * 31) & 255) }
    memory.concat(Array.new(8192) { cpu.fetch(it) })
    assert_equal memory.pack('C*'), NativeNES.open(ROM, &:memory)
    tags = NativeNES.open(ROM) do |native_nes|
      assert_equal %i[@peeks @pokes].map { cpu.instance_variable_get(it).size }, native_nes.bus_cache_sizes
      native_nes.bus_tags
    end
    native = Optcarrot::CPU.allocate
    # Tags follow the declarations, independently of the order of CPU#add_mappings calls.
    header = File.read(File.join(NativeNES::BUILD, 'optcarrot.h'))
    %i[fetch store].each do |field|
      kind = field == :fetch ? 'READ' : 'WRITE'
      variants = header.scan(/^  OC_CPU_#{kind}_HANDLER_(\w+),/).flatten.each_with_index.to_h
      handlers = maps.fetch(field).to_h do |handler|
        if handler.is_a?(Array) || handler.receiver.equal?(cpu.ram)
          key = if handler.equal?(cpu.ram) then 'ARRAY_U32_AT_0'
                elsif handler.is_a?(Array) then 'ARRAY_OPTIONAL_U8_AT_0'
                else 'ARRAY_U32_SET_AT'
                end
          tag = variants.fetch(key)
          next [tag, ->(*args) { observed = [handler, args] }]
        end
        receiver = handler.receiver
        next [0, handler] if handler.name == :poke_nop

        owner = receiver.is_a?(Module) ? receiver : receiver.class
        tag = variants.fetch("#{owner.name.gsub('::', '_')}_#{handler.name}".upcase)
        tag |= 0x10000 if receiver.equal?(nes.apu.instance_variable_get('@pulse_1'))
        [tag, receiver.is_a?(Module) ? handler : targets[receiver].method(handler.name)]
      end
      table = tags.fetch(field).map { |tag| handlers.fetch(tag) }
      native.instance_variable_set("@#{field}", table)
    end

    unused = Optcarrot::CPU.method(:poke_nop)
    mismatch = 0x10000.times.find do |addr|
      observed = nil
      native.fetch(addr)
      next true unless observed == [reads[addr], [addr]]

      observed = nil
      native.store(addr, 42)
      write = writes[addr]
      expected = write == unused ? nil : [write, [addr, 42]]
      observed != expected
    end
    assert_nil mismatch, "first CPU bus mismatch at #{mismatch}"
    # The second byte of a word at the top of the bus falls outside the map.
    observed = nil
    native.fetch(0x10000)
    assert_equal [cpu.method(:peek_nop), [0x10000]], observed
    observed = nil
    native.store(0x10000, 42)
    assert_nil observed
  ensure
    nes&.dispose
  end
end
