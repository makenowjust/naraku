# frozen_string_literal: true

module OptcarrotExample
  def self.write_bindings(translation)
    File.open(File.join(EXTENSION, 'bindings.h'), 'w') do |out|
      translation.cext_class_bindings(
        out, owner: 'Optcarrot::NES', prefix: 'nes', register: 'register_nes',
             storage: { direct: true, size: 'oc_state_size', dispose: 'oc_dispose', load: 'load_cartridge' },
             prepare: 'prepare_rom', around: { 'oc_nes_run' => 'with_drivers' }
      )
    end
  end
end
