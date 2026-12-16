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

  SPRITE_FIELDS = %w[sp_latch sp_addr sp_phase sp_index sp_buffered sp_zero_in_line sp_overflow].freeze

  SPRITE_REGISTERS = (SPRITE_FIELDS - %w[sp_phase]).freeze

  def initialize(host)
    @host = host
  end

  def generate
    %i[bg_pixels sp_map output_color].each { @host.field(it) }
    @host.field(:bg_enabled, :bool)
    @host.field(:a12_monitor, :bool)
    @host.define(:present, [:value], :bool, 'unbox(x0)')
    @host.define(:store_byte, %i[value u32 u32], :void, 'rb_ary_store(unbox(x0), x1, UINT2NUM(x2))')
    @host.define(:append, %i[value value], :void, 'rb_ary_push(unbox(x0), unbox(x1))')
    @host.call(:sync, [:u32])
    @host.call(:next_frame_clock, [:u32], method: :next_frame_clock=)
    @host.call(:make_sure_invariants)
    @host.define(:byte, %i[value u32], :u32, 'rb_ary_entry(unbox(x0), x1)')
    @host.field(:sp_buffer)
    @host.field(:sp_height, :u32)
    @host.field(:sp_limit, :u32)
    @host.define(:phase, [:value], :value, 'rb_ivar_get(unbox(x0), rb_intern("@sp_phase"))')
    @host.define(:clear_phase, [:value], :void, 'rb_ivar_set(unbox(x0), rb_intern("@sp_phase"), Qnil)')
    <<~RUBY
      module Optcarrot
        class CPU
          def run
            device = @device
      #{indent(translate(Optcarrot::CPU), 6)}
          end
        end

        class PPU
          def run
            device = @device
            Host.make_sure_invariants(device)
            line = 0
            hclk = Host.hclk(device)
            hclk_target = Host.hclk_target(device)
            @any_show = Host.any_show(device)
            @scanline = Host.scanline(device)
            @sp_buffer = Host.sp_buffer(device)
            @sp_ram = Host.sp_ram(device)
            @sp_height = Host.sp_height(device)
            @sp_limit = Host.sp_limit(device)
      #{indent(SPRITE_REGISTERS.map { |name| "@#{name} = Host.#{name}(device)" }.join("\n"), 6)}
            @sp_phase = Host.present(Host.phase(device)) ? Host.sp_phase(device) : 1
            any_show = @any_show
            monitor = Host.a12_monitor(device)
            bg_enabled = Host.bg_enabled(device)
            sp_active = Host.sp_active(device)
            background = Host.bg_pixels(device)
            sprites = Host.sp_map(device)
            colors = Host.output_color(device)
            output = Host.output_pixels(device)
      #{indent(translate(Optcarrot::PPU), 6)}
            Host.set_hclk(device, hclk)
      #{indent(save_sprites, 6)}
          end
        end
      end
    RUBY
  end

  private

  def save_sprites
    fields = SPRITE_REGISTERS.map { |name| "Host.set_#{name}(device, @#{name})" }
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
    body.map { emit(it) }.join("\n")
  end

  def indent(code, spaces = 2) = code.lines.map { (' ' * spaces) + it }.join

  def field(node)
    name = node.name.to_s.delete_prefix('@')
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
    return "@#{name}" if SPRITE_FIELDS.include?(name) || name == 'scanline'
    return name if %w[hclk hclk_target any_show opcode].include?(name)

    "Host.#{name}(device)"
  end

  def assign(name, expression)
    return "@#{name} = #{expression}" if SPRITE_FIELDS.include?(name)
    return "@scanline = #{expression}\nHost.set_scanline(device, @scanline)" if name == 'scanline'

    # Only the A12 mapper callback reads @hclk between render operations.
    return "hclk = #{expression}\nHost.set_hclk(device, hclk) if monitor" if name == 'hclk'
    return "Host.set_#{name}(device, #{expression})" unless %w[sp_active hclk_target opcode].include?(name)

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
    return name.to_s if %i[evaluate_sprites_even evaluate_sprites_odd].include?(name)
    return 'Optcarrot.render_pixel(device, hclk, any_show, bg_enabled, sp_active, background, sprites, colors, output)' if name == :render_pixel

    if node.receiver
      receiver = emit(node.receiver)
      case name
      when :[] then return "Host.byte(#{receiver}, #{args.fetch(0)})"
      when :sync then return "Host.sync(#{receiver}, #{args.fetch(0)})"
      when :next_frame_clock= then return "Host.next_frame_clock(#{receiver}, #{args.fetch(0)})"
      when :! then return "!#{receiver}"
      when :/
        # Every sprite buffer index is a non-negative half-clock offset.
        raise node.slice unless args == ['2']

        return "Optcarrot.half_clock(#{receiver})"
      else return "(#{receiver} #{name} #{args.fetch(0)})"
      end
    end

    params = args.map { %w[true false].include?(it) ? :bool : :u32 }
    result = %i[fetch open_sprite].include?(name) ? :u32 : :void
    @host.call(name, params, result)
    code = "Host.#{name}(#{['device', *args].join(', ')})"
    # vblank_0 and vblank_1 move the clock. boot and vblank_2 return immediately.
    case name.to_s
    when 'boot', 'vblank_2' then code = "#{save_sprites}\n#{code}" if @klass == Optcarrot::PPU
    when 'vblank_0', 'vblank_1' then code += "\nhclk = Host.hclk(device)"
    when 'load_sprite', 'load_extended_sprites'
      code = "Host.set_sp_buffered(device, @sp_buffered)\nHost.set_sp_zero_in_line(device, @sp_zero_in_line)\n#{code}\nsp_active = Host.sp_active(device)"
    when 'update_enabled_flags', 'update_enabled_flags_edge'
      code += "\nbg_enabled = Host.bg_enabled(device)\nsp_active = Host.sp_active(device)"
    end
    code
  end
end
