# frozen_string_literal: true

# Bind each distinct handler installed by upstream NES#reset once. A byte
# selects the bound receiver for each address, including mirrored registers.
class RegisterMap
  Handler = Data.define(:receiver, :name)

  attr_reader :handlers, :slots, :name, :fallback

  def initialize(nes, field)
    cpu = nes.cpu
    read = field == :fetch
    @name = read ? 'read_handler' : 'write_handler'
    prg = nes.instance_variable_get(:@rom).instance_variable_get(:@prg_ref)
    direct = cpu.ram.method(:[]=)
    unused = Optcarrot::CPU.method(:poke_nop)
    targets = {}
    cartridge = Handler.new(cpu, :cartridge_fetch)
    read_ram = cpu.method(:peek_ram)
    write_ram = cpu.method(:poke_ram)
    @slots = cpu.instance_variable_get("@#{field}").map do |entry|
      # Direct RAM and its mirrors share the upstream modulo operation.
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

  def self.support
    <<~RUBY
      module Optcarrot
        class CPU
          #: (u32 addr) -> u32
          def cartridge_fetch(addr) = @prg[addr & 0x7fff]
        end
      end
    RUBY
  end
end
