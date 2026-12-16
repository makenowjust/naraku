# frozen_string_literal: true

require_relative 'background'

# Capture a reset machine with an empty cartridge. Only the fields selected
# by Kikyo are serialized. Shared devices keep their identity across cycles.
class NativeState
  def initialize(program, maps)
    @maps = maps
    @namespaces = program.namespaces
    @references = {}.compare_by_identity
    @graph = Kikyo::CCode::ObjectGraph.new(program)
    @fields = []
    @setup = []
    @resets = []
    @definitions = []
  end

  def generate(nes)
    @pads = nes.instance_variable_get(:@pads)
    @background = Background.new(nes.ppu)
    @definitions << @background.declarations
    device(nes, 'machine')
    @fields << 'background_t background;'
    [*@definitions, *@graph.definitions, initializer].join("\n")
  end

  private

  def initializer
    maps = %i[horizontal vertical].map { |mode| "{#{Optcarrot::PPU::NMT_TABLE.fetch(mode).join(', ')}}" }
    <<~C
      typedef struct {
        #{(@fields + @graph.fields).join("\n  ")}
      } oc_state_t;

      _Static_assert(offsetof(oc_state_t, machine) == 0, "TypedData points to the embedded NES");
      size_t oc_state_size(void) { return sizeof(oc_state_t); }

      static oc_nes_t *oc_reset(void *storage, bool vertical) {
        oc_state_t *state = storage;
        memset(state, 0, sizeof(*state));
        #{(@graph.setup + @setup).join("\n  ")}
        #{@resets.join("\n  ")}
        static const unsigned map[2][4] = {#{maps.join(', ')}};
        oc_u32_array_t **banks = state->machine.ppu->nmt_ref->items;
        oc_u32_array_t *memory[] = {banks[0], banks[1]};
        for (int i = 0; i < 4; i++) banks[i] = memory[map[vertical][i]];
        init_background(state->machine.ppu, &state->background, vertical);
        return &state->machine;
      }
    C
  end

  def device(object, name)
    return @references[object] if @references.key?(object)

    ns = @namespaces.fetch(object.class.name)
    @references[object] = "&state->#{name}"
    @fields << "#{ns.c_struct} #{name};"
    if object.is_a?(Optcarrot::PPU)
      banks = object.instance_variable_get(:@nmt_mem)
      @banks = @graph.store([*banks, *banks], ns.fields.fetch(:nmt_ref).type)
      @background.bind(@graph, ns, banks)
    end
    # Channel resets also reset their own envelopes and length counters.
    return @references.fetch(object) if object.is_a?(Optcarrot::APU::Envelope) || object.is_a?(Optcarrot::APU::LengthCounter)

    reset = case object
            when Optcarrot::Pad then ns.methods.fetch(:initialize)
            when Optcarrot::APU::Oscillator, Optcarrot::APU::DMC, Optcarrot::APU::Mixer then ns.methods.fetch(:reset)
            end
    fields = ns.fields.each_value.filter_map do |field|
      # The translated channel resets keep the configured frequency
      # scale and device pointers, then initialize their own registers.
      next if reset && !field.type.is_a?(Kikyo::Types::Instance) && !%i[rate fixed].include?(field.name)

      key = field.name.to_s
      value = object.instance_variable_get("@#{key}")
      initializer = field_value(key, value, "#{name}_#{key}", field.type)
      ".#{key} = #{initializer}" if initializer
    end
    @setup << "state->#{name} = (#{ns.c_struct}){#{fields.join(', ')}};" unless fields.empty?
    @resets << "#{reset.c_name}(&state->#{name});" if reset
    @references.fetch(object)
  end

  def member(type, init = nil)
    name = "storage_#{@fields.size}"
    @fields << "#{type} #{name};"
    @setup << "state->#{name} = (#{type}){#{init}};" if init
    "&state->#{name}"
  end

  def bus_map(map, name)
    ns = @namespaces.fetch("Optcarrot::CPU::#{map.name}")
    type = ns.fields.fetch(:handlers).type.elem
    count = map.handlers.size
    @fields << "#{type.c} #{name}_handlers[#{count}];"
    variants = type.variants.to_h { [it.key, it] }
    map.handlers.each_with_index do |handler, i|
      variant = variants.fetch(Kikyo::Types::MethodTarget.key(handler))
      bound = variant.singleton ? 'NULL' : device(handler.receiver, "#{name}_device_#{i}")
      tag = type.tag.constant(type.symbol_of(variant))
      @setup << "state->#{name}_handlers[#{i}] = (#{type.c}){#{tag}, {.#{type.member_of(variant)} = #{bound}}};"
    end
    handlers = member("#{type.stem}_array_t", "state->#{name}_handlers, #{count}, #{count}")
    @definitions << "static uint8_t #{name}_indices[] = {#{map.indices.join(',')}};"
    indices = member('oc_u8_array_t', "#{name}_indices, 65536, 65536")
    member(ns.c_struct, ".indices = #{indices}, .handlers = #{handlers}")
  end

  def field_value(key, value, name, type)
    case key
    when 'fetch', 'store' then bus_map(@maps.fetch(key.to_sym), name)
    when 'fps_history' then member('oc_history_t')
    when 'prg'
      @fields << 'uint8_t prg[32768];'
      member('oc_u8_array_t', 'state->prg, 32768, 32768')
    when 'pads'
      return device(@pads, name) unless value.is_a?(Array)

      value.each_with_index { |pad, i| @graph.bind(pad, type.elem, device(pad, "#{name}_#{i}")) }
      @graph.store(value, type)
    when 'sp_map' then bounded_array('ppu_sprite_optional', 'oc_ppu_sprite_t*', value.size)
    when 'nmt_ref' then @banks
    when 'name_lut', 'attr_lut', 'lut_update' then @graph.store(@background.fetch(key), type)
    when 'output_pixels', 'buffer', 'output'
      return value if value.is_a?(Integer)

      capacity = key == 'output_pixels' ? 256 * 240 : 44_100 / 60
      bounded_array('i32', 'int32_t', capacity)
    else
      case value
      when Integer, true, false, nil then value&.to_s
      when Array then @graph.store(value, type)
      else device(value, name)
      end
    end
  end

  def bounded_array(type, elem, capacity)
    name = "items_#{@fields.size}"
    @fields << "#{elem} #{name}[#{capacity}];"
    member("oc_#{type}_bounded_array_t", ".items = state->#{name}, .cap = #{capacity}")
  end
end
