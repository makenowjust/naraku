# C extensions

Choose the binding according to which side initiates the call.

- [Export translated Ruby methods](#exporting-translated-methods) with `@kikyo c_ext`.
- [Wrap an existing C API](#wrapping-an-existing-c-api) using its headers.
- [Call Ruby from translated code](#calling-ruby-from-translated-code) using a host RBS module.

## Exporting translated methods

Use `# @kikyo c_ext` on a public translated method to expose it through a separate extension.
The annotation leaves the generated C library independent of Ruby.
After the [quick start](../README.md#quick-start), write the wrappers and registration function to a separate file.

```ruby
File.open('demo_bindings.h', 'w') do |out|
  translation.c_ext_bindings(out, register: 'register_demo')
end
```

Compile this extension entry point alongside `demo.c` to expose `DemoNative.maximum`.

```c
#include <ruby.h>
#include "demo.h"
#include "demo_bindings.h"

void Init_demo_ext(void) {
  register_demo(rb_define_module("DemoNative"));
}
```

To try this example, copy `demo.c`, `demo.h` and `demo_bindings.h` to a new directory.
Save the entry point there as `demo_ext.c`.
In that directory, build and load the extension with the same Ruby used for translation.

```sh
ruby -rmkmf -e 'create_makefile("demo_ext")'
make
ruby -r./demo_ext -e 'p DemoNative.maximum(3, 7)'  # 7
```

The Ruby name is the C name without the project prefix.
For example, `ink_code_ranges_include` becomes `code_ranges_include`.
The `prefix:` option names the static C wrappers.
Omit `register:` to register the methods yourself using the returned hash of names and arities.

## Converting arguments and results

Kikyo infers arguments and results from the translation.
It converts integers and booleans directly and returns `nil` for `void`.
Supply `inputs:` and `results:` to map additional C types to conversion functions.
An `arena_inputs:` converter takes the runtime context, arena and Ruby value.
Methods that use these converters or need a runtime context require a `runner:` function.
The runner invokes the generated callback with a context, an arena and the Ruby arguments, then cleans up even when an exception occurs.
See `run_export` in [`ext/naraku/compiler.c`](../../ext/naraku/compiler.c) for an example.

For optional types, append `?` to the C type in the conversion table.
For example, the conversion key for `usize?` with prefix `demo` is `demo_usize_optional_t?`.

An instance method needs a receiver for each call.
Configure `receivers:` by C struct name and pass a `runner:`.
For example, Naraku uses the following entry.

```ruby
receivers = {
  'ink_char_sets_t' => { reader: 'char_sets_from_ruby', arity: 3, unpack: 'check_char_set_args' }
}
```

The reader takes the context, arena and first three Ruby arguments and returns a pointer valid for the call.
The optional `unpack:` function checks the remaining Ruby Array and its expected length before Kikyo reads its elements as arguments.
Omit `unpack:` to pass each argument separately.
Kikyo converts the arguments before obtaining the receiver, since Ruby coercions can release a native handle.

For a temporary receiver, set `by_value: true`.
Its reader takes only the specified Ruby arguments and returns the struct by value.
The wrapper passes a pointer to this local copy.
To persist changes, specify a `writer:` function that takes a pointer to the struct.
The wrapper calls it after a successful method call and before converting the result, provided the method uses the receiver.
Without a writer, changes to the copy are discarded.
This conversion alone does not require a runner.

Use `arguments:` when one Ruby value supplies several parameters.
List arguments in the order the extension receives them.
Each translated parameter must occur exactly once.
For example, this entry exposes `pipeline_check` with four arguments.

```ruby
arguments = {
  'ink_pipeline_check' => [:enc, :encoding_cache, { reader: 'flat_inputs', into: %i[nodes exprs] }, :warnings]
}
```

Kikyo calls `flat_inputs` with the context, arena, third Ruby argument and pointers to the two output variables.
It passes all five converted parameters to the C function in declaration order.
A result converter registered in `arena_results:` receives the context and arena before the return value.
Both conversions run inside the runner so temporary storage remains valid until conversion finishes.

## Constructors and persistent instances

Mark `initialize` and each method to export with `c_ext`.
Kikyo exposes the constructor as `<class>_new`.
It returns an opaque TypedData handle containing the instance and its runtime context.
Pass the handle as the first argument of subsequent instance calls.
The handle keeps the Ruby constructor arguments alive and pinned for converters that retain a Ruby object.
Release temporary data held by those arguments after initialization.
Arguments of later calls are only valid during their call.

Kikyo runs the translated methods in that context and releases all its arenas when the handle is collected.
Handles reject reentrant calls and cannot be reused after a call unwinds with a Ruby or runtime error.
Each separate handle owns independent storage.
The host can use `arena_inputs:` for application-specific configuration, for example in [Optcarrot](../examples/optcarrot/Rakefile).

```ruby
translation.c_ext_bindings(out,
                          arena_inputs: { 'oc_config_t*' => 'config_from_ruby' })
```

The [Ruby wrapper](../examples/optcarrot/lib/optcarrot/native.rb) defines `Optcarrot::Native` alongside the original `Optcarrot::NES`.
The handwritten `Native.config_new(conf)` wraps an upstream Ruby configuration.
`Native.nes_new(@native_conf)` and `Native.nes_run(@native_nes)` call the generated constructor and run bindings.
The extension keeps the Ruby configuration and drivers alive for the lifetime of the NES handle.

## Wrapping an existing C API

Use `project.api` to read the C declarations without translating any Ruby files.
For example, with [Naraku's project settings](../../rakelib/kikyo/project.rb), the public API spans two headers.

```ruby
require 'kikyo/c_ext'

api = project.api(header: %w[naraku.h naraku_prism.h], prefix: 'nk', namespace: 'Naraku::C')
```

Clang reads the declarations and their documentation comments together.
[`rakelib/generators/c_ext.rb`](../../rakelib/generators/c_ext.rb) generates the `Naraku::C` wrappers and registrations in `ext/naraku/bindings.c`.
Every public function in these headers is included unless explicitly skipped.
Generation fails if a conversion is missing.
The Onigmo compatibility API is separate.

Use ordinary C declarations for the common cases.
A pointer to constant bytes and its length consume one Ruby String.
A parameter named `out_*` supplies a result.
Multiple results become an Array.
A complete value struct becomes a Hash with Symbol keys.
Results made from Hashes, Arrays and Strings are frozen, including nested values.
Conversion leaves the caller's inputs alone.
Handles to mutable state retain their identity and lifetime.

A pair of output parameters such as `const demo_item_t** out_items` and `size_t* out_len` supplies a borrowed array that the wrapper copies into a frozen Ruby Array.
For a variable-length input like `const uint32_t* key, size_t key_len`, call `emitter.array_input('uint32_t')` to copy the Ruby Array into temporary storage.
The C function must finish using that storage before it returns.

The translator and the extension use the same array field rules.
For example,

```c
typedef struct {
  const uint8_t* name;
  size_t name_len;
  const uint32_t* numbers;
  size_t numbers_len;
} demo_entry_t;

const demo_entry_t* demo_entries(size_t* out_len);
```

`demo_entries` returns an Array of Hashes, each containing a binary String under `:name` and an Array of Integers under `:numbers`.
Neither length is exposed.
The same conversion works for nested value structs and arrays of structs.
For a nonstandard length name, set `array_field_lengths` in the project bindings, as for `nk_group_name_t` in [`rakelib/kikyo/project.rb`](../../rakelib/kikyo/project.rb).
Use `record_output` to preserve an existing tuple layout, rename a key or associate a string with the encoding of the owner.

A trailing `uint8_t* out_bytes, size_t cap` consumes the capacity and adds a frozen String to the results.
The C function returns a struct whose `written` field gives the number of bytes to keep.
With `@kikyo nullable: out_bytes`, a nil capacity passes NULL and zero to C and returns nil in place of the String.

## Opaque handles and ownership

See [C header directives](annotations.md#c-headers) for initialization and cleanup annotations.

Incomplete structs and types with `init` or `free` are implicitly opaque.
With only `opaque`, the host supplies handles through function results, output parameters or constants such as `Naraku::C::Encoding::UTF_8`.
A host can also provide a custom allocator.

### State initialization

For caller-provided storage, declare initialization and cleanup separately.

```c
/**
 * @kikyo init: !zero
 * @kikyo destroy: example_buffer_destroy
 */
```

Ruby's `Buffer.allocate` provides zeroed storage at a stable address on the heap, equivalent to `example_buffer_t buffer = {0};` in C.
The `!` distinguishes the reserved initializer from a C identifier.
Omit `destroy` if the struct has no internal resources to release.
Explicit destruction makes the object unusable.
GC runs the destructor if needed, then frees the storage.
Use `free` when C allocates and releases the struct itself.

When a struct needs arguments, name its initializer instead of using `!zero`.
The initializer must return `void` and take a writable pointer to the struct first.
Kikyo supplies that pointer and exposes the remaining arguments to Ruby.
For example, Naraku annotates `nk_match_iter_t` with `@kikyo init: nk_match_iter_init` and `@kikyo destroy: nk_match_iter_destroy`.

```c
/**
 * @kikyo retain: program, settings, encoding_cache, str
 * @kikyo nullable: encoding_cache
 */
void nk_match_iter_init(
  nk_match_iter_t* iter,
  const nk_program_t* program,
  const nk_match_settings_t* settings,
  nk_encoding_cache_t* encoding_cache,
  const uint8_t* str,
  size_t len,
  nk_span_t starts,
  bool whole_match_only
);
```

Ruby calls `Naraku::C.match_iter_init(program, settings, encoding_cache, str, starts, whole_match_only)` to create a fully initialized object.
Direct allocation is disabled.
If argument conversion raises, GC frees the storage without running the destructor.

Use `retain` for pointer arguments that the state will use after initialization.
For a Ruby owner such as `program`, Kikyo stores and marks the owner; a `nullable` owner may be `nil`.
The host must still guard against explicit release of the underlying pointer.
For a string such as `str`, Kikyo keeps and marks a frozen copy, whose bytes C reads.
For a converted value such as `settings`, register the storage and conversion with the emitter before generating bindings.

```ruby
emitter.retained_input('nk_match_settings_t', storage: 'settings_data_t', convert: 'naraku_c_settings_bind', mark: 'naraku_c_settings_mark')
```

The converter receives the Ruby argument and a pointer to zero-initialized storage inside the owner.
It returns the pointer passed to C and can bind pointers to fields in that storage.
The optional mark function receives the storage pointer and must mark any Ruby objects held there, even during partial initialization.
Naraku uses it for the clock and interrupt callbacks so that changing the original Hash cannot invalidate a running matching.

## Calling Ruby from translated code

`Kikyo::CExt::Host` reads one RBS module and generates a header and C implementation.
The header is a normal Kikyo C import.
Compile the C implementation into the extension with the CRuby headers.

```rbs
module Bridge
  attr_accessor count(@total): u32

  %a{kikyo:array get}
  def at: (u32) -> value_t
  alias [] at

  %a{kikyo:call}
  def reset: () -> void

  %a{kikyo:call String.new}
  def self.string: () -> value_t
end
```

```ruby
require 'kikyo'

bridge = Kikyo::CExt::Host.new('bridge.rbs', prefix: 'bridge')
bridge.write('build') # bridge.h and bridge.c
project = Kikyo::Project.new(prefix: 'demo', include_dirs: ['build'], hosts: [bridge])
```

Pass `build` in the project's `include_dirs`.
Keep the host RBS separate from the project's translated Ruby signatures.
Declare the import in the translated source.

```ruby
# @kikyo c_header: bridge.h, c_prefix: bridge
module Bridge
end
```

An instance member takes a `Bridge::value_t` receiver as its first C argument.
A singleton member takes exactly its declared arguments.
`Bridge.count(obj)` reads `@total` directly and `Bridge.set_count(obj, n)` writes it.
`Bridge.reset(obj)` dispatches a Ruby method.

Passing the generator in `hosts:` also binds the instance members to the imported `Bridge::value_t`.
For example, `obj.count = 1`, `obj.reset` and `obj[0]` compile to the same C functions as `Bridge.set_count(obj, 1)`, `Bridge.reset(obj)` and `Bridge.at(obj, 0)`.
Use an RBS instance alias to choose the operation behind an operator.
All handles of one host share these bindings.
The compiler checks the declared argument types and the receiver's C type.
It does not infer the class of a borrowed Ruby object.

A host call can raise a Ruby exception and requires the GVL.
A `value_t` borrows a Ruby VALUE and provides no GC root.
Keep the owning Ruby objects reachable for the full duration of use.

| Declaration | Generated operation |
| --- | --- |
| `attr_reader`, `attr_writer`, `attr_accessor` | Direct ivar access. Use the RBS ivar name in parentheses to override the default. |
| `%a{kikyo:call}` | Dispatch with `rb_funcall`. Supply a method name to rename an instance call or a qualified target such as `String.new` for a singleton call. |
| `%a{kikyo:array OP}` | CRuby array operations `check`, `new`, `get`, `set`, `push`, `clear`, `concat` and `length`. Indices and lengths use `u32`. |
| `%a{kikyo:convert}` | Convert one scalar to or from `value_t`. The zero-argument form returns Ruby `nil`. |
| `%a{kikyo:custom}` | Use a trusted C expression supplied in `expressions:` by method name. Arguments are `x0`, `x1`, etc. Return the declared C type. Supply additional prototypes with `write(..., include_header: 'helpers.h')`. |

A constructor call may end in a splat of a fixed tuple local, field or call, such as `Device.new(config, *audio.spec)`.
The preceding arguments must be simple reads or literals.
A tuple-returning call runs once and its fields must match the parameter types exactly.
In a chained assignment such as `@device = owner.device = Device.new(...)`, the inner writer must be a direct field writer.
Kikyo evaluates the receiver and constructor once and shares the result between both assignments.
Operator assignments to a direct `attr_accessor`, such as `items[i].flags |= mask`, evaluate the receiver once and read the field before evaluating the right-hand side.

Use fixed positional arguments and one signature per method.
Scalar types are `bool`, `i32`, `u32`, `i64`, `u64` and `usize`.
Only return types may be `void`.
Direct operations avoid explicit Ruby method dispatch, though CRuby coercions and custom expressions may themselves invoke Ruby code.
See [the host binding tests](../test/host_test.rb) for examples.
