# Kikyo

Kikyo translates a typed subset of Ruby to C99. Naraku uses it for parts of its compiler.

See [the Optcarrot example](examples/optcarrot/README.md) for a standalone executable and a CRuby extension sharing the same generated C code.

## Standalone usage

Run this example from the repository root with `bundle exec ruby -Ikikyo/lib`.

```ruby
require 'kikyo'

ruby = <<~RUBY
  module Demo
    # @kikyo cext
    #: (u32 x) -> u32
    def self.identity(x) = x
  end
RUBY

project = Kikyo::Project.new(root: 'Demo', prefix: 'demo')
translation = project.compile(['demo.rb'], sources: { 'demo.rb' => ruby })
translation.verify!
File.write('demo.h', translation.header('demo.h'))
File.write('demo.c', translation.source('demo.rb', header: 'demo.h'))
translation.report($stdout)
```

This emits `uint32_t demo_identity(uint32_t x)`. The root namespace is omitted from C names.
Omit `sources:` to read the files from disk. `Kikyo.translate` returns the program and typed
functions with the default prefix `kikyo`. Pass `project:` to use your own configuration.

### External signatures

Use a separate RBS file to compile Ruby files without editing them.

```ruby
project = Kikyo::Project.new(prefix: 'demo', signatures: Dir['sig/**/*.rbs'],
                             overlays: Dir['lib/overlay/**/*.rb'], only_signatures: true)
translation = project.compile(['lib/counter.rb'])
```

For a Ruby class with a method `def add(n)` that assigns to `next_count`, the
following declarations supply its field, constant, method and local types.

```rbs
class Counter
  type count = u32
  @count: count
  LIMIT: count

  %a{kikyo:local next_count count}
  def add: (count n) -> count

  %a{kikyo:replace}
  def reset: () -> void
end
```

An overlay file can contain `class Counter; def reset; @count = 0; end; end`.
Kikyo matches the original and replacement by namespace, method kind and name.
The signature describes the replacement parameters. Kikyo parses overlays
without executing them. Emit C using the original path. Diagnostics for the body
refer to the overlay file. Missing and unused replacements are errors.

By default, inline annotations and external declarations can coexist. Supply
each type once.

### External driver bindings

Use `%a{kikyo:extern}` on an RBS class when C owns the layout and
implements its methods. On an individual method of a translated class,
the same annotation selects a C implementation even if a Ruby body exists.

```rbs
%a{kikyo:extern}
class Output
  def tick: (u64 frame, Array[u8] pixels) -> void

  %a{pure}
  def loglevel: () -> 0
end

class Machine
  %a{kikyo:extern}
  def self.open: () -> Output
end
```

With project prefix `t`, the generated header declares the opaque
`t_output_t` and the prototypes for `t_output_tick`, `t_output_loglevel`
and `t_machine_open`. Include this header in the C implementation.
Instance methods receive the receiver pointer first. All methods receive
every required positional argument in order. The host borrows these
arguments for the call and owns the lifetime of external objects.
Declare an explicit `self.new` to construct one from translated code.
External classes support only method declarations, without inheritance,
type parameters or fields.

Boolean and integer literal return types on external methods let the
checker identify unreachable branches. Integers use `u32` when they fit,
otherwise `i64`. The call still runs unless the method also declares
`%a{pure}` and evaluating its receiver and arguments has no observable
effects. Use this annotation only for calls that always return normally
without side effects. A fully folded call needs no linked implementation.

A separate way to import an existing C API is to declare an empty
`%a{kikyo:extern}` module with `%a{kikyo:c_header display.h}` and
`%a{kikyo:c_prefix display}`. Kikyo reads the declarations from the header.

Kikyo rejects recursive call graphs by default.
Set `allow_recursion: true` on a project only when the caller can bound
stack depth or knows a static cycle is unreachable at runtime. This
disables cycle rejection for the entire project and adds no runtime guard.
The cycle and its callees may grow existing arrays in the persistent
arena. They cannot create new objects. A void caller outside the cycle
may allocate in the persistent arena when calls into the recursive graph
use self or a field as receiver, pass only scalar arguments and return
no arena references. Arena boundaries and borrowed C arrays remain
unsupported on these paths. Independent entry points can allocate even
if they share a leaf with a cycle.

Use `project.bind_arena('Optcarrot::PPU#setup_lut')` for a parameterless
void instance method that makes no calls and replaces all its previous
allocations. Each context owns a dedicated arena for that method. Kikyo
resets it on entry and releases it with the context. References from a
previous invocation must expire before the next call, including calls
on another receiver in the same context. An optional second argument
names a host selector that supplies and manages the arena instead.
The Optcarrot PPU replaces all three lookup tables
together and keeps no other references to their rows.

With `only_signatures: true`, Kikyo visits the namespaces
selected by RBS and translates only listed methods and constants. Unlisted
Ruby code stays on the host. A call from translated code still needs a typed
implementation or binding.

If a base class omits a method signature, a subclass can declare the
inherited method in its own RBS. Kikyo checks the original body against
that receiver's fields and local types. Constants and `super` still use
the class that defines the Ruby method. Include both classes in the RBS.

To apply this selection only to upstream files, pass their paths as
`only_signatures: upstream_paths` and compile `upstream_paths + helper_paths`.
Use the same paths as in the argument to `compile`. Helper files follow the
default rules, so an untyped helper method raises an error.

Use `# @kikyo fields: flag value` on a class (or `%a{kikyo:fields flag value}`
in RBS) to map literal indices to fields of an instance. For example,
`cell[1] = 42` writes `@value` in the same object held by its other references.
Each name must identify a distinct declared field and the class must have
no `[]` or `[]=` methods. Tuple aliases normally copy values on assignment.

For a shared mutable tuple, add `%a{kikyo:reference}` to the alias.

```rbs
%a{kikyo:reference}
%a{kikyo:fields x y}
type point = [i32, i32]
```

Kikyo passes a pointer to a caller-supplied struct for each `point`. For
`p = points[0]`, writing `p[1] = 42` also updates `points[0][1]`. An
optional `point?` uses a null pointer for `nil`. Use literal indices for
individual fields. Multiple assignment such as `x, y = p` reads the fields
once before writing any target. The alias defines the layout without a
Ruby class or constructor. Keep the storage alive while any references exist.

Use `%a{kikyo:static}` on an RBS array constant or `# @kikyo static`
above a Ruby assignment to emit shared storage in the defining C source.
This permits references to the whole table and its rows. Tables can
contain integers, integer tuples and nested nonempty arrays. A top-level
Hash with exactly the keys `0...size` can supply the rows in index order.
A static `Hash[mode, Array[u8]]` with a symbol union such as
`type mode = :left | :right` must contain exactly the enum keys. Kikyo
stores the rows in enum order and uses the enum value as the index.
The evaluator checks each element. Translated code must treat the table
and all its rows as read-only. Include the defining source in the build
even if the file has no methods.

Use `%a{kikyo:extern}` on an RBS constant when the host supplies an instance,
an array or an imported C record at link time. For example, `ROWS: Array[Row]` in `Table` with
prefix `t` declares `extern t_row_array_t* const T_TABLE_ROWS;`. The host
defines the pointer and keeps its storage and contents valid for all calls.
Read an external array by index. An imported record is read by value
through a constant pointer. For example, `TABLE: Bridge::value_t` uses
`extern const bridge_value_t* const T_TABLE_TABLE;` in the same class.
The host can initialize the pointed-to storage before the first call.
Kikyo does not evaluate the Ruby initializer.
This also works with constants created by multiple assignment in files
selected with `only_signatures`.

A constant with a named tuple type can hold a fixed list of integer
expressions. Tuple destructuring can target an explicit setter method on
an instance. Receiver expressions are evaluated before the right-hand side.
An `if x = lookup` statement or an assignment such as
`result = (x = lookup) ? x.value : 0` evaluates the lookup once and
narrows an optional result in the true branch.
In an `if ready && (x = lookup)` statement without an `else`, an optional
result is narrowed inside the body. The lookup runs only when ready.

For a constant assigned with `Struct.new` or `Data.define`, declare a class
of the same name in RBS and list its members with `attr_reader`. Member names
select the types and the Ruby definition determines their order in C.

Use one `%a{kikyo:local NAME TYPE}` per local on its method. The type applies at
the first assignment. Unknown names, duplicate entries and shadowed names are
errors. Standard RBS describes the interface. Use annotations for compiler
settings, e.g. `%a{kikyo:cext}`, `%a{kikyo:skip}`, `%a{kikyo:c function_name}`,
`%a{kikyo:arena_boundary}`, `%a{kikyo:no_arena}`, `%a{kikyo:fields first last}`
or `%a{kikyo:bits 256}`. Use separate annotations for each setting.

### Bound methods

Use `project.bind_methods('Machine::handler', methods)` to register the
possible targets of a method reference before compilation. The array
contains Ruby Method objects. The project uses each receiver's concrete
class and the method name. All targets must have compatible translated
public signatures. The alias becomes available as `handler` in that
namespace. An expression such as `device.method(:read)` or `method(:read)`
in a position expecting that alias binds the receiver. Both `f.call(x)`
and `f[x]` invoke it.

To derive a set from typed call sites, list the source methods and the
zero-based argument position passed to the registration method.

```ruby
project.infer_methods('Machine::handler', from: { 'Machine' => :reset },
                      call: :install, argument: 1)
```

Kikyo scans the listed bodies in source order and accepts literal
`method(:name)`, `@device.method(:name)`, typed array fields and their
`method(:[]=)` writers. A nil argument contributes no variant. Supply
additional bound methods via `extra:` and compact array offsets via
`offsets: { ['Machine', :@rom] => 0x8000 }`. All calls of the given
name in those bodies must have the selected positional argument.

At runtime a tag selects the method and a pointer identifies the receiver.
Two instances of one class share the same code. A single target needs no
switch. A host constructing these values can also bind singleton methods
on translated classes. Arbitrary runtime method lookup is unsupported.

For a table mixing methods and arrays, include
`Kikyo::Project::ArrayReader.new(bytes, element: :u8, offset: 0x8000)`
alongside at least one method. Use `f[x]` with an unsigned index and an
integer return type wide enough for every element. The offset defaults to
zero. For a nonzero offset, bind the original array to compact storage
starting at that index with `ObjectGraph#bind`. An index outside the
stored window aborts, so route such addresses to other handlers.

For a bound setter, use
`Kikyo::Project::ArrayWriter.new(words.method(:[]=), element: :u32)`.
The other methods must accept an unsigned index and the same element type
and return `void`. Both `f[index, value]` and `f.call(index, value)` write
to the original storage. A write outside its current length aborts.

### Evaluating initialization without constructing application objects

`Kikyo::Evaluator::Initialization` interprets a subset of Ruby from the
listed source files. Load these files first so the evaluator can look up
method owners, source locations and constants.

```ruby
evaluator = Kikyo::Evaluator::Initialization.new(paths)
evaluator.on(Driver.method(:load)) { |_, config| device_inputs(config) }
machine = evaluator.construct(Machine, config)
evaluator.invoke(machine, :reset)
cpu = machine.fields.fetch(:cpu)
```

Each symbolic instance stores a class and a field hash. Assignments preserve
receiver identity, including cycles. A literal `method(:read)` produces a
binding that can be passed to `Project#bind_methods`. Bind the symbolic
receiver to its C address in the object graph before storing the method.

Use `on` with a bound class method or an unbound instance method to provide
an external input or defer work to the C loader. The hook receives the
receiver followed by the arguments. Hooks execute trusted Ruby code during
the build. Unsupported expressions and calls without source or a hook fail
evaluation. The evaluator limits recursion and collection sizes and allows
array mutation only on arrays it created.

### Expanding generated methods

When all instances use the same generated methods, select a configuration
for an instance method that installs them with `eval`.

```ruby
project.expand_eval('Machine', from: :initialize, arguments: { conf: { level: 0 } },
                    constants: { Builder: Machine::Builder },
                    calls: [Machine::Builder.method(:new), Machine::Builder.instance_method(:build)])
```

Kikyo follows field assignments and `if` branches up to the first selected
`eval`. A hash argument supplies known attributes such as `conf.level`.
A field assigned an unknown argument can remain unused. Reading it fails
translation. The selected call may use a nil binding and a literal filename.
Kikyo parses the resulting string with Prism and accepts only `def self.name`
definitions. They become instance methods with the original class's RBS
signatures and supersede same-named fallback definitions in the class body.
Emit the original source path as usual. The rest of the initializer is
outside this expansion.

The registered Ruby methods execute at build time with the permissions of
the build process. Only register trusted generators. Kikyo never calls Ruby
`eval` on their output. Arbitrary bindings and runtime code loading are
unsupported.

### Inheritance and dispatch

Define the superclass before its subclasses in the translated Ruby files.
Kikyo specializes inherited instance methods for each receiver class.
A subclass can declare a field of type `T?` as `T` when it always supplies
a value. Kikyo checks inherited bodies against the narrower field type,
including assignments. Guards on non-null instance fields are always true.
For an instance variable that only exists on some subclasses, declare
`@period: nil` in the parent and give it a concrete type such as `u16`
in those subclasses. The nil declaration reserves no storage. Kikyo
skips the guarded body of `if @period` on receivers where it stays nil.
An `if false` statement can also guard Ruby-only code such as debug
logging in generated sources. Kikyo also skips the body when a direct
call to a zero-argument getter returning a single integer literal compares
false against a literal, as in `if config.level >= 2` with `def level = 0`.
Kikyo also recognizes boolean literal getters, integer constants and
negation in statement guards. The condition is still evaluated. Only
the unreachable branch is skipped when the result is known.
An integer field is truthy even when its value is zero.
A call on an exact receiver goes directly to a C function. Inside an override,
`super` forwards the current parameters, `super()` passes none and
`super(args)` passes explicit arguments. Lookup starts above the lexical
owner. The receiver keeps its concrete class, so a call from the parent
method can still reach an override.

An RBS superclass type includes the class itself and its translated
subclasses. A named union can restrict the candidates further.

```rbs
type channel = Pulse | Triangle | Noise
def oscillator: (u32 kind) -> channel
```

A value with multiple possible receiver classes carries a tag and a pointer.
For each method called through that type, Kikyo emits a shared C function
that switches on the tag. Every candidate must expose a public translated
method with matching parameter and return types. Narrowing a local to one
concrete class with `case` or `is_a?` allows a direct call in that branch.
Dispatch functions participate in the same call graph and arena analysis
as ordinary methods. This assumes a fixed set of classes during execution.
Adding subclasses or redefining methods at runtime requires a Ruby boundary.

Use `%a{kikyo:flatten}` when the parent is outside the translation. Declare
all required fields on the subclass. This opts out of inherited lookup
and `super` for that class.

### CRuby bindings for translated Ruby methods

Use `# @kikyo cext` on a public translated method to expose it
through a separate extension. The annotation leaves the generated C library
independent of Ruby. After the example above, write the wrappers and registration
function to a separate file.

```ruby
File.open('demo_bindings.h', 'w') do |out|
  translation.cext_bindings(out, register: 'register_demo')
end
```

Compile this extension entry point alongside `demo.c` to expose `DemoNative.identity`.

```c
#include <ruby.h>
#include "demo.h"
#include "demo_bindings.h"

void Init_demo_ext(void) {
  register_demo(rb_define_module("DemoNative"));
}
```

The Ruby name is the C name without the project prefix. For example,
`ink_code_ranges_include` becomes `code_ranges_include`. The `prefix:` option
names the static C wrappers. Omit `register:` to register the methods yourself
using the returned hash of names and arities.

Kikyo infers arguments and results from the translation. It converts integers
and booleans directly and returns `nil` for `void`. Supply `inputs:` and `results:`
to map additional C types to conversion functions. An `arena_inputs:` converter
takes the runtime context, arena and Ruby value. Methods that use these converters
or need a runtime context require a `runner:` function. The runner invokes the
generated callback with a context, an arena and the Ruby arguments, then cleans
up even when an exception occurs. See `run_export` in
[`ext/naraku/compiler.c`](../ext/naraku/compiler.c) for an example.

For optional types, append `?` to the C type in the conversion table. For example,
`size_t?` lets the host convert a sentinel to `nil` without changing the conversion
of ordinary `size_t` values.

An instance method needs a receiver for each call. Configure `receivers:` by C
struct name and pass a `runner:`. For example, Naraku uses the following entry.

```ruby
receivers = {
  'ink_char_sets_t' => { reader: 'char_sets_from_ruby', arity: 3, unpack: 'check_char_set_args' }
}
```

The reader takes the context, arena and first three Ruby arguments and returns
a pointer valid for the call. The optional `unpack:` function checks the remaining
Ruby Array and its expected length before Kikyo reads its elements as arguments.
Omit `unpack:` to pass each argument separately. Kikyo converts the arguments
before obtaining the receiver, since Ruby coercions can release a native handle.

For a temporary receiver, set `by_value: true`. Its reader takes only the specified
Ruby arguments and returns the struct by value. The wrapper passes a pointer to
this local copy. To persist changes, specify a `writer:` function that takes
a pointer to the struct. The wrapper calls it after a successful method call
and before converting the result, provided the method uses the receiver.
Without a writer, changes to the copy are discarded. This conversion alone
does not require a runner.

Use `arguments:` when one Ruby value supplies several parameters. List arguments
in the order the extension receives them. Each translated parameter must occur
exactly once. For example, this entry exposes `pipeline_check` with four arguments.

```ruby
arguments = {
  'ink_pipeline_check' => [:enc, :encoding_cache, { reader: 'flat_inputs', into: %i[nodes exprs] }, :warnings]
}
```

Kikyo calls `flat_inputs` with the context, arena, third Ruby argument and pointers
to the two output variables. It passes all five converted parameters to the C
function in declaration order. A result converter registered in `arena_results:`
receives the context and arena before the return value. Both conversions run
inside the runner so temporary storage remains valid until conversion finishes.

### Constructors and persistent instances

Mark `initialize` and each method to export with `cext`. Kikyo exposes
the constructor as `<class>_new`. It returns an opaque TypedData handle
containing the instance and its runtime context. Pass the handle as the
first argument of subsequent instance calls. The handle keeps the Ruby
constructor arguments alive and pinned for converters that retain a Ruby
object. Release temporary data held by those arguments after initialization.
Arguments of later calls are only valid during their call.

Kikyo runs the translated methods in that context and releases all its
arenas when the handle is collected. Handles reject reentrant calls and
cannot be reused after a call unwinds with a Ruby or runtime error.
Each separate handle owns independent storage. The host can use
`arena_inputs:` for application-specific configuration, for example in
[Optcarrot](examples/optcarrot/Rakefile).

```ruby
translation.cext_bindings(out,
                          arena_inputs: { 'oc_config_t*' => 'config_from_ruby' })
```

The [Ruby wrapper](examples/optcarrot/lib/optcarrot.rb) defines
the public class and calls `Native.nes_new(conf)` and
`Native.nes_run(@native_nes)`. The [extension](examples/optcarrot/ext/extension.c)
converts the configuration for the generated constructor binding and
connects the Ruby drivers for the duration of the run.

### Compiling dynamic Ruby code for CRuby

[`Kikyo::CRuby::Dynamic`](lib/kikyo/c_ruby/dynamic.rb) is an experimental
backend for Ruby-facing extension code. It walks Prism nodes and emits C
functions that operate on CRuby `VALUE` objects. Method sends use Ruby
dispatch. Blocks capture their enclosing environments in GC-managed
arrays. This path needs CRuby and the GVL. Use the typed compiler for
code that needs to run independently of Ruby.

```ruby
compiler = Kikyo::CRuby::Dynamic.new
compiler.add('format', File.read('format.rb'))
compiler.add('main', File.read('main.rb'))
compiler.write(out, entry: ['main'])
```

Include the output after `ruby.h` and call `ky_init()` once when initializing
the extension. Supply feature names without the `.rb` suffix. A compiled
`require_relative` selects a C initializer from the supplied files.
Ordinary `require` still uses Ruby's loader for external dependencies.
The block passed to `add` can select declarations by namespace and Prism
node. Selected method bodies are translated in full.

The [Optcarrot example](examples/optcarrot/rakelib/drivers.rb) uses
`constants:` for build-time values, `file_calls:` for the precomputed
results of calls taking `__FILE__`, and `lookups:` for finite argument
tables. These values are serialized from trusted build inputs and
embedded in the extension. Never supply untrusted Marshal data.
This backend covers a subset of Ruby exercised by the example. It has
no general implementation of `eval`, metaprogramming or Ruby control
flow such as `ensure`. It does not infer static types or use RBS.

### Runtime

The example needs no runtime. For methods that allocate or raise, Kikyo embeds the
standard runtime from [standard.h.in](runtime/standard.h.in) in the generated header.
With the prefix above, initialize `demo_context_t ctx = {0};`, pass `&ctx` and
`&ctx.arenas[0]` as required by each prototype, and call `demo_context_free(&ctx)`
once all results are unused. Wrap calls that can fail in `demo_context_run`.
An uncaught error outside a run aborts the process. The standard runtime retains
old buffers until arena release and uses insertion sort for sorting.

To replace just the allocator, pass a C template to the standard runtime.
Kikyo embeds it in the generated header along with the context, exception
handling, collection helpers and arena boundary operations.

```ruby
runtime = Kikyo::Runtime.standard(prefix: 'demo', allocator: 'allocator.h.in')
project = Kikyo::Project.new(prefix: 'demo', runtime:)
```

Use [the default allocator](runtime/allocator.h.in) as the interface.
The template expands `@a@` to the arena prefix (here `demo_arena`).
Define `@a@_t` and `@a@_mark_t` so that zero initialization means an
empty arena and its initial mark. Provide `@a@_mark`, `@a@_release`,
`@a@_alloc` and `@a@_grow`. Sizes are in bytes. The allocator returns
storage aligned for `@a@_alignment_t` or NULL on failure. Growth must
preserve the previous bytes and leave the old buffer valid on failure.
Kikyo checks size arithmetic and turns allocation failures into runtime errors.
[Optcarrot](examples/optcarrot/src/allocator.h.in) uses this interface to
share chunks among small objects.

A standalone `Array#clear` on a private field or local can offer its
backing storage to the runtime. The runtime's `put_back(ctx, items, size)`
returns a boolean indicating whether the caller must discard the buffer.
Naraku returns true. The standard runtime returns false, so the array can
reuse its capacity. Both paths reset the length. Array parameters, fields
with accessors and calls used as expressions always retain their storage.

To supply an external runtime, pass it to the project along with its include directories.

```ruby
runtime = Kikyo::Runtime.external(prefix: 'lib', context: 'pool', header: 'runtime.h')
project = Kikyo::Project.new(prefix: 'demo', runtime: runtime, include_dirs: ['include'])
```

The runtime supplies `lib_pool_t`, `lib_arena_t` and operations such as `lib_pool_alloc`.
When translated code crosses an arena boundary, the caller invokes
`lib_pool_begin_arena_boundary` before the call, `lib_pool_prepare_arena_boundary_copy`
before copying the result and `lib_pool_end_arena_boundary` after the copy.
External runtimes that implement the generated C extension constructor's
zero-initialized context, run and disposal interface can opt into
`managed_context: true`. Exported constructors require this interface.
See the template for signatures, with `@c@` standing for `lib_pool` and `@a@` for `lib_arena`.
`translation.verify!` uses Clang to check the declarations used by the generated C.
It does not link or run the program.

## Naraku usage

[`rakelib/kikyo/project.rb`](../rakelib/kikyo/project.rb) defines `CompilerTranslation::PROJECT`.
It selects the `Naraku::Compiler` root, the `ink` prefix, the `ink_compiler` runtime and
Naraku's C type and output conventions.

After a change to a translated file (`rakelib/translated_files.rb`), to Kikyo, or to a header in `include/naraku`:

```console
$ rake generate       # write the C again
$ rake lint:generated # check that the C is up to date
$ rake test:kikyo     # run the tests of Kikyo
$ rake kikyo:report   # write the Ruby and C correspondence to build/kikyo.md
```

To debug the C, write it with `#line` directives to the Ruby:

```console
$ FORCE=1 LINE_DIRECTIVES=1 rake generate
```

Set `CLANG` to the path of the `clang` command that Kikyo uses to read the headers (`clang` by default).

The report lists each translated Ruby method with its source line and C prototype.
A second table shows imported C calls, Ruby results, output parameters and return conventions.

### Calling Ruby from translated code

`Kikyo::CRuby::Host` reads one RBS module and generates a header and C
implementation. The header is a normal Kikyo C import. Compile the C
implementation into the extension with the CRuby headers.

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

bridge = Kikyo::CRuby::Host.new('bridge.rbs', prefix: 'bridge')
bridge.write('build') # bridge.h and bridge.c
project = Kikyo::Project.new(prefix: 'demo', include_dirs: ['build'], hosts: [bridge])
```

Pass `build` in the project's `include_dirs`. Keep the host RBS separate
from the project's translated Ruby signatures. Declare the import in the
translated source.

```ruby
# @kikyo c_header: bridge.h, c_prefix: bridge
module Bridge
end
```

An instance member takes a `Bridge::value_t` receiver as its first C
argument. A singleton member takes exactly its declared arguments.
`Bridge.count(obj)` reads `@total` directly and `Bridge.set_count(obj, n)`
writes it. `Bridge.reset(obj)` dispatches a Ruby method.

Passing the generator in `hosts:` also binds the instance members to the
imported `Bridge::value_t`. For example, `obj.count = 1`, `obj.reset` and
`obj[0]` compile to the same C functions as `Bridge.set_count(obj, 1)`,
`Bridge.reset(obj)` and `Bridge.at(obj, 0)`. Use an RBS instance alias to
choose the operation behind an operator. All handles of one host share
these bindings. The compiler checks the declared argument types and the
receiver's C type. It does not infer the class of a borrowed Ruby object.

A host call can raise a Ruby exception and requires the GVL. A `value_t` borrows a Ruby
VALUE and provides no GC root. Keep the owning Ruby objects reachable
for the full duration of use.

| Declaration | Generated operation |
| --- | --- |
| `attr_reader`, `attr_writer`, `attr_accessor` | Direct ivar access. Use the RBS ivar name in parentheses to override the default. |
| `%a{kikyo:call}` | Dispatch with `rb_funcall`. Supply a method name to rename an instance call or a qualified target such as `String.new` for a singleton call. |
| `%a{kikyo:array OP}` | CRuby array operations `check`, `new`, `get`, `set`, `push`, `clear`, `concat` and `length`. Indices and lengths use `u32`. |
| `%a{kikyo:convert}` | Convert one scalar to or from `value_t`. The zero-argument form returns Ruby `nil`. |
| `%a{kikyo:custom}` | Use a trusted C expression supplied in `expressions:` by method name. Arguments are `x0`, `x1`, etc. Return the declared C type. Supply additional prototypes with `write(..., include_header: 'helpers.h')`. |

A constructor call may end in a splat of a fixed tuple local, field or call,
such as `Device.new(config, *audio.spec)`. The preceding arguments must
be simple reads or literals. A tuple-returning call runs once and its
fields must match the parameter types exactly. In a chained
assignment such as `@device = owner.device = Device.new(...)`, the
inner writer must be a direct field writer. Kikyo evaluates the receiver
and constructor once and shares the result between both assignments.
Operator assignments to a direct `attr_accessor`, such as
`items[i].flags |= mask`, evaluate the receiver once and read the
field before evaluating the right-hand side.

Use fixed positional arguments and one signature per method. Scalar types
are `bool`, `i32`, `u32`, `i64`, `u64` and `usize`. Only return types may
be `void`. Direct operations avoid explicit Ruby method dispatch, though
CRuby coercions and custom expressions may themselves invoke Ruby code.
See [the host binding tests](test/host_test.rb) for examples.

### Generating CRuby bindings

The last table of `build/kikyo.md` lists every public function with its Ruby name,
arity and conversion strategy. It also lists excluded functions and the reasons
for excluding them. Run `bundle exec rake kikyo:report` after changing a header.

```ruby
require 'kikyo/c_ruby'

api = project.api(header: %w[naraku.h naraku_prism.h], prefix: 'nk', namespace: 'Naraku::C')
```

Clang reads the declarations and their documentation comments together.
[`rakelib/generators/cruby.rb`](../rakelib/generators/cruby.rb) generates the
`Naraku::C` wrappers and registrations in `ext/naraku/bindings.c`. Every public
function in these headers is included unless explicitly skipped. Generation
fails if a conversion is missing. The Onigmo compatibility API is separate.

Use ordinary C declarations for the common cases. A pointer to constant bytes
and its length consume one Ruby String. A parameter named `out_*` supplies
a result. Multiple results become an Array. A complete value struct becomes
a Hash with Symbol keys. Results made from Hashes, Arrays and Strings are
frozen, including nested values. Conversion leaves the caller's inputs alone.
Handles to mutable state retain their identity and lifetime.

A pair of output parameters such as `const demo_item_t** out_items` and
`size_t* out_len` supplies a borrowed array that the wrapper copies into a frozen
Ruby Array. For a variable-length input like `const uint32_t* key, size_t key_len`,
call `emitter.array_input('uint32_t')` to copy the Ruby Array into temporary
storage. The C function must finish using that storage before it returns.

The translator and the extension use the same array field rules. For example,

```c
typedef struct {
  const uint8_t* name;
  size_t name_len;
  const uint32_t* numbers;
  size_t numbers_len;
} demo_entry_t;

const demo_entry_t* demo_entries(size_t* out_len);
```

`demo_entries` returns an Array of Hashes, each containing a binary String
under `:name` and an Array of Integers under `:numbers`. Neither length is
exposed. The same conversion works for nested value structs and arrays of
structs. For a nonstandard length name, set `array_field_lengths` in the
project bindings, as for `nk_group_name_t` in
[`rakelib/kikyo/project.rb`](../rakelib/kikyo/project.rb). Use
`record_output` to preserve an existing tuple layout, rename a key or
associate a string with the encoding of the owner.

A trailing `uint8_t* out_bytes, size_t cap` consumes the capacity and adds
a frozen String to the results. The C function returns a struct whose
`written` field gives the number of bytes to keep. With
`@kikyo nullable: out_bytes`, a nil capacity passes NULL and zero to C and
returns nil in place of the String.

Put additional instructions in the declaration's documentation comment, one per line.

```c
/**
 * Writes up to DEMO_MAX_CODES codes and returns the number written.
 * @kikyo fixed: out_codes, DEMO_MAX_CODES
 */
size_t demo_fold(uint32_t code, uint32_t* out_codes);
```

| Directive | Meaning |
| --- | --- |
| `@kikyo discard: out, out_replaced` | Supply temporary storage for trailing borrowed pointers or scalar outputs omitted from Ruby. Use only for outputs requiring no cleanup. |
| `@kikyo fixed: out_codes, MAX_CODES` | Allocate a fixed output array. The function returns its element count. A byte buffer becomes a frozen binary String. |
| `@kikyo buffer: codes, MAX_CODES` | Convert an input array into bounded temporary storage. List multiple inputs before the limit when they share a capacity. |
| `@kikyo capacity: cap, MAX_BYTES` | Check the Ruby capacity against a C macro before allocating the output buffer. |
| `@kikyo inout: state` | Copy a Ruby Hash into a mutable value struct and return its updated fields after the ordinary return value. |
| `@kikyo nonempty: p` | Require a nonempty byte string. |
| `@kikyo position: pos, p` | Check the position against the byte string. |
| `@kikyo nullable: cache` | Accept `nil` for this pointer. |
| `@kikyo return: cstring, nullable` | Copy a NUL-terminated string or return `nil` for NULL. |
| `@kikyo cleanup: out_ranges, nk_ranges_free` | Use `rb_ensure` to release an output even if conversion raises. |
| `@kikyo opaque` | Treat a complete struct as a handle. This alone generates no allocator. |
| `@kikyo free: nk_program_free` | Generate a single-owner TypedData class with explicit release and GC cleanup. |
| `@kikyo init: !zero` | Generate a Ruby allocator for a complete struct with zero-initialized storage. |
| `@kikyo destroy: nk_match_state_destroy` | Release internal resources once, explicitly or during GC. Requires `init`. |
| `@kikyo size: nk_program_size` | Include the native allocation in the object's memory size. |
| `@kikyo owned: return` | Transfer a returned pointer to a new Ruby owner. |
| `@kikyo owned: out_pattern, out_onepass_program` | Transfer trailing pointer outputs to Ruby owners. A NULL output becomes nil. |
| `@kikyo keep: out_root, result` | Keep the parent handle reachable from the owned result. The host must still check for explicit release. |
| `@kikyo borrowed: out_enc, static` | Convert a borrowed pointer to an existing object with static lifetime. |
| `@kikyo skip: REASON` | Exclude a function from the CRuby extension. It remains available to translated code. |

Incomplete structs and types with `init` or `free` are implicitly opaque.
With only `opaque`, the host supplies handles through function results,
output parameters or constants such as `Naraku::C::Encoding::UTF_8`.
A host can also provide a custom allocator.

For caller-provided storage, declare initialization and cleanup separately.

```c
/**
 * @kikyo init: !zero
 * @kikyo destroy: nk_match_state_destroy
 */
```

Ruby's `MatchState.allocate` provides zeroed storage at a stable address
on the heap, equivalent to `nk_match_state_t state = {0};` in C. The
`!` distinguishes the reserved initializer from a C identifier.
Omit `destroy` if the struct has no internal resources to release.
Explicit destruction makes the object unusable. GC runs the destructor
if needed, then frees the storage. Use `free` when C allocates and
releases the struct itself.

Kikyo generates constants for the public enums and the accessors of owned
objects in `ext/naraku/bindings.c`. Their declarations live in
`ext/naraku/adapters.h`. For calls with interdependent arguments,
[`rakelib/generators/cruby/protocols.rb`](../rakelib/generators/cruby/protocols.rb)
supplies the shared conversion rules. For example, the search wrappers set
up the same match buffer and settings, and call the function with arguments
in header order. The extension still implements the Ruby callbacks, cache
validation and the lifetime of the parser's copy of the pattern in C.

[`rakelib/generators/internal_bindings.rb`](../rakelib/generators/internal_bindings.rb)
selects internal operations used by the compiler and tests. Each generated
`*_bindings.h` is included in its corresponding C file so it can use local
conversion helpers. The generator groups methods by their callers.

- `Naraku::Compiler::Runtime` provides the functions, types and constants used
  by translated Ruby. [runtime.rb](../lib/naraku/compiler/runtime.rb) imports
  `naraku/internal/compiler_runtime/runtime.h`.
- [`Naraku::Compiler::Intrinsics`](../lib/naraku/compiler/intrinsics.rb) uses
  `@kikyo c` to map `Intrinsics.array_with_capacity` to the array constructor
  for the element type inferred at each call.
- `Naraku::Internal::Compiler` runs the compiler and its passes from Ruby.
  It includes the `@kikyo cext` exports and the batch adapters in `COMPILER_CALLS`.
- `Naraku::Internal::Engine` handles matching and program inspection.
  `Naraku::Internal` itself is only a namespace.

Under `include/naraku/internal/`, `compiler_runtime/` contains the runtime and
sort headers, `compiler/` contains the compiler interface and Kikyo's
`generated.h`, and `engine/` contains the matching engine headers.

For constructors,
[`Programs`](../rakelib/generators/internal_bindings/programs.rb) uses
`Kikyo::CRuby#object_input` to read selected fields from Ruby objects or hashes
using the types declared in the headers. C helpers handle the memory layout of
the compiler's arrays. The onepass wrapper uses `rb_ensure` to release its block
if conversion raises before the C function takes ownership.

## Source layout

`lib/kikyo.rb` defines `Kikyo.translate`, which returns a program and its typed functions.
Paths under `lib/kikyo/` follow the namespace under `Kikyo`. For example, `c_api/headers.rb`
defines `Kikyo::CApi::Headers`. Each entry point loads the files in its directory and
includes the modules that implement its methods.

To follow a Ruby construct through translation, look for the same file name in each phase.
For example, `checker/assignments.rb` checks assignments and `c_emitter/assignments.rb`
emits their C code. The two modules are `Kikyo::Checker::Assignments` and
`Kikyo::CEmitter::Assignments`.

| Entry point | Responsibility |
| --- | --- |
| `builtins.rb` | Load receiver methods and their lowering operations from `runtime_sig/*.rbs`. |
| `program.rb` | Read Ruby declarations and RBS annotations and resolve types. |
| `c_api.rb` | Read C headers with Clang and map C types and function signatures to Ruby. |
| `c_ruby.rb` | Generate CRuby functions, value conversions and object lifetime management. |
| `evaluator.rb` | Evaluate supported constant expressions without executing arbitrary Ruby code. |
| `checker.rb` | Check method bodies, build typed IR and check the call graph. |
| `escapes.rb` | Determine allocation lifetimes and which fields can be embedded in a struct. |
| `c_header.rb` | Write shared C types, constants, helper functions and prototypes. |
| `c_emitter.rb` | Write the C function definitions for each source file. |
| `c_code.rb` | Represent C expressions and format lines of C. |
| `ruby_checks.rb` | Instrument the Ruby methods with runtime checks for tests. |

`types.rb` and `ir.rb` define the shared types and nodes. The C writers share naming rules in
`names.rb` and formatting in `c_code.rb`. The generator in `rakelib/generators/compiler_c.rb`
reuses the escape analysis across the header and all source files of a translation.

## Translatable Ruby

Kikyo translates a typed subset of Ruby, and reports anything outside it as an error at its line.

### Built-in methods

The [RBS files](runtime_sig/) describe ordinary calls on Array, Hash, Set, String and Integer.
Run `bundle exec rake kikyo:report` and see **Built-in receiver calls** in
`build/kikyo.md` for the signatures and lowering operations read by this checkout.

```rbs
class Array[Elem]
  %a{lower contains}
  def include?: (Elem) -> bool
end
```

The signature gives the method name, required positional arguments and result.
For an `Array[u32]`, `Elem` resolves to `u32`. The annotation selects the operation
that converts the call to typed IR. Methods sharing an operation, such as
`Array#size` and `Array#length`, only need separate RBS declarations.

* [Checker::BuiltinCalls](lib/kikyo/checker/builtin_calls.rb) resolves the signature
  with the program's type resolver, checks constraints such as mutability and
  element comparability, and constructs IR. For example, `contains` uses `IR::Contains`.
* [CEmitter::BuiltinCalls](lib/kikyo/c_emitter/builtin_calls.rb) emits expressions
  for `IR::Builtin` nodes. Operations that allocate, such as `dup`, reuse the
  existing allocation and arena handling in [CEmitter::Calls](lib/kikyo/c_emitter/calls.rb).
* [BuiltinsTest](test/builtins_test.rb) compiles a sample call for every signature
  and checks the generated C with Clang.

These signatures describe the Kikyo subset. Indexing, block forms, statement-only
operations and results that depend on integer ranges still have dedicated checks
in [checker/](lib/kikyo/checker/). The `%a{lower ...}` annotation belongs in the
built-in RBS files. Translated Ruby sources use the directives below.

### Collection layouts

Use Ruby's `Array` and `Hash` in RBS. Give a type alias a layout annotation
when the C caller supplies specialized storage. RBS accepts annotations on
type aliases and rejects them on instance variable declarations. Use the same
alias for fields, parameters, local types and return types that share a layout.

```rbs
class Screen
  %a{kikyo:indexed u8}
  type palette = Array[u32]
  %a{kikyo:compare_by_identity}
  type offsets = Hash[Array[u8], u32?]

  @colors: palette
  @starts: offsets
  attr_reader output: Array[i32]
  def draw: (Array[i32] target) -> void
end
```

Inside a Ruby `# @rbs!` block, use `# @kikyo indexed: u8` or
`# @kikyo compare_by_identity` above the alias.

Kikyo resolves methods on the Ruby collection type, then selects the lowering
for its layout from [array.rbs](runtime_sig/array.rbs) or [hash.rbs](runtime_sig/hash.rbs).
Each layout must opt into an operation. Kikyo rejects incompatible layouts at assignments
and calls, including different index widths. Freezing an ordinary array keeps
its existing representation and restricts mutation. The `reference` annotation
on a tuple controls whether assignment copies its fields or shares a pointer.

Two storage layouts support precomputed tables.

* `compare_by_identity` compares reference keys by pointer equality and scans a
  small set of keys linearly. It describes an existing identity hash.
* `indexed u16` maps logical positions through 16-bit indices to at most
  65,536 distinct entries. `indexed u8` uses one byte per position for at most
  256 distinct entries. Supply `ObjectGraph::Indexed.new(rows, fallback)` to
  `store` to select a fallback for out-of-range indices.
  For complete groups of 256 indices, the serializer shares identical
  pages if the page numbers and unique indices together save space.
  C callers supplying a flat index array must set the `pages`
  pointer to `NULL`.

Both views expose `[]`, `length`, `size` and `empty?`. Without a fallback,
missing keys and out-of-bounds indices return nil for optional values.
Required values must be present, and a violation aborts the native process.

Indexed arrays are read-only by default. For an indexed array of bound
methods, pass `ObjectGraph::WritableIndexed.new(size, handlers, fallback)`
to `store` and zero-initialize the state. Each slot initially selects
the first handler. An assignment changes just the index. It must select a
registered handler at an in-range position in a writable table, or the
process aborts. C callers must set `writable` to the flat `indices` buffer
for writable tables and to `NULL` for read-only tables.

A translated constructor can create an indexed method array using
`[nil] * size`. The array interns receivers as assignments occur.
One index denotes an unassigned slot, leaving 255 bindings for `u8`
or 65,535 for `u16`. A read of an unassigned slot requires a fallback.
For host tables with a fixed list of bindings, leave `capacity` zero.

Bound methods can also be Hash keys. Equality uses the method tag and
receiver identity. Array adapters in method sets use the identity of the
bound storage, even when two arrays have equal contents. Optional method
keys reserve the empty tag for nil.

An identity hash with non-optional,
non-boolean values also supports `table[key] ||= value`. Construct it
with `{}.compare_by_identity` in a position with an annotated identity
hash type. Insertions grow the key and value arrays in the arena. A C
caller supplying existing entries must initialize `cap` to the capacity
of both arrays (at least `len`).

[`CCode::ObjectGraph`](lib/kikyo/c_code/object_graph.rb) serializes reset data.
Pass the compiled program to its constructor. `store(value, type)` returns
a C expression referencing storage in a struct pointed to by `state`.
Emit `definitions` at file scope, `fields` inside the struct, and `setup`
when initializing each instance. `bind` supplies an existing address for
a shared object. Arrays, reference tuples and lookup views preserve identity.
Identity hashes must already use Ruby's `compare_by_identity`. The serializer
reads static tables from the corresponding loaded Ruby constants. For arrays
of bound methods, register each instance receiver with `bind` before `store`.
The method tag selects the implementation and each entry keeps its own receiver.

For integer arrays of at least 64 entries with a power-of-two length,
`ObjectGraph` checks whether individual index bits toggle individual result
bits. When every entry matches, it emits an initialization loop with shifts,
masks and XOR. Otherwise it keeps the literal initializer.
For arrays of distinct reference tuples, the same optimization works
column by column. Each column must have a matching integer expression
or point to a single previously bound object. The loop initializes a
contiguous array of structs and preserves each row's address.

Use ordinary `Array[T]` for growable output. The standard runtime allocates
items in the arena. `<<` and `concat` grow the backing storage as needed.
`clear` resets the length and retains capacity for subsequent writes.
For `Array[T?]` with nonnegative indices, missing entries read as `nil`
and indexed writes fill gaps with `nil`. Use in-range indices for
arrays with required elements.

### Annotations

The types are written as RBS inline annotations.

| Where | Annotation |
|-------|------------|
| Method | `#: (u32 code, Array[C::range] ranges) -> bool` before `def`, or `def name #: T` without parameters |
| Local variable | `x = 0 #: usize` at the first assignment, when the value does not give the type |
| Constant | `MAX_CODE = 0xFFFF_FFFF #: u32` |
| Struct, Data | `#: T` after each member of `Struct.new` or `Data.define` (`:kind, #: kind`) |
| Instance variable | `# @rbs @nodes: Array[Node]`, or `attr_reader :x #: T` |
| Type alias | `type NAME = TYPE` in a `# @rbs!` block |

### Translation directives

Use RBS for Ruby types and `# @kikyo` for instructions to the C translator.
Place each directive before the declaration and its method signature.
`@rbs skip` affects RBS only. Use `@kikyo skip` to keep a declaration Ruby-only.
Its types can be outside the translated subset. Referencing it from translated code is an error.

```ruby
# @kikyo skip
ALL = [0..MAX_CODE].freeze #: Array[Range[Integer]]

# @kikyo skip
#: () -> String
def dump
  # ...
end

# @kikyo c: ink_{T}_array_new_capacity
#: [T] (usize capacity) -> Array[T]
def array_with_capacity(capacity) = []
```

| Directive | Effect |
| --- | --- |
| `@kikyo skip` | Omit a method, constant, class or module from translation. |
| `@kikyo c: NAME` | Call the C function in place of the method body. A placeholder like `{T}` selects a generated function for type `T`. |
| `@kikyo no_arena` | Check that the method needs no arena. |
| `@kikyo cext` | Export a translated method as a CRuby module function. Constructors require an adapter. |
| `@kikyo arena_boundary` | Run in separate arenas and copy the result back. Earlier arena objects become inaccessible. |
| `@kikyo c_header: naraku.h, c_prefix: nk` | Import declarations into an empty module. For `module C`, `C.f` maps to `nk_f` and `C::X` to `NK_X`. |

Inside an `@rbs!` block, put the directive in an RBS comment immediately above
the alias. The outer `#` belongs to Ruby and the inner `#` belongs to RBS.

```ruby
# @rbs!
#   # @kikyo fields: first last
#   type span = [u32, u32]
#
#   # @kikyo bits: 130
#   type flags = Integer
```

### Types

- `u8`, `u16`, `u32`, `u64`, `i32`, `i64`, `usize`, `bool`, `String` (a string of bytes), `Array[T]`, `Hash[K, V]`, `Set[T]`, and the classes of the translated files;
- an enum, `type kind = :ranges | :strings`, which is the enum `X_t` of the C API with `@kikyo c_enum: X_t` before it: each symbol is the enumerator of its name after the prefix that the enumerators share;
- a tuple, `type key = [u32, C::charset_mode_t]`, whose fields in C are named by `@kikyo fields: prop mode`;
- a union of Data classes, `type term = Goto | Split`;
- a set of `N` bits, `type byte_set = Integer` with `@kikyo bits: N`;
- `T?`, except for the sets of the C API, `u64` and `i64`; `bool?` uses 0 for false, 1 for true and 2 for nil; `nil` of an enum is the value after its symbols in C, or after the enumerators of `X_t` for `@kikyo c_enum: X_t`, which must be an `int`, and `nil` of a set of `N` bits is the set of the bit `N` alone, which no set of `N` bits has, so `N` is not a multiple of 64;
- the types of the C API (`C::case_fold_t`, `C::Encoding`, `C::range`).

In the C API, an integer type named after an enum `X_t` is of that enum: `X_set_t` is a set of the values of `X_t`, each of 1 bit, like a set of bits of `@kikyo bits: N` but without `>>`, `bit_length` and the count, and the enumerators of `X_t` are of it; `X_value_t` holds one value of `X_t`, and is of the type of `X_t`.

### Integer lookup tables

A constant declared as `Array[u32]` (or another integer element type)
can be read with `TABLE[index]`. The index of a constant table or a translated
`[]` method may update an integer field,
as in `TABLE[@step = (@step + 1) & 7]`. Kikyo evaluates the update once.
Kikyo evaluates constant expressions at build time and checks each element
against its declared type. The C table is read-only. Each index must be
within the table.

The evaluator supports bounded integer ranges, nested `map` blocks with
one parameter, local assignments inside a block, integer arithmetic and
bit indexing, conditionals, `to_a`, `reverse`, `transpose` and concatenation.
For a multiple assignment such as `A, B = (1..2).map { |i| i * SCALE }`,
declare each selected name separately in RBS. The right hand side must
produce exactly as many values as there are targets. Unsupported calls
produce a diagnostic at the source location.

### Assignments and loops

Integer ranges with literal endpoints support `each` and `map`, including
exclusive ranges. Integer `step` accepts a literal end and an optional
nonzero literal stride. Use a block directly or call `each` or `map` on
the resulting sequence. Kikyo computes the iteration count at compile
time and emits a counted loop. Bounds and strides must fit signed or
unsigned 32-bit integers. The block receives `u32` for nonnegative
endpoints and `i64` otherwise. Literal ranges and steps also support
`any?`, `all?` and `none?` with a block. For `(0...n).map`, the upper
bound can be a runtime size. The index then has type `usize`.

```ruby
(0..0xffff).map { |i| i >> 12 & 7 }
0x2000.step(0x3fff, 8) { |address| register(address) }
```

A parameter typed `Enumerator::ArithmeticSequence` accepts a finite integer
`step` expression with literal bounds. Literal integers and finite integer
ranges in that position become singleton and unit-stride sequences.
The C value carries `first`, `step`
and `len`. Its `each` block receives an `i64`. A C caller must supply a
nonzero stride and ensure the index, product and sum fit `int64_t`.
A ternary testing `local.is_a?(Integer)` can select its branch at
compile time when the local has a known integer, array or sequence type.
An optional local can supply a default via `local || fallback` when the
expected result type is its non-optional type.

For an array of optional references such as `Array[Array[u32]?]`,
`rows[i] ||= []` evaluates the initializer only for a missing or nil
element. It fills any gap with nil and returns the stored reference.
This can be nested, as in `((groups[key] ||= [])[i] ||= []) << value`.
Non-optional reference arrays can append at exactly the current length.
Skipping positions in such arrays aborts. A reference tuple literal
allocates a new instance. Optional reference fields of a reference tuple
support `||=` with a literal index.

For a fixed reference tuple local, `row.uniq! { |item| item.object_id }`
as a statement checks that the tuple keeps its declared shape. Fields
must be 32-bit or smaller integers with at most one array. Repeated
integers raise an internal error because shortening the tuple would
invalidate its type.

An instance field can hold an array of translated instances. A statement
such as `clock.limit = time` calls an explicitly defined public writer when
one is present. In `result = array[index] = value`, the receiver, index and
value are each evaluated once in that order.

In a parallel assignment such as `x, y = point.x, point.y`, Kikyo can infer
new locals from typed expressions. Give a local an explicit type when its
value is an integer literal. A final assignment to a local or instance
variable can supply a method's return value.

In `begin ... end while condition` and `begin ... end until condition`, the
body runs once before the first test. A `next` still evaluates the condition.

### Restrictions

- Recursion requires explicit project opt-in as described above.
- Parameters are positional and required, and methods take no block.
  The RBS signature gives the full parameter list. Ruby definitions may
  supply trailing defaults. For each shorter call used by translated code,
  Kikyo generates a forwarding function that evaluates missing arguments
  in order on the concrete receiver. C extension exports keep full arity.
- Of the methods that build an array from a block, only `map` and `Array.new(n) { ... }` are available; build another array with `each` and `<<`.
  Their block may have statements before the item, but no `break` or `next` of its own.
- `freeze` of an array is of an expression that makes a new one (`dup`, `map`, `Array.new`, a literal, ...), and nothing changes the frozen array.
- `array.rotate!(count)` rotates in place by a signed count and returns the array.
- `String#bytes` produces an independent `Array[u8]`. Array `equal?` compares identity.
- `array.slice!(start, length)` removes and returns up to `length` items.
  The start must be between zero and the array size, inclusive.
- `array[start, length] = source` replaces an existing slice with an
  integer array of exactly that length. A destination with optional
  elements can receive the corresponding narrow integers.
- `return a, b` can return a declared tuple with matching element types.
- `array[start, N] = tuple` overwrites an existing slice of an integer array.
  The literal length must match the tuple arity, the element types must match,
  and the slice must fit in the destination.
- The block of `sort_by`, `sort_by!` or `bsearch_index` is a single expression that cannot fail and assigns nothing.
- The key of `sort_by` and `sort_by!` is an integer or an array literal of integers.
- The result must not depend on the order in which `sort_by` and `sort_by!` put the items of equal keys.
- `bsearch_index` is written `a.bsearch_index { ... } || v`.
- `h[k]` returns nil for a missing key if the value type is optional.
  A missing required key aborts. Use `h[k] ||= v` for a non-boolean
  value to initialize a missing key.
- A field of a union is read only where its class is known: in a `when` of a `case` on its classes, or where `is_a?` is true.
- `nil` is only a value of `T?`, and a `T?` is used as `T` only where it is known not to be `nil`.
- `x[i]` reads one bit of an integer or a set declared with `@kikyo bits: N`. The result is a `u32` equal to 0 or 1. Negative indices give 0. Indices beyond the width give the sign bit for signed integers and 0 otherwise.
- Use an integer such as `u32` for values that also need arithmetic. `~x` takes an input representable as `i64`. A nonnegative mask can extract low bits from a signed result, as in `(x - 1) & 0xff`.
- A set of bits has no `~` or arithmetic, and no `<<` but `1 << i` of a single bit; complement it with `^` against the full set.
- `/` and `%` require a positive divisor. Division also accepts signed
  dividends when both operands fit in `i64`, or when the divisor is a
  literal power of two up to 2^63. It rounds down as in Ruby.
  With a signed dividend, `%` returns the non-negative remainder as in Ruby.
  Kikyo rejects signed multiplication that may overflow.
- Unsigned `<<` shifts less than the operand width and no bit out of it.
  Signed `<<` requires a shift count in 0..62 and a result provably within `i64`.
  For signed values, `>>` with a count in 0..63 rounds down, and `^` and `|` accept operands that fit in `i64`.
- A comparison of `i64` and `u64` is outside the subset.
- An index is within its array, and `first`, `last` and `pop` are of a non-empty array.
- `byteslice` is allowed only as an argument of a call of the C API.
- `raise` raises only `PatternError.new(code, offset, length)`, `C::Error.from_code(code)` or an exception class of the translated files (`class Unsupported < StandardError; end`).
- A method may end in an `ensure` clause without `rescue`. The cleanup runs on normal return and on errors thrown through the runtime context. It may use fields and parameters, but cannot read locals assigned in the protected body. A foreign exception that bypasses the runtime needs cleanup in the host.
- `rescue` is allowed only at the end of a method, and rescues exception classes or `C::Error`.
- `rescue C::Error` covers only the first statement of the body that calls a function of the C API that returns `nk_error_t`, and the other statements must not raise `C::Error`.
- When `clear` offers storage to the runtime, Kikyo checks that no other
  object can still hold the collection. It also checks ownership before
  releasing nested items of a local collection.
- A call to a method marked `@kikyo arena_boundary` runs in separate arenas.
  Kikyo copies the result across the boundary, preserving shared references.
  After the call, the caller may use the copied result but cannot read objects
  from its previous arenas, including arguments passed to the callee.
  Use a separate assignment to a local, or a standalone call for a void result.
  The caller must be a module or singleton method called only from C.
- A method annotated `@kikyo no_arena` makes no Array, String, Hash, Set or instance of a class, grows none, returns no storage to the arena, crosses no arena boundary, keeps no Array of a field of the C API, and calls no method or function of the C API that does; it may make a Struct or a Data, read the items of a field of the C API, `raise` and `rescue`, and call another method of `@kikyo no_arena`.
- A field of a Struct is written in an element of an array or in an instance variable, or, in a method of `@kikyo no_arena`, in a local that is set only to a new Struct and is read only by its fields or returned.

## Generated C for Naraku

A method that may fail, allocate or return collection storage takes the compiler and an arena, and returns its value.
A method that does none of these takes neither, and a method of `@kikyo no_arena` takes only the compiler if it may raise.
An error, of the pattern or of the C API, goes to the latest `ink_compiler_run` by `ink_compiler_throw`, which releases on the way what the functions that the run covers have allocated in their other arenas.
A `rescue` of exception classes runs the call that it covers in `ink_compiler_run`.

Kikyo allocates each object in the arena that the caller passes if the object may outlive the function, and otherwise in another arena, where it releases what it allocated when it returns.

An instance has an Array, a String, a Hash or a Set of an instance variable in its struct, not behind a pointer, if only `initialize` sets the variable, once and out of a loop, to a new one, and no other object has it and it never escapes across an arena boundary; reading the variable gives its address.
A method takes a Struct or a Data that it does not assign as a `const` pointer.
A push of a Struct or a Data made of reads and arithmetic makes room in the array first and writes the item in its slot.
`map`, `Array.new(n) { ... }` and `flatten` allocate the items of their arrays at once, and a frozen array has its items in the same object as its struct.
`ink_{T}_array_new_capacity(compiler, arena, n)` makes an empty array with room for `n` items.
A set of bits given to an array of `uint64_t` of the C API is passed as its words.
A field `const T* f` of a struct of the C API, followed by `size_t f_len`, is read as an Array (a String of `uint8_t`) that shares the items.
Such an Array is a struct of the function, unless another object or the caller may keep it; then it is allocated as that object is, and its base (the value of the C API that it is read from) is kept as long as it.

Kikyo inserts `INK_ASSERT` for what it cannot prove, such as that an integer fits its type or that an array is not empty.

The build compiles the generated sources with the runtime (`src/compiler/runtime.c`) as one translation unit, `src/compiler/compiler.c`, which `rake generate` writes.
