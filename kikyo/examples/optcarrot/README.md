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

The executable uses one machine per process. The generator runs upstream
`NES#reset` on a blank cartridge and emits the initial device graph and lookup
tables into `core.c`. No benchmark ROM data or frame results are embedded.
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
upstream. Five local runs on Apple silicon gave a median of 3060.18 fps
and a final checksum of 59662 in every run.

## Optional CRuby extension

This separate target needs CRuby development headers and make.
It keeps upstream Ruby drivers and supports dynamic mapper callbacks.
The targets share `sig/optcarrot.rbs` and select either `sig/standalone.rbs`
or `sig/extension.rbs` for the device and buffer types.

```sh
bundle exec ruby kikyo/examples/optcarrot/build.rb
bundle exec ruby -Ibuild/optcarrot-upstream/lib kikyo/examples/optcarrot/test.rb
```

Run the original benchmark entry point with the native methods loaded.

```sh
bundle exec ruby -Ibuild/optcarrot-upstream/lib -r./kikyo/examples/optcarrot/lib/optcarrot_kikyo \
  build/optcarrot-upstream/bin/optcarrot --benchmark build/optcarrot-upstream/examples/Lan_Master.nes
```

The original CLI still calls `Optcarrot::NES.new.run`. The benchmark calculates FPS
from the last ten timestamps (nine frame intervals) and prints the checksum
of the last video frame. For a short test use
`FRAMES=10` with the test command. The test compares video, audio, CPU clock and
RAM, registers and audio channel state after every frame with an upstream run
before loading the extension. It also runs each opcode individually from two
initial register states and compares the resulting CPU registers and RAM.
Tests cover aligned and wrapping sprite DMA, DMC playback with looping and
interrupts, and serial reads of both controllers past the eighth button.
A TracePoint checks for interpreted Ruby method calls during these tests
and every native step.
The timed benchmark runs in separate processes without TracePoint.

To alternate fresh processes and compare the median FPS of three runs per mode,
run the following command. The script checks the final checksums across runs.

```sh
bundle exec ruby kikyo/examples/optcarrot/benchmark.rb 3
```

On arm64 macOS with Ruby 4.0.10 and Apple Clang 21, two batches of five runs per mode
using `benchmark.rb 5` with generated CPU bus dispatch gave the following results.
Where supported, the extension
exports only its Ruby initializer and leaves generated symbols local.

| Mode | FPS in execution order within mode | Median FPS |
| --- | --- | ---: |
| Upstream 1 | 33.37, 24.43, 34.44, 37.43, 39.74 | 34.44 |
| Kikyo 1 | 265.91, 1831.50, 1321.97, 1839.74, 1835.61 | 1831.50 |
| Upstream 2 | 47.43, 48.29, 47.30, 48.19, 48.20 | 48.19 |
| Kikyo 2 | 1837.48, 1843.13, 1883.24, 1870.71, 1899.94 | 1870.71 |

All twenty runs reported checksum `59662`. These timings depend on the host
and cover only the final window. The differential test covers all 180 frames.

An earlier wall-clock measurement at `258a132a1` of **all** 180 headless
steps gave a median of 1449.10 fps over five runs on the same host. This includes the initial
frames and excludes construction, reset and disposal. The instrumented build
counted 5332 PPU runs during the first 60 frames and 60 in each subsequent
60-frame interval. Each synchronization currently reloads PPU state and
name tables. To reproduce the full-window measurement, run the following
from the repository root.

```sh
bundle exec ruby -Ibuild/optcarrot-upstream/lib -r./kikyo/examples/optcarrot/lib/optcarrot_kikyo -e '
5.times do
  nes = Optcarrot::NES.new(["--headless", "build/optcarrot-upstream/examples/Lan_Master.nes"])
  nes.reset
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  180.times { nes.step }
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  puts "#{(180 / elapsed).round(2)} fps overall, checksum #{nes.ppu.output_pixels.pack("C*").sum}"
  nes.dispose
end'
```

## Measuring the host boundary

The target is 1,800 fps on the upstream headless benchmark with matching frame
results. At this rate a frame takes about 556 microseconds. Use the uninstrumented
benchmark above for speed measurements.

Run `bundle exec ruby kikyo/examples/optcarrot/build.rb --profile` to build a
separate instrumented extension in `build/kikyo-optcarrot-profile`. After 120
warmup frames it counts host calls over 60 frames and estimates inclusive time
from samples. The profile groups operations by the declarations in [sig/host.rbs](sig/host.rbs).
The dispatch group counts explicit Ruby method calls. The field, array,
convert and custom groups measure the other operations. Custom expressions
may call Ruby themselves. A
callback can invoke other callbacks, so their times overlap. Instrumentation
and clock reads affect short calls.

## Translation boundary

[build.rb](build.rb) passes upstream `nes.rb`, `cpu.rb`, `ppu.rb`, `apu.rb` and `pad.rb`
directly to Kikyo. Only [the loader](lib/optcarrot_kikyo.rb) is required at
runtime from this example. [lib/support/](lib/support/) adds methods used by generated
C, while [lib/overlay/](lib/overlay/) overrides specific upstream bodies.
Both directories are build inputs. Write method and local types inline in
`lib/support/`. Keep shared fields, upstream signatures and replacement directives
in [sig/optcarrot.rbs](sig/optcarrot.rbs). The build applies `only_signatures`
to the upstream paths so the checkout stays unchanged. It loads upstream Ruby to run its code
builders. Kikyo parses the helpers and replacement bodies without loading
them into the emulator.

Kikyo translates the original bodies of `NES#reset`, `PPU#setup_frame`,
`CPU#vsync`, `CPU#current_clock`,
`CPU#next_frame_clock`, `CPU#peek_nop` and `CPU#peek_jam_2`. It also evaluates
the integer expressions for the mixer coefficients from the original APU.
The C extension prepares temporary device structs for the calls. Device handles call reset, boot and battery loading through RBS host bindings.

Methods marked `%a{kikyo:replace}` use separate Ruby bodies.
[lib/overlay/nes.rb](lib/overlay/nes.rb) supplies the constructor, frame
delivery and run loop. The build reads the device calls in `NES#step`
up to the first input tick and binds them in source order. It omits the
empty `ROM#vsync` on NROM and preserves the callback on custom mappers.
The extension attaches the methods through a prepended
module, uses `rb_ensure` for disposal and delegates StackProf runs to the
original driver.

[tools/device_loops.rb](tools/device_loops.rb) uses the pinned upstream CPU and
PPU code builders at build time. Prism reads their opcode and clock loops and
the adapter emits `CPU#run` and `PPU#render`. The `PPU#run` adapter synchronizes
registers before invoking the native renderer from either the CPU or frame end. Kikyo emits
C switches for all 256 opcodes and the PPU clock handlers. The upstream
PPU builder's `fastpath` groups eight clocks when all eight fit before the
next synchronization target. It retains the single-clock path otherwise.
`clock_specialization` folds tests of the current horizontal clock before
Kikyo reads the loop.

[tools/cpu_support.rb](tools/cpu_support.rb) imports clock constants and
synchronizes registers at the boundaries of the CPU loop and when a register
access advances the PPU. The build rejects untranslated opcode handlers.
Kikyo compiles interrupt scheduling, branch instructions, register transfers,
logical operations, rotates, indexed addressing, comparisons and add/subtract
with carry from the original bodies. For example, the CPU reads bit 8 of
a signed difference with `data[8]` to determine the carry flag.
[tools/register_map.rb](tools/register_map.rb) registers the APU, PPU, NROM
and pads on one upstream CPU in reset order. It reads the final `@fetch`
and `@store` tables and generates the CPU, PPU and APU dispatchers together.
The native `fetch` and `store` specialize the upstream double lookup into
range tests and switches. The original `peek_ram` and `poke_ram` handle
mirroring. The test compares the generated Ruby dispatchers with the
upstream handlers and arguments for all 65,536 addresses in both directions.

[lib/support/mapper.rb](lib/support/mapper.rb) synchronizes registers for
dynamic mappings. Before sprite DMA it publishes the whole 2 KiB RAM
snapshot, including direct stack and zero-page writes. The build translates the original
`peek16` and `dmc_dma` expressions, binding indexed reads to `fetch`
and DMC reads to the cartridge window. Going through the full bus would introduce
a cycle from DMA through memory-mapped I/O back to the DMA scheduler. All instruction bodies
come from the upstream CPU, including `_rti` and `_sbx`. The scratch register
`@data` is signed so that SBX can retain a negative difference.
Kikyo compiles the original stack read in `pull16` by evaluating the first
`pull8` before the second in `pull8 + 256 * pull8`.
The CPU uses a native 2 KiB working RAM and copies sprite data directly from
it or through the emulated bus according to the DMA timing. The CPU holds two native pad structs during a run. Kikyo compiles
`Pads#peek_401x`, `Pads#poke_4016`, `Pad#peek`, `Pad#poke` and `Pad#poll_state`
directly. The extension synchronizes the serial streams and strobes at the
CPU boundary.

[ext/cartridge.h](ext/cartridge.h) copies fixed NROM program banks and
read-only character memory into native arrays at reset. Both devices retain
the same cartridge. Writable character RAM and bank-switching mappers use
the current mapping at each PPU run. The CPU loop shares a snapshot of
PPU registers and sprite RAM with the original register handlers and
`CPU#sprite_dma`. It synchronizes the snapshot when the PPU advances.
[tools/register_map.rb](tools/register_map.rb) records the reads and writes
installed by `PPU#reset` at build time. It generates dispatch for the mirrored
window, the exceptional read at `$3000` and sprite DMA at `$4014`.
[lib/support/ports.rb](lib/support/ports.rb) publishes sprite data. The original
`setup_frame`, `sync` and `vsync` handle timing, including the first frame and
blank pixel padding. `peek_2007` reads the same mapped banks as the renderer.
Snapshots retain aliases between mirrored banks. `update_output_color`
uses typed pixel buffer accessors to update the Ruby palette. The original
`poke_2005` rotates the 16-element background window in place. The PPU reads the name
tables directly, without maintaining the Ruby renderer's tile caches.

The clock state machine replaces the need to suspend a Fiber.
The original `update_address_line` and `update_scroll_address_line` detect
A12 rising edges. Only delivery to an installed mapper monitor calls Ruby.
The test compares edge times both for CPU writes and for PPU rendering.
Sprite evaluation uses native registers during the PPU clock loop.
The extension validates the sprite buffer at entry. Kikyo translates
the original phase dispatch, all nine phases, `open_sprite` and
`load_extended_sprites` directly from upstream. The nullable `@sp_phase`
preserves the original end-of-evaluation state.
The extension validates the resumed OAM cursor against its slot and phase
before the upstream even-clock handler reads sprite memory.
The original `load_sprite` reads the upstream pixel orders and assigns
references into a fixed pool. Its integer indices address the priority,
sprite-zero and colour fields of the shared object. The original
`render_pixel` reads these fields only when a sprite is present.
It performs composition and sprite-zero detection. The output adapter stores
one palette index per pixel and checks both the palette and buffer bounds.
The scroll counters, display flags and address calculations use the original
PPU methods. [lib/overlay/background.rb](lib/overlay/background.rb)
synchronizes the renderer with CPU-side register state.
[tools/background.rb](tools/background.rb) extracts the two map expressions
from upstream `setup_lut`. It binds the original `fetch_name` and `open_attr`
to those expressions and removes the corresponding cache updates from
`poke_2007`. Writes reach both the snapshot and the Ruby bank. The Ruby
renderer’s private lookup caches can therefore be stale after native writes.
The test compares all 65,536 name and 32,768 attribute lookups with the
original caches on randomized mirrored banks. The PPU uses native arrays
for pattern memory, name tables, sprite RAM, the 16-pixel background window
and palette indices. Each run reads the current four mapped name tables.
The extension copies the upstream `TILE_LUT` once at load time into 2 MiB
of native storage. Each row is an eight-byte tuple. Kikyo translates
`preload_tiles` and `load_tiles` as fixed-size slice writes, including the
in-place rotation by eight pixels. The original two pattern fetch methods
run directly on native arrays. The extension writes immediate palette values directly into the output array.
Other palette objects use the ordinary Ruby array API for GC write barriers.

Use the default benchmark options. Upstream
`--opt` and `--load-*` options can install singleton methods that override the
native loops, and the generated loops omit debug tracing.

Kikyo translates the original mixer, including its DC filter. It also
translates the envelope, length counter, DMC sampling and DMA, and the
frame IRQ scheduler. The DMC period and frame clock tables are computed
from upstream constants at build time. The CPU and mixer share one DMC
during a run so a sample observes the most recent DAC value.

[tools/apu_support.rb](tools/apu_support.rb) generates register transfers.
The shared CPU map includes the handlers from `APU#reset_mapping`
and the frame counter write installed by `Pads#reset`. Each mapped
address becomes a direct call to its channel method in a C switch. Unmapped addresses such as `$4009` and `$400d` do nothing.
The build also imports the triangle waveform from the upstream constant.

The original register methods share native channel state with the mixer.
Calls to `update` without arguments evaluate `@cpu.update` on the APU.
The C extension receiver writer saves state once per Ruby call, including
when `vsync` calls `flush_sound` and `proceed` internally.

In the RBS for `Oscillator`, `@wave_length` and `@envelope` default to
`nil`. Pulse supplies both, triangle supplies only the wavelength, and
noise supplies only the envelope. Kikyo checks the inherited register
methods for each concrete receiver. For example, `Triangle#poke_3` calls
the specialized `Oscillator#poke_3` via `super`, then reloads its counter.

The audio tables, sample buffers and palette RAM are Ruby arrays borrowed
as `Host::value_t`. [sig/host.rbs](sig/host.rbs) maps `[]` and `[]=` to
integer reads and writes, and `<<` to signed sample writes. Use `at`, `put`
and `push` explicitly for elements that are themselves Ruby objects.
This lets Kikyo translate
the original frame clock, sample loop, buffer flush and all channel samplers.
The noise sampler reads the original shift register tables. The triangle
and pulse samplers advance their waveform indices inside lookups.
The extension binds the original pulse, noise and clock tables once at
load time using `%a{kikyo:extern}`. It pins the Ruby rows for the lifetime
of the extension. Replacing those rows or reassigning the constants after
loading the extension is unsupported. The original register handlers
select the rows and save their Ruby identities back to each channel.
Pulse and noise declare `clock_envelope` in their own signatures so the
inherited body only runs on channels with an envelope.

### Remaining adapters

The two compatibility directories contain 188 lines, down from 638.
This count excludes the build tools and C extension, which grew to handle
source extraction, mapped devices and typed storage. The important change
is where the emulation logic comes from. For example, sprite loading,
palette mirroring, DMA timing and audio synthesis now use upstream code.

The current build replaces four methods by hand, including the adapter for
`PPU#run`. Eight other replacements come from upstream code and mappings at build time.
These are `CPU#run`, `fetch`, `store`, `peek16`, `dmc_dma`, `fetch_name`, `open_attr` and `poke_2007`.
The generators still depend on the pinned upstream syntax and device layout.
Count handwritten algorithms in helpers, generators and C adapters as well.

| Area | Source of device behavior | Host boundary |
| --- | --- | --- |
| APU (0 overrides) | All four former overrides use upstream bodies. | Reading tables and sharing sample buffers with Ruby. |
| NES (3 overrides) | The original step determines device order. Frame delivery and logging use host values. | Driver and mapper selection, optional profiling, overridden steps, reset, battery I/O and driver delivery. |
| PPU (1 override) and ports | The clock loop comes from the upstream builder. `run` transfers state across CPU and renderer calls. | Mapper callbacks, register synchronization and validation of externally supplied buffers. |
| CPU (0 handwritten overrides) | The build derives RAM and PRG windows and I/O targets from the upstream maps. | Dynamic mappings and register transfers around callbacks. |

[lib/support/helpers.rb](lib/support/helpers.rb) retains the pixel adapter
because it switches between native palette indices and Ruby color objects.
The PPU also uses a sparse map of sprite references, direct name and attribute lookups,
and a bounded pixel buffer. These are native representation choices.
Evaluate changing them separately from the Ruby integration. Preserve
bounds checks, compare every frame and measure throughput and table memory
before adopting a new representation. A lower line count alone does not
justify duplicating an algorithm in a generator or adding a device-specific
compiler rule.

Kikyo generates `host.h` and `host.c` from [sig/host.rbs](sig/host.rbs).
The host module declares direct ivar access separately from Ruby method
dispatch and array operations. [tools/host.rb](tools/host.rb) supplies only
the custom C expressions, including device entry points and conversions
for palette indices. The host API exposes Ruby objects through a value struct.
CRuby owns the NES object graph. Generated C borrows values during a call
and uses the C API for state and buffers. [ext/extension.c](ext/extension.c)
handles driver delivery. For the default headless drivers it reproduces the
empty input and audio ticks and the monotonic clock window of `Video#tick`.
Every frame still renders the full video and generates audio.

The native frame loop targets the supplied Lan Master NROM benchmark. CLI
parsing, object construction, device reset, ROM loading, battery I/O, disposal
and reporting still use upstream Ruby. Other mappers, custom drivers and
overridden steps can call Ruby during a frame. This is a CRuby extension
and requires the pinned upstream checkout. Generated files stay in
`build/kikyo-optcarrot`. Rebuild the extension after editing the example.
