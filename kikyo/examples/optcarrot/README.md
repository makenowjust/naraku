# Running Optcarrot through Kikyo

The example targets [Optcarrot at c215378](https://github.com/mame/optcarrot/tree/c215378a27b2dce8d8e5d98a3ed75e0354c5a840).
The adapted code uses [Optcarrot's MIT license](LICENSE.md).
Use the Naraku bundle and a C11 compiler on a POSIX system.
Run these commands from the Naraku root, starting with a separate checkout for the emulator and ROM.

```sh
git clone https://github.com/mame/optcarrot.git build/optcarrot-upstream
git -C build/optcarrot-upstream checkout --detach c215378a27b2dce8d8e5d98a3ed75e0354c5a840
```

## Standalone C benchmark

```sh
bundle exec ruby kikyo/examples/optcarrot/standalone.rb
build/kikyo-optcarrot-standalone/optcarrot --benchmark build/optcarrot-upstream/examples/Lan_Master.nes
bundle exec ruby kikyo/examples/optcarrot/standalone_test.rb
```

Ruby runs Kikyo at generation time. To rebuild the executable independently,
copy just `core.c`, `core.h` and `main.c` from `build/kikyo-optcarrot-standalone`
and run the following command in the destination directory.

```sh
cc -std=c11 -O3 -DNDEBUG -I. core.c main.c -o optcarrot
```

The executable uses one machine per process. The generator evaluates
the upstream initialization source over symbolic fields. It creates no
emulator devices and needs no temporary cartridge. No benchmark ROM data
or frame results are embedded.
At runtime `standalone/main.c` reads the cartridge, boots the CPU from its
reset vector and calls `oc_nes_step` for 180 frames. The CPU, PPU and APU
share native state. There is no Ruby VM, extension, Host API or mapper callback.

Use trusted NTSC iNES NROM images with 16 or 32 KiB PRG and 8 KiB CHR ROM
or CHR RAM. The headless runner has no controller input, battery, trainer,
four-screen mirroring or dynamic mapper support. It is intended for the
benchmark and does not sandbox arbitrary ROMs.

The test reads the native binary `--trace` stream and compares every pixel,
audio sample, CPU RAM byte, clock and program counter against upstream Ruby
on the same host. The benchmark uses the last nine frame intervals, matching
upstream.

## Optional CRuby extension

This target needs CRuby development headers and make. Both builds run
[the same generator](tools/core.rb) against [one RBS file](sig/optcarrot.rbs).
They produce identical `core.c` and `core.h`.

```sh
bundle exec ruby kikyo/examples/optcarrot/build.rb
bundle exec ruby -Ibuild/optcarrot-upstream/lib kikyo/examples/optcarrot/test.rb
```

Run the original benchmark entry point with the native methods loaded.

```sh
bundle exec ruby -Ibuild/optcarrot-upstream/lib -r./kikyo/examples/optcarrot/lib/optcarrot_kikyo \
  build/optcarrot-upstream/bin/optcarrot --benchmark build/optcarrot-upstream/examples/Lan_Master.nes
```

The original CLI calls `Optcarrot::NES.new.run`. The Ruby wrapper selects
a driver and cartridge, and upstream `run` handles frame limits and disposal.
Each native NES owns one CRuby TypedData object containing the mutable
machine state. Ruby reset builds a replacement state first, then releases
the old state when initialization succeeds.
The C extension copies the two controller button masks before each step.
Custom drivers receive Ruby video and audio arrays during their ticks. The
default headless step updates the timing window in C without calling Ruby
methods or constructing output arrays.

On the native path, `nes.cpu`, `nes.ppu` and `nes.apu` are read-only views.
`cpu.ram`, `ppu.output_pixels` and `apu.output` return frozen snapshots on
demand. The CPU also exposes `pc`, `current_clock`, `next_frame_clock` and
`total_clock`. Modifying Ruby instance variables cannot change C registers.

The extension uses the same trusted NROM format as the standalone runner.
For other mappers, ZIP archives, battery-backed cartridges, explicit CPU
or PPU source files, sprite limits or audio settings other than 44.1 kHz
and 16 bits, the entire machine runs under upstream Ruby. Its normal
format restrictions apply. The former Host profiling build has been retired.

## Tests and benchmarks

The extension test compares the device registers immediately after reset
and checks frame outputs, RAM, clocks and PC against Ruby.
It checks two independent machines across GC compaction, reset, custom
drivers, mapper fallback and disposal. A TracePoint checks each default
headless step for Ruby method calls. Use `FRAMES=10` for a shorter run.

[CoreProbe](tools/core_probe.rb) links a test program to the extension's
`core.o` to check internal state without exposing register setters in Ruby.
It compares selected CPU, APU and PPU registers and rendering buffers after
each frame. Separate tests exercise all 256 opcodes from two initial states,
sprite DMA, mirroring, DMC playback, controller reads and audio channel mixing.
The bus test reads method tags and pulse channel identities from the generated
C tables and compares the selected operations with upstream for all 65,536
addresses and the first out-of-range address. The background test writes a full page through
PPUDATA for every logical page under horizontal and vertical mirroring.
It compares every cache entry with a fresh upstream `setup_lut` result.

Run the following after building both targets. The script rotates the order
of fresh processes and checks that all final checksums agree. It skips
the standalone executable if it has not been built.

```sh
bundle exec ruby kikyo/examples/optcarrot/benchmark.rb 5
```

Five local runs per mode on arm64 macOS with Ruby 4.0.10 gave the following
medians. All 15 runs produced checksum `59662`. FPS covers the last nine
frame intervals and can vary with system load.

| Mode | Median FPS |
| --- | ---: |
| Upstream Ruby | 48.03 |
| CRuby extension | 2952.76 |
| Standalone | 2817.78 |

## Translation boundary

The generator passes the unmodified upstream NES, CPU, PPU, APU, ROM and pad
sources to Kikyo with `only_signatures`. The `output_buffer` alias is an
`Array[i32]` with `%a{kikyo:bounded}` for both pixels and audio samples.
The sparse sprite map uses the same layout with `Array[sprite?]`
so cleared slots read as `nil`. Each machine supplies its own storage and
checks the arrays for overflow after each frame. The [external signatures](sig/optcarrot.rbs)
mark `sprite` and `attribute` tuples with `%a{kikyo:reference}`. A sprite
written through a local is visible through the sprite map. Background
updates and lookups share the same attribute rows.

The external signatures also declare the driver bindings. `%a{kikyo:forward}`
passes the port and selected arguments to the C driver functions. The driver
can access its machine's pads and buffers through the port. The fixed log
level lets Kikyo omit the Ruby logging branch. No handwritten Ruby support
classes or source overlays are needed.

Kikyo compiles `NES#step`, `NES#save_fps_history?` and the empty NROM
`ROM#vsync` directly. The generated step controls device order, frame
numbering and FPS history. [The driver interface](lib/drivers.h) is
included in the generated header so the standalone build stays self-contained.
Standalone machines leave their ports disconnected and time frames in
`main.c`. The extension attaches C callbacks for the duration of one
step. Each callback has access to its machine, so it can read the pads
and buffers without copying them across the interface. The FPS handle
refers to the host's reading for this frame. The extension detaches
the ports and clears the handle even if a driver raises. Verbose
logging stays in the extension after the frame counter advances.
The core's constant log level disables the Ruby string formatting branch.

[Initialization](tools/initialization.rb) supplies headless driver settings
and NROM storage for Kikyo's symbolic evaluation of `NES#initialize` and
`NES#reset`. It defers CPU boot and PPU lookup construction until load.
The evaluator follows the reset methods and collects the 37 calls to
`CPU#add_mappings` with their symbolic receivers. [RegisterMap](tools/register_map.rb) converts
single addresses and ranges to the same finite arithmetic sequences as
the PPU's stepped register mirrors. At load time the translated
`CPU#add_mappings` installs handlers in order, including the temporary
reset vector handlers later overwritten by the cartridge. Each machine
owns two 65,536-byte index buffers and the CPU's handler caches.
The build registers two sets of bound methods with `Project#bind_methods`. Kikyo
generates dispatchers for `[]` directly from the targets and their
signatures. The two arrays annotated with `%a{kikyo:indexed u8}` use the upstream
no-op handlers as out-of-range fallbacks. Both pulse channels share method
bodies and retain separate state. RAM and PRG reads use
`Project::ArrayReader` alongside device methods. Direct RAM writes bind
`Array#[]=` through `Project::ArrayWriter`. Mirrored RAM writes retain
the upstream `CPU#poke_ram` handler. The ROM's 32 KiB PRG
window starts at address `0x8000`. No support Ruby file is generated.
The original `CPU#fetch`, `store` and
`peek16` keep expressions such as `@fetch[addr][addr]` unchanged.

Kikyo evaluates the CPU clock constants and triangle waveform directly.
The six `%a{kikyo:static}` declarations in [the RBS](sig/optcarrot.rbs)
also emit the tile and sprite tables, oscillator clocks, pulse waveforms
and both noise tables in the generated C source. The reset state points
to shared rows. No runtime tile unpacking is needed.

Kikyo compiles upstream `PPU#setup_lut` directly. The build skips the
Ruby lookup tables. On cartridge load the native initializer selects
the nametable banks and calls the translated method. Its identity hash
distinguishes physical banks even when they have the same contents.
The 32,768 attribute slots share 1,024 mutable reference tuples. Each
tuple contains an address, a tile array and a shift. The address and
shift are always distinct, so the final `uniq!` keeps the tuple shape.

The C caller zero-initializes `oc_state_size()` bytes before the first
`oc_load`. Subsequent loads release the previous arena. Call `oc_dispose`
before freeing storage, including after a failed load. The C extension
also releases this arena when the machine is collected.

On arm64 macOS the writable bus tables and handler caches increased
fixed state from 359,600 to 490,832 bytes. Summing `malloc_size` for
the 16,558 retained arena blocks gave 1,987,856 bytes in either mirroring
mode, including intermediate buffers from growing the PPU arrays.

DMC reads use the original `CPU#dmc_dma` and `fetch`. The static bus
dispatch includes devices that can re-enter the APU, so this project
opts into `allow_recursion`. The DMC starts at or above `0xc000` and
wraps to `0x8000`, so only PRG handlers are reachable on NROM.

[Core](tools/core.rb) registers the upstream CPU and PPU builders
as trusted build-time methods. Kikyo follows the selected `eval` branch
of each initializer with a fixed configuration. The CPU builder disables
debug logging. The PPU builder uses `clock_specialization` and `fastpath`.
Prism parses each generated `def self.run` as an instance specialization.
No overlay, `devices.rb` or `kikyo:replace` annotation is needed.

The build also generates the initial state and includes a shared loader.

- [NativeState](tools/native_state.rb) uses Kikyo's typed fields and the
  symbolic reset graph to generate storage and pointer initialization.
  After wiring devices, the loader calls the translated `Pad#initialize`
  and APU channel and mixer resets. Channel resets call the translated
  envelope and length counter resets. The build still obtains CPU and
  PPU registers and audio timing settings from symbolic evaluation.
  The loader replays the recorded registration arguments and runs
  the translated PPU cache setup.
  Read-only tables are shared. RAM, caches, registers and output buffers are private
  to each machine.
- [The cartridge loader](lib/cartridge.c) validates the image, loads the
  PRG and CHR banks and calls the translated CPU boot routine. It is
  included in the generated C file for both targets.

The generators depend on the pinned upstream syntax, mappings and device
layout. Rebuild and run both differential tests after changing the checkout.
