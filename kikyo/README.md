# Kikyo

Kikyo translates a typed subset of Ruby to C99.
Describe the types in inline RBS comments or separate RBS files.
The same translation can produce a standalone C library and wrappers for a CRuby extension.

## Quick start

From the repository root, run `bundle install` and make sure Clang is on your path.
Save the following as `translate.rb` and run `bundle exec ruby -Ikikyo/lib translate.rb`.

```ruby
require 'kikyo'

ruby = <<~RUBY
  module Demo
    # @kikyo cext
    #: (u32 x, u32 y) -> u32
    def self.maximum(x, y) = x > y ? x : y
  end
RUBY

project = Kikyo::Project.new(root: 'Demo', prefix: 'demo')
translation = project.translate(['demo.rb'], sources: { 'demo.rb' => ruby })
translation.verify!
File.write('demo.h', translation.header('demo.h'))
File.write('demo.c', translation.source('demo.rb', header: 'demo.h'))
```

Kikyo checks the generated C with Clang and writes a header and source file.
The header declares the function you can call from C.

```c
uint32_t demo_maximum(uint32_t x, uint32_t y);
```

Compile the source with `cc -std=c99 -I. -c demo.c`.
The optional `@kikyo cext` annotation also lets you [generate a Ruby wrapper](docs/cext.md#exporting-translated-methods).

## Examples

- [Optcarrot](examples/optcarrot/README.md) uses external signatures to translate an NES emulator into a standalone executable and a CRuby extension.
- [Naraku](../README.md#generate) uses Kikyo to compile parts of its regular expression compiler and generate Ruby bindings for its C API.

## Documentation

- [Project configuration](docs/project.md) covers source selection, external RBS and code generation.
- [Ruby language support](docs/language.md) describes types, supported constructs and restrictions.
- [Annotation reference](docs/annotations.md) covers inline comments, external RBS and C headers.
- [Runtime and memory management](docs/runtime.md) explains arenas, allocation and collection layouts.
- [Calling C](docs/c-api.md) covers header imports and external implementations.
- [CRuby extensions](docs/cext.md) explains how to call generated C from Ruby and Ruby from C.

## Development

Run `bundle exec rake test:kikyo` from the repository root.
Run `bundle exec rake test:kikyo:optcarrot` to test the [Optcarrot example](examples/optcarrot/).
See [Developing Kikyo](docs/internals.md) for the source layout and a walkthrough of how an array slice becomes a C call.
