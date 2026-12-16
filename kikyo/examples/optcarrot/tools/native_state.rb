# frozen_string_literal: true

require_relative 'background'

# Capture a reset machine with an empty cartridge. Only the fields selected
# by Kikyo are serialized. Shared devices keep their identity across cycles.
class NativeState
  NOISE_TABLES = %w[NEXT_BITS_1 NEXT_BITS_6].freeze

  def initialize(program, maps)
    @maps = maps
    @namespaces = program.namespaces
    @references = {}.compare_by_identity
    @fields = []
    @setup = []
    @definitions = []
  end

  def generate(nes)
    @pads = nes.instance_variable_get(:@pads)
    tables
    @instance = true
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
    fields = ns.fields.each_value.filter_map do |field|
      key = field.name.to_s
      value = object.instance_variable_get("@#{key}")
      initializer = field_value(key, value, "#{name}_#{key}")
      ".#{key} = #{initializer}" if initializer
    end
    @setup << "state->#{name} = (#{ns.c_struct}){#{fields.join(', ')}};"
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
    variants = type.variants.to_h { [it.short_name, it] }
    map.handlers.each_with_index do |handler, i|
      variant = variants.fetch(handler.variant)
      ref = device(handler.device, "#{name}_device_#{i}")
      bound = member(variant.klass.c_struct, ".device = #{ref}")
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
    when 'sp_map' then member('oc_ppu_sprite_map_t', ".slots = #{array('ppu_sprite_optional', value.size)}")
    when 'sp_map_buffer' then array('ppu_sprite', Array.new(value.size) { member('oc_ppu_sprite_t') })
    when 'nmt_ref' then @banks
    when 'name_lut', 'attr_lut', 'lut_update' then nil # Wired by init_background.
    when 'output_pixels', 'buffer', 'output'
      return value if value.is_a?(Integer)

      capacity = key == 'output_pixels' ? 256 * 240 : 44_100 / 60
      member('oc_buffer_t', ".items = #{array('i32', capacity)}")
    when 'palette', 'output_color' then array('i32', value)
    when 'bg_pixels' then array('u8', value)
    when 'status' then "OC_APU_TRIANGLE_STATE_#{value.upcase}"
    else
      case value
      when Integer, true, false, nil then value&.to_s
      when Array then @references[value] || array('u32', value)
      else device(value, name)
      end
    end
  end

  def array(type, values)
    element = case type
              when 'u32' then 'uint32_t'
              when 'i32' then 'int32_t'
              when 'u8' then 'uint8_t'
              when 'ppu_sprite_optional' then 'oc_ppu_sprite_t*'
              else "oc_#{type}_t*"
              end
    size = values.is_a?(Integer) ? values : values.size
    items = values.is_a?(Integer) ? '0' : values.join(',')
    return "&(oc_#{type}_array_t){(#{element}[#{size}]){#{items}}, #{size}, #{size}}" unless @instance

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

  def tables
    rows = Optcarrot::PPU::TILE_LUT.map.with_index do |tiles, i|
      name = "tiles_#{i}"
      bytes = tiles.flatten.pack('C*')
      # Byte strings keep the C parser from processing two million integer literals.
      strings = bytes.unpack1('H*').scan(/.{1,256}/).map { |s| %("#{s.gsub(/../) { |v| "\\x#{v}" }}") }
      @definitions << "static oc_ppu_tile_t pixels_#{i}[#{tiles.size}];"
      @definitions << "static oc_ppu_tile_array_t #{name} = {pixels_#{i}, #{tiles.size}, #{tiles.size}};"
      @definitions << "static const char bytes_#{i}[] =\n#{strings.join("\n")};"
      @definitions << "_Static_assert(sizeof(bytes_#{i}) - 1 == sizeof(pixels_#{i}), \"tile layout\");"
      @references[tiles] = "&#{name}"
    end
    copies = rows.each_index.map { |i| "memcpy(pixels_#{i}, bytes_#{i}, sizeof(pixels_#{i}));" }
    @definitions << "void oc_init_tiles(void) { #{copies.join(' ')} }"
    @definitions << "oc_ppu_tile_array_array_t* const OC_PPU_TILE_LUT = #{array('ppu_tile_array', rows)};"
    positions = [0, 1].map { array('u8', Optcarrot::PPU::SP_PIXEL_POSITIONS.fetch(it)) }
    @definitions << "oc_u8_array_array_t* const OC_PPU_SP_PIXEL_POSITIONS = #{array('u8_array', positions)};"
    { OSCILLATOR_CLOCKS: Optcarrot::APU::OSCILLATOR_CLOCKS, PULSE_WAVE_FORM: Optcarrot::APU::Pulse::WAVE_FORM }.each do |name, table|
      entries = table.map { array('u32', it) }
      @definitions << "oc_u32_array_array_t* const OC_APU_#{name} = #{array('u32_array', entries)};"
    end
    NOISE_TABLES.each do |key|
      values = Optcarrot::APU::Noise.const_get(key)
      @definitions << "oc_u32_array_t* const OC_APU_NOISE_#{key} = #{array('u32', values)};"
    end
  end
end
