# frozen_string_literal: true

# Adapted from Optcarrot::NES (see ../LICENSE.md). Host values live in Ruby ivars.
module Optcarrot
  # @kikyo c_header: host.h, c_prefix: host
  module Host
  end

  # @kikyo cext
  #: (Host::value_t nes, Host::value_t options) -> void
  def self.nes_initialize(nes, options)
    config = Host.config(options)
    Host.set_conf(nes, config)
    drivers = Host.drivers(config)
    video = Host.at(drivers, 0)
    audio = Host.at(drivers, 1)
    Host.set_video(nes, video)
    Host.set_audio(nes, audio)
    Host.set_input(nes, Host.at(drivers, 2))

    cpu = Host.new_cpu(config)
    Host.set_cpu(nes, cpu)
    spec = Host.spec(audio)
    apu = Host.new_apu(config, cpu, Host.at(spec, 0), Host.at(spec, 1))
    Host.connect_apu(cpu, apu)
    Host.set_apu(nes, apu)
    ppu = Host.new_ppu(config, cpu, Host.palette(video))
    Host.connect_ppu(cpu, ppu)
    Host.set_ppu(nes, ppu)
    Host.set_rom(nes, Host.load_rom(config, cpu, ppu))
    Host.set_pads(nes, Host.new_pads(config, cpu, apu))

    Host.set_frame(nes, 0)
    frames = Host.frames(config)
    Host.set_frame_target(nes, frames.zero? ? Host.nothing : Host.number(frames))
    Host.set_fps_history(nes, Host.array) if Host.save_history(nes)
  end

  # @kikyo cext
  #: (Host::value_t nes) -> void
  def self.nes_reset(nes)
    Host.reset(Host.cpu(nes))
    Host.reset(Host.apu(nes))
    Host.reset(Host.ppu(nes))
    Host.reset(Host.rom(nes))
    Host.reset(Host.pads(nes))
    Host.boot(Host.cpu(nes))
    Host.load_battery(Host.rom(nes))
  end

  # @kikyo cext
  #: (Host::value_t nes) -> void
  def self.nes_step(nes)
    ppu = Host.ppu(nes)
    cpu = Host.cpu(nes)
    apu = Host.apu(nes)
    Host.setup_frame(ppu)
    Host.run(cpu)
    Host.vsync(ppu)
    Host.vsync(apu)
    Host.vsync(cpu)
    Host.vsync(Host.rom(nes))

    frame = Host.frame(nes)
    Host.input_tick(Host.input(nes), frame, Host.pads(nes))
    fps = Host.tick(Host.video(nes), Host.output_pixels(ppu))
    Host.set_fps(nes, fps)
    Host.push(Host.fps_history(nes), fps) if Host.save_history(nes)
    Host.tick(Host.audio(nes), Host.output(apu))
    Host.set_frame(nes, frame + 1)
    Host.log_frame(nes) if Host.loglevel(Host.conf(nes)) >= 2
  end

  # @kikyo cext
  #: (Host::value_t nes) -> void
  def self.nes_run(nes)
    Host.reset(nes)
    Host.step(nes) until Host.finished(nes)
  end
end
