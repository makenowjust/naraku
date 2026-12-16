# frozen_string_literal: true

require 'optcarrot'
require_relative '../../../../build/kikyo-optcarrot/optcarrot_native'

module Optcarrot
  module Native
    # These are read-only views. The machine owns all mutable device state.
    CPU = Data.define(:machine) do
      def ram = machine.ram
      def current_clock = machine.current_clock
      def next_frame_clock = machine.next_frame_clock
      def total_clock = machine.total_clock
      def pc = machine.pc
    end

    PPU = Data.define(:machine, :video) do
      def output_pixels = machine.pixels(video.palette)
      # The native renderer has no Fiber.
      def dispose; end
    end

    APU = Data.define(:machine) do
      def output = machine.samples
    end

    Cartridge = Data.define(:image) do
      # Battery-backed cartridges use upstream Ruby.
      def save_battery; end
    end

    def initialize(options = ARGV)
      conf = Config.new(options)
      image = native_image(conf)
      unless image
        @machine = nil
        super
        return
      end

      @conf = conf
      @video, @audio, @input = Driver.load(conf)
      @rom = Cartridge.new(image.freeze)
      @frame = 0
      @frame_target = conf.frames unless conf.frames.zero?
      @fps_history = [] if save_fps_history?
      @verbose = conf.loglevel >= 2
      @machine = Machine.load(@rom.image)
      @cpu = CPU.new(@machine)
      @ppu = PPU.new(@machine, @video)
      @apu = APU.new(@machine)
      @pads = Pads.new(@conf, nil, nil)
    end

    def reset
      return super unless @machine

      @pads = Pads.new(@conf, nil, nil)
      @machine.reset(@rom.image)
    end

    private

    def native_image(conf)
      return if conf.sprite_limit || conf.load_cpu || conf.load_ppu || conf.audio_sample_rate != 44_100 ||
                conf.audio_bit_depth != 16 || File.extname(conf.romfile) == '.zip'

      image = File.binread(conf.romfile)
      image if Machine.supported?(image)
    end
  end

  NES.prepend(Native)
end
