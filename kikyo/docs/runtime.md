# Runtime and memory management

## Standard runtime

For methods that allocate or raise, Kikyo embeds the
standard runtime from [standard.h.in](../runtime/standard.h.in) in the generated header.
With the prefix `demo`, initialize `demo_context_t ctx = {0};`, pass `&ctx` and
`&ctx.arenas[0]` as required by each prototype, and call `demo_context_free(&ctx)`
once all results are unused. Wrap calls that can fail in `demo_context_run`.
An uncaught error outside a run aborts the process. The standard runtime retains
old buffers until arena release and uses insertion sort for sorting.

## Replacing the allocator

To replace just the allocator, pass a C template to the standard runtime.
Kikyo embeds it in the generated header along with the context, exception
handling, collection helpers and arena boundary operations.

```ruby
runtime = Kikyo::Runtime.standard(prefix: 'demo', allocator: 'allocator.h.in')
project = Kikyo::Project.new(prefix: 'demo', runtime:)
```

Use [the default allocator](../runtime/allocator.h.in) as the interface.
The template expands `@a@` to the arena prefix (here `demo_arena`).
Define `@a@_t` and `@a@_mark_t` so that zero initialization means an
empty arena and its initial mark. Provide `@a@_mark`, `@a@_release`,
`@a@_alloc` and `@a@_grow`. Sizes are in bytes. The allocator returns
storage aligned for `@a@_alignment_t` or NULL on failure. Growth must
preserve the previous bytes and leave the old buffer valid on failure.
Kikyo checks size arithmetic and turns allocation failures into runtime errors.
[Optcarrot](../examples/optcarrot/src/allocator.h.in) uses this interface to
share chunks among small objects.

A standalone `Array#clear` on a private field or local can offer its
backing storage to the runtime. The runtime's `put_back(ctx, items, size)`
returns a boolean indicating whether the caller must discard the buffer.
Naraku returns true. The standard runtime returns false, so the array can
reuse its capacity. Both paths reset the length. Array parameters, fields
with accessors and calls used as expressions always retain their storage.

## External runtime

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

## Arena rules

Kikyo allocates each object in the arena that the caller passes if the object may outlive the function, and otherwise in another arena, where it releases what it allocated when it returns.

- When `clear` offers storage to the runtime, Kikyo checks that no other
  object can still hold the collection. It also checks ownership before
  releasing nested items of a local collection.
- A call to a method marked `@kikyo arena_boundary` runs in separate arenas.
  Kikyo copies the result across the boundary, preserving shared references.
  After the call, the caller may use the copied result but cannot read objects
  from its previous arenas, including arguments passed to the callee.
  Use a separate assignment to a local, or a standalone call for a void result.
  The caller must be a module or singleton method called only from C.
- A method marked `@kikyo no_arena` cannot allocate or grow collections,
  create class instances, return storage to an arena, retain a C array field
  or cross an arena boundary. These restrictions also apply to its callees.
  It can construct Struct and Data values, read individual C array elements,
  raise and rescue exceptions, and call other `no_arena` methods.

## Dedicated arenas

Use `project.bind_arena('Optcarrot::PPU#setup_lut')` for a parameterless
void instance method that makes no calls and replaces all its previous
allocations. Each context owns a dedicated arena for that method. Kikyo
resets it on entry and releases it with the context. References from a
previous invocation must expire before the next call, including calls
on another receiver in the same context. An optional second argument
names a host selector that supplies and manages the arena instead.
The Optcarrot PPU replaces all three lookup tables
together and keeps no other references to their rows.

## Collection layouts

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
for its layout from [array.rbs](../runtime_sig/array.rbs) or [hash.rbs](../runtime_sig/hash.rbs).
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

## Serializing object graphs

[`CCode::ObjectGraph`](../lib/kikyo/c_code/object_graph.rb) serializes reset data.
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
