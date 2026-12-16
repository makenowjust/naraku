# frozen_string_literal: true

module OptcarrotExample
  def self.write_bindings(translation)
    inputs = {}
    %w[oc_pads_keydown oc_pads_keyup].each do |name|
      inputs[[name, :pad]] = 'controller_index'
      inputs[[name, :btn]] = 'button_index'
    end
    File.open(File.join(EXTENSION, 'bindings.h'), 'w') do |out|
      translation.cext_class_bindings(
        out, owner: 'Optcarrot::NES', prefix: 'nes', register: 'register_nes',
             storage: { direct: true, size: 'oc_state_size', dispose: 'oc_dispose', load: 'load_cartridge', reload: :reset },
             prepare: 'prepare_rom', around: { 'oc_nes_step' => 'with_drivers' }, inputs:,
             results: { 'uint64_t?' => 'optional_frame' },
             readers: { ['Optcarrot::NES', :rom] => 'rom_view', ['Optcarrot::NES', :fps_history] => 'history_array',
                        ['Optcarrot::CPU', :ram] => 'snapshot_ram', ['Optcarrot::APU', :output] => 'snapshot_samples',
                        ['Optcarrot::PPU', :output_pixels] => 'snapshot_pixels' },
             rename: { ['Optcarrot::CPU', :clk_total] => :total_clock, ['Optcarrot::CPU', :_pc] => :pc }
      )
    end
  end
end
