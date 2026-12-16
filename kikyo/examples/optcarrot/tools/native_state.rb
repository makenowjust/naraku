# frozen_string_literal: true

# Capture a reset machine with an empty cartridge. Only the fields selected
# by Kikyo are serialized. Shared devices keep their identity across cycles.
class NativeState
  NOISE_TABLES = %w[NEXT_BITS_1 NEXT_BITS_6].freeze

  def initialize(program)
    @namespaces = program.namespaces
    @references = {}.compare_by_identity
    @declarations = []
    @definitions = []
  end

  def generate
    File.binwrite('blank.nes', "NES\x1a\x01\x01".ljust(16 + 16_384 + 8192, "\0"))
    nes = Optcarrot::NES.new(['--headless', 'blank.nes'])
    nes.reset
    @pads = nes.instance_variable_get(:@pads)
    tables
    device(nes, 'machine')
    [*@declarations, *@definitions, initializer].join("\n")
  ensure
    nes&.dispose
  end

  private

  def initializer
    maps = %i[horizontal vertical].map { |mode| "{#{Optcarrot::PPU::NMT_TABLE.fetch(mode).join(', ')}}" }
    <<~C
      oc_nes_t *oc_machine(bool vertical) {
        static const unsigned map[2][4] = {#{maps.join(', ')}};
        oc_u32_array_t **banks = machine.ppu->nmt_ref->items;
        oc_u32_array_t *memory[] = {banks[0], banks[1]};
        for (int i = 0; i < 4; i++) banks[i] = memory[map[vertical][i]];
        oc_init_tiles();
        return &machine;
      }
    C
  end

  def device(object, name)
    return @references[object] if @references.key?(object)

    ns = @namespaces.fetch(object.class.name)
    @references[object] = "&#{name}"
    @declarations << "static #{ns.c_struct} #{name};"
    fields = ns.fields.each_value.filter_map do |field|
      key = field.name.to_s
      value = object.instance_variable_get("@#{key}")
      initializer = field_value(key, value, "#{name}_#{key}")
      ".#{key} = #{initializer}" if initializer
    end
    @definitions << "static #{ns.c_struct} #{name} = {#{fields.join(', ')}};"
    "&#{name}"
  end

  def field_value(key, value, name)
    case key
    when 'prg' then array('u8', 32_768)
    when 'pads'
      return device(@pads, name) unless value

      array('pad', value.each_with_index.map { |pad, i| device(pad, "#{name}_#{i}") })
    when 'sp_map' then "&(oc_ppu_sprite_map_t){.slots = #{array('ppu_sprite_optional', value.size)}}"
    when 'sp_map_buffer' then array('ppu_sprite', Array.new(value.size, '&(oc_ppu_sprite_t){0}'))
    when 'nmt_ref' then array('u32_array', [array('u32', value.first), array('u32', value.last), 'NULL', 'NULL'])
    when 'output_pixels', 'buffer', 'output'
      return value if value.is_a?(Integer)

      capacity = key == 'output_pixels' ? 256 * 240 : 44_100 / 60
      "&(oc_buffer_t){.items = #{array('i32', capacity)}}"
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
    "&(oc_#{type}_array_t){(#{element}[#{size}]){#{items}}, #{size}, #{size}}"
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
    @definitions << "static void oc_init_tiles(void) { #{copies.join(' ')} }"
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
