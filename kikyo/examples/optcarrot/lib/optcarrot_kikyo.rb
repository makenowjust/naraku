# frozen_string_literal: true

require 'optcarrot'
require_relative '../../../../build/kikyo-optcarrot/optcarrot_native'

module Optcarrot
  module Native
    # All views refer to the same machine, even across reset.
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

    Pads = Data.define(:machine) do
      def keydown(pad, button) = machine.keydown(pad, button)
      def keyup(pad, button) = machine.keyup(pad, button)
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
      @machine = Machine.load(@rom.image, conf)
      # Upstream run and dispose read these instance variables directly.
      @frame = @machine.frame
      @frame_target = @machine.frame_target
      @fps_history = [] if @machine.save_fps_history?
      @verbose = conf.loglevel >= 2
      @cpu = CPU.new(@machine)
      @ppu = PPU.new(@machine, @video)
      @apu = APU.new(@machine)
      @pads = Pads.new(@machine)
    end

    def reset
      return super unless @machine

      @machine.reset(@rom.image)
    end

    private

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
