# frozen_string_literal: true

# Bind each distinct handler installed by upstream NES#reset once. A byte
# selects the bound receiver for each address, including mirrored registers.
class RegisterMap
  attr_reader :handlers, :slots, :name, :fallback

  def initialize(nes, field)
    cpu = nes.cpu
    read = field == :fetch
    @name = read ? 'read_handler' : 'write_handler'
    prg = nes.instance_variable_get(:@rom).instance_variable_get(:@prg_ref)
    direct = cpu.ram.method(:[]=)
    unused = Optcarrot::CPU.method(:poke_nop)
    targets = {}
    cartridge = Kikyo::Project::ArrayReader.new(prg, element: :u8, offset: 0x8000)
    read_ram = Kikyo::Project::ArrayReader.new(cpu.ram, element: :u32)
    write_ram = cpu.method(:poke_ram)
    @slots = cpu.instance_variable_get("@#{field}").map do |entry|
      # Direct writes and mirrors use the same upstream RAM setter.
      key = if entry.equal?(cpu.ram) then read_ram
            elsif entry.equal?(prg) then cartridge
            elsif entry == direct then write_ram
            else entry
            end
      targets[key] ||= key
    end
    @handlers = targets.values
    @fallback = targets.fetch(read ? cpu.method(:peek_nop) : unused)
    raise "invalid #{@name}" unless slots.size == 65_536 && handlers.size <= 256
  end
end
