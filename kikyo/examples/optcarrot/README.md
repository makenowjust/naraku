# Running Optcarrot through Kikyo

The example targets [Optcarrot at c215378](https://github.com/mame/optcarrot/tree/c215378a27b2dce8d8e5d98a3ed75e0354c5a840).
The adapted code uses [Optcarrot's MIT license](LICENSE.md).
Use the Naraku bundle and a C11 compiler on a POSIX system.
Run these commands from the Naraku root, starting with a separate checkout for the emulator and ROM.

```sh
git clone https://github.com/mame/optcarrot.git build/optcarrot-upstream
git -C build/optcarrot-upstream checkout --detach c215378a27b2dce8d8e5d98a3ed75e0354c5a840
```

Run `build.rb all` to translate the sources once and build both targets.
The default target is `extension`. The `standalone` target only needs a
C compiler after generation. Build outputs stay under the repository's
`build/` directory.

To build and check both targets from the repository root, run

```sh
bundle exec ruby kikyo/examples/optcarrot/build.rb all
bundle exec ruby kikyo/examples/optcarrot/test.rb all
```

| Directory | Contents |
| --- | --- |
| [tools](tools) | Shared build paths and translation of upstream Ruby to C |
| [sig](sig) | External RBS for the emulator and host bindings |
| [lib](lib) | Ruby entry point |
| [src](src) | Shared C implementation of the cartridge loader, driver interface and allocator |
| [ext](ext) | CRuby binding settings, build configuration and driver adapter |
| [standalone](standalone) | C entry point for the headless runner |
| [test](test) | Differential tests against upstream Ruby |

## Standalone C benchmark

```sh
bundle exec ruby kikyo/examples/optcarrot/build.rb standalone
build/kikyo-optcarrot-standalone/optcarrot --benchmark build/optcarrot-upstream/examples/Lan_Master.nes
bundle exec ruby kikyo/examples/optcarrot/test.rb standalone
```

Ruby runs Kikyo at generation time. To rebuild the executable independently,
copy just `optcarrot.c`, `optcarrot.h` and `main.c` from `build/kikyo-optcarrot-standalone`
and run the following command in the destination directory.

```sh
cc -std=c11 -O3 -DNDEBUG -I. optcarrot.c main.c -o optcarrot
```

The executable uses one machine per process. Kikyo translates the NES, CPU, PPU, APU and Pads constructors
and reset methods from upstream Ruby. The build does not instantiate an NES or use a temporary cartridge. No benchmark ROM data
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
[the same generator](tools/translate.rb) against [one RBS file](sig/optcarrot.rbs).
They produce identical `optcarrot.c` and `optcarrot.h`. The shared API lives in
[nes.h](src/nes.h) and [rom.h](src/rom.h). The extension build
uses [bindings.rb](ext/bindings.rb) and [extconf.rb](ext/extconf.rb). It
generates `bindings.h` from the `%a{kikyo:cext}` declarations for NES,
CPU, PPU, APU and Pads. The generated module implements `initialize`,
`reset`, `step`, TypedData ownership and views of CPU, PPU, APU and Pads. The Ruby
`native_options` hook selects the cartridge and drivers. Returning
`nil` delegates initialization and execution to the upstream class.

[The C adapter](ext/extension.c) connects these bindings to the NROM
loader and attaches driver ports during a frame. It checks button
indices, converts snapshots and updates the Ruby frame counter.
The generated views retain the owner and resolve their references again
after a reset. A failed reload leaves the previous state intact.

```sh
bundle exec ruby kikyo/examples/optcarrot/build.rb
bundle exec ruby kikyo/examples/optcarrot/test.rb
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
The input driver receives a stable `Native::Pads` view. Its `keydown` and `keyup`
methods invoke the translated upstream methods on the native pads.
The CPU observes the new buttons on the next frame. A reset clears
the buttons while keeping existing views valid.
Custom drivers receive Ruby video and audio arrays during their ticks. The
default headless step updates the timing window in C without calling Ruby
methods or constructing output arrays.

The extension passes frame limits and FPS history options to the
translated initializer once at load time. Native state owns the frame
counter. The extension reflects it into Ruby after each successful step
for the upstream run loop. Reset preserves the counter and the Ruby FPS
history used by `dispose`. Frame counts outside the unsigned 32-bit range
use upstream Ruby.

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

`test.rb` runs the NES, CPU, PPU, APU and extension tests by default.
Use `test.rb standalone` for the standalone executable or `test.rb all` for
all six suites. Each file can also run directly, for example
`bundle exec ruby kikyo/examples/optcarrot/test/cpu_test.rb`.

- [NES](test/nes_test.rb) compares CPU, APU and PPU registers and rendering
  buffers after reset and each step, and checks arena usage after warmup.
- [CPU](test/cpu_test.rb) covers all 256 opcodes from two initial states,
  controller reads and the fetch and store mappings.
- [PPU](test/ppu_test.rb) checks sprite DMA, mirroring and background lookups.
- [APU](test/apu_test.rb) checks oscillator clocks, DMC DMA and mixer samples.
- [Extension](test/extension_test.rb) checks frame outputs, clocks, RAM,
  PC, GC compaction, reset, custom drivers, mapper fallback and disposal.
  A TracePoint checks each headless step for Ruby method calls.
- [Standalone](test/standalone_test.rb) checks initialization, the full
  180-frame trace, the benchmark and rejection of invalid cartridges.

Set `FRAMES=10` for a shorter NES and extension comparison.
The [test helper](test/test_helper.rb) saves the upstream NES class before
the extension loads. [NativeNES](test/support/native_nes.rb) renders
[a C program](test/support/native_nes.c.in) and links it once per test
process to the extension's `optcarrot.o`. This temporary executable lets
tests inspect and modify registers without exposing them in the Ruby API.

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

Five runs per mode on arm64 macOS with Ruby 4.0.10 gave the following
medians before and after replacing the allocator. All runs produced
checksum `59662`. FPS covers the last nine frame intervals and varies
with system load. The small timing differences may reflect run-to-run
variation.

| Mode | Standard allocator (fps) | Optcarrot allocator (fps) |
| --- | ---: | ---: |
| Upstream Ruby (control) | 48.63 | 47.84 |
| CRuby extension | 2561.91 | 2616.28 |
| Standalone | 2572.90 | 2619.32 |

## Translation boundary

The generator passes the unmodified upstream NES, CPU, PPU, APU, ROM and pad
sources to Kikyo with `only_signatures`. The translated code uses `Array[i32]` for
pixels and audio samples and `Array[sprite?]` for the sparse sprite map.
The standard runtime keeps capacity across `clear` and fills gaps in
the sprite map with `nil`. The host checks the length of both outputs
each frame. The [external signatures](sig/optcarrot.rbs)
mark `sprite` and `attribute` tuples with `%a{kikyo:reference}`. A sprite
written through a local is visible through the sprite map. Background
updates and lookups share the same attribute rows.

The RBS signatures mark the driver classes and `ROM.load` with
`%a{kikyo:extern}`. Kikyo emits the C prototypes. The host defines
[the layouts](src/drivers.h) and [the functions](src/drivers.c).
Each method receives all its arguments. The fixed configuration getters
use literal return types and `%a{pure}`, so the generated C code can omit
the calls and the unreachable Ruby branches. No handwritten Ruby support
classes or source overlays are needed.

Kikyo compiles `NES#step`, `NES#save_fps_history?` and the empty NROM
`ROM#vsync` directly. The generated step preserves the upstream call order, frame
numbering and FPS history. [The driver interface](src/drivers.h) is
included in the generated header so the standalone build stays self-contained.
Standalone machines leave their ports disconnected and time frames in
`main.c`. The extension attaches C callbacks for the duration of one
step. Each callback has access to its machine, so it can read the pads
and buffers without copying them across the interface. When enabled, FPS history grows
in the machine arena as an ordinary `Array[Float]`. The extension
mirrors each append in the Ruby array before the audio callback.
It keeps the exact Ruby reading, including the initial integer zero
and custom driver results. It detaches the ports even if a driver raises. Verbose
logging stays in the extension after the frame counter advances.
The constant log level disables the Ruby string formatting branch.

[The translation script](tools/translate.rb) uses `Project#infer_methods` to find possible bus
handlers in the typed reset methods. The build examines the source of
the calls to `CPU#add_mappings`. It emits neither a reset snapshot nor a
list of registrations to replay. At load time the compiled CPU, APU,
PPU, ROM and Pads reset methods install handlers in upstream order.
Single addresses, ranges and stepped mirrors use the same sequence layout.

Each machine owns two 65,536-byte index buffers and the CPU's handler
caches. The arrays annotated with `%a{kikyo:indexed u8}` intern method
tags and receiver pointers at runtime. Both pulse channels share method
bodies and retain separate state. RAM and PRG reads use direct array
access. Direct RAM writes bind `Array#[]=`. Mirrored RAM writes retain
the upstream `CPU#poke_ram` handler. The ROM's 32 KiB PRG window starts
at address `0x8000`. The loader supplies the no-op handlers for reads
and writes outside the bus.
The original `CPU#fetch`, `store` and
`peek16` keep expressions such as `@fetch[addr][addr]` unchanged.

Kikyo evaluates the CPU clock constants and triangle waveform directly.
The six `%a{kikyo:static}` declarations in [the RBS](sig/optcarrot.rbs)
also emit the tile and sprite tables, oscillator clocks, pulse waveforms
and both noise tables in the generated C source. The reset state points
to shared rows. No runtime tile unpacking is needed.

The translated `PPU#initialize` calls `PPU#setup_lut` for vertical
mirroring. When the NROM header selects horizontal mirroring the loader
changes the bank references and calls `setup_lut` again. Its identity hash
distinguishes physical banks even when they have the same contents.
The 32,768 attribute slots share 1,024 mutable reference tuples. Each
tuple contains an address, a tile array and a shift. The address and
shift are always distinct, so the final `uniq!` keeps the tuple shape.

The C caller zero-initializes `oc_state_size()` bytes before the first
`oc_load`. Subsequent loads release the previous arena. Call `oc_dispose`
before freeing storage, including after a failed load. The C extension
also releases this arena when the machine is collected.

[The allocator](src/allocator.h.in) replaces only the arena implementation
in Kikyo's standard runtime. The generated header embeds it in both builds.
Small allocations share 16 KiB chunks. Larger allocations get their own
chunks. The last buffer can expand in place, or with `realloc` if it owns
the whole chunk. This relies on Optcarrot keeping no pointers into an
array across growth. Taking a mark or rewinding disables growth in place
for earlier buffers. Scratch storage and machine storage stay separate.

`oc_step` passes the machine context and persistent arena to the generated
step function. The following figures are for Lan_Master on arm64 macOS
with FPS history disabled. The total includes `oc_state_size()` and the
sum of `malloc_size` for live arena blocks. It excludes Ruby objects,
generated static data and process overhead.

| Measurement | Standard allocator | Optcarrot allocator |
| --- | ---: | ---: |
| Fixed state (bytes) | 82,312 | 82,344 |
| After load (total bytes) | 2,288,312 | 2,015,656 |
| Frame 1 (total bytes) | 2,901,720 | 2,310,568 |
| Frame 3,601 (total bytes) | 2,901,720 | 2,310,568 |
| Live arena blocks on frame 1 | 17,172 | 88 |

The NES test checks that the arena mark stays unchanged for 3,600
frames after the first frame. Enabling FPS history retains one reading per
frame in both C and Ruby. With horizontal mirroring the initial lookup
tables remain allocated until the next load or disposal.

DMC reads use the original `CPU#dmc_dma` and `fetch`. The static bus
dispatch includes handlers that can re-enter the APU, so this project
opts into `allow_recursion`. The DMC starts at or above `0xc000` and
wraps to `0x8000`, so only PRG handlers are reachable on NROM.

[The translation script](tools/translate.rb) registers the upstream CPU and PPU builders
as trusted build-time methods. Kikyo follows the selected `eval` branch
of each initializer with a fixed configuration. The CPU builder disables
debug logging. The PPU builder uses `clock_specialization` and `fastpath`.
Prism parses each generated `def self.run` as an instance specialization.
No overlay or `kikyo:replace` annotation is needed.

Kikyo translates the upstream `NES#initialize` method. It creates the
CPU, APU, PPU and Pads in the machine arena and connects them in Ruby
source order. The CPU and NES share the same APU and PPU. `NativeNES`
checks these references after loading.

[NES initialization](src/nes.c) prepares the configuration, driver ports
and palette. [The NROM loader](src/rom.c) reads the cartridge. The [C bindings](src/drivers.c)
return the prepared configuration from `Config.new`, its video, audio and input drivers
from `Driver.load` and its cartridge from `ROM.load`. This bypasses command-line
parsing, dynamic driver selection and the Ruby ROM loader. Both targets use
44,100 Hz, 16-bit audio. The standalone caller controls the frame count.
The extension keeps the Ruby-facing drivers and FPS history.

`ROM.load` connects the cartridge to the CPU. After `oc_nes_init`,
the loader connects PRG and CHR storage,
sets up mirroring and open-bus fallbacks, then invokes
the translated `NES#reset` to build the bus and boot the CPU.
The NROM specialization excludes battery-backed images.

The generators depend on the pinned upstream syntax, mappings and instance
variables. Rebuild and run both differential tests after changing the checkout.
