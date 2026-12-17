# frozen_string_literal: true

module OptcarrotExample
  ROOT = File.expand_path('..', __dir__)
  BUILD = File.expand_path('../../../build', ROOT)
  UPSTREAM = File.join(BUILD, 'optcarrot-upstream')
  EXTENSION = File.join(BUILD, 'kikyo-optcarrot')
  STANDALONE = File.join(BUILD, 'kikyo-optcarrot-standalone')
  RUNNER = File.join(STANDALONE, 'optcarrot')
  NATIVE_NES = File.join(STANDALONE, 'native_nes')
  NATIVE = File.join(ROOT, 'bin/optcarrot-native')

  CPU_OPTIONS = [].freeze
  PPU_OPTIONS = %i[clock_specialization fastpath batch_render_pixels split_show_mode split_a12_checks].freeze
end
