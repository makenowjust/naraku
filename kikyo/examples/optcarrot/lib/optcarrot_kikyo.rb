# frozen_string_literal: true

require 'optcarrot'
require_relative '../../../../build/kikyo-optcarrot/optcarrot_native'

module Optcarrot
  module Native
    class PPU
      # The native renderer has no Fiber.
      def dispose; end
    end

    Cartridge = Data.define(:image) do
      # Battery-backed cartridges use upstream Ruby.
      def save_battery; end
    end

    private

    # Returning nil selects the upstream Ruby implementation.
    def native_options(options = ARGV)
      conf = Config.new(options)
      image = native_image(conf)
      return unless image

      @conf = conf
      @video, @audio, @input = Driver.load(conf)
      @rom = Cartridge.new(image.freeze)
      @verbose = conf.loglevel >= 2
      [@rom.image, conf]
    end

    def native_image(conf)
      return unless conf.frames.is_a?(Integer) && conf.frames.between?(0, 0xffff_ffff)
      return if conf.sprite_limit || conf.load_cpu || conf.load_ppu || conf.audio_sample_rate != 44_100 ||
                conf.audio_bit_depth != 16 || File.extname(conf.romfile) == '.zip'

      image = File.binread(conf.romfile)
      image if Machine.supported?(image)
    end
  end

  NES.prepend(Native)
end
