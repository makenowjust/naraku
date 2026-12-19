# Ruby language support

Kikyo translates a typed subset of Ruby, and reports anything outside it as an error at its line.

## Types

- `u8`, `u16`, `u32`, `u64`, `i32`, `i64`, `usize`, `bool`, `String` (a string of bytes), `Array[T]`, `Hash[K, V]`, `Set[T]`, and the classes of the translated files;
- an enum, `type kind = :ranges | :strings`, which is the enum `X_t` of the C API with `@kikyo c_enum: X_t` before it: each symbol is the enumerator of its name after the prefix that the enumerators share;
- a tuple, `type key = [u32, C::charset_mode_t]`, whose fields in C are named by `@kikyo fields: prop mode`;
- a union of Data classes, `type term = Goto | Split`;
- a set of `N` bits, `type byte_set = Integer` with `@kikyo bits: N`;
- `T?`, except for the sets of the C API; `bool?` uses 0 for false, 1 for true and 2 for nil; `nil` of an enum is the value after its symbols in C, or after the enumerators of `X_t` for `@kikyo c_enum: X_t`, which must be an `int`, and `nil` of a set of `N` bits is the set of the bit `N` alone, which no set of `N` bits has, so `N` is not a multiple of 64;
- the types of the C API (`C::case_fold_t`, `C::Encoding`, `C::code_range`).

In the C API, an integer type named after an enum `X_t` is of that enum: `X_set_t` is a set of the values of `X_t`, each of 1 bit, like a set of bits of `@kikyo bits: N` but without `>>`, `bit_length` and the count, and the enumerators of `X_t` are of it; `X_value_t` holds one value of `X_t`, and is of the type of `X_t`.

### Optional integers

An optional integer can represent every value of its underlying type as well as `nil`.
Kikyo stores `u8?`, `u16?`, `u32?` and `i32?` in `uint16_t`, `uint32_t`, `uint64_t` and `int64_t`, respectively.
The maximum of the wider type represents `nil`.
For `usize?`, `u64?` and `i64?`, Kikyo generates a struct with a `bool present` flag and a `value` of the original integer type.

## Built-in methods

See [runtime_sig](../runtime_sig/) for the supported receiver methods, argument types and results.
The available overloads depend on the [collection layout](runtime.md#collection-layouts).
For example, ordinary arrays support both `a[i]` and `a[start, length]`.
Block forms and range-dependent operations have additional restrictions listed below.

## Fields and tuples

Use `# @kikyo fields: flag value` on a class (or `%a{kikyo:fields flag value}` in RBS) to map literal indices to fields of an instance.
For example, `cell[1] = 42` writes `@value` in the same object held by its other references.
Each name must identify a distinct declared field and the class must have no `[]` or `[]=` methods.
Tuple aliases normally copy values on assignment.

For a shared mutable tuple, add `%a{kikyo:reference}` to the alias.

```rbs
%a{kikyo:reference}
%a{kikyo:fields x y}
type point = [i32, i32]
```

Kikyo passes a pointer to a caller-supplied struct for each `point`.
For `p = points[0]`, writing `p[1] = 42` also updates `points[0][1]`.
An optional `point?` uses a null pointer for `nil`.
Use literal indices for individual fields.
Multiple assignment such as `x, y = p` reads the fields once before writing any target.
The alias defines the layout without a Ruby class or constructor.
Keep the storage alive while any references exist.

## Constants

Use `%a{kikyo:static}` on an RBS array constant or `# @kikyo static` above a Ruby assignment to emit shared storage in the defining C source.
This permits references to the whole table and its rows.
Tables can contain integers, integer tuples and nested nonempty arrays.
A top-level Hash with exactly the keys `0...size` can supply the rows in index order.
A static `Hash[mode, Array[u8]]` with a symbol union such as `type mode = :left | :right` must contain exactly the enum keys.
Kikyo stores the rows in enum order and uses the enum value as the index.
The evaluator checks each element.
Translated code must treat the table and all its rows as read-only.
Include the defining source in the build even if the file has no methods.

A constant with a named tuple type can hold a fixed list of integer expressions.
Tuple destructuring can target an explicit setter method on an instance.
Receiver expressions are evaluated before the right-hand side.
An `if x = lookup` statement or an assignment such as `result = (x = lookup) ? x.value : 0` evaluates the lookup once and narrows an optional result in the true branch.
In an `if ready && (x = lookup)` statement without an `else`, an optional result is narrowed inside the body.
The lookup runs only when ready.

For a constant assigned with `Struct.new` or `Data.define`, declare a class of the same name in RBS and list its members with `attr_reader`.
Member names select the types and the Ruby definition determines their order in C.

## Integer lookup tables

A constant declared as `Array[u32]` (or another integer element type) can be read with `TABLE[index]`.
The index of a constant table or a translated `[]` method may update an integer field, as in `TABLE[@step = (@step + 1) & 7]`.
Kikyo evaluates the update once.
Kikyo evaluates constant expressions at build time and checks each element against its declared type.
The C table is read-only.
Each index must be within the table.

The evaluator supports bounded integer ranges, nested `map` blocks with one parameter, local assignments inside a block, integer arithmetic and bit indexing, conditionals, `to_a`, `reverse`, `transpose` and concatenation.
For a multiple assignment such as `A, B = (1..2).map { |i| i * SCALE }`, declare each selected name separately in RBS.
The right hand side must produce exactly as many values as there are targets.
Unsupported calls produce a diagnostic at the source location.

## Inheritance and dispatch

Define the superclass before its subclasses in the translated Ruby files.
Kikyo specializes inherited instance methods for each receiver class.
A subclass can declare a field of type `T?` as `T` when it always supplies a value.
Kikyo checks inherited bodies against the narrower field type, including assignments.
Guards on non-null instance fields are always true.
For an instance variable that only exists on some subclasses, declare `@period: nil` in the parent and give it a concrete type such as `u16` in those subclasses.
The nil declaration reserves no storage.
Kikyo skips the guarded body of `if @period` on receivers where it stays nil.
An `if false` statement can also guard Ruby-only code such as debug logging in generated sources.
Kikyo also skips the body when a direct call to a zero-argument getter returning a single integer literal compares false against a literal, as in `if config.level >= 2` with `def level = 0`.
Kikyo also recognizes boolean literal getters, integer constants and negation in statement guards.
The condition is still evaluated.
Only the unreachable branch is skipped when the result is known.
An integer field is truthy even when its value is zero.
A call on an exact receiver goes directly to a C function.
Inside an override, `super` forwards the current parameters, `super()` passes none and `super(args)` passes explicit arguments.
Lookup starts above the lexical owner.
The receiver keeps its concrete class, so a call from the parent method can still reach an override.

An RBS superclass type includes the class itself and its translated subclasses.
A named union can restrict the candidates further.

```rbs
type channel = Pulse | Triangle | Noise
def oscillator: (u32 kind) -> channel
```

A value with multiple possible receiver classes carries a tag and a pointer.
For each method called through that type, Kikyo emits a shared C function that switches on the tag.
Every candidate must expose a public translated method with matching parameter and return types.
Narrowing a local to one concrete class with `case` or `is_a?` allows a direct call in that branch.
Dispatch functions participate in the same call graph and arena analysis as ordinary methods.
This assumes a fixed set of classes during execution.
Adding subclasses or redefining methods at runtime requires a Ruby boundary.

Use `%a{kikyo:flatten}` when the parent is outside the translation.
Declare all required fields on the subclass.
This opts out of inherited lookup and `super` for that class.

## Bound methods

Declare the possible targets of a bound method in the external RBS.
Mark an alias with `%a{kikyo:method_set}` and annotate each eligible method with the alias name.

```rbs
class Bus
  %a{kikyo:method_set}
  type reader = Method

  %a{kikyo:method reader}
  def read: (u32) -> u32
end

class Timer
  %a{kikyo:method Bus::reader}
  def count: (u32) -> u32
end
```

The alias may appear after the methods.
An instance method also applies to subclasses that inherit its implementation.
Annotate overrides separately.
A singleton method can be annotated on its `def self.name` declaration.
All targets must have compatible translated public signatures.

In a position expecting a method set, `timer.method(:count)` or `method(:read)` binds the receiver.
Both `f.call(x)` and `f[x]` invoke a method.

For programmatic registration, `project.bind_methods('Bus::reader', methods)` takes Ruby Method objects and uses each receiver's concrete class and method name.
It defines the alias directly in the named namespace.

At runtime a tag selects the method and a pointer identifies the receiver.
Two instances of one class share the same code.
A single target needs no switch.
A host constructing these values can also bind singleton methods on translated classes.
Arbitrary runtime method lookup is unsupported.

For a table mixing methods and arrays, include `Kikyo::Project::ArrayReader.new(bytes, element: :u8, offset: 0x8000)` alongside at least one method.
Use `f[x]` with an unsigned index and an integer return type wide enough for every element.
The offset defaults to zero.
For a nonzero offset, bind the original array to compact storage starting at that index with `ObjectGraph#bind`.
An index outside the stored window aborts, so route such addresses to other handlers.

For a bound setter, use `Kikyo::Project::ArrayWriter.new(words.method(:[]=), element: :u32)`.
The other methods must accept an unsigned index and the same element type and return `void`.
Both `f[index, value]` and `f.call(index, value)` write to the original storage.
A write outside its current length aborts.

## Assignments and loops

Integer ranges with literal endpoints support `each` and `map`, including exclusive ranges.
Integer `step` accepts a literal end and an optional nonzero literal stride.
Use a block directly or call `each` or `map` on the resulting sequence.
Kikyo computes the iteration count at compile time and emits a counted loop.
Bounds and strides must fit signed or unsigned 32-bit integers.
The block receives `u32` for nonnegative endpoints and `i64` otherwise.
Literal ranges and steps also support `any?`, `all?` and `none?` with a block.
For `(0...n).map`, the upper bound can be a runtime size.
The index then has type `usize`.

```ruby
(0..0xffff).map { |i| i >> 12 & 7 }
0x2000.step(0x3fff, 8) { |address| register(address) }
```

A parameter typed `Enumerator::ArithmeticSequence` accepts a finite integer `step` expression with literal bounds.
Literal integers and finite integer ranges in that position become singleton and unit-stride sequences.
The C value carries `first`, `step` and `len`.
Its `each` block receives an `i64`.
A C caller must supply a nonzero stride and ensure the index, product and sum fit `int64_t`.
A ternary testing `local.is_a?(Integer)` can select its branch at compile time when the local has a known integer, array or sequence type.
An optional local can supply a default via `local || fallback` when the expected result type is its non-optional type.

For an array of optional references such as `Array[Array[u32]?]`, `rows[i] ||= []` evaluates the initializer only for a missing or nil element.
It fills any gap with nil and returns the stored reference.
This can be nested, as in `((groups[key] ||= [])[i] ||= []) << value`.
Non-optional reference arrays can append at exactly the current length.
Skipping positions in such arrays aborts.
A reference tuple literal allocates a new instance.
Optional reference fields of a reference tuple support `||=` with a literal index.

For a fixed reference tuple local, `row.uniq! { |item| item.object_id }` as a statement checks that the tuple keeps its declared shape.
Fields must be 32-bit or smaller integers with at most one array.
Repeated integers raise an internal error because shortening the tuple would invalidate its type.

An instance field can hold an array of translated instances.
A statement such as `clock.limit = time` calls an explicitly defined public writer when one is present.
In `result = array[index] = value`, the receiver, index and value are each evaluated once in that order.

In a parallel assignment such as `x, y = point.x, point.y`, Kikyo can infer new locals from typed expressions.
Give a local an explicit type when its value is an integer literal.
A final assignment to a local or instance variable can supply a method's return value.

In `begin ... end while condition` and `begin ... end until condition`, the body runs once before the first test.
A `next` still evaluates the condition.

- A field of a Struct is written in an element of an array or in an instance variable, or, in a method of `@kikyo no_arena`, in a local that is set only to a new Struct and is read only by its fields or returned.

## Restrictions

- Recursion requires explicit project opt-in in the [project settings](project.md#recursion).
- Parameters are positional and required, and methods take no block.
  The RBS signature gives the full parameter list.
  Ruby definitions may supply trailing defaults.
  For each shorter call used by translated code, Kikyo generates a forwarding function that evaluates missing arguments in order on the concrete receiver.
  C extension exports keep full arity.

### Arrays and strings

- An index is within its array, and `first`, `last` and `pop` are of a non-empty array.
- `byteslice` is allowed only as an argument of a call of the C API.
- Of the methods that build an array from a block, only `map` and `Array.new(n) { ... }` are available; build another array with `each` and `<<`.
  Their block may have statements before the item, but no `break` or `next` of its own.
- `freeze` of an array is of an expression that makes a new one (`dup`, `map`, `Array.new`, a literal, ...), and nothing changes the frozen array.
- `array.rotate!(count)` rotates in place by a signed count and returns the array.
- `String#bytes` produces an independent `Array[u8]`.
  Array `equal?` compares identity.
- `array.slice!(start, length)` removes and returns up to `length` items.
  The start must be between zero and the array size, inclusive.
- `array[start, length] = source` replaces an existing slice with an integer array of exactly that length.
  A destination with optional elements can receive the corresponding narrow integers.
- `return a, b` can return a declared tuple with matching element types.
- `array[start, N] = tuple` overwrites an existing slice of an integer array.
  The literal length must match the tuple arity, the element types must match, and the slice must fit in the destination.

### Sorting and searching

- The block of `sort_by`, `sort_by!` or `bsearch_index` is a single expression that cannot fail and assigns nothing.
- The key of `sort_by` and `sort_by!` is an integer or an array literal of integers.
- The result must not depend on the order in which `sort_by` and `sort_by!` put the items of equal keys.
- `bsearch_index` is written `a.bsearch_index { ... } || v`.

### Hashes and optional values

- `h[k]` returns nil for a missing key if the value type is optional.
  A missing required key aborts.
  Use `h[k] ||= v` for a non-boolean value to initialize a missing key.
- A field of a union is read only where its class is known: in a `when` of a `case` on its classes, or where `is_a?` is true.
- `nil` is only a value of `T?`, and a `T?` is used as `T` only where it is known not to be `nil`.

### Integer operations

- `x[i]` reads one bit of an integer or a set declared with `@kikyo bits: N`.
  The result is a `u32` equal to 0 or 1.
  Negative indices give 0.
  Indices beyond the width give the sign bit for signed integers and 0 otherwise.
- Use an integer such as `u32` for values that also need arithmetic.
  `~x` takes an input representable as `i64`.
  A nonnegative mask can extract low bits from a signed result, as in `(x - 1) & 0xff`.
- A set of bits has no `~` or arithmetic, and no `<<` but `1 << i` of a single bit; complement it with `^` against the full set.
- `/` and `%` require a positive divisor.
  Division also accepts signed dividends when both operands fit in `i64`, or when the divisor is a literal power of two up to 2^63.
  It rounds down as in Ruby.
  With a signed dividend, `%` returns the non-negative remainder as in Ruby.
  Kikyo rejects signed multiplication that may overflow.
- Unsigned `<<` shifts less than the operand width and no bit out of it.
  Signed `<<` requires a shift count in 0..62 and a result provably within `i64`.
  For signed values, `>>` with a count in 0..63 rounds down, and `^` and `|` accept operands that fit in `i64`.
- A comparison of `i64` and `u64` is outside the subset.

### Exceptions

- `raise` raises only `PatternError.new(code, offset, length)`, `C::Error.from_code(code)` or an exception class of the translated files (`class Unsupported < StandardError; end`).
- A method may end in an `ensure` clause without `rescue`.
  The cleanup runs on normal return and on errors thrown through the runtime context.
  It may use fields and parameters, but cannot read locals assigned in the protected body.
  A foreign exception that bypasses the runtime needs cleanup in the host.
- `rescue` is allowed only at the end of a method, and rescues exception classes or `C::Error`.
- `rescue C::Error` covers only the first statement of the body that calls a function of the C API that returns `nk_error_t`, and the other statements must not raise `C::Error`.

See [arena rules](runtime.md#arena-rules) for restrictions on allocation and object lifetimes.
