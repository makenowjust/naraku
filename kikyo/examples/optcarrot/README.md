# Optcarrot with Kikyo

This example compiles two computations from [Optcarrot](https://github.com/mame/optcarrot/tree/c215378a27b2dce8d8e5d98a3ed75e0354c5a840)
and runs the emulator headlessly. Optcarrot and its benchmark ROM stay in a separate checkout.
The adapted code is covered by [Optcarrot's MIT license](LICENSE.md).

## Run

Use CRuby with development headers, a C compiler, make and the bundle for this repository.
Run these commands from the Naraku root.

```sh
git clone https://github.com/mame/optcarrot.git build/optcarrot-upstream
git -C build/optcarrot-upstream checkout --detach c215378a27b2dce8d8e5d98a3ed75e0354c5a840
bundle exec ruby kikyo/examples/optcarrot/build.rb
bundle exec ruby kikyo/examples/optcarrot/compare.rb build/optcarrot-upstream 180 5
```

The last two arguments are frames per run and runs per mode. Try `10 1` for a smoke test.
Rebuild after editing [kernels.rb](kernels.rb). The generated C, bindings and shared library
are in `build/optcarrot/`.

## What runs in C

* [PPU::TILE_LUT](https://github.com/mame/optcarrot/blob/c215378a27b2dce8d8e5d98a3ed75e0354c5a840/lib/optcarrot/ppu.rb#L43-L52)
  decodes two pattern bytes into eight palette indices. The example replaces
  `Integer#[]` with shifts and masks and unrolls the eight columns into a typed tuple.
  Kikyo returns a C struct by value. A small result converter in [build.rb](build.rb)
  turns it into a frozen Ruby array. The table is read-only during emulation.
  This saves time when loading Optcarrot, before the first frame.
* [APU::Mixer#sample](https://github.com/mame/optcarrot/blob/c215378a27b2dce8d8e5d98a3ed75e0354c5a840/lib/optcarrot/apu.rb#L377-L390)
  combines two channel sums once per audio sample. The annotated method uses
  unsigned 64-bit intermediates for the products. Ruby still clocks the channels,
  updates the DC filter and clips the result.

The CPU, the PPU's Fiber loop and the rest of the emulator stay in Ruby.
Both entry points use `@kikyo cext`. The only hand-written C is the tuple conversion
and extension initialization.

## Interpreting the comparison

[compare.rb](compare.rb) makes a temporary copy of the upstream library and replaces
the two call sites there. Each trial starts a fresh Ruby process. The order rotates
between runs.

| Mode | Library | Computation |
| --- | --- | --- |
| upstream | Original | Original Ruby |
| ruby | Patched | Annotated Ruby |
| kikyo | Patched | Native extension built from the same annotated Ruby |

[measure.rb](measure.rb) measures loading the library including the tile table and
any extension, then reports frames divided by total time inside `NES#step` on
`examples/Lan_Master.nes`. This differs from Optcarrot's last-ten-frames FPS.
Compilation, ROM loading, reset and hashing are outside those timers.
The script compares SHA-256 digests of all tile rows, all video frames and all
audio samples against the first upstream run. A mismatch fails the comparison.
The frame rate includes the Ruby/C call overhead. Small differences can reflect
run-to-run variation.
