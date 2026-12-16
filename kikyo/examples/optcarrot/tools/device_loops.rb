# frozen_string_literal: true

require_relative 'upstream'
require_relative 'background'

# Use Optcarrot's own opcode and clock tables. Keep the control flow in Ruby
# for Kikyo, replacing accesses to the shared device graph with typed C calls.
class DeviceLoops
  REGISTERS = %w[sp_latch sp_addr sp_index sp_buffered sp_zero_in_line sp_overflow sp_visible sp_zero_hit
                 scroll_addr_0_4 scroll_addr_5_14 name_io_addr io_addr io_pattern
                 bg_pattern sp_active bg_enabled sp_enabled scanline vclk regs_oam hclk hclk_target vblank vblanking].freeze
  INPUTS = %w[odd_frame need_nmi any_show sp_height sp_limit scroll_latch sp_base pattern_end
              bg_pattern_base bg_pattern_base_15 sp_show sp_show_edge bg_show bg_show_edge].freeze

  # CPU-side register state is shared with the renderer at synchronization points.
  PORTS = %w[io_latch io_buffer scroll_toggle scroll_latch scroll_xfine scroll_addr_0_4 scroll_addr_5_14 name_io_addr
             vram_addr_inc need_nmi sp_base bg_pattern_base bg_pattern_base_15 sp_height pattern_end
             bg_show bg_show_edge sp_show sp_show_edge any_show coloring emphasis bg_enabled sp_enabled sp_active
             regs_oam vblank vblanking sp_zero_hit sp_overflow hclk_target].freeze

  def initialize(signatures)
    @background = Background.new
    @native = { Optcarrot::CPU => [], Optcarrot::PPU => [] }
    signatures.each do |path|
      RBS::Parser.parse_signature(File.read(path)).last.each do |root|
        next unless root.name.to_s == 'Optcarrot'

        root.members.grep(RBS::AST::Declarations::Class).each do |klass|
          next unless %w[CPU PPU].include?(klass.name.to_s)

          methods = @native.fetch(Optcarrot.const_get(klass.name.name))
          klass.members.grep(RBS::AST::Members::MethodDefinition).each do |decl|
            methods << decl.name if decl.kind == :instance && decl.annotations.none? { it.string == 'kikyo:skip' }
          end
        end
      end
    end
  end

  def generate
    <<~RUBY
      module Optcarrot
        class CPU
          def run
            device = @device
            @fetch_map = Host.fetch_map(device)
            @ppu_sync = Host.ppu_sync(device)
            @apu.restore_clock if @nrom
            load_registers
            @clk_total = Host.clk_total(device)
            @screen.restore_ports if @nrom
      #{indent(translate(Optcarrot::CPU), 6)}
            @screen.save_ports if @nrom
            save_registers
            @apu.save_clock if @nrom
          end

      #{indent(bus_methods, 4)}
        end
        class PPU
      #{indent(@background.overlays, 4)}
        end

      end
    RUBY
  end

  def frame_support
    <<~RUBY
      module Optcarrot
        class NES
          #: () -> void
          def advance_devices
            cpu = Host.cpu(@device)
            ppu = Host.ppu(@device)
      #{indent(frame_calls, 6)}
          end
        end

        class PPU
      #{indent(@background.lookups, 4)}
      #{indent(RegisterMap.new.video, 4)}
          #: () -> void
          def render
            line = 0 #: u32
            make_sure_invariants
      #{indent(translate(Optcarrot::PPU), 6)}
          end

          #: () -> void
          def restore_ports
            device = @device
            @a12_state = Host.a12_state(device) if @a12_monitor
            window = Host.bg_pixels(device)
            16.times { |i| @bg_pixels[i] = Host.byte(window, i) }
      #{indent((PORTS + %w[vclk hclk scanline sp_visible sp_latch]).map { |name| "@#{name} = Host.#{name}(device)" }.join("\n"), 6)}
          end

          #: () -> void
          def save_ports
            device = @device
            Host.set_a12_state(device, @a12_state) if @a12_monitor
            publish_oam if @oam_dirty
            window = Host.bg_pixels(device)
            16.times { |i| Host.store_byte(window, i, @bg_pixels[i]) }
      #{indent(PORTS.map { |name| "Host.set_#{name}(device, @#{name})" }.join("\n"), 6)}
          end

          def restore
            device = @device
      #{indent((INPUTS + REGISTERS).map { |name| "@#{name} = Host.#{name}(device)" }.join("\n"), 6)}
            @sp_phase = Host.present(Host.phase(device)) ? Host.sp_phase(device) : nil
          end

          def save
            device = @device
      #{indent(save_registers, 6)}
          end
        end
      end
    RUBY
  end

  private

  # The driver boundary begins at the first input tick. Bind device calls
  # independently so NES#step determines their order. ROM#vsync is empty
  # on the fixed mapper, but custom mappers can override it.
  def frame_calls
    bindings = {
      '@apu.vsync' => 'Host.finish_audio(Host.apu(@device))',
      '@cpu.run' => 'Host.run(cpu)',
      '@cpu.vsync' => "if Host.nrom(cpu)\n  Host.finish_cpu(cpu)\nelse\n  Host.vsync(cpu)\nend",
      '@ppu.setup_frame' => 'Host.setup_frame(cpu, ppu)',
      '@ppu.vsync' => 'Host.finish_ppu(ppu)',
      '@rom.vsync' => 'Host.vsync(Host.rom(@device)) unless Host.nrom(cpu)',
    }
    statements = Upstream.new(Optcarrot::NES).original(:step).body.body
    first_tick = statements.index { it.slice.start_with?('@input.tick(') } or raise 'missing NES input tick'
    statements.take(first_tick).map { bindings.fetch(it.slice) }.join("\n")
  end

  def save_registers
    fields = REGISTERS.map { |name| "Host.set_#{name}(device, @#{name})" }
    fields << "phase = @sp_phase\nif phase\n  Host.set_sp_phase(device, phase)\nelse\n  Host.clear_phase(device)\nend"
    fields.join("\n")
  end

  # Preserve the upstream read order and DMA timing. Only specialize bus calls.
  def bus_methods
    @klass = Optcarrot::CPU
    source = Upstream.new(@klass)
    %i[peek16 dmc_dma].map do |name|
      method = source.original(name)
      @bus_method = name
      "def #{name}(#{method.parameters.slice})\n#{indent(emit(method.body))}\nend"
    ensure
      @bus_method = nil
    end.join("\n")
  end

  def translate(klass)
    @klass = klass
    options = klass == Optcarrot::PPU ? %i[clock_specialization fastpath] : []
    source = klass::OptimizedCodeBuilder.new(0, options).build
    parsed = Prism.parse(source)
    raise parsed.errors.first.message unless parsed.success?

    body = parsed.value.statements.body.fetch(0).body.body
    # The PPU builder inlines make_sure_invariants before its clock loop.
    if klass == Optcarrot::PPU
      raise 'unexpected PPU preamble' unless body.take(2).map(&:name) == %i[@name_io_addr @bg_pattern_lut_fetched]

      body = body.drop(2)
    end
    body.map { emit(it) }.join("\n")
  end

  def indent(code, spaces = 2) = code.lines.map { (' ' * spaces) + it }.join

  def field(node) = node.name.to_s.delete_prefix('@')

  def emit(node)
    case node
    when Prism::StatementsNode then node.body.map { emit(it) }.join("\n")
    when Prism::BeginNode then emit(node.statements)
    when Prism::WhileNode
      body = emit(node.statements)
      condition = emit(node.predicate)
      return "begin\n#{indent(body)}\nend while #{condition}" if node.begin_modifier?

      "while #{condition}\n#{indent(body)}\nend"
    when Prism::CaseNode
      arms = node.conditions.map do |arm|
        "when #{arm.conditions.map(&:slice).join(', ')}\n#{indent(emit(arm.statements))}"
      end
      "case #{emit(node.predicate)}\n#{arms.join("\n")}\nend"
    when Prism::IfNode
      return '' if !node.statements && !node.subsequent && node.predicate.is_a?(Prism::InstanceVariableReadNode)
      return '' if node.predicate.is_a?(Prism::FalseNode) # Disabled debug logging.
      return "(#{emit(node.predicate)} ? #{emit(node.statements)} : #{emit(node.subsequent.statements)})" unless node.if_keyword_loc

      other = node.subsequent ? "\nelse\n#{indent(emit(node.subsequent.statements))}" : ''
      "if #{emit(node.predicate)}\n#{indent(emit(node.statements))}#{other}\nend"
    when Prism::AndNode, Prism::OrNode then "(#{emit(node.left)} #{node.operator_loc.slice} #{emit(node.right)})"
    when Prism::ParenthesesNode then "(#{emit(node.body)})"
    when Prism::InstanceVariableReadNode then read(field(node))
    when Prism::InstanceVariableWriteNode then write(node)
    when Prism::InstanceVariableOperatorWriteNode
      name = field(node)
      assign(name, "#{read(name)} #{node.binary_operator} #{emit(node.value)}")
    when Prism::LocalVariableWriteNode then "#{node.name} = #{emit(node.value)}"
    when Prism::ConstantReadNode
      (@klass.const_defined?(node.name) ? @klass : Optcarrot).const_get(node.name).to_s
    when Prism::CallNode then call(node)
    when Prism::LocalVariableReadNode, Prism::IntegerNode, Prism::TrueNode, Prism::FalseNode, Prism::ReturnNode then node.slice
    else raise "unexpected #{node.type}: #{node.slice}"
    end
  end

  def read(name)
    return 'Host.ppu(device)' if name == 'ppu'

    "@#{name}"
  end

  def assign(name, expression) = "@#{name} = #{expression}"

  def write(node)
    name = field(node)
    return '@sp_phase = nil' if name == 'sp_phase' && node.value.is_a?(Prism::NilNode)

    return "#{emit(node.value)}\n#{assign(name, read(field(node.value)))}" if node.value.is_a?(Prism::InstanceVariableWriteNode)

    assign(name, emit(node.value))
  end

  def call(node)
    args = node.arguments&.arguments&.map { emit(it) } || []
    name = node.name

    return "cartridge_fetch(#{args.fetch(0)})" if @bus_method == :dmc_dma && !node.receiver && name == :fetch

    if @bus_method == :peek16 && name == :[] && node.receiver.is_a?(Prism::CallNode)
      lookup = node.receiver
      unless lookup.name == :[] && lookup.receiver.slice == '@fetch' && lookup.arguments.slice == node.arguments.slice
        raise "unexpected bus lookup #{node.slice}"
      end

      return "fetch(#{args.fetch(0)})"
    end

    if node.receiver
      receiver = emit(node.receiver)
      case name
      when :[] then return "#{receiver}[#{args.fetch(0)}]"
      when :sync then return "save_registers\nHost.sync(#{receiver}, #{args.fetch(0)})\nload_registers"
      when :next_frame_clock= then return "#{receiver}.next_frame_clock = #{args.fetch(0)}"
      when :! then return "!#{receiver}"
      else return "(#{receiver} #{name} #{args.fetch(0)})"
      end
    end

    return "#{name}(#{args.join(', ')})" if @native.fetch(@klass).include?(name)

    raise "untranslated #{@klass} operation #{name}"
  end
end
