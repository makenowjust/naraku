# frozen_string_literal: true

# Record registrations in reset order, including entries overwritten by ROM.
# The compiled CPU builds its own address tables from these calls.
class RegisterMap
  attr_reader :handlers, :name, :fallback

  def self.capture(nes)
    cpu = nes.cpu
    reads = new('read_handler', cpu.method(:peek_nop))
    writes = new('write_handler', Optcarrot::CPU.method(:poke_nop))
    prg = nes.instance_variable_get(:@rom).instance_variable_get(:@prg_ref)
    arrays = {}.compare_by_identity
    arrays[prg] = Kikyo::Project::ArrayReader.new(prg, element: :u8, offset: 0x8000)
    arrays[cpu.ram] = Kikyo::Project::ArrayReader.new(cpu.ram, element: :u32)
    setter = cpu.ram.method(:[]=)
    writer = Kikyo::Project::ArrayWriter.new(setter, element: :u32)
    calls = []
    trace = TracePoint.new(:call) do |event|
      next unless event.method_id == :add_mappings && event.self.equal?(cpu)

      args = event.binding
      addr, peek, poke = %i[addr peek poke].map { args.local_variable_get(it) }
      addr = addr.step(addr) if addr.is_a?(Integer)
      addr = addr.step(1) if addr.is_a?(Range)
      unless addr.is_a?(Enumerator::ArithmeticSequence) && addr.step.positive? &&
             addr.size.positive? && addr.first >= 0 && addr.last < 65_536
        raise "unsupported bus addresses #{addr.inspect}"
      end

      poke = writer if poke == setter
      calls << [addr, reads.index(arrays.fetch(peek, peek)), poke && writes.index(poke)]
    end
    trace.enable { nes.reset }
    writes.index(writes.fallback)
    [{ fetch: reads, store: writes }, calls]
  end

  def initialize(name, fallback)
    @name = name
    @fallback = fallback
    @handlers = []
  end

  def index(handler)
    handlers.index(handler) || (handlers.push(handler).size - 1)
  end
end
