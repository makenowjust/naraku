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

The executable uses one NES per process. Kikyo translates the NES, CPU, PPU, APU and Pads constructors
and reset methods from upstream Ruby. The build does not instantiate an NES or use a temporary cartridge. No benchmark ROM data
or frame results are embedded.
At runtime `standalone/main.c` reads the cartridge, boots the CPU from its
reset vector and calls `oc_nes_step` for 180 frames. The CPU, PPU and APU
share native state. There is no Ruby VM, extension, Host API or mapper callback.

Use trusted NTSC iNES images. Both builds translate the upstream
`ROM`, `MMC1`, `UxROM`, `CNROM` and `MMC3` classes. Their reset methods install the
appropriate CPU handlers. Bank selection runs entirely in generated C.

| Mapper | PRG banks (16 KiB) | CHR banks (8 KiB) |
| --- | --- | --- |
| NROM (0) | 1–2 | 0–1 |
| MMC1 (1) | 2–32 | 0–16 |
| UxROM (2) | 1–8 | 0–1 |
| CNROM (3) | 1–2 | 0–4 |
| MMC3 (4) | 2–32 | 0–32 |

Synthetic ROM tests exercise bank switching and compare MMC3 interrupts
triggered by PPU A12 transitions with upstream Ruby.

Zero CHR banks selects CHR RAM. A write selecting a missing bank fails
the step. The standalone runner accepts uncompressed images and has no
controller input. Neither build supports trainers, battery saves or
four-screen mirroring. The example does not sandbox arbitrary ROMs.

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
CPU, PPU, APU and Pads. The generated bindings implement `initialize`,
`reset`, `step`, TypedData ownership and views of CPU, PPU, APU and Pads. The wrapper installs
`Native::NES` as `Optcarrot::NES`. This class owns the TypedData directly
and inherits `run`, `inspect` and `dispose` from the original NES class.
The C adapter selects the drivers and reads the cartridge.

[The C adapter](ext/extension.c) connects these bindings to the iNES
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

The original CLI calls `Optcarrot::NES.new.run`. The C adapter selects
a driver and cartridge, and upstream `run` handles frame limits and disposal.
Each native NES owns one CRuby TypedData object containing the mutable
NES state. The extension builds a replacement state on reset, then releases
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

The extension uses the same trusted iNES format as the standalone runner.
Unsupported cartridges and settings raise `NotImplementedError`.
ZIP archives use the upstream extractor before native initialization.

## Tests and benchmarks

`test.rb` runs the NES, CPU, PPU, APU and extension tests by default.
Use `test.rb standalone` for the standalone executable or `test.rb all` for
all six suites. Each file can also run directly, for example
`bundle exec ruby kikyo/examples/optcarrot/test/cpu_test.rb`.

- [NES](test/nes_test.rb) compares CPU, APU and PPU registers and rendering
  buffers after reset and each step, and checks arena usage after warmup.
  It compares PRG and CHR data for one and two PRG banks with both CHR RAM and CHR ROM.
- [CPU](test/cpu_test.rb) covers all 256 opcodes from two initial states,
  controller reads and the fetch and store mappings.
- [PPU](test/ppu_test.rb) checks sprite DMA, mirroring and background lookups.
- [APU](test/apu_test.rb) checks oscillator clocks, DMC DMA and mixer samples.
- [Extension](test/extension_test.rb) checks frame outputs, clocks, RAM,
  PC, GC compaction, reset, custom drivers, unsupported options and disposal.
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

Five runs per mode on arm64 macOS with Ruby 4.0.10 produced checksum
`59662` in every run. FPS covers the last nine frame intervals and varies
with system load.

| Mode | Median fps |
| --- | ---: |
| Upstream Ruby | 48.78 |
| CRuby extension | 2570.69 |
| Standalone | 2631.58 |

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

The RBS signatures mark the driver classes, `ROM.load` and `ROM#load_battery` with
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
Standalone builds leave their ports disconnected and time frames in
`main.c`. The extension attaches C callbacks for the duration of one
step. Each callback has access to its NES, so it can read the pads
and buffers without copying them across the interface. When enabled, FPS history grows
in the NES arena as an ordinary `Array[Float]`. The extension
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

Each NES owns two 65,536-byte index buffers and the CPU's handler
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
The seven `%a{kikyo:static}` declarations in [the RBS](sig/optcarrot.rbs)
emit the nametable, tile and sprite tables, oscillator clocks, pulse waveforms
and both noise tables in the generated C source. The reset state points
to shared rows. No runtime tile unpacking is needed.

The translated `PPU#initialize` calls `PPU#setup_lut` for vertical
mirroring. The translated `PPU#nametables=` looks up the requested mode
in `NMT_TABLE`. It uses `equal?` to check bank identities and rebuilds
the tables only when the mapping changes. The identity hash in `setup_lut`
distinguishes physical banks even when they have the same contents.
The 32,768 attribute slots share 1,024 mutable reference tuples. Each
tuple contains an address, a tile array and a shift. The address and
shift are always distinct, so the final `uniq!` keeps the tuple shape.

The C caller zero-initializes `oc_state_size()` bytes before the first
`oc_load`. Subsequent loads release the previous arena. Call `oc_dispose`
before freeing storage, including after a failed load. The C extension
also releases this arena when the NES is collected.

[The allocator](src/allocator.h.in) replaces only the arena implementation
in Kikyo's standard runtime. The generated header embeds it in both builds.
Small allocations share 16 KiB chunks. Larger allocations get their own
chunks. The last buffer can expand in place, or with `realloc` if it owns
the whole chunk. This relies on Optcarrot keeping no pointers into an
array across growth. Taking a mark or rewinding disables growth in place
for earlier buffers. Scratch storage and NES storage stay separate.

`oc_step` passes the NES context and persistent arena to the generated
step function. The following figures are for Lan_Master on arm64 macOS
with FPS history disabled. The total includes `oc_state_size()` and the
sum of `malloc_size` for live arena blocks. It excludes Ruby objects,
generated static data and process overhead.

| Measurement | Standard allocator | Optcarrot allocator |
| --- | ---: | ---: |
| Fixed state (bytes) | 16,728 | 16,768 |
| After load (total bytes) | 2,835,576 | 2,613,632 |
| Frame 1 (total bytes) | 3,448,984 | 2,908,544 |
| Frame 3,601 (total bytes) | 3,448,984 | 2,908,544 |
| Live arena blocks on frame 1 | 17,190 | 96 |

The NES test checks that the arena mark stays unchanged for 3,600
frames after the first frame. Enabling FPS history retains one reading per
frame in both C and Ruby. Changing mirroring replaces the PPU lookup tables in their own arena.

DMC reads use the original `CPU#dmc_dma` and `fetch`. The static bus
dispatch includes handlers that can re-enter the APU, so this project
opts into `allow_recursion`. The DMC starts at or above `0xc000` and
wraps to `0x8000`, so only PRG handlers are reachable on these mappers.

[The translation script](tools/translate.rb) registers the upstream CPU and PPU builders
as trusted build-time methods. Kikyo follows the selected `eval` branch
of each initializer with a fixed configuration. The CPU builder disables
debug logging. The PPU builder uses `clock_specialization` and `fastpath`.
Prism parses each generated `def self.run` as an instance specialization.
No overlay or `kikyo:replace` annotation is needed.

Kikyo translates the upstream `NES#initialize` method. It creates the
CPU, APU, PPU and Pads in the NES arena and connects them in Ruby
source order. The CPU and NES share the same APU and PPU. `NativeNES`
checks these references after loading.

[NES initialization](src/nes.c) prepares the configuration, driver ports
and palette. [The C bindings](src/drivers.c) return the configuration
from `Config.new` and the video, audio and input drivers from `Driver.load`.
Both targets use 44,100 Hz, 16-bit audio. The standalone caller controls
the frame count. The extension keeps the Ruby-facing drivers and FPS history.

[The iNES loader](src/rom.c) checks format, size and mapper support before
initialization. Its `ROM.load` passes a mutable copy of the image to the
translated `ROM#initialize`. The upstream code calls `ROM#parse_header`,
extracts banks with `slice!`, maps the first and last PRG banks and calls
`PPU#nametables=` and `PPU#set_chr_mem`. The original `@prg_ref` is now a
65,536-element `Array[u8?]`. The lower half stays nil. This uses more
memory than the previous 32 KiB buffer with an address offset.

After `NES#initialize`, the C caller sets the out-of-range CPU bus handlers
and invokes the translated `NES#reset` to build the bus and boot the CPU.
Battery-backed cartridges are excluded before loading, so the C binding
for `ROM#load_battery` does nothing and the basename is empty.

The generators depend on the pinned upstream syntax, mappings and instance
variables. Rebuild and run both differential tests after changing the checkout.
