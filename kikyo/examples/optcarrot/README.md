# Running Optcarrot through Kikyo

The example targets [Optcarrot at c215378](https://github.com/mame/optcarrot/tree/c215378a27b2dce8d8e5d98a3ed75e0354c5a840).
The adapted code uses [Optcarrot's MIT license](LICENSE.md).
Use the Naraku bundle and a C11 compiler on a POSIX system.
Run these commands from the Naraku root, starting with a separate checkout for the emulator and ROM.

```sh
git clone https://github.com/mame/optcarrot.git build/optcarrot-upstream
git -C build/optcarrot-upstream checkout --detach c215378a27b2dce8d8e5d98a3ed75e0354c5a840
```

## Rake tasks

Run the following commands from `kikyo/examples/optcarrot`. The test and benchmark
tasks build their prerequisites automatically. Rake tracks the upstream
sources, Kikyo compiler and runtime, RBS and C files. A build of both
targets shares one translation. Build outputs stay under `build/` at the repository root.

```sh
bundle exec rake -T
bundle exec rake build
bundle exec rake test
bundle exec rake benchmark RUNS=5
```

Running `bundle exec rake` builds and tests both targets.

| Directory | Contents |
| --- | --- |
| [rakelib](rakelib) | Build paths, Ruby-to-C translation and benchmark scripts |
| [sig](sig) | External RBS for the emulator and host bindings |
| [lib](lib) | Ruby entry point |
| [bin](bin) | Command-line entry point |
| [src](src) | Shared C implementation of the ROM loader, driver interface and allocator |
| [ext](ext) | CRuby binding settings, build configuration and driver adapter |
| [standalone](standalone) | C entry point for the headless runner |
| [test](test) | Differential tests against upstream Ruby |

## Standalone C benchmark

```sh
bundle exec rake build:standalone
../../../build/kikyo-optcarrot-standalone/optcarrot --benchmark ../../../build/optcarrot-upstream/examples/Lan_Master.nes
bundle exec rake test:standalone
```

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
They produce identical `optcarrot.c` and `optcarrot.h`. The shared API lives in
[nes.h](src/nes.h) and [rom.h](src/rom.h). [Rakefile](Rakefile) generates
`bindings.h` from the two `%a{kikyo:cext}` annotations on `NES#initialize`
and `NES#run`. [The extension](ext/extension.c) wraps the generated bindings in two module
functions on `Optcarrot::Native`. The [Ruby wrapper](lib/optcarrot.rb)
defines `Optcarrot::NES` and preserves the original `FPS` constant.

- `Native.nes_new(conf)` allocates the NES and its context.
  The C configuration refers to the context and arena owned by this handle.
  The translated initializer consumes the ROM bytes during construction.
  Each handle keeps its own drivers even when two handles share a Ruby Config.
  The TypedData handle releases its arenas on collection.
- `Native.nes_run(@native_nes)` connects the Ruby drivers while the
  generated binding calls `oc_nes_run`. An `rb_ensure` disconnects them
  even if a Ruby callback raises. The extension never needs the Ruby
  `NES` instance. CPU, PPU, APU, ROM and Pads stay in C.

```sh
bundle exec rake build:extension
bundle exec rake test:extension
```

The [CLI](bin/optcarrot) loads `optcarrot` from this example's `lib`.
Only that directory is added to the Ruby load path. The extension needs
the upstream checkout at build time. You can run it with the local
`bin/optcarrot`, `lib/optcarrot.rb`, the built extension in its original
relative location and a ROM.

[The build](rakelib/drivers.rb) uses `Kikyo::CRuby::Dynamic` to compile
the option parser, palette, driver classes, ZIP extractor and CPU/PPU
code printers into `ruby_drivers.h`. The generated functions use the CRuby
API for Ruby objects and dynamic dispatch. Driver selection initializes
compiled features on demand. External libraries such as FFI and zlib
are still loaded through Ruby when needed. For `--dump-cpu` and
`--dump-ppu`, the build extracts method templates from the upstream files
and embeds them as data. The CPU clock lookup uses the known clock
constants. The generated emulation loop uses the separate typed C build.

```sh
bundle exec ruby -Ilib bin/optcarrot --benchmark ../../../build/optcarrot-upstream/examples/Lan_Master.nes
```

The CLI calls `Optcarrot::NES.new.run`. Each instance supports
one run. The Ruby wrapper builds the configuration and delegates to
the two native methods. Kikyo translates the original `NES#run`, including
reset, the frame loop and the method-level `ensure`. The signature fixes
`stackprof_mode` to false, so StackProf is disabled.

The [C adapter](ext/extension.c) implements the `dispose` extern by
passing the checksum to `NES::Drivers`, which prints the requested statistics
and closes the drivers. The translated ensure calls it on success and on
Kikyo errors. A Ruby driver exception unwinds past the C runtime, so
the extension also ensures disposal if the translated cleanup was skipped.
Custom input drivers receive an object with `keydown` and `keyup`.
Custom video and audio drivers receive frozen arrays. Default headless
frames update timing in C without calling Ruby methods or building output arrays.

The extension uses the same trusted iNES format as the standalone runner.
Unsupported ROMs and settings raise `NotImplementedError`.
ZIP archives use the compiled upstream extractor during initialization.

## Tests and benchmarks

`test:reference` runs the NES, CPU, PPU and APU differential tests with
upstream Ruby on the load path. `test:extension` runs those tests and
then tests the local entry point in a separate process.
`test:standalone` runs the standalone suite. Use `TESTOPTS` for Minitest
arguments. To run a single test, use

```sh
bundle exec rake test:extension TESTOPTS='--name=/bank_switching/'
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
  A TracePoint checks for Ruby method calls during headless frames.
- [Standalone](test/standalone_test.rb) checks initialization, the full
  180-frame trace, the benchmark and rejection of invalid ROMs.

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

Set `RUNS` to a positive odd number (default 3). Each measurement starts
a fresh process. The script rotates the order of the modes and checks
each final checksum against `59662`. It skips unavailable JITs.

```sh
bundle exec rake benchmark RUNS=5
```

The script runs upstream Optcarrot with the interpreter, YJIT and ZJIT.
For each engine it measures three code generation settings.

- **Default** uses the original Ruby methods.
- **`--opt`** enables every upstream CPU and PPU optimization.
- **Matched** uses the same CPU and PPU generator options as
  [Kikyo's build](rakelib/translate.rb). The empty `--opt-cpu=` selects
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
the calls and the unreachable Ruby branches. The Ruby entry point handles configuration validation, file input and
reporting through `NES::Drivers`.

Kikyo compiles `NES#step`, `NES#save_fps_history?` and the empty NROM
`ROM#vsync` directly. The generated step preserves the upstream call order, frame
numbering and FPS history. [The driver interface](src/drivers.h) is
included in the generated header so the standalone build stays self-contained.
Standalone builds leave their ports disconnected and time frames in
`main.c`. The extension keeps the driver callbacks on the stack during
`nes_run`. Each callback has access to the native handle, so it can read the pads
and buffers without copying them across the interface. When enabled, FPS history grows
in the NES arena as an ordinary `Array[Float]`. The extension
mirrors each append in the Ruby array before the audio callback.
It keeps the exact Ruby reading, including the initial integer zero
and custom driver results. Verbose
logging stays in the extension at the end of the audio callback.
The constant log level disables the Ruby string formatting branch.

[The translation script](rakelib/translate.rb) uses `Project#infer_methods` to find possible bus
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

[The translation script](rakelib/translate.rb) registers the upstream CPU and PPU builders
as trusted build-time methods. Kikyo follows the selected `eval` branch
of each initializer with a fixed configuration. The CPU builder disables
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

[The driver bindings](src/drivers.c) prepare the configuration, driver ports
and palette. They return the configuration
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

The ROM loader sets the out-of-range CPU bus handlers. After initialization,
the [standalone loader](src/nes.c) invokes the translated `NES#reset` to build the bus
and boot the CPU. In the extension, `NES#run` invokes reset itself.
Battery-backed ROMs are excluded before loading, so the C binding
for `ROM#load_battery` does nothing and the basename is empty.

The generators depend on the pinned upstream syntax, mappings and instance
variables. Rebuild and run both differential tests after changing the checkout.
