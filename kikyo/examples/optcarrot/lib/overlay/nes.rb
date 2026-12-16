# frozen_string_literal: true

# Adapted from Optcarrot::NES (see ../../LICENSE.md). Host values live in Ruby ivars.
module Optcarrot
  class NES
    def initialize(options)
      config = Host.config(options)
      @device.conf = config
      drivers = Host.drivers(config)
      @device.video = drivers.at(0)
      @device.audio = drivers.at(1)
      @device.input = drivers.at(2)

      cpu = Host.new_cpu(config)
      @device.cpu = cpu
      spec = @device.audio.spec
      apu = Host.new_apu(config, cpu, spec.at(0), spec.at(1))
      cpu.connect_apu(apu)
      @device.apu = apu
      ppu = Host.new_ppu(config, cpu, @device.video.palette)
      cpu.connect_ppu(ppu)
      @device.ppu = ppu
      @device.rom = Host.load_rom(config, cpu, ppu)
      @device.pads = Host.new_pads(config, cpu, apu)

      @device.frame = 0
      frames = config.frames
      @device.frame_target = frames.zero? ? Host.nothing : Host.number(frames)
      @device.fps_history = Host.array if config.print_fps_history || config.print_p95fps
    end

    def step
      advance_devices
      frame = @device.frame
      @device.deliver
      @device.frame = frame + 1
      @device.log_frame if @device.conf.loglevel >= 2
    end

    def run
      @device.reset
      if @device.native_steps
        step until @device.finished
      else
        @device.step until @device.finished
      end
    end
  end
end
