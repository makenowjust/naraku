# frozen_string_literal: true

# Record registrations in reset order, including entries overwritten by ROM.
# The compiled CPU builds its own address tables from these calls.
class RegisterMap
  attr_reader :handlers, :name, :fallback

  def self.build(registrations, ram, prg, fallback)
    reads = new('read_handler', fallback)
    writes = new('write_handler', Optcarrot::CPU.method(:poke_nop))
    arrays = {}.compare_by_identity
    arrays[prg] = Kikyo::Project::ArrayReader.new(prg, element: :u8, offset: 0x8000)
    arrays[ram] = Kikyo::Project::ArrayReader.new(ram, element: :u32)
    setter = ram.method(:[]=)
    writer = Kikyo::Project::ArrayWriter.new(setter, element: :u32)
    registrations.each do |_, peek, poke|
      poke = writer if poke && poke.receiver.equal?(ram) && poke.name == :[]=
      reads.index(arrays.fetch(peek, peek))
      writes.index(poke) if poke
    end
    writes.index(writes.fallback)
    { fetch: reads, store: writes }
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
