# frozen_string_literal: true

# External inputs for the headless NROM specialization. Runtime-only calls
# are handled by the generated loader after it has storage and ROM data.
class Initialization
  include Optcarrot

  Instance = Kikyo::Evaluator::Initialization::Instance

  def initialize(paths)
    @evaluator = Kikyo::Evaluator::Initialization.new(paths)
    @evaluator.on(Config.method(:new)) { Instance.new(Config) }
    %i[load_cpu opt_cpu load_ppu opt_ppu sprite_limit print_fps_history print_p95fps].each do |name|
      @evaluator.on(Config.instance_method(name)) { false }
    end
    @evaluator.on(Config.instance_method(:frames)) { 0 }
    @evaluator.on(Driver.method(:load)) { [Instance.new(Video), Instance.new(Audio), Instance.new(Input)] }
    @evaluator.on(Video.instance_method(:palette)) { (0..4096).to_a }
    @evaluator.on(Audio.instance_method(:spec)) { [44_100, 16] }
    @evaluator.on(ROM.method(:load)) do |_, _, cpu, ppu|
      ppu.fields[:chr_mem] = Array.new(8192, 0)
      Instance.new(ROM, cpu:, prg_ref: Array.new(65_536))
    end
    %i[apu ppu].each do |name|
      @evaluator.on(CPU.instance_method(:"#{name}=")) { |cpu, device| cpu.fields[name] = device }
    end
    @evaluator.on(APU::LengthCounter.instance_method(:count)) { it.fields.fetch(:count) }
    @evaluator.on(APU::Envelope.instance_method(:output)) { it.fields.fetch(:output) }
    @evaluator.on(CPU.instance_method(:boot)) { nil }
    @evaluator.on(PPU.instance_method(:setup_lut)) { nil }
    @evaluator.on(ROM.instance_method(:load_battery)) { nil }
  end

  def run
    mapping = CPU.instance_method(:add_mappings)
    @evaluator.on(mapping) { nil }
    nes = @evaluator.construct(NES, [])
    calls = []
    @evaluator.on(mapping) { |_, addr, peek, poke| calls << [addr, peek, poke] }
    @evaluator.invoke(nes, :reset)
    [nes, calls]
  end
end
