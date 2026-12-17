# frozen_string_literal: true

require_relative '../../../../../build/optcarrot-upstream/lib/optcarrot'
require_relative '../../../../../build/kikyo-optcarrot/optcarrot_native'

module Optcarrot
  class Native
    def initialize(options = ARGV)
      @conf = Optcarrot::Config.new(options)
      @native_conf = Native.config_new(@conf)
      @native_nes = Native.nes_new(@native_conf)
    end

    def run
      Native.nes_run(@native_nes)
    end

    class << self
      private

      def validate_config!(conf)
        raise NotImplementedError, 'Native requires --frames in 0..4294967295' unless conf.frames.is_a?(Integer) && conf.frames.between?(0, 0xffff_ffff)
        raise NotImplementedError, 'Native does not support --load-cpu' if conf.load_cpu
        raise NotImplementedError, 'Native does not support --load-ppu' if conf.load_ppu
        unless conf.audio_sample_rate.is_a?(Integer) && conf.audio_sample_rate.between?(11_050, 0xffff_ffff)
          raise NotImplementedError, 'Native requires --audio-sample-rate in 11050..4294967295'
        end
        raise NotImplementedError, 'Native requires --audio-bit-depth 8 or 16' unless [8, 16].include?(conf.audio_bit_depth)
      end

      def read_rom(conf)
        path = conf.romfile
        File.extname(path) == '.zip' ? ROM.zip_extract(path) : File.binread(path)
      end

      def report(conf, fps, history, checksum)
        if fps
          conf.info(format('fps: %.2f (in the last 10 frames)', fps))
          if conf.print_fps_history
            puts 'frame,fps-history'
            history.each_with_index { |value, frame| puts "#{frame},#{value}" }
          end
          puts "p95 fps: #{history.sort[history.length / 20]}" if conf.print_p95fps
          puts "fps: #{fps}" if conf.print_fps
        end
        puts "checksum: #{checksum}" if checksum
      end
    end
  end
end
