# frozen_string_literal: true

# Serialize the upstream lookup tables. Only the reverse index depends on
# mirroring, since all physical banks have identical reset contents.
class Background
  def initialize(ppu)
    banks = ppu.instance_variable_get(:@nmt_mem)
    raise 'unexpected nametable banks' unless banks.size == 2 && banks.all? { it.size == 1024 }

    @reverse = %i[horizontal vertical].map do |mode|
      renderer = Optcarrot::PPU.allocate
      renderer.instance_variable_set(:@nmt_ref, banks.values_at(*Optcarrot::PPU::NMT_TABLE.fetch(mode)))
      renderer.send(:setup_lut)
      reverse = capture(renderer, banks)
      raise 'unexpected update layout' unless reverse.size == 2048 && reverse.count(&:last) == 128

      reverse
    end
  end

  def fetch(name) = @snapshot.instance_variable_get("@#{name}")

  def bind(graph, ns, banks)
    banks.each_with_index do |bank, i|
      graph.bind(fetch('lut_update').fetch(bank), ns.fields.fetch(:lut_update).type.elem, "&state->background.banks[#{i}]")
    end
  end

  def capture(renderer, banks)
    @snapshot ||= renderer
    names = renderer.instance_variable_get(:@name_lut)
    entries, indices = Kikyo::CCode::ObjectGraph.index(renderer.instance_variable_get(:@attr_lut))
    tiles = {}.compare_by_identity
    Optcarrot::PPU::TILE_LUT.each_with_index { |row, i| tiles[row] = i }
    attrs = entries.keys.map { |address, row, shift| [address, tiles.fetch(row), shift] }
    layout = [names, indices, attrs]
    @layout ||= layout
    raise 'unexpected reset layout' unless layout == @layout && attrs.size == 1024 && indices.size == 32_768
    raise 'unexpected name table' unless names.size == 65_536 && names.min >= 0 && names.max <= 0xffff

    updates = renderer.instance_variable_get(:@lut_update)
    banks.flat_map do |bank|
      updates.fetch(bank).map do |rows, refs|
        # Each shared row needs only one assignment per write.
        ids = refs&.map { entries.fetch(it) }&.uniq
        raise 'unexpected update fanout' unless rows.size == 32 && (!ids || ids.size == 8)

        [rows, ids]
      end
    end
  end

  def declarations
    rows = @reverse.map do |layout|
      layout.flat_map(&:first).transpose.map do |column|
        Kikyo::CCode::IndexBits.expression(column) or raise 'unexpected name update layout'
      end
    end
    index, fixed = rows.transpose.map { |a, b| a == b ? a : "vertical ? (#{b}) : (#{a})" }
    targets = @reverse.map { |layout| layout.filter_map(&:last).flatten.join(',') }
    offsets = @reverse.map { |layout| layout.each_index.select { layout[it].last }.join(',') }
    <<~C
      static const uint16_t attr_offsets[2][128] = {{#{offsets.join('},{')}}};
      static const uint16_t attr_targets[2][1024] = {{#{targets.join('},{')}}};
      typedef struct {
        oc_ppu_name_update_t name_targets[65536];
        oc_ppu_attribute_t *targets[1024];
        oc_ppu_attribute_array_t attr_lists[128];
        oc_ppu_name_update_array_t name_lists[2048];
        oc_ppu_updates_t updates[2048];
        oc_ppu_updates_array_t banks[2];
      } background_t;

      static void init_background(oc_ppu_t *ppu, background_t *bg, bool vertical) {
        for (unsigned i = 0; i < 65536; i++) {
          bg->name_targets[i] = (oc_ppu_name_update_t){#{index}, #{fixed}};
        }
        for (int i = 0; i < 1024; i++) bg->targets[i] = ppu->attr_lut->items[attr_targets[vertical][i]];
        for (int i = 0; i < 2048; i++) {
          bg->name_lists[i] = (oc_ppu_name_update_array_t){&bg->name_targets[32*i], 32, 32};
          bg->updates[i].names = &bg->name_lists[i];
        }
        for (int i = 0; i < 128; i++) {
          bg->attr_lists[i] = (oc_ppu_attribute_array_t){&bg->targets[8*i], 8, 8};
          bg->updates[attr_offsets[vertical][i]].attributes = &bg->attr_lists[i];
        }
        for (int i = 0; i < 2; i++) {
          bg->banks[i] = (oc_ppu_updates_array_t){&bg->updates[i*1024], 1024, 1024};
        }
      }
    C
  end
end
