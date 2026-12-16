# frozen_string_literal: true

# Bind each distinct handler installed by upstream NES#reset once. A byte
# selects the bound receiver for each address, including mirrored registers.
class RegisterMap
  attr_reader :handlers, :slots, :name, :fallback

  def initialize(nes, field)
    cpu = nes.cpu
    read = field == :fetch
    @name = read ? 'read_handler' : 'write_handler'
    entries = cpu.instance_variable_get("@#{field}")
    bindings = {}.compare_by_identity
    if read
      prg = nes.instance_variable_get(:@rom).instance_variable_get(:@prg_ref)
      bindings[prg] = Kikyo::Project::ArrayReader.new(prg, element: :u8, offset: 0x8000)
      bindings[cpu.ram] = Kikyo::Project::ArrayReader.new(cpu.ram, element: :u32)
      @fallback = cpu.method(:peek_nop)
    else
      direct = entries.fetch(0)
      raise 'unexpected RAM setter' unless direct == cpu.ram.method(:[]=)

      bindings[direct] = Kikyo::Project::ArrayWriter.new(direct, element: :u32)
      @fallback = Optcarrot::CPU.method(:poke_nop)
    end
    @slots = entries.map { bindings.fetch(it, it) }
    @handlers = slots.uniq(&:object_id)
    raise "invalid #{@name}" unless slots.size == 65_536 && handlers.size <= 256
  end
end
