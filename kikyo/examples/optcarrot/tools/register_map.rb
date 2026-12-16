# frozen_string_literal: true

# Build one upstream NROM bus. All three dispatchers use the final handlers,
# including overrides installed by later devices during NES#reset.
class RegisterMap
  def initialize(standalone: false)
    @standalone = standalone
    @video = standalone ? '@ppu' : '@screen'
    conf = Optcarrot::Config.new({})
    @cpu = Optcarrot::CPU.new(conf)
    @apu = Optcarrot::APU.new(conf, @cpu, 44_100, 16)
    @ppu = Optcarrot::PPU.new(conf, @cpu, [])
    @pads = Optcarrot::Pads.new(conf, @cpu, @apu)
    @apu.reset_mapping
    @ppu.reset
    # ROM#reset only needs the CPU and the identity of the PRG array.
    rom = Optcarrot::ROM.allocate
    rom.instance_variable_set(:@cpu, @cpu)
    rom.instance_variable_set(:@prg_ref, :prg)
    rom.reset
    @pads.reset
    @reads = @cpu.instance_variable_get(:@fetch)
    @writes = @cpu.instance_variable_get(:@store)
    @ram_end = ram_end
    @video_end = @ram_end
    @video_end += 1 while @reads[@video_end].receiver.equal?(@ppu)
    @read_ports = ports(@reads, @cpu.method(:peek_nop))
    @write_ports = ports(@writes, Optcarrot::CPU.method(:poke_nop))
    @prg_start = @reads.index(:prg)
    raise 'unexpected PRG window' unless @prg_start && @reads.drop(@prg_start).all?(:prg)
  end

  def cpu
    <<~RUBY
      def fetch(addr)
        return peek_ram(addr) if addr < #{@ram_end}
        #{'return mapper_read(addr) unless @nrom' unless @standalone}
        return cartridge_fetch(addr) if addr >= #{@prg_start} && addr < #{@reads.size}
        return #{@video}.read_port(addr) if addr < #{@video_end}

        case addr
        #{arms(@read_ports, 'addr', 'read_port')}
        else peek_nop(addr)
        end
      end

      def store(addr, value)
        if addr < #{@ram_end}
          poke_ram(addr, value)
        #{"elsif !@nrom\n    mapper_write(addr, value)" unless @standalone}
        elsif addr < #{@video_end}
          #{@video}.write_port(addr, value)
        else
          case addr
          #{arms(@write_ports, 'addr, value', 'write_port')}
          end
        end
      end
    RUBY
  end

  def audio
    channels = {}.compare_by_identity
    @apu.instance_variables.each { |name| channels[@apu.instance_variable_get(name)] = "#{name}." }
    channels[@apu] = ''
    arms = @write_ports.filter_map do |address, write|
      next if write.receiver.equal?(@ppu) || write.receiver.equal?(@pads)

      "when 0x#{address.to_s(16)} then #{channels.fetch(write.receiver)}#{write.name}(addr, data)"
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

  # Direct RAM and its mirrors share the upstream modulo operation.
  def ram_end
    read = @cpu.method(:peek_ram)
    writes = [@cpu.ram.method(:[]=), @cpu.method(:poke_ram)]
    limit = @reads.index { |h| !h.equal?(@cpu.ram) && h != read }
    raise 'inconsistent RAM mapping' unless limit.positive? && limit == @writes.index { !writes.include?(it) }

    limit
  end

  # Only the sparse I/O ports remain after the contiguous windows.
  def ports(map, default)
    ports = {}
    (@video_end...map.size).each do |addr|
      handler = map[addr]
      ports[addr] = handler unless handler == :prg || handler == default
    end
    ports
  end

  def arms(ports, args, video_method)
    grouped = ports.keys.group_by do |addr|
      handler = ports.fetch(addr)
      if handler.receiver.equal?(@ppu) then "#{@video}.#{video_method}"
      elsif handler.receiver.equal?(@pads) then "@pads.#{handler.name}"
      elsif ports.equal?(@write_ports) then '@apu.write_audio'
      elsif handler.receiver.equal?(@apu) then "@apu.#{handler.name}"
      else raise "unknown port handler #{handler}"
      end
    end
    grouped.map do |target, addresses|
      "when #{addresses.map { "0x#{it.to_s(16)}" }.join(', ')} then #{target}(#{args})"
    end.join(ports.equal?(@write_ports) ? "\n    " : "\n  ")
  end

  # Compress the complete mirror window, retaining any exceptional addresses.
  def dispatch(map)
    handlers = map[@ram_end, 8]
    raise 'incomplete PPU register window' unless map[@ram_end...@video_end].all? { it.receiver.equal?(@ppu) }

    lines = []
    map.each_with_index do |handler, addr|
      next unless handler.is_a?(Method) && handler.receiver.equal?(@ppu)
      next if addr < @video_end && handler == handlers[addr & 7]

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
    return "#{name}(addr, data)" if @standalone

    dirty = %i[poke_2004 poke_4014].include?(name) ? "@oam_dirty = true\n    " : ''
    "#{dirty}#{name}(addr, data)"
  end
end
