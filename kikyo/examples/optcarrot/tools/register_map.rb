# frozen_string_literal: true

# Bind each distinct handler installed by upstream NES#reset once. A byte
# selects the bound receiver for each address, including mirrored registers.
class RegisterMap
  Handler = Data.define(:receiver, :name)

  attr_reader :handlers, :indices, :name

  def initialize(nes, field)
    cpu = nes.cpu
    @read = field == :fetch
    @name = @read ? 'ReadMap' : 'WriteMap'
    prg = nes.instance_variable_get(:@rom).instance_variable_get(:@prg_ref)
    direct = cpu.ram.method(:[]=)
    unused = Optcarrot::CPU.method(:poke_nop)
    ids = {}
    read_ram = cpu.method(:peek_ram)
    write_ram = cpu.method(:poke_ram)
    @indices = cpu.instance_variable_get("@#{field}").map do |entry|
      # Direct RAM and its mirrors share the upstream modulo operation.
      key = if entry.equal?(cpu.ram) then read_ram
            elsif entry.equal?(prg) then :cartridge_fetch
            elsif entry == direct then write_ram
            else entry
            end
      ids[key] ||= ids.size
    end
    @handlers = ids.keys.map { |key| key == :cartridge_fetch ? Handler.new(cpu, key) : key }
    @default = ids.fetch(@read ? cpu.method(:peek_nop) : unused)
    raise "invalid #{@name}" unless indices.size == 65_536 && handlers.size <= 256
  end

  def self.support(maps)
    <<~RUBY
      module Optcarrot
        class CPU
          #: (u32 addr) -> u32
          def cartridge_fetch(addr) = @prg[addr & 0x7fff]
      #{maps.values.map(&:source).join.gsub(/^(?=.)/, '    ')}
        end
      end
    RUBY
  end

  def source
    <<~RUBY
      class #{name}
        # @rbs @indices: Array[u8]
        # @rbs @handlers: Array[handler]

        #: (u32 addr) -> handler
        def [](addr)
          index = addr < @indices.size ? @indices[addr] : #{@default}
          @handlers[index]
        end
      end
    RUBY
  end
end
