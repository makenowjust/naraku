# frozen_string_literal: true

require 'optcarrot'
require_relative '../../../../build/kikyo-optcarrot/optcarrot_native'

module Optcarrot
  fps = remove_const(:NES)::FPS

  class NES
    def initialize(options = ARGV)
      conf = Config.new(options)
      unless conf.frames.is_a?(Integer) && conf.frames.between?(0, 0xffff_ffff) &&
             !conf.sprite_limit && !conf.load_cpu && !conf.load_ppu &&
             conf.audio_sample_rate == 44_100 && conf.audio_bit_depth == 16
        raise NotImplementedError, 'Unsupported native NES configuration'
      end

      path = conf.romfile
      image = File.extname(path) == '.zip' ? ROM.zip_extract(path) : File.binread(path)
      @nes = Native.nes_new(conf, image)
      @drivers = Drivers.new(conf)
    end

    def run
      raise 'NES already started' if @started

      @started = true
      begin
        Native.nes_run(@nes, @drivers)
      ensure
        @drivers.dispose(nil)
      end
    end

    class Drivers
      def initialize(conf)
        @conf = conf
        @video, @audio, @input = Driver.load(conf)
        @verbose = conf.loglevel >= 2
        @fps_history = [] if conf.print_fps_history || conf.print_p95fps
      end

      def dispose(checksum)
        return if @disposed

        @disposed = true
        if @fps
          @conf.info(format('fps: %.2f (in the last 10 frames)', @fps))
          if @conf.print_fps_history
            puts 'frame,fps-history'
            @fps_history.each_with_index { |fps, frame| puts "#{frame},#{fps}" }
          end
          puts "p95 fps: #{@fps_history.sort[@fps_history.length / 20]}" if @conf.print_p95fps
          puts "fps: #{@fps}" if @conf.print_fps
        end
        puts "checksum: #{checksum}" if checksum
        @video.dispose
        @audio.dispose
        @input.dispose
      end
    end
    private_constant :Drivers
  end

  NES.const_set(:FPS, fps)
end
