# Annotation reference

Use RBS for the Ruby interface.
Use Kikyo directives to control translation, storage and C bindings.
[External signatures](project.md#external-signatures) let you annotate an existing library without changing its Ruby files.

## Inline RBS

The types are written as RBS inline annotations.

| Where | Annotation |
|-------|------------|
| Method | `#: (u32 code, Array[C::code_range] ranges) -> bool` before `def`, or `def name #: T` without parameters |
| Local variable | `x = 0 #: usize` at the first assignment, when the value does not give the type |
| Constant | `MAX_CODE = 0xFFFF_FFFF #: u32` |
| Struct, Data | `#: T` after each member of `Struct.new` or `Data.define` (`:kind, #: kind`) |
| Instance variable | `# @rbs @nodes: Array[Node]`, or `attr_reader :x #: T` |
| Type alias | `type NAME = TYPE` in a `# @rbs!` block |

## External RBS

Use one `%a{kikyo:local NAME TYPE}` per local on its method.
The type applies at the first assignment.
Unknown names, duplicate entries and shadowed names are errors.
Standard RBS describes the interface.
Use annotations for compiler settings, e.g. `%a{kikyo:c_ext}`, `%a{kikyo:skip}`, `%a{kikyo:c function_name}`, `%a{kikyo:arena_boundary}`, `%a{kikyo:no_arena}`, `%a{kikyo:fields first last}` or `%a{kikyo:bits 256}`.
Use separate annotations for each setting.

## Translation directives

Use RBS for Ruby types and `# @kikyo` for instructions to the C translator.
Place each directive before the declaration and its method signature.
`@rbs skip` affects RBS only.
Use `@kikyo skip` to keep a declaration Ruby-only.
Its types can be outside the translated subset.
Referencing it from translated code is an error.

```ruby
# @kikyo skip
ASCII_LETTERS = [0x41..0x5A, 0x61..0x7A].freeze #: Array[Range[Integer]]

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
| `@kikyo c_ext` | Export a translated method as a module function of the C extension. Constructors require a managed runtime context. |
| `@kikyo arena_boundary` | Run in separate arenas and copy the result back. Earlier arena objects become inaccessible. |
| `@kikyo c_header: naraku.h, c_prefix: nk` | Import declarations into an empty module. For `module C`, `C.f` maps to `nk_f` and `C::X` to `NK_X`. |

Inside an `@rbs!` block, put the directive in an RBS comment immediately above the alias.
The outer `#` belongs to Ruby and the inner `#` belongs to RBS.

```ruby
# @rbs!
#   # @kikyo fields: first last
#   type span = [u32, u32]
#
#   # @kikyo bits: 130
#   type flags = Integer
```

## Directives by declaration

| Declaration | External RBS annotation | Details |
| --- | --- | --- |
| Class or method | `%a{kikyo:extern}` | [Implementation in C](c-api.md#external-implementations) |
| Class | `%a{kikyo:flatten}` | [Inheritance](language.md#inheritance-and-dispatch) |
| Method | `%a{kikyo:replace}` | [Overlay source](project.md#external-signatures) |
| Type alias | `%a{kikyo:method_set}` | [Bound methods](language.md#bound-methods) |
| Method | `%a{kikyo:method reader}` | [Bound methods](language.md#bound-methods) |
| Constant | `%a{kikyo:static}` | [Shared storage](language.md#constants) |
| Constant | `%a{kikyo:extern}` | [Host storage](c-api.md#external-constants) |
| Tuple alias | `%a{kikyo:reference}` | [Shared tuples](language.md#fields-and-tuples) |
| Hash alias | `%a{kikyo:compare_by_identity}` | [Collection layouts](runtime.md#collection-layouts) |

## C headers

These directives describe conversions for [extension wrappers](c_ext.md#wrapping-an-existing-c-api).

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
| `@kikyo cleanup: out_ranges, nk_code_ranges_free` | Use `rb_ensure` to release an output even if conversion raises. |
| `@kikyo opaque` | Treat a complete struct as a handle. This alone generates no allocator. |
| `@kikyo free: nk_program_free` | Generate a single-owner TypedData class with explicit release and GC cleanup. |
| `@kikyo init: !zero` | Generate a Ruby allocator for a complete struct with zero-initialized storage. |
| `@kikyo init: nk_match_iter_init` | Expose a constructor that initializes the first argument in stable storage and returns the Ruby owner. |
| `@kikyo retain: program, settings, str` | On an initializer, keep these pointer arguments alive in the new owner. See [state initialization](c_ext.md#state-initialization). |
| `@kikyo destroy: example_buffer_destroy` | Release internal resources once, explicitly or during GC. Requires `init`. |
| `@kikyo size: nk_program_size` | Include the native allocation in the object's memory size. |
| `@kikyo owned: return` | Transfer a returned pointer to a new Ruby owner. |
| `@kikyo owned: out_pattern, out_single_walk_program` | Transfer trailing pointer outputs to Ruby owners. A NULL output becomes nil. |
| `@kikyo keep: out_root, result` | Keep the parent handle reachable from the owned result. The host must still check for explicit release. |
| `@kikyo borrowed: out_enc, static` | Convert a borrowed pointer to an existing object with static lifetime. |
| `@kikyo skip: REASON` | Exclude a function from the C extension. It remains available to translated code. |
