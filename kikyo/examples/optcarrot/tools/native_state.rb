# frozen_string_literal: true

require_relative 'background'

# Capture a reset machine with an empty cartridge. Only the fields selected
# by Kikyo are serialized. Shared devices keep their identity across cycles.
class NativeState
  def initialize(program, maps)
    @maps = maps
    @namespaces = program.namespaces
    @references = {}.compare_by_identity
    program.tables.each do |table|
      original = Object.const_get(table.namespace.name).const_get(table.name)
      bind_table(original, table.c, table.type)
    end
    @fields = []
    @setup = []
    @resets = []
    @definitions = []
  end

  def generate(nes)
    @pads = nes.instance_variable_get(:@pads)
    @definitions << Background.new(nes.ppu).declarations
    device(nes, 'machine')
    @fields << 'background_t background;'
    [*@definitions, initializer].join("\n")
  end

  private

  def initializer
    maps = %i[horizontal vertical].map { |mode| "{#{Optcarrot::PPU::NMT_TABLE.fetch(mode).join(', ')}}" }
    <<~C
      typedef struct {
        #{@fields.join("\n  ")}
      } oc_state_t;

      _Static_assert(offsetof(oc_state_t, machine) == 0, "TypedData points to the embedded NES");
      size_t oc_state_size(void) { return sizeof(oc_state_t); }

      static oc_nes_t *oc_reset(void *storage, bool vertical) {
        oc_state_t *state = storage;
        memset(state, 0, sizeof(*state));
        #{@setup.join("\n  ")}
        #{@resets.join("\n  ")}
        static const unsigned map[2][4] = {#{maps.join(', ')}};
        oc_ppu_bank_t **banks = state->machine.ppu->nmt_ref->items;
        oc_ppu_bank_t *memory[] = {banks[0], banks[1]};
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
      physical = banks.map.with_index { |bank, id| member('oc_ppu_bank_t', ".bytes = #{array('u32', bank)}, .id = #{id}") }
      @banks = array('ppu_bank', [*physical, 'NULL', 'NULL'])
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
      initializer = field_value(key, value, "#{name}_#{key}")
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

  def field_value(key, value, name)
    case key
    when 'fetch', 'store' then bus_map(@maps.fetch(key.to_sym), name)
    when 'fps_history' then member('oc_history_t')
    when 'prg' then array('u8', 32_768)
    when 'pads'
      return device(@pads, name) unless value.is_a?(Array)

      array('pad', value.each_with_index.map { |pad, i| device(pad, "#{name}_#{i}") })
    when 'sp_map' then bounded_array('ppu_sprite_optional', 'oc_ppu_sprite_t*', value.size)
    when 'sp_map_buffer' then array('ppu_sprite', Array.new(value.size) { member('oc_ppu_sprite_t') })
    when 'nmt_ref' then @banks
    when 'name_lut', 'attr_lut', 'lut_update' then nil # Wired by init_background.
    when 'output_pixels', 'buffer', 'output'
      return value if value.is_a?(Integer)

      capacity = key == 'output_pixels' ? 256 * 240 : 44_100 / 60
      bounded_array('i32', 'int32_t', capacity)
    when 'palette', 'output_color' then array('i32', value)
    when 'bg_pixels' then array('u8', value)
    else
      case value
      when Integer, true, false, nil then value&.to_s
      when Array then @references[value] || array('u32', value)
      else device(value, name)
      end
    end
  end

  def bounded_array(type, elem, capacity)
    name = "items_#{@fields.size}"
    @fields << "#{elem} #{name}[#{capacity}];"
    member("oc_#{type}_bounded_array_t", ".items = state->#{name}, .cap = #{capacity}")
  end

  def array(type, values)
    element = case type
              when 'u32' then 'uint32_t'
              when 'i32' then 'int32_t'
              when 'u8' then 'uint8_t'
              else "oc_#{type}_t*"
              end
    size = values.is_a?(Integer) ? values : values.size
    items = values.is_a?(Integer) ? '0' : values.join(',')
    name = "items_#{@fields.size}"
    @fields << "#{element} #{name}[#{size}];"
    if values.is_a?(Array) && element.end_with?('*')
      values.each_with_index { |item, i| @setup << "state->#{name}[#{i}] = #{item};" unless item == 'NULL' }
    elsif values.is_a?(Array) && values.any?(&:nonzero?)
      @definitions << "static const #{element} initial_#{name}[#{size}] = {#{items}};"
      @setup << "memcpy(state->#{name}, initial_#{name}, sizeof(state->#{name}));"
    end
    member("oc_#{type}_array_t", "state->#{name}, #{size}, #{size}")
  end

  # A reset field can point into a shared constant table.
  def bind_table(value, reference, type)
    return unless value.is_a?(Array) && type.is_a?(Kikyo::Types::Array)

    @references[value] = reference
    return unless type.elem.is_a?(Kikyo::Types::Array)

    value.each_with_index { |row, i| bind_table(row, "#{reference}->items[#{i}]", type.elem) }
  end
end
