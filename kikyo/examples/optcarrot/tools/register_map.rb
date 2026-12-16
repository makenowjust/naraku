# frozen_string_literal: true

# Bind each distinct handler installed by upstream NES#reset once. A byte
# selects the bound receiver for each address, including mirrored registers.
class RegisterMap
  Handler = Data.define(:device, :operation) do
    def variant
      device.class.name.delete_prefix('Optcarrot::').delete(':') + operation.to_s.split('_').map(&:capitalize).join
    end
  end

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
    @handlers = ids.keys.map do |key|
      if key == :cartridge_fetch then Handler.new(cpu, key)
      elsif key == unused then Handler.new(cpu, :poke_nop)
      else Handler.new(key.receiver, key.name)
      end
    end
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
    # Pulse channels have separate receivers but share the same method bodies.
    variants = handlers.uniq(&:variant)
    adapters = variants.map { adapter(it) }.join
    <<~RUBY
      class #{name}
        # @rbs!
        #   type handler = #{variants.map(&:variant).join(' | ')}

        # @rbs @indices: Array[u8]
        # @rbs @handlers: Array[handler]

        #: (u32 addr) -> handler
        def [](addr)
          index = addr < @indices.size ? @indices[addr] : #{@default}
          @handlers[index]
        end

      #{adapters.gsub(/^(?=.)/, '  ')}
      end
    RUBY
  end

  private

  def adapter(handler)
    args = @read ? 'addr' : 'addr, data'
    body = handler.operation == :poke_nop ? 'return' : "@device.#{handler.operation}(#{args})"
    <<~RUBY
      class #{handler.variant}
        # @rbs @device: #{handler.device.class.name}

        #: #{@read ? '(u32 addr) -> u32' : '(u32 addr, u32 data) -> void'}
        def [](#{args})
          #{body}
        end
      end
    RUBY
  end
end
