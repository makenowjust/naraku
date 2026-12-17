# frozen_string_literal: true

require_relative '../../../../build/kikyo-optcarrot/optcarrot_native'

module Optcarrot
  class NES
    def initialize(options = ARGV)
      conf = Config.new(options)
      @native_nes = Native.nes_new(conf)
    end

    def run
      Native.nes_run(@native_nes)
    end

    def self.load_image(conf)
      unless conf.frames.is_a?(Integer) && conf.frames.between?(0, 0xffff_ffff) &&
             !conf.sprite_limit && !conf.load_cpu && !conf.load_ppu &&
             conf.audio_sample_rate == 44_100 && conf.audio_bit_depth == 16
        raise NotImplementedError, 'Unsupported native NES configuration'
      end

      path = conf.romfile
      return File.binread(path) unless File.extname(path) == '.zip'

      ROM.zip_extract(path)
    end
    private_class_method :load_image

    class Drivers
      def initialize(conf)
        @conf = conf
        @video, @audio, @input = Driver.load(conf)
        @verbose = conf.loglevel >= 2
        @fps_history = [] if conf.print_fps_history || conf.print_p95fps
      end

      def dispose(checksum)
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
end
