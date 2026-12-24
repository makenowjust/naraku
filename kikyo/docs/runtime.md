# Runtime and memory management

## Standard runtime

For methods that allocate or raise, Kikyo embeds the standard runtime from [standard.h.erb](../runtime/standard.h.erb) in the generated header.
With the prefix `demo`, initialize `demo_context_t ctx = {0};`, pass `&ctx` and `&ctx.arenas[0]` as required by each prototype, and call `demo_context_free(&ctx)` once all results are unused.
Wrap calls that can fail in `demo_context_run`.
An uncaught error outside a run aborts the process.
The standard runtime retains old buffers until arena release and uses insertion sort for sorting.

## Replacing the allocator

To replace just the allocator, pass a C template to the standard runtime.
Kikyo embeds it in the generated header along with the context, exception handling, collection helpers and arena boundary operations.

```ruby
runtime = Kikyo::Runtime.standard(prefix: 'demo', allocator: 'allocator.h.erb')
project = Kikyo::Project.new(prefix: 'demo', runtime:)
```

Use [the default allocator](../runtime/allocator.h.erb) as the interface.
Kikyo executes the allocator template as Ruby through ERB, so use only trusted templates.
The template expands `<%= arena %>` to the arena prefix (here `demo_arena`).
Define `<%= arena %>_t` and `<%= arena %>_mark_t` so that zero initialization means an empty arena and its initial mark.
Provide `<%= arena %>_mark`, `<%= arena %>_release`, `<%= arena %>_alloc` and `<%= arena %>_grow`.
Sizes are in bytes.
The allocator returns storage aligned for `<%= arena %>_alignment_t` or NULL on failure.
Growth must preserve the previous bytes and leave the old buffer valid on failure.
Kikyo checks size arithmetic and turns allocation failures into runtime errors.
[Optcarrot](../examples/optcarrot/src/allocator.h.erb) uses this interface to share chunks among small objects.

A standalone `Array#clear` on a private field or local can offer its backing storage to the runtime.
The runtime's `put_back(ctx, items, size)` returns a boolean indicating whether the caller must discard the buffer.
Naraku returns true.
The standard runtime returns false, so the array can reuse its capacity.
Both paths reset the length.
Array parameters, fields with accessors and calls used as expressions always retain their storage.

## External runtime

To supply an external runtime, pass it to the project along with its include directories.

```ruby
runtime = Kikyo::Runtime.external(prefix: 'lib', context: 'pool', header: 'runtime.h')
project = Kikyo::Project.new(prefix: 'demo', runtime: runtime, include_dirs: ['include'])
```

The runtime supplies `lib_pool_t`, `lib_arena_t` and operations such as `lib_pool_alloc`.
When translated code crosses an arena boundary, the caller invokes `lib_pool_begin_arena_boundary` before the call, `lib_pool_prepare_arena_boundary_copy` before copying the result and `lib_pool_end_arena_boundary` after the copy.
External runtimes that implement the generated C extension constructor's zero-initialized context, run and disposal interface can opt into `managed_context: true`.
Exported constructors require this interface.
See the template for signatures, with `<%= context %>` standing for `lib_pool` and `<%= arena %>` for `lib_arena`.
With `attributes_header: 'attributes.h'`, the generated header includes it and marks the arrays of the collections with the macro `LIB_COUNTED_BY(cap)`, which it defines as `__attribute__((counted_by(cap)))` or as nothing.
`translation.verify!` uses Clang to check the declarations used by the generated C.
It does not link or run the program.

## Arena rules

Kikyo allocates each object in the arena that the caller passes if the object may outlive the function, and otherwise in another arena, where it releases what it allocated when it returns.

- When `clear` offers storage to the runtime, Kikyo checks that no other object can still hold the collection.
  It also checks ownership before releasing nested items of a local collection.
- A call to a method marked `@kikyo arena_boundary` runs in separate arenas.
  Kikyo copies the result across the boundary, preserving shared references.
  After the call, the caller may use the copied result but cannot read objects from its previous arenas, including arguments passed to the callee.
  Use a separate assignment to a local, or a standalone call for a void result.
  The caller must be a module or singleton method called only from C.
- A method marked `@kikyo no_arena` cannot allocate or grow collections, create class instances, return storage to an arena, retain a C array field or cross an arena boundary.
  These restrictions also apply to its callees.
  It can construct Struct and Data values, read individual C array elements, raise and rescue exceptions, and call other `no_arena` methods.

## Dedicated arenas

Use `project.bind_arena('Optcarrot::PPU#setup_lut')` for a parameterless void instance method that makes no calls and replaces all its previous allocations.
Each context owns a dedicated arena for that method.
Kikyo resets it on entry and releases it with the context.
References from a previous invocation must expire before the next call, including calls on another receiver in the same context.
An optional second argument names a host selector that supplies and manages the arena instead.
The Optcarrot PPU replaces all three lookup tables together and keeps no other references to their rows.

## Collection layouts

Use `Array[T]` for ordinary arrays, including arrays of bound methods.
For example, [Optcarrot](../examples/optcarrot/sig/optcarrot.rbs) uses `Array[read_handler?]` for its CPU read map.
Each slot starts as `nil` and holds a method tag and receiver once assigned.

For hashes created with `{}.compare_by_identity`, annotate the type alias and use it consistently for fields, parameters, locals and return types.

```rbs
class Screen
  %a{kikyo:compare_by_identity}
  type offsets = Hash[Array[u8], u32?]

  @starts: offsets
end
```

Inside a Ruby `# @rbs!` block, put `# @kikyo compare_by_identity` above the alias.
The generated lookup scans reference keys using pointer equality.
Missing keys return nil for optional values.
A missing required key aborts.
See [hash.rbs](../runtime_sig/hash.rbs) for the supported operations.

Bound methods can also be Hash keys.
Equality uses the method tag and receiver identity.
Array adapters in method sets use the identity of the bound storage, even when two arrays have equal contents.
Optional method keys reserve the empty tag for nil.

An identity hash with non-optional, non-boolean values also supports `table[key] ||= value`.
Construct it with `{}.compare_by_identity` in a position with an annotated identity hash type.
Insertions grow the key and value arrays in the arena.
A C caller supplying existing entries must initialize `cap` to the capacity of both arrays (at least `len`).

## Serializing object graphs

[`CCode::ObjectGraph`](../lib/kikyo/c_code/object_graph.rb) serializes reset data.
Pass the compiled program to its constructor.
`store(value, type)` returns a C expression referencing storage in a struct pointed to by `state`.
Emit `definitions` at file scope, `fields` inside the struct, and `setup` when initializing each instance.
`bind` supplies an existing address for a shared object.
Arrays, reference tuples and identity hashes preserve identity.
Identity hashes must already use Ruby's `compare_by_identity`.
The serializer reads static tables from the corresponding loaded Ruby constants.
For arrays of bound methods, register each instance receiver with `bind` before `store`.
The method tag selects the implementation and each entry keeps its own receiver.

For integer arrays of at least 64 entries with a power-of-two length, `ObjectGraph` checks whether individual index bits toggle individual result bits.
When every entry matches, it emits an initialization loop with shifts, masks and XOR.
Otherwise it keeps the literal initializer.
For arrays of distinct reference tuples, the same optimization works column by column.
Each column must have a matching integer expression or point to a single previously bound object.
The loop initializes a contiguous array of structs and preserves each row's address.

Use ordinary `Array[T]` for growable output.
The standard runtime allocates items in the arena.
`<<` and `concat` grow the backing storage as needed.
`clear` resets the length and retains capacity for subsequent writes.
By default, reads from `Array[T?]` at nonnegative indices beyond the end return `nil` and indexed writes fill gaps with `nil`.
Use `Project.new(assume_array_bounds: true, ...)` only if ordinary indexed reads and assignments always access existing array elements.
Kikyo then emits direct accesses even for optional elements, and RubyChecks reports out-of-bounds indices.
An invalid index in the generated C can cause an out-of-bounds memory access.
Use in-range indices for arrays with required elements.
