# Running Optcarrot through Kikyo

The example targets [Optcarrot at c215378](https://github.com/mame/optcarrot/tree/c215378a27b2dce8d8e5d98a3ed75e0354c5a840).
The adapted code uses [Optcarrot's MIT license](LICENSE.md).
Use CRuby with development headers, Clang, make and the Naraku bundle.
Run these commands from the Naraku root, starting with a separate checkout for the emulator and ROM.

```sh
git clone https://github.com/mame/optcarrot.git build/optcarrot-upstream
git -C build/optcarrot-upstream checkout --detach c215378a27b2dce8d8e5d98a3ed75e0354c5a840
bundle exec ruby kikyo/examples/optcarrot/build.rb
bundle exec ruby -Ibuild/optcarrot-upstream/lib kikyo/examples/optcarrot/test.rb
```

Run the original benchmark entry point with the native methods loaded.

```sh
bundle exec ruby -Ibuild/optcarrot-upstream/lib -r./kikyo/examples/optcarrot/lib/optcarrot_kikyo \
  build/optcarrot-upstream/bin/optcarrot --benchmark build/optcarrot-upstream/examples/Lan_Master.nes
```

The original CLI still calls `Optcarrot::NES.new.run`. The benchmark prints the FPS of
the last ten frames and a checksum of the last video frame. For a short test use
`FRAMES=10` with the test command. The test compares video, audio, CPU clock and
RAM, registers and audio channel state after every frame with an upstream run
before loading the extension. It also runs each opcode individually from two
initial register states and compares the resulting CPU registers and RAM.

To alternate fresh processes and compare the median FPS of three runs per mode,
run the following command. The script checks the final checksums across runs.

```sh
bundle exec ruby kikyo/examples/optcarrot/benchmark.rb 3
```

## Measuring the host boundary

The target is 1,800 fps on the upstream headless benchmark with matching frame
results. At this rate a frame takes about 556 microseconds. Use the uninstrumented
benchmark above for speed measurements.

Run `bundle exec ruby kikyo/examples/optcarrot/build.rb --profile` to build a
separate instrumented extension in `build/kikyo-optcarrot-profile`. After 120
warmup frames it counts host calls over 60 frames and estimates inclusive time
from samples. Dispatch counts calls to Ruby methods through the host API. Access
includes instance variables, array operations and other host conversions. A
callback can invoke other callbacks, so their times overlap. Instrumentation
and clock reads affect short calls.

## Translation boundary

[build.rb](build.rb) passes upstream `nes.rb`, `cpu.rb`, `ppu.rb` and `apu.rb`
directly to Kikyo together with [helpers](lib/helpers.rb). All types and
translation choices live in [sig/optcarrot.rbs](sig/optcarrot.rbs). The
checkout stays unchanged. The build loads upstream Ruby to run its code
builders. Kikyo parses the helpers and replacement bodies without loading
them into the emulator.

Kikyo translates the original bodies of `NES#reset`, `CPU#current_clock`,
`CPU#next_frame_clock`, `CPU#peek_nop` and `CPU#peek_jam_2`. It also evaluates
the integer expressions for the mixer coefficients from the original APU.
The C extension prepares temporary device structs for the calls. The
`Device` helper forwards reset, boot and battery loading to Ruby.

Methods marked `%a{kikyo:replace}` use separate Ruby bodies.
[replacements/nes.rb](replacements/nes.rb) supplies the constructor, frame
step and run loop. The extension attaches the methods through a prepended
module, uses `rb_ensure` for disposal and delegates StackProf runs to the
original driver.

[tools/device_loops.rb](tools/device_loops.rb) uses the pinned upstream CPU and
PPU code builders at build time. Prism reads their opcode and clock loops and
the adapter writes replacement methods in `build/kikyo-optcarrot/devices.rb`. Kikyo emits
C switches for all 256 opcodes and the PPU clock handlers.

[tools/cpu_support.rb](tools/cpu_support.rb) imports clock constants and
synchronizes registers around mapped I/O. The build checks that all opcode handlers
resolve to translated methods. The original CPU clock scheduler calls a
native APU divider while the DMC is idle. Active DMA and frame IRQ events
synchronize with the Ruby APU. The branch instructions,
register transfers, logical operations, rotates and immediate addressing use the original Ruby bodies.
[replacements/cpu.rb](replacements/cpu.rb) covers memory dispatch, RAM
mirroring, indirect addressing, stack operations, arithmetic and comparisons.
The CPU uses a native 2 KiB working RAM during execution and publishes the
selected page before sprite DMA. Mapped arrays can be read directly.
[ext/cartridge.h](ext/cartridge.h) copies fixed NROM program banks and
read-only character memory into native arrays at reset. Both devices retain
the same cartridge. Writable character RAM and bank-switching mappers use
the current mapping at each PPU run. Method-based memory mappings still go
through Ruby.

The clock state
machine replaces the need to suspend a Fiber.
Sprite evaluation uses native registers during
the PPU clock loop. [replacements/sprites.rb](replacements/sprites.rb) adapts
the phase dispatch and packs priority, sprite-zero and colour into each
sprite map entry. Kikyo translates phases 1–3 and 5–9 directly from upstream. The scroll counters, display flags and address
calculations use the original PPU methods. [replacements/background.rb](replacements/background.rb)
implements pattern fetches and pixel composition. The PPU uses native arrays
for pattern memory, name tables, sprite RAM, the 16-pixel background window
and palette indices. Each run reads the current four mapped name tables.
The original two pattern fetch methods run directly on native arrays. The extension appends
the output in batches at each synchronization point.

Use the default benchmark options. Upstream
`--opt` and `--load-*` options can install singleton methods that override the
native loops, and the generated loops omit debug tracing.

[replacements/apu.rb](replacements/apu.rb) translates the sample loop, buffer flush, vertical
synchronization and mixer, including its DC filter. Kikyo translates the original DMC sample
method and [the pulse, triangle and noise implementations](replacements/channels.rb).
The mixer reads the oscillator state before a batch of samples and synchronizes
it at frame counter events. [lib/channels.rb](lib/channels.rb) handles this
transfer.

The [host API](tools/host.rb) exposes Ruby objects through a value struct.
The CRuby collector owns the objects in the NES instance variables. The
generated C only borrows values during a call. Mapper callbacks,
parts of the PPU, APU clock events, file I/O, drivers and reporting still use the
upstream checkout. This example targets the headless Lan Master benchmark.
Generated files stay in
`build/kikyo-optcarrot`. Rebuild the extension after editing the example.
