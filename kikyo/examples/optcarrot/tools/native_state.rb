# frozen_string_literal: true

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
  end

  def generate(nes, calls)
    @pads = nes.instance_variable_get(:@pads)
    device(nes, 'machine')
    @fields << 'oc_context_t context;'
    [*@graph.definitions, initializer(calls)].join("\n")
  end

  private

  def initializer(calls)
    registrations = calls.map do |addr, read, write|
      "{{#{addr.first}, #{addr.step}, #{addr.size}}, #{read}, #{write || -1}}"
    end
    maps = %i[horizontal vertical].map { |mode| "{#{Optcarrot::PPU::NMT_TABLE.fetch(mode).join(', ')}}" }
    <<~C
      typedef struct {
        #{(@fields + @graph.fields).join("\n  ")}
      } oc_state_t;

      _Static_assert(offsetof(oc_state_t, machine) == 0, "TypedData points to the embedded NES");
      size_t oc_state_size(void) { return sizeof(oc_state_t); }

      void oc_dispose(void *storage) {
        if (storage) oc_context_free(&((oc_state_t *)storage)->context);
      }

      static void setup_devices(oc_context_t *ctx, void *data) {
        oc_nes_t *nes = data;
        oc_cpu_t *cpu = nes->cpu;
        static const struct {
          oc_arithmetic_sequence_t addresses;
          uint8_t read;
          int16_t write;
        } calls[] = {
          #{registrations.join(",\n    ")}
        };
        for (size_t i = 0; i < sizeof(calls) / sizeof(*calls); ++i) {
          oc_cpu_add_mappings(ctx, &ctx->arenas[0], cpu, calls[i].addresses, cpu->fetch->items[calls[i].read],
            calls[i].write < 0 ? (oc_cpu_write_handler_t){0} : cpu->store->items[calls[i].write]);
        }
        oc_ppu_setup_lut(ctx, &ctx->arenas[0], nes->ppu);
      }

      static oc_nes_t *oc_reset(void *storage, bool vertical) {
        oc_state_t *state = storage;
        oc_dispose(state);
        memset(state, 0, sizeof(*state));
        #{(@graph.setup + @setup).join("\n  ")}
        #{@resets.join("\n  ")}
        static const unsigned map[2][4] = {#{maps.join(', ')}};
        oc_u32_array_t **banks = state->machine.ppu->nmt_ref->items;
        oc_u32_array_t *memory[] = {banks[0], banks[1]};
        for (int i = 0; i < 4; i++) banks[i] = memory[map[vertical][i]];
        if (oc_context_run(&state->context, setup_devices, &state->machine)) return NULL;
        return &state->machine;
      }
    C
  end

  def device(object, name)
    return @references[object] if @references.key?(object)

    ns = @namespaces.fetch(object.class.name)
    @references[object] = @graph.bind(object, Kikyo::Types::Instance.new(ns), "&state->#{name}")
    @fields << "#{ns.c_struct} #{name};"
    if object.is_a?(Optcarrot::NES)
      prg = object.instance_variable_get(:@rom).instance_variable_get(:@prg_ref)
      @fields << 'uint8_t prg[32768];'
      @graph.bind(prg, @namespaces.fetch('Optcarrot::ROM').fields.fetch(:prg_ref).type, member('oc_u8_array_t', 'state->prg, 32768, 32768'))
    end
    if object.is_a?(Optcarrot::PPU)
      banks = object.instance_variable_get(:@nmt_mem)
      @banks = @graph.store([*banks, *banks], ns.fields.fetch(:nmt_ref).type)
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

  def field_value(key, value, name, type)
    case key
    when 'fetch', 'store'
      map = @maps.fetch(key.to_sym)
      map.handlers.each_with_index do |handler, i|
        next if handler.is_a?(Kikyo::Project::ArrayBinding) || handler.receiver.is_a?(Module)

        device(handler.receiver, "#{name}_device_#{i}")
      end
      @graph.store(Kikyo::CCode::ObjectGraph::WritableIndexed.new(65_536, map.handlers, map.fallback), type)
    when 'peeks', 'pokes' then member(@graph.c_type(type))
    when 'poke_nop' then @graph.store(value, type)
    when 'fps_history' then member('oc_history_t')
    when 'pads'
      return device(@pads, name) unless value.is_a?(Array)

      value.each_with_index { |pad, i| device(pad, "#{name}_#{i}") }
      @graph.store(value, type)
    when 'sp_map' then bounded_array('ppu_sprite_optional', 'oc_ppu_sprite_t*', value.size)
    when 'nmt_ref' then @banks
    when 'lut_update', 'name_lut', 'attr_lut' then nil # Constructed by PPU#setup_lut.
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
