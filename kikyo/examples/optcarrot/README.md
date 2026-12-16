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
RAM after every frame with an upstream run before loading the extension.

To alternate fresh processes and compare the median FPS of three runs per mode,
run the following command. The script checks the final checksums across runs.

```sh
bundle exec ruby kikyo/examples/optcarrot/benchmark.rb 3
```

## Translation boundary

[lib/nes.rb](lib/nes.rb) is a typed adaptation of the NES constructor, reset,
frame step and run loop. Kikyo compiles it and emits CRuby wrappers. The extension
attaches the methods through a prepended module. It uses `rb_ensure` for disposal
and delegates StackProf runs to the original driver.

[tools/device_loops.rb](tools/device_loops.rb) uses the pinned upstream CPU and
PPU code builders at build time. Prism reads their opcode and clock loops and
the adapter writes typed Ruby in `build/kikyo-optcarrot/devices.rb`. Kikyo emits
C switches for all 256 opcodes and the PPU clock handlers. The clock state
machine replaces the need to suspend a Fiber. [lib/ppu.rb](lib/ppu.rb)
implements pixel composition. Use the default benchmark options. Upstream
`--opt` and `--load-*` options can install singleton methods that override the
native loops, and the generated loops omit debug tracing.

[lib/apu.rb](lib/apu.rb) translates the sample loop, buffer flush, vertical
synchronization and mixer, including its DC filter. The build reads the mixer
coefficients from upstream. The generated code calls the Ruby oscillators once
per sample in their original order.

The [host API](tools/host.rb) exposes Ruby objects through a value struct.
The CRuby collector owns the objects in the NES instance variables. The
generated C only borrows values during a call. Instruction handlers, mapper callbacks,
parts of the PPU, oscillators, file I/O, drivers and reporting still use the
upstream checkout. This example targets the headless Lan Master benchmark.
Generated files stay in
`build/kikyo-optcarrot`. Rebuild the extension after editing the example.
