# Running Optcarrot through Kikyo

The example targets [Optcarrot at c215378](https://github.com/mame/optcarrot/tree/c215378a27b2dce8d8e5d98a3ed75e0354c5a840).
The adapted code uses [Optcarrot's MIT license](LICENSE.md).
Use the Naraku bundle and a C11 compiler on a POSIX system.

## Rake tasks

Run the following commands from `kikyo/examples/optcarrot`.
The `upstream` task clones Optcarrot into `build/optcarrot-upstream` at the
repository root and checks out the commit pinned in the [Rakefile](Rakefile).
Builds run this task automatically. An existing checkout is reused offline
if its HEAD matches. A different revision stops the build without changing
the checkout.

The test and benchmark
tasks build their prerequisites automatically. Rake tracks the upstream
sources, Kikyo compiler and runtime, RBS and C files. A build of both
targets shares one translation. Build outputs stay under `build/` at the repository root.

```sh
bundle exec rake -T
bundle exec rake upstream
bundle exec rake build
bundle exec rake test
bundle exec rake benchmark RUNS=5
```

Running `bundle exec rake` builds and tests both targets.

| Directory | Contents |
| --- | --- |
| [rakelib](rakelib) | Shared configuration, Ruby-to-C translation and the benchmark task |
| [sig](sig) | External RBS for the emulator and host bindings |
| [lib](lib) | Ruby entry point |
| [bin](bin) | Native CLI |
| [src](src) | Shared C implementation of the ROM loader and allocator |
| [ext](ext) | CRuby bindings, configuration and driver adapters |
| [standalone](standalone) | C entry point for the headless runner |
| [test](test) | Differential tests against upstream Ruby |

## Standalone C benchmark

```sh
bundle exec rake build:standalone
../../../build/kikyo-optcarrot-standalone/optcarrot --benchmark ../../../build/optcarrot-upstream/examples/Lan_Master.nes
bundle exec rake test:standalone
```

Both `--benchmark` and `--trace` accept `--sprite-limit` or `--no-sprite-limit`,
`--audio-sample-rate HZ` and `--audio-bit-depth 8|16`. For example,

```sh
../../../build/kikyo-optcarrot-standalone/optcarrot --benchmark --sprite-limit --audio-sample-rate 48000 --audio-bit-depth 8 ../../../build/optcarrot-upstream/examples/Lan_Master.nes
```

The defaults are 32 sprites per scanline, 44,100 Hz and 16 bits.
Enabling the limit selects eight sprites. The sample rate must fit in a
`u32` and be at least 11,050 Hz. The headless runner generates samples
without playing them. The binary trace contains `rate / 60` signed 32-bit
samples per frame (integer division), independent of the driver bit depth.

Ruby runs Kikyo at generation time. To rebuild the executable independently,
copy just `optcarrot.c`, `optcarrot.h` and `main.c` from `build/kikyo-optcarrot-standalone`
and run the following command in the destination directory.

```sh
cc -std=c11 -O3 -DNDEBUG -I. optcarrot.c main.c -o optcarrot
```

The executable uses one NES per process. Kikyo translates the NES, CPU, PPU, APU and Pads constructors
and reset methods from upstream Ruby. The build does not instantiate an NES or use a temporary ROM. No benchmark ROM data
or frame results are embedded.
At runtime `standalone/main.c` reads the ROM, boots the CPU from its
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
[the same generator](rakelib/translate.rb) against [one RBS file](sig/optcarrot.rbs).
The translated emulator and [ROM loader](src/rom.c) are shared. Each
target supplies its own configuration and driver functions.

```sh
bundle exec rake build:extension
bundle exec rake test:extension
bundle exec ruby bin/optcarrot-native --benchmark ../../../build/optcarrot-upstream/examples/Lan_Master.nes
```

The [CLI](bin/optcarrot-native) calls `Optcarrot::Native.new(ARGV).run`.
The [Ruby entry point](lib/optcarrot/native.rb) loads the pinned upstream
checkout and the extension. The original `Optcarrot::NES` remains available
in the same process.

```ruby
require 'optcarrot/native' # with this example's lib on the load path

Optcarrot::Native.new(['--benchmark', 'game.nes']).run
```

- [`Native.config_new(conf)`](ext/config.c) wraps an upstream
  `Optcarrot::Config` in a TypedData object. The object marks the Ruby
  configuration, ROM bytes and driver references for GC.
- `Native.nes_new(@native_conf)` invokes the generated constructor.
  The translated `NES#initialize` calls [the extension's driver bindings](ext/drivers.c),
  which call `Optcarrot::Driver.load` with the original Ruby configuration.
  The extension releases the ROM bytes after initialization.
- `Native.nes_run(@native_nes)` runs the translated reset and frame loop.
  The translated ensure reports statistics. The extension uses `rb_ensure`
  to close the drivers even when Ruby raises. Each instance supports one run.

[Rakefile](Rakefile) generates `bindings.h` from the two `%a{kikyo:cext}`
annotations on `NES#initialize` and `NES#run`. [The extension](ext/extension.c)
adds cleanup around the generated calls. StackProf is disabled.

For SDL2, install the SDL2 library and the `ffi` gem in the Ruby environment
used to launch the CLI. Run `ruby bin/optcarrot-native --sdl2 game.nes`.
Custom input drivers receive an object with `keydown` and `keyup`. Video
and audio drivers receive mutable copies so rendering can crop the image
and draw the FPS counter. Headless frames update timing in C without
calling Ruby methods or building output arrays.

The extension uses the same trusted iNES format as the standalone runner.
The extension accepts frame counts from 0 (unlimited) through 4,294,967,295.
Use `--sprite-limit` to limit each scanline to eight sprites instead of 32.
The extension accepts `--audio-bit-depth 8` or `16` and an integer
`--audio-sample-rate` of at least 11,050 Hz that fits in a `u32`.
The audio driver determines the actual format. Each frame contains
the negotiated sample rate divided by 60, rounded down.
CPU and PPU code is generated at build time. Runtime optimization flags
do not change it, and loading generated Ruby files is unsupported.
Unsupported ROMs and settings raise `NotImplementedError`.
ZIP archives use the upstream extractor before native initialization.

## Tests and benchmarks

`test:extension` runs the Ruby API, driver and CLI tests.
`test:standalone` runs the NES, CPU, PPU, APU and standalone suites. Use `TESTOPTS` for Minitest
arguments. To run a single test, use

```sh
bundle exec rake test:standalone TESTOPTS='--name=/bank_switching/'
```

- [NES](test/nes_test.rb) compares CPU, APU and PPU registers and rendering
  buffers after reset and each step, and checks arena usage after warmup.
  It compares PRG and CHR data for one and two PRG banks with both CHR RAM and CHR ROM.
- [CPU](test/cpu_test.rb) covers all 256 opcodes from two initial states,
  controller reads and the fetch and store mappings.
- [PPU](test/ppu_test.rb) checks sprite DMA, mirroring and background lookups.
- [APU](test/apu_test.rb) checks oscillator clocks, DMC DMA and mixer samples.
- [Extension](test/extension_test.rb) checks the public API, CLI output,
  custom drivers, unsupported options and disposal on native and Ruby errors.
  It compares video and audio against upstream at 11,050, 48,000 and 96,000 Hz
  and checks both sprite limits using a ROM with nine sprites on one scanline.
  A TracePoint checks for Ruby method calls during headless frames.
- [Standalone](test/standalone_test.rb) checks initialization, the full
  180-frame traces across sprite limits and audio formats, the benchmark and rejection of invalid ROMs and options.

Set `FRAMES=10` for a shorter NES and extension comparison.
The [test helper](test/test_helper.rb) uses the upstream NES directly. [NativeNES](test/support/native_nes.rb) renders
[a C program](test/support/native_nes.c.in) and links it once per test
process to the standalone build's `optcarrot.o`. This temporary executable lets
tests inspect and modify registers without exposing them in the Ruby API.

The bus test reads method tags and pulse channel identities from the generated
C tables and compares the selected operations with upstream for all 65,536
addresses and the first out-of-range address. The background test writes a full page through
PPUDATA for every logical page under horizontal and vertical mirroring.
It compares every cache entry with a fresh upstream `setup_lut` result.

Set `RUNS` to a positive odd number (default 3). Each measurement starts
a fresh process. The [benchmark task](rakelib/benchmark.rake) rotates the order of the modes and checks
each final checksum against `59662`. It skips unavailable JITs.

```sh
bundle exec rake benchmark RUNS=5
```

The task runs upstream Optcarrot with the interpreter, YJIT and ZJIT.
For each engine it measures three code generation settings.

- **Default** uses the original Ruby methods.
- **`--opt`** enables every upstream CPU and PPU optimization.
- **Matched** uses the same CPU and PPU generator options as
  [Kikyo's build](rakelib/config.rb). The empty `--opt-cpu=` selects
  generated CPU code with no optional transformations. The PPU uses
  the five options listed below.

The extension runs with both JITs disabled. Both native builds use
the matched options at translation time. All modes run Lan_Master for
180 frames using the upstream benchmark convention. The last nine
frame intervals measure neither startup nor total elapsed time. JIT
compilation can still affect these frames, so the results do not
establish steady-state performance for longer runs.

Median fps over five runs per mode on arm64 macOS with Ruby 4.0.10.
All 55 runs produced checksum `59662`.

| Upstream engine | Default | `--opt` | Matched |
| --- | ---: | ---: | ---: |
| Interpreter | 48.91 | 130.20 | 69.67 |
| YJIT | 195.58 | 131.82 | 62.22 |
| ZJIT | 58.17 | 132.98 | 67.72 |

| Kikyo build | Median fps |
| --- | ---: |
| CRuby extension | 3112.03 |
| Standalone | 3172.37 |

The fastest upstream configuration here was YJIT with the default Ruby
methods. Relative to that baseline, the extension ran at 15.9 times
the frame rate and the standalone executable at 16.2 times.

## Translation boundary

The generator passes the unmodified upstream NES, CPU, PPU, APU, ROM and pad
sources to Kikyo with `skip_undeclared: true`. The translated code uses `Array[i32]` for
pixels and audio samples and `Array[sprite?]` for the sparse sprite map.
The standard runtime keeps capacity across `clear` and fills gaps in
the sprite map with `nil`. The host checks the length of both outputs
each frame. The [external signatures](sig/optcarrot.rbs)
mark `sprite` and `attribute` tuples with `%a{kikyo:reference}`. A sprite
written through a local is visible through the sprite map. Background
updates and lookups share the same attribute rows.

The RBS signatures mark the driver classes, `ROM.load` and `ROM#load_battery` with
`%a{kikyo:extern}`. Kikyo emits the C prototypes. The [standalone implementation](standalone/drivers.c) supplies the requested audio
format and an index palette. The extension uses [Ruby configuration](ext/config.c)
and [Ruby drivers](ext/drivers.c).
Each method receives all its arguments. The fixed configuration getters
use literal return types and `%a{pure}`, so the generated C code can omit
the calls and the unreachable Ruby branches. No handwritten Ruby support
classes or source overlays are needed.

Kikyo compiles `NES#step`, `NES#save_fps_history?` and the empty NROM
`ROM#vsync` directly. The generated step preserves the upstream call order, frame
numbering and FPS history. The standalone runner times frames in `main.c`.
The extension caches the FPS history and logging flags during initialization.
When enabled, FPS history grows
in the NES arena as an ordinary `Array[Float]`. The extension
mirrors each append in the Ruby array before the audio callback.
It keeps the exact Ruby reading, including the initial integer zero
and custom driver results. Verbose
logging stays in the extension at the end of the audio callback.
The constant log level disables the Ruby string formatting branch.

[The RBS declarations](sig/optcarrot.rbs) define the possible targets of
`CPU::read_handler` and `CPU::write_handler`. Each eligible method names
its set with `%a{kikyo:method ...}`. [The translation script](rakelib/translate.rb)
specializes Kikyo's method sets for the CPU bus. It takes the RAM and PRG
array types from the read alias and registers `@ram.method(:[]=)` using
the type of `ram`. This convention only applies to the Optcarrot translation.
At load time the compiled CPU, APU,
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

`oc_execute` passes the NES context and persistent arena to the generated
step function. The following figures are for Lan_Master on arm64 macOS
with FPS history disabled. The total includes `oc_state_size()` and the
sum of `malloc_size` for live arena blocks. It excludes Ruby objects,
generated static data and process overhead.

| Measurement | Standard allocator | Optcarrot allocator |
| --- | ---: | ---: |
| Fixed state (bytes) | 208 | 248 |
| After load (total bytes) | 2,839,568 | 2,617,592 |
| Frame 1 (total bytes) | 3,452,976 | 2,912,504 |
| Frame 3,601 (total bytes) | 3,452,976 | 2,912,504 |
| Live arena blocks on frame 1 | 17,192 | 97 |

The NES test checks that the arena mark stays unchanged for 3,600
frames after the first frame. Enabling FPS history retains one reading per
frame in both C and Ruby. Changing mirroring replaces the PPU lookup tables in their own arena.

DMC reads use the original `CPU#dmc_dma` and `fetch`. The static bus
dispatch includes handlers that can re-enter the APU, so this project
opts into `allow_recursion`. The DMC starts at or above `0xc000` and
wraps to `0x8000`, so only PRG handlers are reachable on these mappers.

[The translation script](rakelib/translate.rb) runs the upstream CPU
and PPU builders in Ruby at build time and passes their output to
`Project#add_instance_methods`. Kikyo parses the generated source directly.
The CPU builder disables
debug logging. The PPU builder uses `clock_specialization`, `fastpath` and
`batch_render_pixels` to draw eight pixels together when the clock budget
allows it. `split_show_mode` and `split_a12_checks` select the loop for
the current display and mapper state before iterating. Kikyo reserves
space once for the resulting chain of integer array pushes and writes
the pixels in order. Both builds use the same options and ordinary `-O3`.
Prism parses each generated `def self.run` as an instance specialization.
No overlay or `kikyo:replace` annotation is needed.

Kikyo translates the upstream `NES#initialize` method. It creates the
CPU, APU, PPU and Pads in the NES arena and connects them in Ruby
source order. The CPU and NES share the same APU and PPU. `NativeNES`
checks these references after loading.

The standalone C API accepts an `oc_options_t` through `oc_load_with_options`.
Start with `OC_DEFAULT_OPTIONS` or use `oc_load` for the defaults.
The standalone caller controls the frame count. The extension keeps the Ruby-facing drivers and FPS history.

[The iNES loader](src/rom.c) checks format, size and mapper support before
initialization. The host-specific `ROM.load` calls `oc_rom_from_image`, which passes a mutable copy of the image to the
translated `ROM#initialize`. The upstream code calls `ROM#parse_header`,
extracts banks with `slice!`, maps the first and last PRG banks and calls
`PPU#nametables=` and `PPU#set_chr_mem`. The original `@prg_ref` is now a
65,536-element `Array[u8?]`. The lower half stays nil. This uses more
memory than the previous 32 KiB buffer with an address offset.

The ROM loader sets the out-of-range CPU bus handlers. After initialization,
the [standalone loader](standalone/nes.c) invokes the translated `NES#reset` to build the bus
and boot the CPU. In the extension, `NES#run` invokes reset itself.
Battery-backed ROMs are excluded before loading, so the C binding
for `ROM#load_battery` does nothing and the basename is empty.

The generators depend on the pinned upstream syntax, mappings and instance
variables. Rebuild and run both differential tests after changing the checkout.
