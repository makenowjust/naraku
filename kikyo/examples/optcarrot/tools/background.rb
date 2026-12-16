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

  def capture(renderer, banks)
    names = renderer.instance_variable_get(:@name_lut)
    entries = {}.compare_by_identity
    indices = renderer.instance_variable_get(:@attr_lut).map { entries[it] ||= entries.size }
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
    names, indices, attrs = @layout
    rows = @reverse.map { |layout| layout.flat_map(&:first).map { |row| "{#{row.join(',')}}" }.join(',') }
    targets = @reverse.map { |layout| layout.filter_map(&:last).flatten.join(',') }
    offsets = @reverse.map { |layout| layout.each_index.select { layout[it].last }.join(',') }
    <<~C
      static const uint16_t reset_names[65536] = {#{names.join(',')}};
      static uint16_t attr_indices[32768] = {#{indices.join(',')}};
      static const uint16_t reset_attrs[1024][3] = {#{attrs.map { "{#{it.join(',')}}" }.join(',')}};
      static oc_ppu_name_update_t name_targets[2][65536] = {{#{rows.join('},{')}}};
      static const uint16_t attr_offsets[2][128] = {{#{offsets.join('},{')}}};
      static const uint16_t attr_targets[2][1024] = {{#{targets.join('},{')}}};
      typedef struct {
        uint16_t names[65536];
        oc_u16_array_t name_table, indices;
        oc_ppu_attribute_t attrs[1024];
        oc_ppu_attribute_t *entries[1024], *targets[1024];
        oc_ppu_attribute_array_t entries_array, attr_lists[128];
        oc_ppu_attribute_table_t attr_table;
        oc_ppu_name_update_array_t name_lists[2048];
        oc_ppu_updates_t updates[2048];
        oc_ppu_updates_array_t banks[2], *refs[2];
        oc_ppu_updates_array_array_t reverse;
        oc_ppu_update_table_t update_table;
      } background_t;

      static void init_background(oc_ppu_t *ppu, background_t *bg, bool vertical) {
        memcpy(bg->names, reset_names, sizeof(bg->names));
        bg->name_table = (oc_u16_array_t){bg->names, 65536, 65536};
        ppu->name_lut = &bg->name_table;
        for (int i = 0; i < 1024; i++) {
          const uint16_t *row = reset_attrs[i];
          bg->attrs[i] = (oc_ppu_attribute_t){row[0], OC_PPU_TILE_LUT->items[row[1]], row[2]};
          bg->entries[i] = &bg->attrs[i];
          bg->targets[i] = &bg->attrs[attr_targets[vertical][i]];
        }
        bg->indices = (oc_u16_array_t){attr_indices, 32768, 32768};
        bg->entries_array = (oc_ppu_attribute_array_t){bg->entries, 1024, 1024};
        bg->attr_table = (oc_ppu_attribute_table_t){&bg->indices, &bg->entries_array};
        ppu->attr_lut = &bg->attr_table;

        for (int i = 0; i < 2048; i++) {
          bg->name_lists[i] = (oc_ppu_name_update_array_t){&name_targets[vertical][32*i], 32, 32};
          bg->updates[i].names = &bg->name_lists[i];
        }
        for (int i = 0; i < 128; i++) {
          bg->attr_lists[i] = (oc_ppu_attribute_array_t){&bg->targets[8*i], 8, 8};
          bg->updates[attr_offsets[vertical][i]].attributes = &bg->attr_lists[i];
        }
        for (int i = 0; i < 2; i++) {
          bg->banks[i] = (oc_ppu_updates_array_t){&bg->updates[i*1024], 1024, 1024};
          bg->refs[i] = &bg->banks[i];
        }
        bg->reverse = (oc_ppu_updates_array_array_t){bg->refs, 2, 2};
        bg->update_table.banks = &bg->reverse;
        ppu->lut_update = &bg->update_table;
      }
    C
  end
end
