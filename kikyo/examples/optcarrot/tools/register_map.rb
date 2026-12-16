# frozen_string_literal: true

# Let each upstream device register its handlers on a recording CPU.
class RegisterMap
  def initialize
    @reads = {}
    @writes = {}
  end

  def add_mappings(addresses, read, write)
    addresses = [addresses] if addresses.is_a?(Integer)
    addresses.each do |addr|
      @reads[addr] = read
      @writes[addr] = write
    end
  end

  def io
    apu = Optcarrot::APU.new(nil, self, 44_100, 16)
    apu.reset_mapping
    audio_ports = @writes.keys
    ppu = Optcarrot::PPU.new(Optcarrot::Config.new({}), self, [])
    ppu.reset
    pads = Optcarrot::Pads.new(nil, self, apu)
    pads.reset
    receivers = { apu => '@apu', pads => '@pads' }
    reads = io_arms(@reads, ppu, 'read_port(addr)') do |_, handler|
      "#{receivers.fetch(handler.receiver)}.#{handler.name}(addr)"
    end
    writes = io_arms(@writes, ppu, 'write_port(addr, data)') do |addr, handler|
      next '@apu.write_audio(addr, data)' if audio_ports.include?(addr)

      "#{receivers.fetch(handler.receiver)}.#{handler.name}(addr, data)"
    end
    <<~RUBY
      #: (u32 addr) -> u32
      def read_io(addr)
        return @screen.read_port(addr) if addr < 0x4000
        case addr
        #{reads}
        else peek_nop(addr)
        end
      end

      #: (u32 addr, u32 data) -> void
      def write_io(addr, data)
        if addr < 0x4000
          @screen.write_port(addr, data)
          return
        end
        case addr
        #{writes}
        end
      end
    RUBY
  end

  def audio
    apu = Optcarrot::APU.new(nil, self, 44_100, 16)
    apu.reset_mapping
    receivers = apu.instance_variables.to_h { |name| [apu.instance_variable_get(name), "#{name}."] }
    receivers[apu] = ''
    arms = @writes.map do |address, write|
      target = receivers.fetch(write.receiver)
      "when 0x#{address.to_s(16)} then #{target}#{write.name}(addr, data)"
    end
    <<~RUBY
      #: (u32 addr, u32 data) -> void
      def write_audio(addr, data)
        case addr
        #{arms.join("\n  ")}
        end
      end
    RUBY
  end

  def video
    Optcarrot::PPU.new(Optcarrot::Config.new({}), self, []).reset
    <<~RUBY
      #: (u32 addr) -> u32
      def read_port(addr)
        #{dispatch(@reads) { |name| "return #{name}(addr)" }}
      end

      #: (u32 addr, u32 data) -> void
      def write_port(addr, data)
        #{dispatch(@writes) { |name| video_write(name) }}
      end
    RUBY
  end

  private

  def io_arms(map, ppu, port)
    grouped = Hash.new { |hash, key| hash[key] = [] }
    map.each do |addr, handler|
      next if addr < 0x4000

      call = handler.receiver.equal?(ppu) ? "@screen.#{port}" : yield(addr, handler)
      grouped[call] << "0x#{addr.to_s(16)}"
    end
    grouped.map { |call, addresses| "when #{addresses.join(', ')} then #{call}" }.join("\n  ")
  end

  # Compress the complete mirror window, retaining any exceptional addresses.
  def dispatch(map)
    handlers = (0x2000..0x2007).map { map.fetch(it) }
    raise 'incomplete PPU register window' unless (0x2000..0x3fff).all? { map.key?(it) }

    lines = []
    map.each do |addr, handler|
      next if addr < 0x4000 && handler == handlers[addr & 7]

      lines << "if addr == 0x#{addr.to_s(16)}" << "  #{yield(handler.name)}"
      lines << '  return' if map.equal?(@writes)
      lines << 'end'
    end
    lines << 'case addr & 7'
    handlers.each_with_index do |handler, i|
      lines << (i == 7 ? 'else' : "when #{i}") << "  #{yield(handler.name)}"
    end
    (lines << 'end').join("\n  ")
  end

  # A DMA may synchronize the PPU between individual OAM writes.
  def video_write(name)
    dirty = %i[poke_2004 poke_4014].include?(name) ? "@oam_dirty = true\n    " : ''
    "#{dirty}#{name}(addr, data)"
  end
end
