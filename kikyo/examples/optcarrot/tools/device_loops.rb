# frozen_string_literal: true

require 'prism'

# Use Optcarrot's own opcode and clock tables. Keep the control flow in Ruby
# for Kikyo, replacing accesses to the shared device graph with typed C calls.
class DeviceLoops
  FLAGS = %w[any_show odd_frame sp_active sp_visible sp_zero_in_line sp_overflow sp_zero_hit vblank vblanking ppu_sync].freeze
  OBJECTS = %w[cpu ppu chr_mem sp_ram].freeze
  NUMBERS = %w[_a _pc data clk clk_target clk_frame opcode hclk hclk_target vclk io_addr io_pattern regs_oam
               sp_addr sp_latch sp_buffered sp_index sp_phase pattern_end bg_pattern_base scroll_addr_0_4 scroll_addr_5_14
               scroll_latch name_io_addr].freeze

  REGISTERS = %w[sp_latch sp_addr sp_index sp_buffered sp_zero_in_line sp_overflow
                 scroll_addr_0_4 scroll_addr_5_14 name_io_addr io_addr io_pattern
                 bg_pattern sp_active bg_enabled sp_enabled].freeze
  INPUTS = %w[any_show scanline sp_buffer sp_height sp_limit scroll_latch
              bg_pattern_base sp_map a12_monitor sp_show sp_show_edge bg_show bg_show_edge sp_visible].freeze

  def initialize(host, signatures)
    @host = host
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
    %i[bg_pixels sp_map output_color].each { @host.field(it) }
    %w[bg_enabled sp_enabled bg_show bg_show_edge sp_show sp_show_edge].each { @host.field(it, :bool) }
    @host.field(:a12_monitor, :bool)
    @host.define(:present, [:value], :bool, 'unbox(x0)')
    @host.define(:store_byte, %i[value u32 u32], :void, 'rb_ary_store(unbox(x0), x1, UINT2NUM(x2))')
    @host.call(:sync, [:u32])
    @host.call(:next_frame_clock, [:u32], method: :next_frame_clock=)
    @host.define(:byte, %i[value u32], :u32, 'rb_ary_entry(unbox(x0), x1)')
    %w[sp_buffer nmt_ref bg_pattern_lut bg_pattern_lut_fetched].each { @host.field(it) }
    %w[bg_pattern scroll_xfine].each { @host.field(it, :u32) }
    @host.call(:update_address_line)
    @host.field(:sp_height, :u32)
    @host.field(:sp_limit, :u32)
    @host.define(:phase, [:value], :value, 'rb_ivar_get(unbox(x0), rb_intern("@sp_phase"))')
    @host.define(:clear_phase, [:value], :void, 'rb_ivar_set(unbox(x0), rb_intern("@sp_phase"), Qnil)')
    <<~RUBY
      module Optcarrot
        class CPU
          def run
            device = @device
            @fetch_map = Host.fetch_map(device)
            @ram = Host.ram(device)
            @ppu_sync = Host.ppu_sync(device)
      #{indent(translate(Optcarrot::CPU), 6)}
          end
        end

        class PPU
          def run
            device = @device
            line = 0
            hclk = Host.hclk(device)
            hclk_target = Host.hclk_target(device)
      #{indent((INPUTS + REGISTERS).map { |name| "@#{name} = Host.#{name}(device)" }.join("\n"), 6)}
            make_sure_invariants
            @sp_phase = Host.present(Host.phase(device)) ? Host.sp_phase(device) : 1
            monitor = @a12_monitor
      #{indent(translate(Optcarrot::PPU), 6)}
            Host.set_hclk(device, hclk)
      #{indent(save_registers, 6)}
          end
        end
      end
    RUBY
  end

  private

  def save_registers
    fields = REGISTERS.map { |name| "Host.set_#{name}(device, @#{name})" }
    fields << "if @sp_phase == 1\n  Host.clear_phase(device)\nelse\n  Host.set_sp_phase(device, @sp_phase)\nend"
    fields.join("\n")
  end

  def translate(klass)
    @klass = klass
    source = klass::OptimizedCodeBuilder.new(0, []).build
    parsed = Prism.parse(source)
    raise parsed.errors.first.message unless parsed.success?

    body = parsed.value.statements.body.fetch(0).body.body
    # The PPU builder inlines make_sure_invariants before its clock loop.
    if klass == Optcarrot::PPU
      raise 'unexpected PPU preamble' unless body.take(2).map(&:name) == %i[@name_io_addr @bg_pattern_lut_fetched]

      body = body.drop(2)
    end
    if klass == Optcarrot::CPU
      raise 'unexpected CPU preamble' unless body.first.name == :do_clock

      return "Host.do_clock(device)\nload_registers\n#{body.drop(1).map { emit(it) }.join("\n")}"
    end
    body.map { emit(it) }.join("\n")
  end

  def indent(code, spaces = 2) = code.lines.map { (' ' * spaces) + it }.join

  def field(node)
    name = node.name.to_s.delete_prefix('@')
    return name if @klass == Optcarrot::CPU && CPUSupport::REGISTERS.include?(name)

    type =
      case name
      when *FLAGS then :bool
      when *OBJECTS then :value
      when *NUMBERS then :u32
      when 'scanline' then :i64
      else raise "unknown field #{name}"
      end
    @host.field(name, type)
    name
  end

  def emit(node)
    case node
    when Prism::StatementsNode then node.body.map { emit(it) }.join("\n")
    when Prism::BeginNode then emit(node.statements)
    when Prism::WhileNode
      body = emit(node.statements)
      condition = emit(node.predicate)
      return "loop do\n#{indent(body)}\n  break unless #{condition}\nend" if node.begin_modifier?

      "while #{condition}\n#{indent(body)}\nend"
    when Prism::CaseNode
      arms = node.conditions.map do |arm|
        "when #{arm.conditions.map(&:slice).join(', ')}\n#{indent(emit(arm.statements))}"
      end
      "case #{emit(node.predicate)}\n#{arms.join("\n")}\nend"
    when Prism::IfNode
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

  # The CPU is paused during each PPU run. Only the clock handlers change
  # these registers. Publish updates for Ruby callbacks that observe the clock.
  def read(name)
    return "@#{name}" if @klass == Optcarrot::CPU && name != 'ppu'
    return "@#{name}" if %w[chr_mem sp_ram].include?(name)
    return "@#{name}" if REGISTERS.include?(name) || INPUTS.include?(name)
    return name if %w[hclk hclk_target any_show opcode].include?(name)

    "Host.#{name}(device)"
  end

  def assign(name, expression)
    return "@#{name} = #{expression}" if @klass == Optcarrot::CPU
    return "@#{name} = #{expression}" if REGISTERS.include?(name) || name == 'sp_phase'
    return "@sp_visible = #{expression}\nHost.set_sp_visible(device, @sp_visible)" if name == 'sp_visible'
    return "@scanline = #{expression}\nHost.set_scanline(device, @scanline)" if name == 'scanline'

    # Only the A12 mapper callback reads @hclk between render operations.
    return "hclk = #{expression}\nHost.set_hclk(device, hclk) if monitor" if name == 'hclk'
    return "Host.set_#{name}(device, #{expression})" unless %w[hclk_target opcode].include?(name)

    "#{name} = #{expression}\nHost.set_#{name}(device, #{name})"
  end

  def write(node)
    name = field(node)
    return '@sp_phase = 1' if name == 'sp_phase' && node.value.is_a?(Prism::NilNode)

    return "#{emit(node.value)}\n#{assign(name, read(field(node.value)))}" if node.value.is_a?(Prism::InstanceVariableWriteNode)

    assign(name, emit(node.value))
  end

  def call(node)
    args = node.arguments&.arguments&.map { emit(it) } || []
    name = node.name
    return "@hclk = hclk\nrender_pixel" if name == :render_pixel

    if node.receiver
      receiver = emit(node.receiver)
      case name
      when :[] then return "#{receiver}[#{args.fetch(0)}]"
      when :sync then return "save_registers\nHost.sync(#{receiver}, #{args.fetch(0)})\nload_registers"
      when :next_frame_clock= then return "Host.next_frame_clock(#{receiver}, #{args.fetch(0)})"
      when :! then return "!#{receiver}"
      when :/
        # Every sprite buffer index is a non-negative half-clock offset.
        raise node.slice unless args == ['2']

        return "Optcarrot.half_clock(#{receiver})"
      else return "(#{receiver} #{name} #{args.fetch(0)})"
      end
    end

    return "#{name}(#{args.join(', ')})" if @native.fetch(@klass).include?(name)

    params = args.map { %w[true false].include?(it) ? :bool : :u32 }
    result = %i[fetch open_sprite].include?(name) ? :u32 : :void
    @host.call(name, params, result)
    code = "Host.#{name}(#{['device', *args].join(', ')})"
    return "save_registers\n#{code}\nload_registers" if @klass == Optcarrot::CPU

    # vblank_0 and vblank_1 move the clock. boot and vblank_2 return immediately.
    case name.to_s
    when 'boot', 'vblank_2' then code = "#{save_registers}\n#{code}" if @klass == Optcarrot::PPU
    when 'vblank_0', 'vblank_1'
      code += "\nhclk = Host.hclk(device)"
      code += "\n@sp_active = false\n@sp_visible = false" if name.to_s == 'vblank_1'
    when 'load_sprite', 'load_extended_sprites'
      code = <<~RUBY.chomp
        Host.set_sp_buffered(device, @sp_buffered)
        Host.set_sp_zero_in_line(device, @sp_zero_in_line)
        Host.set_sp_enabled(device, @sp_enabled)
        Host.set_sp_active(device, @sp_active)
        #{code}
        @sp_active = Host.sp_active(device)
        @sp_visible = Host.sp_visible(device)
      RUBY
    end
    code
  end
end
