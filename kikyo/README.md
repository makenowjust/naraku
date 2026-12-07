# Kikyo

Kikyo (`kikyo/lib/kikyo.rb`) translates the compiler of Naraku from Ruby to C.
The compiler (`lib/naraku/compiler`) is written in Ruby; Kikyo translates
parts of it to C, and the Ruby stays the source: the C is generated from it
and committed, as the other generated files.

Kikyo translates the files it is given: `rakelib/translated_files.rb` lists
them, for the rules of their C (`rakelib/generate.rake`) and for the tests.
A file is listed after those whose classes it has in its instance variables
(the header has the structs of the classes in that order, and the types that
have instances in them after the structs). Their C is

- `include/naraku/internal/compiler.h` (generated): the types, the constants,
  the functions of the arrays, the Hashes and the Sets, those of the copies of
  the results of the stages, and the prototypes;
- `src/compiler/generated/PATH.c` (generated): the functions of
  `lib/naraku/compiler/PATH.rb` (`pass/build.c` of `pass/build.rb`);
- `include/naraku/internal/compiler_runtime.h` and `src/compiler/runtime.c`
  (written by hand): the context of the compiler (`ink_compiler_t`), its arenas
  (one for each stage, and the copies of the results of the stages) and its
  errors, and the library that the translated methods call: a stable sort
  (`ink_compiler_sort`) and a binary search (`ink_compiler_bsearch_index`) of
  the items of any size, with a function and a context, and the hash tables of
  the Hashes and the Sets (`ink_compiler_table_find`,
  `ink_compiler_table_add`);
- `include/naraku/internal/assertions.h` (written by hand): `INK_ASSERT` (see
  [Integers](#integers));
- `include/naraku/internal/compile.h`, `src/compiler/tree_of.c` and
  `src/compiler/program_of.c` (written by hand): the tree of the compiler made
  from the tree of the parser of C (`ink_tree_of`, `Tree.of` of the Ruby),
  with a stack, and the program made of the parts that the translated flow of
  the compiler (`Pipeline` of `lib/naraku/compiler/pipeline.rb`) lowers of the
  tree (`ink_program_of`; `Naraku::Program.new` of the Ruby).

`lib/naraku/compiler.rb` is not translated: `Naraku::Compiler.compile` runs
the flow in C (through the extension, on the tree of the parser of C) or in
Ruby (`implementation: :c`, the default, or `:ruby`), which make the same
programs and raise the same errors.

After a change to a translated file, to Kikyo or to a header of the C API
(`include/naraku`), `rake generate` writes the C again, and `rake lint:generated` checks that it is up to date.
`LINE_DIRECTIVES=1 rake generate` writes the sources with `#line` directives
back to the Ruby, for a debugger, and `rake generate` writes them again
without (the files of the repository have none).

The translation is not ad hoc: the Ruby is read with Prism and the type
annotations with the rbs gem, the methods are checked against the subset
below and the types, and the C is written from the checked representation.
A construction out of the subset is an error at its line
(`lib/naraku/compiler/x.rb:12: ...`), never translated otherwise.

The files of Kikyo are in `kikyo/lib/kikyo`:

| File | What it does |
|------|--------------|
| `declarations.rb` | Reads the modules, the classes, the constants, the Structs, the methods and their annotations (`Program`). |
| `headers.rb`, `c_api.rb` | Read the declarations of the headers with clang (`Headers`), and make the namespaces `Naraku::C` and `Naraku::Internal` of them, with the types and the calls of their functions (`CApi`; see [The C API](#the-c-api)). |
| `checker.rb`, `expressions.rb`, `operators.rb`, `narrowings.rb`, `library_blocks.rb`, `multiple_assignments.rb`, `exception_classes.rb`, `stages.rb`, `c_api_checks.rb` | Checks the bodies of the methods, and makes their typed representation (`Checker`). |
| `call_graph.rb` | Marks the methods that may fail and those that use `self`, and rejects a recursion. |
| `escapes.rb` | Finds the objects that each function may give out, and so the arena of each of its allocations (see [Arenas](#arenas)). |
| `ir.rb`, `types.rb` | The typed representation, and the types with their C. |
| `c_header.rb`, `c_constants.rb`, `c_tables.rb`, `c_copies.rb`, `c_bits.rb`, `c_emitter.rb`, `c_arenas.rb`, `c_expressions.rb`, `c_optionals.rb`, `c_blocks.rb`, `c_calls.rb`, `c_api_calls.rb`, `c_api_arrays.rb`, `placement.rb`, `c_code.rb` | Write the header and the sources, laid out as clang-format does (`.clang-format`): a call that does not fit its line with its arguments one per line, a chain of `&&` or `\|\|` with its operands broken after the operators, aligned with the first, and a condition of `if` or `while` that does not fit on the lines between `if (` and `) {`. |
| `ruby_checks.rb` | The checks in Ruby of the values that the C asserts, and of what it takes for granted, for the tests. |

The tests are `kikyo/test/kikyo_test.rb` (the C of the constructions, and the
errors), `kikyo/test/escapes_test.rb` (the arenas of the allocations, and
their C) and `kikyo/test/translated_test.rb` (the C against the Ruby, through
the functions of `Naraku::Internal` of `ext/naraku/compiler.c` and the two
implementations of `Naraku::Compiler`), which `rake test:kikyo` runs, and
`test/c/compiler_sets.c`, `test/c/compiler_maps.c` and
`test/c/compiler_stages.c`. The tests that compile
patterns (`test/ruby/engine`) run under both implementations.

## Annotations

The annotations are those of RBS inline (comments), so the Ruby runs as it
is: a Struct is a Struct, a value of an enum is a Symbol, a tuple is an
Array, `nil` is `nil`.

| Where | Annotation |
|-------|------------|
| A method | `#: (u32 code, Array[C::range] ranges) -> bool` on the line before `def` (the names of the parameters are those of the `def`); `def name #: T` for a method without parameters. `#: %a{stage} (Tree tree, ...) -> IR` is a stage of the compilation, which runs in an arena of its own in C (see [Stages](#stages)). |
| A local variable | `x = 0 #: usize` at its first assignment, when its value does not give its type (an integer literal, `[]`, `{}`, `Set.new`). |
| A constant | `MAX_CODE = 0xFFFF_FFFF #: u32`, `ONE = 1 << FRACTION_BITS #: u64` (an integer), `ANYTHING = ALL_BYTES \| END_OF_STRING #: byte_set` (a set of bits), whose value Kikyo computes from integer literals, the constants before it, `<< >> \| & ^ + - *` and parentheses; or `COMMON = ' etaoin' #: String` (a string literal of its bytes). |
| A Struct | `Node = Struct.new(:kind, #: kind` and so on, a type after each member; the comments before a member are those of its field. |
| A Data | `Goto = Data.define(:block #: usize) do ... end`, as a Struct; the methods of its block are Ruby only (`kind`). A Data without members is a class of a union (below), and has no struct. |
| An instance variable | `# @rbs @nodes: Array[Node]` in the body of the class, or `attr_reader :singles #: Array[C::range]` (or `attr_accessor`, whose writer the translated methods call as well). |
| Types | A block `# @rbs!` of `type NAME = TYPE`: a union of symbols is an enum (`type kind = :ranges \| :strings`), a union of classes of Data is a union (`type term = Goto \| Split \| Match`), a tuple names its fields with `%a{fields: prop mode}` (`type prop_key = [u32, C::charset_mode_t]`), and `%a{bits: 257} type byte_set = Integer` is a set of 257 bits. `T?` is a value of `T` or `nil`. |
| Ruby only | `# @rbs skip` before a method, a constant or a class: it is not translated (and not callable from the translated methods). |

A type of a block `@rbs!` belongs to the module or the class around it, and
is found from the modules in it, as a constant.

## Types

| RBS | Ruby | C |
|-----|------|---|
| `u8`, `u16`, `u32`, `u64`, `i32`, `i64` | Integer | `uint8_t`, ..., `int64_t` |
| `usize` | Integer | `size_t` (its values taken as those of 64 bits) |
| `bool` | `true`, `false` | `bool` |
| `String` | String (its bytes) | a pointer to the array of its bytes, `Array[u8]` (`ink_u8_array_t*`) |
| an enum | Symbol | an enum (`INK_CLASS_SET_KIND_RANGES`) |
| a tuple | Array of its fields | a struct, by value (`ink_char_sets_prop_key_t`) |
| a Struct, a Data | Struct, Data | a struct, by value (`ink_class_set_node_t`; the fields of a Data are not written) |
| a set of bits (`%a{bits: N} type T = Integer`) | an Integer from 0 below `1 << N` | a struct of the words of its bits, by value (`ink_first_bytes_byte_set_t`; see [Sets of bits](#sets-of-bits)) |
| a union of classes of Data | a value of one of them | a struct of the tag of its class and a union of their structs, by value (`ink_ir_term_t`; see [Unions and nil](#unions-and-nil)) |
| `T?` (`T` an integer of 32 bits or less, `usize`, a union, a tuple, a Struct, an Array, a String, a Hash, a Set or an instance) | a value or `nil` | an integer of 64 bits for an integer of 32 bits or less (`uint64_t` of `u32?`), `nil` being its largest value; `size_t` for `usize?`, `nil` being `SIZE_MAX`; `T` for a union, `nil` being the tag `NONE`; a struct of `present` and `value` for a tuple or a Struct (`ink_range_optional_t`); the pointer of an Array, a String, a Hash, a Set or an instance, `nil` being `NULL` |
| `Array[T]` | Array | a pointer to `{T* items; size_t len; size_t cap;}` in the arena (`ink_u32_array_t*`) |
| `Hash[K, V]`, `Set[T]` | Hash, Set | a pointer to their entries and their hash table in the arena (`ink_u32_to_u32_array_map_t*`, `ink_u32_set_t*`; see [Hashes and Sets](#hashes-and-sets)) |
| a class | its instance | a struct of its instance variables, which `self` points to (`ink_class_set_t`) |
| a type of the C API (`C::case_fold_t`, `C::error_t`, `Internal::nfa_op_t`), a class of it (`C::Encoding`) | Integer (an enum), Hash (a struct), its object | the type of C (`nk_case_fold_t`, `nk_error_t`, `const nk_encoding_t*`; see [The C API](#the-c-api)) |
| an exception class (`class Unsupported < StandardError; end`) | its exception | an error code of the compiler, `INK_AUTOMATON_UNSUPPORTED` (see [Exception classes](#exception-classes)) |

An Array, a Hash and a Set are shared as Ruby shares them: two variables of
the same Array are two pointers to the same array. So is an instance of a
translated class, whose attributes (`attr_reader`) and public methods the
other translated methods read and call.

A String is a name written in a pattern, as its bytes in the encoding of the
pattern: the translated methods read its `bytesize` and pass it to the
functions of the C API, which take its bytes.

A constant String (`COMMON = ' etaoin' #: String`) is a macro of the call of
a static inline function of the header, which gives its bytes in a static
array (`INK_PREFILTER_READER_COMMON` is
`ink_prefilter_reader_common_string()`): the translated methods do not write
a String.

## Names

The names of C begin with `ink_` and the names of the modules below
`Naraku::Compiler`, in snake case:

- `CodeRanges.normalize` is `ink_code_ranges_normalize`; `?` and `!` are
  dropped (`include?` is `ink_code_ranges_include`), and `initialize` is
  `init` (`ink_class_set_init`);
- `CodeRanges::MAX_CODE` is `INK_CODE_RANGES_MAX_CODE`;
- `ClassSet::Node` is `ink_class_set_node_t`, the type `prop_key` of
  `CharSets` is `ink_char_sets_prop_key_t`, and the symbol `:ranges` of
  `kind` is `INK_CLASS_SET_KIND_RANGES`;
- `Array[u32]` is `ink_u32_array_t`, with `ink_u32_array_new`,
  `ink_u32_array_push`, and so on (`Array[usize?]` is
  `ink_usize_optional_array_t`); `Hash[u32, Array[u32]]` is
  `ink_u32_to_u32_array_map_t`, and `Set[u32]` is `ink_u32_set_t`;
- the names of the C API are those of its headers (`C.encoding_fold` is
  `nk_encoding_fold`, `C::MAX_FOLD_LEN` is `NK_MAX_FOLD_LEN`), and the arrays
  of its types take their names without `nk_`, `ink_` and `_t`
  (`Array[C::unfold_item_t]` is `ink_unfold_item_array_t`);
- a local keeps its name (a keyword of C, or `compiler`, `self`, `err`,
  `out_result`, takes `_` after it), and so does a temporary of C named
  after the method whose value it keeps (`goto_` of `goto(block, ctx)`);
  `it` is `item`;
- the union `term` of `IR` is `ink_ir_term_t`, the enum of its tags
  `ink_ir_term_tag_t`, the tag of its class `Goto` `INK_IR_TERM_GOTO` (and
  that of `nil`, `INK_IR_TERM_NONE`), and the struct of `Goto` in it
  `as.goto_` (as a local).

Two types of the same name in C (a Data `Repeat` and a tuple `repeat` of
`IR`, both `ink_ir_repeat_t`) are an error: one is renamed.

## Functions, errors and memory

A method that may fail (it makes an Array, a Hash or a Set, adds to one,
raises, or calls a method that may fail), or that clears an Array, a Hash or a
Set, is a function that returns
`nk_error_t`, takes the compiler and the arena of the objects that it gives
out first (see [Arenas](#arenas)), and gives its value through its last
parameter:

```c
nk_error_t ink_code_ranges_complement(ink_compiler_t* compiler, nk_arena_t* arena, ink_range_array_t* a, ink_range_array_t** out_result);
```

Each call of one returns its error:

```c
err = ink_range_array_push(compiler, result, (nk_range_t){.first = first, .last = last});
if (err != NK_SUCCESS) {
  return err;
}
```

and a call whose value is the value of the method is returned
(`return ink_code_ranges_intersection(compiler, a, complement, out_result);`).
A method that cannot fail returns its value. An instance method takes `self`
after the compiler if it uses its instance variables (also through the methods
it calls).

`raise PatternError.new(C::ERR_NAME, offset, length)` is
`return ink_compiler_error(compiler, NK_ERR_NAME, offset, length);`, which
keeps the span in the compiler; `raise C::Error.from_code(C::ERR_NAME)` (an
error of the C API, without a span) is `return NK_ERR_NAME;`; `raise
Unsupported` of an exception class of the translated files returns its code
(see [Exception classes](#exception-classes)); any other `raise` is a bug of
Naraku, and returns `NK_ERR_INTERNAL_ERROR`.

The arrays are allocated from the arenas of the compiler
(`ink_compiler_init(compiler, size_limit)`): their limit, in all, is checked
(`NK_ERR_ARENA_SIZE_LIMIT_EXCEEDED`), as the sizes against an overflow, and
`ink_compiler_free` releases them all at once. An array grows twice as large
when it is full.

A method that calls itself, directly or through others, is out of the subset:
the C has no recursion whose depth grows with the input.

### Arenas

The compiler has two arenas (`arenas`), from which the translated functions
allocate in turn. A function allocates the objects that may be reachable
after it returns (from its result, its parameters, `self`, or the objects that
they have) from the arena that its caller passes (`arena`), and its other
objects from the other one (`scratch`, `ink_compiler_scratch(compiler,
arena)`), which it releases at its exit: it marks it at its entry, and each of
its returns, of a value or of an error, releases it back to the mark.

```c
nk_error_t ink_sample_count(ink_compiler_t* compiler, nk_arena_t* arena, ink_u32_array_t* a, size_t* out_result) {
  nk_error_t err;
  nk_arena_t* scratch = ink_compiler_scratch(compiler, arena);
  ink_arena_mark_t scratch_mark = ink_arena_mark(scratch);
  ink_u32_array_t* t;
  err = ink_u32_array_new(compiler, scratch, &t);
  if (err != NK_SUCCESS) {
    return ink_compiler_leave(scratch, scratch_mark, err);
  }
  ...
  *out_result = t->len;
  return ink_compiler_leave(scratch, scratch_mark, NK_SUCCESS);
}
```

A call passes the callee the arena of the objects that the callee may give
out there: the caller's `arena` if one of them may be reachable after the
caller returns, and its `scratch` otherwise. The callee's `scratch` is then
the other arena, which it releases to the mark that it took, above the
objects of its caller. So the objects are freed at the exit of the function
whose callers do not reach them, as if their stack of calls were the stack
of the arenas. A function that allocates nothing in its `scratch`, and passes
it to no call, neither marks nor releases it.

Kikyo finds the arena of each allocation from the types and the
assignments of the bodies (`kikyo/lib/kikyo/escapes.rb`), without
annotations:

- the objects are classes of the objects of the arena (the new objects of
  each expression of a function, and those of its parameters and `self`),
  and the objects that an object has are in the classes of its parts: the
  elements of an Array or a Set, the keys and the values of a Hash, each
  instance variable of an instance and each field of a tuple, a Struct or a
  union;
- a local has the classes of the values assigned to it, from an assignment
  to the next one along the statements (those of the branches joined after
  them, and those of a loop until its head has all of them), so that an
  object that a local had before is not one that it has after;
- an object put in another (`a << x`, `h[k] = v`, `@x = v`, `a[i] = v`,
  `s.x = v`) is in the class of that part of it, which is then one class
  with the class of the object;
- the classes of the parameters, of `self` and of the result may be
  reachable after the function returns, and so may their parts;
- the result of a function of the C API is new, with the arrays that it
  has, all in the arena of the call;
- a call is read through the summary of its callee: the classes that the
  callee reaches from its parameters, `self` and its result, as it puts them
  in one another, which the classes of the arguments of the call take, and
  those of which the callee allocates or grows an object (as it does in its
  own `arena`, which the caller passes accordingly). The summaries are made
  from the callees to their callers (there is no recursion).

An allocation, or an array, a Hash or a Set that grows (with its hash table),
is in `arena` if one of its classes may be reachable after the function
returns, and in `scratch` otherwise. What Kikyo cannot tell apart is in
`arena`: an object that may be in the same class as one that the function
gives out (the classes do not see the order of the statements but of the
assignments of the locals) is given out with it.

The functions of the runtime take the arena of their objects: a sort
(`ink_compiler_sort`) takes its room from the arena that it is given, and
releases it after the sort; `a.uniq` keeps its hash table in the other arena,
which it releases before it returns.

An arena has free lists of the objects put back into it, by the classes of
their sizes (a power of two each, as the arrays grow twice as large), from
which it allocates first (`ink_arena_put_back`, `ink_arena_alloc`). The old
items of an array that grows elsewhere than in place, and the old hash table
of a Hash or a Set, are put back into the arena that has them
(`ink_compiler_put_back`), so that the later objects take their room. A
release to a mark leaves the free lists as they were at the mark: the objects
put back after it leave them, and those put back before it and allocated after
it are put back again (an object put back before the mark is taken after it if
it has 256 bytes at least). Under AddressSanitizer, the bytes that a release
gives back, and the objects of the free lists, are poisoned, so that a read or
a write of an object after its function returned, or after it was put back, is
an error of ASan.

`a.clear` of an Array, a Hash or a Set that a method no longer needs puts its
items (its entries and its hash table) back into the arena that has them, and
empties it (`ink_T_array_clear`); `nil` in place of the object would make its
type `T?`. In Ruby, it is the `clear` of Ruby. Nothing else may have the
object when it is cleared, which would still read it: Kikyo checks it from the
classes of the objects (`kikyo/lib/kikyo/clears.rb`), and a `clear` that it
cannot tell so is an error (not a `clear` that frees nothing, as the writer
would take it to free them):

- the object of a local: none of the classes of the local at the `clear`
  escapes, is a part of another class, or is a class of another local there;
- the object of an instance variable `@x`: its class is the part `x` of
  `self` and of no other class, is no class of the parameters or the result,
  nor of a local at the `clear`; each instance method of the class reaches it
  only from `self` (by its summary: it gives it out from no other port); and
  no method reads or writes the attribute `x` of an instance.

The objects that the items of the object of a local have (the Arrays, the
Strings, the Hashes and the Sets that they are, or that their tuples and
Structs have) are cleared before it if nothing else may have them either:
their class is a part of the class of the items alone, escapes not, is of no
local at the `clear`, and has no constant. Those of an instance variable are
not, as a caller of the method may have them in a local. An object that two
items have is cleared once: its clear leaves it empty, and the object itself
(the struct of its array) is not put back.

The Ruby has nothing of the arenas: its objects are freed by the GC.

### Stages

A method of `#: %a{stage} (PARAMS) -> TYPE` is a stage of the compilation
(`Pipeline.build` and `Pipeline.lower`). In C, a stage runs in two arenas of
its own, and its result is copied into a new arena, which is then the arena
of its caller; the arenas of the stage, with the objects that the result does
not have, and those of the caller before it, with the inputs of the stage,
are freed. So the peak memory usage of a compilation is that of a stage with
its input and its result, not that of all its objects. In Ruby, a stage is a
call as another (the GC frees the objects, and the copy is the same object).

The call of a stage is a statement of the body of its caller, `x = stage(...)`
(or `stage(...)` of a stage of no value), whose C is

```c
ink_ir_t* ir;
ink_compiler_begin_stage(compiler);
err = ink_pipeline_build(compiler, arena, tree, enc, num_captures, settings.optimize, &ir);
if (err != NK_SUCCESS) {
  ink_compiler_fail_stage(compiler);
  return err;
}
ink_compiler_copy_stage(compiler);
err = ink_ir_copy(compiler, arena, ir, &ir);
ink_compiler_end_stage(compiler);
if (err != NK_SUCCESS) {
  return err;
}
```

The arguments are evaluated before the stage, in the arenas of the caller.
`ink_compiler_begin_stage` sets those arenas aside and gives two new ones, in
which the stage runs (with the `arena` of its caller), and which
`ink_compiler_fail_stage` frees if the stage fails; `ink_compiler_copy_stage`
sets the arenas of the stage aside and gives two new ones, into whose `arena`
the result is copied; and `ink_compiler_end_stage` frees the arenas of the
stage and those of the caller. A function that runs a stage, or calls one
that does, does not release its `scratch` (see [Arenas](#arenas)): the stage
replaces it.

The header has a function of the copy of each type of the results of the
stages, and of their parts that have objects of the arena (`ink_ir_copy`,
`ink_u32_array_copy`, `ink_pipeline_lowered_copy`), each after those that it
calls, as the functions of the keys of the Hashes and the Sets:

- an Array, a String, a Hash, a Set or an instance is copied once:
  `ink_compiler_copy` keeps a table from the objects to their copies, so that
  an object that the result has twice is one object in the copy, as it was
  (the keys of a Hash that are the elements of an array, as those of the
  indices of the tables of the IR); its items, its entries, or its instance
  variables are copied with the objects that they point to, and the hash
  table of a Hash or a Set as it is (the hashes are of the contents of the
  keys); an array has no room after its items (`cap` is `len`);
- a tuple, a Struct, a union or a `T?` is copied as a value, with the copies
  of the objects in its fields (in the fields of its class, for a union);
- a value without objects of the arena (an integer, an enum, a struct of the
  C API, an object of the C API such as the encoding) is copied as it is.

As the caller frees its arena with the stage, Kikyo checks that

- the call of a stage is a statement of the body of its caller, in the forms
  above (not in a branch, a loop or an expression);
- after the stage, the caller reads no variable of a type with objects of the
  arena that it had before it (its parameters and its locals, those that it
  gives to the stage among them), but the local of the result: integers,
  enums and the structs of the C API are read as they are;
- the caller is a method of a module or a singleton method (an instance is in
  the arena of the caller of the method), and no translated method calls it
  (the C does, as `ink_program_of` calls `Pipeline.compile`, and takes the
  arena of its result);
- the result of a stage has no type that has itself in it (through the
  instance variables of a class), whose copy would be a recursion.

### Exception classes

A class of a translated file with a superclass is an exception class, which
the translated methods raise and rescue among themselves (the automaton gives
up on a pattern by them: `Automaton::Unsupported`, and its subclass
`TooLarge`). Its superclass is `StandardError` or an exception class before
it, and it has no body:

```ruby
class Unsupported < StandardError; end
class TooLarge < Unsupported; end
```

Each is an error code of the compiler, `INK_` and the prefix of the class
(`INK_AUTOMATON_UNSUPPORTED`, `INK_AUTOMATON_TOO_LARGE`), defined in
naraku/internal/compiler.h in the order of the classes from
`INK_COMPILER_EXCEPTIONS` (150, in naraku/internal/compiler_runtime.h): codes
of the internal errors (100 to 199; the header checks that they stay below
200) that `nk_error_t` does not name. They are not errors of the API: a code that
passed out of the translated parts would be a bug, as an unknown error.

`raise Unsupported` (or `raise Unsupported, 'a message'`) returns the code
(`return INK_AUTOMATON_UNSUPPORTED;`), and a method that raises one, or calls
a method that does, may fail. The message is a string literal, and only Ruby
has it: the translated methods rescue the exceptions they raise, and nothing
reads it (`raise Unsupported.new` and a message of another expression are
errors).

A method that ends with `rescue` of exception classes (one clause or more, of
one class or more each; without `=> e`, `else` and `ensure`) is two
functions. Its statements before `rescue` are a private function of their
own, `NAME_body` of the parameters of the method; the method calls it, and
runs the statements of the clause whose classes (those named, and their
subclasses that no clause before rescues) have its error:

```ruby
def to_a
  check_constructions(0)
  ...
rescue TooLarge
  @too_large = true
  nil
rescue Unsupported
  nil
end
```

```c
err = ink_automaton_to_a_body(compiler, self, out_result);
if (err == INK_AUTOMATON_TOO_LARGE) {
  self->too_large = true;
  *out_result = (ink_automaton_nfa_optional_t){.present = false};
  return NK_SUCCESS;
}
if (err == INK_AUTOMATON_UNSUPPORTED) {
  *out_result = (ink_automaton_nfa_optional_t){.present = false};
  return NK_SUCCESS;
}
return err;
```

A clause compares the codes with `if`, not `case`: they are not constants of
`nk_error_t`, against which `-Wswitch` checks a `case`. Another error (of the
arena, or of a class that the method does not rescue) is returned as it is,
and so is the value of the body when it has none. A clause ends the method:
its value is that of the method (a clause of a method of no value returns
without one). It reads the parameters and `self`, not the locals of the
statements before `rescue`, which Ruby may not have assigned when it raised.

Kikyo marks the classes that each method may raise: those it raises, and
those of the methods it calls but the ones rescued around the call. A clause
that rescues none of those of the statements before `rescue` is an error.

## Unions and nil

A value of a union is of one of its classes, as the class tells it: a field
is read where the class of the value is known, which is where it is told
of a local of the union (or of `T?` of it). That is, the value is narrowed
to its classes

- in an arm of a `case` on the classes (`when Goto then term.block`), a
  `switch` on the tag of the value in C;
- where `x.is_a?(Goto)` is true: in the `if` of it, in the right of `&&`
  (and in that of `||` where it is false),
  in a branch of `? :`, in the body of a `while`, and in the statements after
  a guard, a statement that leaves them when it is false (`break unless
  x.is_a?(Goto)`, `next`, `return`, `raise`).

An arm of two classes or more (`when IfSet, IfSetLevel then [term.no,
term.yes]`) that reads a field is checked, and written in C, as an arm for
each class: the fields of each class are in its own struct. A `case`
whose arms have all the classes of a union (not `nil`) has no `else`.

So is a value of `T?` known not to be `nil`, a value of `T` in C: where `x`
(as a condition), `!x.nil?` or `x.is_a?(C)` is true (`return if x.nil?`
tells it in the statements after it). A value of `T` is one of `T?` where
it goes to one; `nil` and `T?` are not values of `T`.

In C, `T?` of an integer of 32 bits or less is an integer of 64 bits
(`uint64_t` of `u32?`, `int64_t` of `i32?`) whose largest value is `nil`, so
that every value of `T` is one of `T?` (the upper bound of an interval, a
`u32?`, may be `UINT32_MAX`); the value read where it is not `nil` is cast
back to `T` (`(uint32_t)upper`). `nil` of `usize?` is `SIZE_MAX`, which a size
or an index never is: a value of `usize` is asserted not to be it where it
becomes one of `usize?`. An integer of 64 bits but `usize` has no value left
for `nil`, and no `T?`. `nil` of a union has the tag `NONE`, `T?` of a
tuple or a Struct is a struct of whether it is there (`present`) and the value
(`value`), and `nil` of an Array, a String, a Hash, a Set or an instance of a
translated class (`FirstBytes?`) is `NULL`, which their pointers to the arena
never are (`x.nil?` is `x == NULL`).

A method of `T?` that ends with an `if` without `else`, or a `case` without
`else` whose arms do not cover its subject, gives `nil` where no branch is
taken, as Ruby does.

An assignment of a local ends what is known of it; an assignment in a loop
of a local narrowed out of the loop is an error (the next turn of the loop
would read it as narrowed).

## Sets of bits

A set of bits of a fixed width, `%a{bits: N} type T = Integer`, is an
Integer in Ruby, and in C a struct of `(N + 63) / 64` words of 64 bits (the
bit `i` is the bit `i % 64` of `words[i / 64]`), by value. The header has a
static inline function of each operation, which the C calls:

| Ruby | C |
|------|---|
| `0` (where a `T` goes), a constant of `T` | `(T){{0}}`, the macro of its words (`(T){{UINT64_MAX, ..., 0x1}}`) |
| `1 << i` (where a `T` goes) | `T_bit(i)` (`i` asserted to be below `N`) |
| `a \| b`, `a & b`, `a ^ b`, `a >> n` (and `\|=`, `&=`, `^=`) | `T_or`, `T_and`, `T_xor`, `T_shift_right` (`n` asserted to be at most `N`) |
| `a == b`, `a != b` | `T_equal` |
| `a.allbits?(b)`, `a.anybits?(b)`, `a.nobits?(b)`, `a.zero?` | `T_all_bits`, `T_any_bits`, `T_none_bits`, `T_zero_bits` |
| `a.to_s(2).count('1')` (the number of its bits; Ruby has no method of it), `a.bit_length` | `T_count`, `T_bit_length` (a `usize`) |

The operations keep a set within its `N` bits: there is no `<<` of a set,
nor `~`, nor arithmetic (`ALL_BYTES ^ x` complements within the set
`ALL_BYTES`). A set is a key or a value of a Hash and an element of an
Array, as a tuple is.

## Hashes and Sets

A Hash and a Set of the translated methods are of keys that C compares by
their contents, as Ruby does: integers, enums, bools, Strings (by their
bytes), tuples and Structs of them, the structs of the C API, and Arrays of
them (a key of another type is an error at the line of its type). Their C
keeps the entries in an array, in
the order in which they were added, as Ruby iterates them, and a hash table of
their indices (`ink_compiler_slots_t`), at most half full, which grows twice as
large in the arena (`ink_compiler_table_add`). The functions of a Hash
(`ink_u32_to_u32_array_map_new`, `_index`, `_put`, `_include`) and of a Set
(`ink_u32_set_new`, `_index`, `_add`, `_include`) hash and compare the keys by
functions generated for their types (`ink_case_folds_table_key_hash`,
`_equal`, and those of the keys at pointers, `_key_hash` and `_key_equal`).

A Hash is written with `h[k] = v` and read with `h[k] ||= v` (the value of the
key, or else `v`, which is set for it): `h[k]` alone would give `nil` for a
key that it does not have. `||=` tells a value from none, not a false one, so
the values of such a Hash are not `bool`. The C of `h[k] ||= v` is the index
of the key, and the value at it or `v` put for the key:

```c
size_t index = ink_u32_to_u32_array_map_index(map, key);
if (index < map->len) {
  value = map->entries[index].value;
} else {
  ... // value = v
  err = ink_u32_to_u32_array_map_put(compiler, map, key, value);
  ...
}
```

`==` and `!=` of two Arrays compare their elements as the keys
(`ink_u32_array_equal`), and so does `a.uniq` (`ink_u32_array_uniq`, of a
new array and a hash table of its items).

## The C API

The translated methods call the C API as the extension defines it in Ruby:
`Naraku::C.NAME` calls `nk_NAME`, and `Naraku::C::NAME` is the macro or the
enumerator `NK_NAME`; `Naraku::Internal` is the same for `ink_NAME` and
`INK_NAME` (the rule is the comment of `Init_naraku` in `ext/naraku/naraku.c`).
Kikyo reads their declarations from the headers, what
`include/naraku/internal/compiler_runtime.h` includes, with clang
(`Kikyo::Headers`): the functions, the structs, the enums and the typedefs
from the syntax tree that clang dumps (`-Xclang -ast-dump=json`), and the
macros, whose values clang evaluates (as enumerators of their own) for those
that the translated files write. Nothing of the C API is declared again in
Kikyo, and the C of the calls is checked by the compiler of C against the
headers. `CLANG` is the command of clang (`clang` by default).

In a translated file (below `Naraku`), `C` and `Internal` are these
namespaces:

| Ruby | C |
|------|---|
| `C::MAX_FOLD_LEN`, `C::NODE_TYPE_LITERAL`, `C::ERR_INTERNAL_ERROR`, `Internal::NFA_STATE_SIZE` | the macro or the enumerator (`NK_MAX_FOLD_LEN`): an enumerator is of the type of its enum, and a macro of the narrowest integer of its value |
| `C::case_fold_t`, `C::error_t`, `Internal::nfa_op_t` (in a type) | the typedef `nk_case_fold_t`, ... |
| `C::Encoding`, `C::EncodingCache` (in a type) | an object of the C API, a pointer to `nk_encoding_t` (`const nk_encoding_t*` when every parameter of the headers that points to it is `const`), `nk_encoding_cache_t*` |
| `C::range` (in a type) | a range of codes, a Range of Ruby `first..last` read by `first` and `last` (`nk_range_t`, of which `nk_ranges_t` is made) |
| `C.encoding_fold(enc, mode, case_fold, code)` | a call of `nk_encoding_fold` (below) |
| `C.encoding_t(enc)` | the struct that an object points to (`*enc`; `C.encoding_t(enc)[:scheme]` is `enc->scheme`) |

The types of C are those of Kikyo:

- `uint8_t`, ..., `int64_t`, `size_t` and `bool` are `u8`, ..., `i64`,
  `usize` and `bool`, and a typedef of one is it (`C::char_prop_t` is `u32`);
- an enum is an integer of its enumerators (`C::case_fold_kind_t`), from the
  least to the largest, or from 0 to all of them when each is a bit of its
  own (the flags `Internal::prefilter_flag_t`); a `case` on all its
  enumerators has them all (as a `case` on the symbols of an enum);
- a struct is a Hash of all its fields, by value: `h[:kind]` reads a field
  (a fixed array of a field, `uint32_t string[5]`, is a new Array of all its
  elements), `h.merge(kind: k)` is another with the fields given, and a Hash
  literal of all the fields (in any order) is one where a struct goes. A
  field of a type that Kikyo does not translate (a pointer) is not read;
- a pointer to a struct that the headers do not define, or that a function
  takes as not `const`, is an object (`C::EncodingCache`); one that may be
  `NULL` (a returned pointer) is `T?`, `nil` for `NULL`;
- `nk_ranges_t` is `Array[C::range]`, and `nk_strings_t` is
  `Array[Array[u32]]`.

A call gives the arguments in the order of the parameters, without the
outputs (`out_*`):

- a `const T*` without a length (a struct) is a Hash, or the object that
  points to it; a `const uint8_t*` and its length, or two pointers (the bytes
  and their end), and a `const nk_pbuf_t*` are a String: its bytes, or a view
  of them (`(nk_pbuf_t){.type = NK_PBUF_VIEW, ...}`). `s.byteslice(start,
  length)` as such an argument is a view of the bytes from `start`, not a
  copy, and `start` and `length` are asserted to be in the String (as Ruby
  checks them, below). Another `const T*` and its length are an Array;
- a `size_t cap` right after an output is its capacity, an argument.

Its results are the returned value (but `void` and `nk_error_t`) and then
the outputs: a call of one result is a value, and one of more is assigned to
locals, `encoded, bytes = C.scheme_encode(scheme, code, 4)` (`_` for a result
that is not kept), each in C directly. An output is a variable of the call:

- an output of a capacity is an Array (a String, of bytes) of it in the
  arena, which has as many elements as the total, if not more: the returned
  `size_t`, or the `written` of the returned struct (`nk_scheme_encode`);
- the outputs of `nk_encoding_fold` (`out_codes`, at most
  `NK_MAX_FOLD_LEN`) and of `nk_encoding_unfold` and
  `nk_encoding_unfold_exact` (`out_items`, at most `NK_MAX_UNFOLD_ITEMS`)
  have no capacity: they are arrays of C of the most elements, copied into an
  Array of the number that the function returns, which is not a result (the
  table of these functions is in `CApi::Mapping::FIXED_OUTPUTS`);
- a `const T**` and the `size_t*` after it (`out_classes` and `out_len` of
  `nk_encoding_fold_classes_cached`) are one output, an Array of the
  elements of C that they give, read in place: its items are those of C, not
  copied (in Ruby, a frozen Array). A write of it is an error of the
  translation: `<<`, `push`, `pop`, `[]=`, `clear` or `sort_by!` of an object
  of its class (`kikyo/lib/kikyo/views.rb`: a local, an instance variable,
  an element or a field may have it), or a call of a method or a stage that
  may write one of them (by its summary). A copy (`dup`) is an Array of its
  own;
- `nk_ranges_t` (of `nk_encoding_prop_ranges_cached`) is an Array of its
  ranges read in place as well, with the same errors for a write of it;
- `nk_strings_t` is converted into an Array of Arrays; another output is a
  value of C.

A function that returns `nk_error_t` raises `Naraku::C::Error` in Ruby for a
code but `NK_SUCCESS`. Its call may fail, as one that makes an Array: the
function of the method returns its error, before the outputs are read (then
converted, which may fail too):

```c
nk_ranges_t ranges = {0};
err = nk_encoding_prop_ranges_cached(enc, NK_CHARSET_COMPAT, prop, cache, &ranges);
if (err != NK_SUCCESS) {
  return err;
}
err = ink_range_array_view(compiler, arena, ranges.ranges, ranges.len, out_result);
```

A method may end with `rescue C::Error` or `rescue C::Error => e` (written
`C::Error` or `Naraku::C::Error`, as Ruby finds the constant from the
module of the method; one class, without `else` and `ensure`). The rescue
takes the call of the first statement of the body that calls such a function
as `x = C.f(...)`, `a, b = C.f(...)`, `C.f(...)`, or the value of the method.
Any error that the function returns runs the statements of the rescue, which
end the method (a method of `void` returns after them), and `e.code` is the
code (`C::error_t`):

```ruby
def prop(enc, name, offset)
  Internal.lookup_prop_name(enc, C::CHARSET_COMPAT, true, false, name)
rescue C::Error => e
  raise PatternError.new(e.code, offset, name.bytesize)
end
```

```c
err = ink_lookup_prop_name(enc, NK_CHARSET_COMPAT, true, false, &name_buf, out_result);
if (err != NK_SUCCESS) {
  nk_error_t e = err;
  return ink_compiler_error(compiler, e, offset, name->len);
}
return NK_SUCCESS;
```

The error of an allocation of Kikyo around the call (an output converted, the
array of a capacity) is not rescued, and passes up. The other statements
before `rescue` do not raise `Naraku::C::Error` (they call no other such
function, nor a method that calls one without rescuing it or raises it with
`raise C::Error.from_code(code)`), which in C would pass up where Ruby
rescues it.

## Integers

Kikyo knows the range of the values of each integer expression from
the types of its operands, and does not let a value out of its type pass
silently:

- an operation on integers of 32 bits or less whose result may be out of their
  type is computed exactly in `int64_t`: `next_code = last + 1` (`last` a
  `u32`, `next_code` an `i64`) is `next_code = (int64_t)last + 1;`, so that
  `last` of `0xFFFFFFFF` gives `0x100000000`, after the largest code;
- an operation of 64 bits whose result may be out of its type, and a value
  converted to a type that may not have it (at an assignment, an argument, a
  return, a field), are asserted (below); the conversion has a cast in C where
  C needs one (`(uint32_t)next_code`);
- `/` and `%` are of a value that is not negative by one that is positive (C
  and Ruby round other quotients differently): a divisor that may be 0 (an
  unsigned integer) is asserted not to be;
- `*` of a signed type whose result may be out of it is out of the subset;
- the comparisons compare the values: a cast is added where the conversions
  of C would make a signed value unsigned, and a signed value that may be
  negative is not compared with an unsigned one of 64 bits;
- `x += y` is `x += y;` in C when C computes it in the type of `x` (32 bits or
  more), with the assertion that the result is in it.

### Assertions

The values above that Kikyo cannot prove in their types are asserted
in C, on the lines before the statement, without a change to the functions:

```c
INK_ASSERT(next_code >= 0);
INK_ASSERT(next_code <= UINT32_MAX);
err = ink_code_ranges_add(compiler, result, (uint32_t)next_code, ...);
```

The assertion reads the operands again: an operand that calls a method is kept
in a temporary variable first, and an operation that runs only on a condition
(the right of `&&` and of `||`, a branch of `?:`, the condition of a loop) is
asserted in an `if` of its own condition. An overflow is asserted on the
operands (`INK_ASSERT(i <= SIZE_MAX - 1); i += 1;`), before C computes it.

`INK_ASSERT` (`include/naraku/internal/assertions.h`) checks its condition, and
aborts with its line when it is false, only when `NARAKU_ASSERTIONS` is
defined; otherwise it is nothing (its condition is not evaluated). The builds
of the tests define it: the C tests (`TEST_C_FLAGS` of the `Makefile`, also
with ASan), the fuzzers (`verify/fuzz/Makefile`), the extension of the Ruby
tests (`rake build:ext` links the library of the C tests,
`build/test-c/plain/libnaraku.a`), and the Ruby tests under ASan. The library
for Ruby does not, so that a release has no assertion.

`NDEBUG` and `assert` of `assert.h` are not used: Ruby is built without
`NDEBUG` (`RbConfig::CONFIG['CPPFLAGS']` has none), so `assert` would check,
and abort Ruby, in its releases.

### The checks in Ruby

`Kikyo::RubyChecks.with(paths) { ... }` defines the translated methods of
`paths` again, while the block runs, with the checks of what their C asserts
and takes for granted, at the same lines: the values of the operations and the
conversions above are in their types, an index is in its array (Ruby gives
`nil`, or extends the array, where C reads or writes out of it), and an array
of `first` or `last` is not empty, and the bytes of a String given to a
function of the C API (`s.byteslice(start, length)`) are in it. A check that fails raises
`Kikyo::RubyChecks::CheckError`. The tests of the translated methods
(`TranslatedCompilerTest`) run in it, so that the Ruby of the random inputs
and of the patterns of the specification is checked; the other tests run the
compiler without the checks.

## The subset

The translated files define modules and classes under `Naraku::Compiler`
(a class has no superclass, but an exception class), with `module_function`,
`private`, methods (`def name`, `def self.name`), constants, Structs, Data and
`attr_reader`. The parameters of a method are positional and required, and it
takes no block.

### Statements

| Ruby | C |
|------|---|
| `x = v`, `@x = v`, `x = y = v` | `x = v;`, `self->x = v;`, `y = v; x = y;` (a local is declared in the innermost block of its uses) |
| `x += v` (`+ - * / %`), also of `@x`, `a[i]` | `x += v;` or `x = x + v;` by the types |
| `a[i] = v`, `t[0] = v`, `s.name = v` | `a->items[i] = v;`, `t.first = v;`, `s.name = v;` (a tuple or a Struct in an array or an instance variable, not a copy in a local) |
| `a, b = b, a` | a swap through a temporary |
| `x, y = t` (a tuple; `_` for a field that is not read; `x, y, = t` for its first fields), `@x, @y = t` | `ink_T_t t = ...;` (named after the type), then `x = t.first;` (`self->x = t.first;`), ... |
| `if`, `elsif`, `else`, `unless`, the modifiers | `if`, `else if`, `else` |
| `case x when :a then ... else ... end` (an enum, or an integer of literals and constants), `case x when Goto, Split then ...` (a union) | `switch` (on the tag of a union), or `if` and `else if` when an arm has a `break` of a loop |
| `while`, `until`, `loop do ... end` | `while`, `for (;;)` |
| `a.each { \|x\| }`, `a.each { \|first, last\| }` (a tuple), `a.each_with_index { \|x, i\| }`, `n.times { \|i\| }` | `for (size_t i = 0; i < a->len; i++)` with the element in a local |
| `h.each { \|key, value\| }` (a Hash; `_` for one that is not read), `h.each_key { \|key\| }`, `h.each_value { \|value\| }` | `for (size_t i = 0; i < h->len; i++)` with `h->entries[i].key` and `.value` in locals, in the order the entries were added |
| `next`, `break` (in a loop) | `continue;`, `break;` |
| `return v`, the last expression of a method | `return v;` (or `*out_result = v; return NK_SUCCESS;`), and `nil` where an `if` or a `case` without `else` that ends a method of `T?` takes no branch |
| `a << v`, `a.push(v)` | `ink_T_array_push` |
| `a.pop` (its value not used) | `a->len--;` (the array asserted not to be empty) |
| `h[k] = v`, `h[k] \|\|= v` (a Hash) | `ink_K_to_V_map_put`, and its index before (above) |
| `s << v`, `s.add(v)`, `s.merge(a)` (a Set) | `ink_T_set_add`, of each element of `a` for `merge` |
| `a.sort_by! { \|x\| key }`, `a.sort_by!(&:name)` | `ink_T_array_sort` (`ink_compiler_sort`), with the function of the block (below) |
| `a.clear`, `@a.clear` (an Array, a Hash or a Set of a local or an instance variable) | `ink_T_array_clear` (`ink_T_set_clear`, `ink_K_to_V_map_clear`), after those of the objects that its items have (see [Arenas](#arenas)) |
| `raise PatternError.new(code, offset, length)` | `return ink_compiler_error(...)` |
| `raise C::Error.from_code(code)` | `return code;` |
| `a, b = C.f(...)` (the results of a call of the C API; `_` for one that is not kept) | the call, with the locals as its outputs (see [The C API](#the-c-api)) |
| `raise Unsupported`, `raise Unsupported, 'message'` (an exception class) | `return INK_AUTOMATON_UNSUPPORTED;` (see [Exception classes](#exception-classes)) |
| `rescue C::Error => e` at the end of a method | an `if` on the error of the call of the C API of its body (see [The C API](#the-c-api)) |
| `rescue Unsupported` (exception classes) at the end of a method | a function of the statements before `rescue`, and an `if` on its error for each clause |
| a call of a translated method | the call, with its error returned if it may fail (and its value, if it gives one that is not used, in a temporary) |

### Expressions

| Ruby | C |
|------|---|
| an integer literal | the literal, of the type of the place it goes to |
| `true`, `false`, `:symbol` (of the enum of its place), `nil` (of a `T?`) | `true`, `false`, the constant of the enum, `nil` of the type (above) |
| `x.nil?`, `x` as a condition (a `T?`), `x.is_a?(Goto)` (a union) | `x == SIZE_MAX`, `x != SIZE_MAX`, `x.tag == INK_IR_TERM_GOTO`, ... |
| `term.block` (a union narrowed to `Goto`) | `term.as.goto_.block` |
| `CONST`, `Mod::CONST`, `C::NAME` | the macro, `NK_NAME` |
| `+ - * / %`, `< <= > >= == !=`, `&&`, `\|\|`, `!`, `-x` | the same, with the casts of the integers above (`-x` in `int64_t`) |
| `x.between?(a, b)` (`x` a variable) | `a <= x && x <= b` |
| `a \| b`, `a & b`, `a ^ b`, `a >> n` (integers that are not negative) | the same, in a type of both (that of `a` for `>>`; `n` asserted to be below its bits) |
| the operations of a set of bits | see [Sets of bits](#sets-of-bits) |
| `c ? a : b`, `if` and `case` as values | `c ? a : b`, or an `if` or a `switch` that assigns the value |
| `[]`, `[a, b]` (of a type given by its place, also the left of `+`), `Array.new(n, v)`, `a.dup`, `a + b` | `ink_T_array_new` (and `ink_T_array_push` of each element), `ink_T_array_new_filled`, `ink_T_array_dup`, `ink_T_array_concat` |
| `a[start, length]` | `ink_T_array_slice`, a new array (`start` asserted to be at most the size, where Ruby gives `nil`) |
| `Klass.new(a, b)` (a translated class; also the value of a method) | its struct allocated in the arena and zeroed, then its `initialize` (`ink_K_init(self, a, b)`) on it: a pointer, as the instance is shared |
| `{}`, `Set.new` (of a type given by its place) | `ink_K_to_V_map_new`, `ink_T_set_new` |
| `[a, b]` (a tuple), `a..b` (a `C::range`), `Name.new(a, b)` (a Struct or a Data) | `(ink_char_sets_prop_key_t){.prop = a, .mode = b}`, `(nk_range_t){.first = a, .last = b}`, ... |
| `Goto.new(b)` (a class of a union) where a value of the union goes | `(ink_ir_term_t){.tag = INK_IR_TERM_GOTO, .as.goto_.block = b}` (the tag alone for a class without fields) |
| `x.name = v` (an instance, an attribute of `attr_accessor`) | `x->name = v` |
| `t.dup` (a tuple, a Struct) | `t` (a value of C is a copy) |
| `h[k] \|\|= v`, `h.key?(k)`, `s.include?(v)`, `h.size`, `h.empty?` | the value of the key (above), `ink_K_to_V_map_include`, `ink_T_set_include`, `h->len`, ... |
| `a == b`, `a != b` (Arrays; an array literal takes the type of the other) | `ink_T_array_equal(a, b)`, `!ink_T_array_equal(a, b)` |
| `x.freeze` | `x`: C has nothing that `freeze` keeps from a change |
| `C.f(...)`, `C.NAME_t(object)`, `h[:name]`, `h.merge(name: v)`, `{name: v, ...}` (a struct of the C API) | see [The C API](#the-c-api) |
| `[a, b].max`, `[a, b].min` | `ink_max_u32(a, b)` |
| `a.size`, `a.length`, `a.empty?`, `a[i]`, `a.first`, `a.last` | `a->len`, `a->len == 0`, `a->items[i]`, ... |
| `a.pop` | the last item, in a temporary variable before `a->len--;` |
| `(a << v).size` (`a << v` as a value) | `ink_T_array_push`, then `a->len` |
| `a.uniq`, `a.sort` (integers, or Arrays of integers and Strings, in the order of Ruby: by their items in turn, the shorter first where one begins the other), `a.max` (integers), `a.flatten` (tuples of integers of one type) | `ink_T_array_uniq`, `ink_T_array_dup` and `ink_T_array_sort` (with `ink_u8_array_compare` of the items that are arrays), `ink_T_array_max`, `ink_T_array_flatten` |
| `a.include?(v)` (the elements that a Hash may have as its keys: integers, enums, bools, tuples, Structs, Arrays and Strings of them) | `ink_T_array_include`, which compares the elements by their contents (`==`; `ink_T_equal` but for the integers, the enums and the bools, with the functions of the keys) |
| `a.any?`, `a.any? { \|x\| c }`, `a.any? { \|first, last\| c }` (a tuple), `all?`, `none?` | `a->len != 0`, a loop that stops at the first answer |
| `a.pack('C*')` (an `Array[u8]`) | a String of its bytes: `ink_u8_array_dup` (the C type of a String is that of `Array[u8]`) |
| `a.sort_by { \|x\| key }`, `a.sort_by(&:name)` | `ink_T_array_dup`, then `ink_T_array_sort` |
| `a.bsearch_index { \|x\| c } \|\| v` | `ink_T_array_bsearch_index` (`ink_compiler_bsearch_index`), with `v` when it gives `a->len` |
| `t[0]`, `t.first`, `t.last` (a tuple), `s.name` (a Struct) | `t.first`, `t.last`, `s.name` |
| `x.odd?`, `x.even?`, `x.zero?`, `x.positive?`, `x.negative?` | `x % 2 != 0`, ... |
| `x.anybits?(y)`, `x.nobits?(y)` (integers that are not negative) | `(x & y) != 0`, `(x & y) == 0` |
| `x.bit_length` (an integer that is not negative, a difference asserted to be) | `ink_bit_length_u32(x)`, of the type of `x` (`u64` for a difference), a function of the header for each type |
| `''` (where a String goes), `s.bytesize`, `s.empty?`, `s.getbyte(i)`, `s.b` (a String) | `ink_u8_array_new`, `s->len`, `s->len == 0`, `s->items[i]`, `ink_u8_array_dup` |
| `tree.nodes` (an attribute of an instance), `counter.above?(x)` (a method), `first_bytes[i]` (its method `[]`) | `tree->nodes`, `ink_sample_counter_above(counter, x)`, `ink_first_bytes_at(first_bytes, i)` |

### The blocks of the library

The methods of the library that take a block (`sort_by`, `sort_by!`,
`bsearch_index`) call the functions of the runtime, which the C of a block
is given to: the block is a static function before the function of its
method, a comparison (`ink_compiler_compare_t`) of two items by their keys or
a condition (`ink_compiler_predicate_t`) on an item. The Ruby keeps the form
of the library, and the block is in the subset when

- it is a literal block of one expression, or `&:name` (`{ it.name }`);
- its parameters are the element, or the fields of a tuple (`|_, last|`);
- it reads the locals of its method that are assigned before it and `self`
  (the C passes them to the function in a struct, the context), and assigns
  none;
- it cannot fail: it does not make an array, raise, or call a method that may
  fail;
- the key of `sort_by` is an integer, or an array literal of integers that
  are compared in their order (`[-size, k]`);
- `bsearch_index` gives a value besides `nil`: it is
  `a.bsearch_index { ... } || v`. Its block finds the minimum (it is false,
  then true, along the array), as in Ruby.

The sort of the runtime is stable, and `sort_by` of Ruby is not: the Ruby
does not depend on the order of the items of the same key (it adds the index
as the last key, as `[-size, k]`, where the order matters). `sort_by` copies
the array and sorts the copy; `sort_by!` sorts the array, and is a statement.
The sort takes a room as large as the array from the arena of the array,
which it releases after the sort.

### Out of the subset

Anything else is an error at its line, among them: the methods that make a
new array each time they are called with a block (`map`, `select`,
`flat_map`, ...) and the blocks of other calls (write the loop with `each`
and an array of the results), `bsearch_index` without `||`, `h[k]` of a Hash
without `||=`, the loops on a Set, a Hash literal with entries,
the methods of a String but those above, `nil` but that of `T?`, a field of a
union not narrowed to its class, Ranges but `C::range` (`first...last`, an array literal of one, `[first, last]`, and a write of its ends are errors), `rescue`
but those of `Naraku::C::Error` and of the exception classes above, `ensure` (a method restores what it
changed after it calls a method that rescues the exceptions), `&.`, splats,
optional parameters, keywords, `byteslice` but as an argument of the C API, the
numbered parameters (`_1`; `it` is in the subset), `begin ... end while`, and
a recursion.

## Plan

The rest of the compiler, by module: what it uses that the subset does not
have yet, and the modules and the C it depends on. The paths are those in
`lib/naraku/compiler`: the data and the tools that the passes share, the
passes in `pass` (those that read the tree in `pass/tree`, the build of the
IR of the tree, those that read the IR in `pass/ir`, and the lowering of the
IR), and the flow of the compiler that calls them.

| Module (lines) | Out of the subset | Depends on |
|----------------|-------------------|------------|
| `case_folds.rb` | translated | the encoding (the C API) |
| `ir.rb` | translated (but `dump`) | — |
| `tree.rb`, `pass/tree/nullable.rb` | translated (`Tree.of` of the tree of the parser in Ruby, `Naraku::Node`, and of the tree of the parser of C by hand, `ink_tree_of`) | the tree of the parser and the expressions of its classes, flattened |
| `pass/tree/inlined_calls.rb` | translated | the tree |
| `pass/tree/recursion_at_same_position.rb` | translated | Nullable, the tree |
| `names.rb` | translated | the encoding (the C API) |
| `char_sets.rb` | translated | the tree, Names, CaseFolds, CodeRanges, the encoding (`nk_encoding_prop_ranges_cached`) |
| `class_set.rb` | translated | the tree, Names, CharSets, CaseFolds, the encoding (`nk_encoding_string_prop_strings_cached`) |
| `pass/ir/alphabet.rb` | translated (a module, `Alphabet.of`: the class `Alphabet` would be `ink_alphabet_t`, a type of the engine) | IR, the states of the automaton (the operations of the NFA of the engine, `Internal::nfa_op_t`) |
| `pass/ir/first_bytes.rb` | translated | IR, CaseFolds, the encoding (its scheme, and the flags of `nk_scheme_info`) |
| `pass/ir/lengths.rb` | translated | IR, the encoding (`nk_scheme_info`, `nk_encoding_unfold`, `nk_encoding_fold`, `nk_scheme_encode`) |
| `pass/ir/automaton.rb` | translated | IR, Alphabet, the encoding (`nk_scheme_next`, `nk_encoding_fold`, `nk_encoding_unfold`) |
| `pass/ir/prefilter.rb` | translated (a module, `Prefilter.of`: the class `Prefilter` would have the names of the prefilter of the engine, `ink_prefilter_t`) | IR, Lengths, FirstBytes, the program (the constants of its prefilter, `Internal::PREFILTER_HEAD`, ...) |
| `pass/ir/memo_locations.rb` | translated | IR |
| `pass/lower.rb` (Lowering) | translated | the results of MemoLocations, FirstBytes (the passes of the IR that `Pipeline.lower` gives it), IR |
| `pipeline.rb` | translated (the flow from the tree to the program lowered, with the checks of the execution settings, `build` and `lower` each a stage in an arena of its own; the tree is made before it, and the program after it, by `Naraku::Compiler` in Ruby and by `ink_program_of` in C) | the passes, in their order (the passes of the tree, Builder, MemoLocations, FirstBytes, Lowering, Prefilter and Automaton), Names, CaseFolds, CharSets, the program (the size of a state of its NFA, `Internal::NFA_STATE_SIZE`), the error codes of the execution settings |
| `pass/tree/tree_rewrites.rb` | translated | the tree, Nullable, CharSets, the encoding (the flags of `nk_scheme_info`, `nk_scheme_next`) |
| `pass/build.rb` (Builder) | translated (a stack of tasks in place of the recursion and of the lambdas) | the tree, Nullable, TreeRewrites, the results of InlinedCalls and RecursionAtSamePosition (the passes of the tree that `Pipeline.build` gives it), Names, CharSets, ClassSet, CaseFolds, IR, the encoding (the flags of `nk_scheme_info`, `nk_scheme_encode`, `nk_scheme_next`) |

The order, from the leaves, with what Kikyo needs for each batch:

1. CaseFolds (done): the encoding, its case folding and its charset (the C
   API),
   Hashes and Sets of keys by contents, `h[k] ||= v`, array literals, `==` of
   Arrays, `merge` of a struct, `freeze`.
2. The IR and Alphabet (done): `Data.define`, read as a Struct (`kind` and
   `dump` stay in Ruby); the unions of the classes of Data (the operations,
   the terminators, and the kinds of the regions, each a Data with its
   data), and their narrowing; `T?` (the terminator of a block, `nil`
   until it is set); Hashes of Strings; and the operations of the NFA as
   an enum of the engine.
3. Names (done): Strings as bytes (`String`, `bytesize`), tuples assigned to
   locals (`x, y = t`), and the lookups of the names of the properties and of
   the characters (`ink_lookup_prop_name`, `ink_lookup_char_name`), whose
   error codes are those of the pattern. The other functions of the encoding
   that the rest calls (`nk_scheme_info`, `nk_scheme_encode`,
   `nk_encoding_prop_ranges_cached`) come with the modules that call them.
4. The modules of the tree, walked as a flattened array (below): `Tree`
   and Nullable (done: the types of the nodes of the parser of the C API,
   and the instances of the translated classes), InlinedCalls (done: the
   calls that recurse found by a search from each group that a call calls,
   on the nodes, and `pop`), RecursionAtSamePosition (done: the groups and
   the directions by integer keys, the ways back by the strongly connected
   components of their calls, and the readings as Data), CharSets (done: the
   expressions of the classes flattened in pre-order into `Tree#exprs`, a
   range with its two ends as its children and a string with its
   characters; the recursions made two passes, the items read in their
   order and then the operations from the last; the properties of the
   character types and of the POSIX brackets as constants of the C API,
   and the ranges of the properties as code ranges; the names and the ranges of a class
   checked by CharSets, in place of the builder; the loops on a Hash; and
   `include?` of the arrays of arrays), `ClassSet::Reader` (done: the
   operations open on a stack of tuples, closed at the ends of their
   expressions, and the strings of the properties of the encoding), and TreeRewrites
   (done: the nodes read by their indices, with the bytes of a literal, `m`
   of `.`, `(*class_sets)` and the kind of a quantifier in the nodes of the
   tree, and whether a node may set a group or reach `\K` as methods of
   `Tree`; the repetition built for a repetition as its index and its lower
   bound, of which the builder makes the node; `T?` of an Array and of a
   String, `NULL` for `nil`; `any?` of the fields of a tuple; and
   `pack('C*')`). `Tree.of` flattens the tree of the parser in Ruby, and
   `ink_tree_of` (by hand) the tree of the parser of C with a stack, into
   the same nodes (done: with the spans of the nodes, the levels of the
   references, `is_ascii_only` of `\b`, the groups of a condition, and the
   item of a name of a character out of a class, which the builder reads;
   and `ClassSet.of_node`, whose errors are those of the pattern).
5. FirstBytes (done: the sets of bits of a fixed width, with the constants
   of them computed by Kikyo; `| & ^ >>` of integers; `a[start, length]`;
   `Klass.new` of a translated class; the case folding of the IR read as the
   charset and the case folding of the C API
   (`IR#case_fold_of`)), Lengths (done: the integers that may be `nil` in
   arrays, `Array[usize?]`; the queues as arrays read by an index, and the
   heap of tuples compared by their fields; the loops in place of the
   methods with blocks; the fields of a tuple assigned to instance variables;
   `''` and `empty?` of a String; and the bytes of a code, `nk_scheme_encode`)
   and Automaton (done: the exception classes, raised and rescued as error
   codes of the compiler; `ensure` written as the state restored after a
   method that rescues; the lambdas made methods; the kinds of the states an
   enum of their own, made the operations of the NFA of the engine at the
   end; the Hashes of tuples of arrays, and the loops in place of `count`,
   `flat_map` and `map`; the characters of `nk_scheme_next`, at an offset; and the
   chains of `&&` and `||` broken over lines, as clang-format breaks them).
6. Prefilter (done: the values of the needles in integers, as numbers of a
   fixed point of 30 bits of fraction, whose logarithms are truncated, and
   their ratios compared exactly, in place of the floats, so that the Ruby
   and the C choose the same prefilter on every platform; the lookaheads
   read on a stack in place of the recursion; the number and the bit length
   of the bits of a set; the bytes of a set packed bit by bit; the literals
   as `Array[u8]`, with `sort` of the arrays of arrays; a constant String,
   the constants of integers computed by Kikyo, a divisor asserted not to
   be 0, `between?`; the constants of the prefilter of the engine; and the reader split into classes of the sets of the
   bytes that the operations read, of the rows of them, and of the literals
   at the beginning, with the functions that they share in the module).
7. MemoLocations (done: the sets of the groups as arrays of words of 64
   bits, a set of bits of a fixed width, of as many words as the largest
   group in them needs, as the Integers of Ruby were; the blocks that each
   block goes to computed once; whether a group was entered at a location
   read for each group whose value its keys depend on, not as a set of all
   the groups; `bit_length` of an integer, `each_key` of a Hash, and the
   constants of the integers as the values of a `case`; and the bound of
   `MemoLocations.keys` below).
8. Builder (done: built from the flattened tree, `Tree`, by a stack of
   tasks, each a Data of a union, in place of the recursion on the nodes and
   of the lambdas of the branches, in the order of the recursion, so that
   the IR is the same; the checks of the names and of `\K` and the sets
   under `(*class_sets)` over the nodes in pre-order; the tries of the
   sequences of a set as arrays of their nodes; a value of a class of a
   union where one of the union goes; the writers of the attributes of an
   instance; `negative?`) and Lowering (done: with its memo; the instructions as
   tuples of an opcode, an enum in the order of the instructions of the
   engine, which the C of the program checks, and three operands; the labels
   as tuples of the block or the stub and its index, and the operands that
   are labels fixed by their indices; the choices of more than two branches
   as stubs of the branches from an index, in place of the arrays of the
   rest; the arrays by the blocks in place of the Hashes; the operations
   emitted by a `case` on their classes, with their fields; `T?` of an
   instance, `NULL` for `nil`; the size of a state of the NFA of the
   program; and the arguments of `Naraku::Program.new` made in Ruby
   only (by `Naraku::Compiler`), of the parts that the C makes the
   description of a program of, `ink_lower`).
9. The flow of the compiler, `Pipeline` (done: a stage after another, each a
   method, from the tree to the program lowered, and the checks of the
   execution settings written at the head of the pattern, which were written
   twice, in Ruby and in the C of the program; each stage calls its passes in
   their order, and gives their results to the passes after them; the
   settings of a compilation as a Struct; the types that have an instance in
   them after the structs of the classes in the header; and `build` and
   `lower` as stages, each in an arena of its own, whose results are copied
   out of it, `Pipeline::Lowered` the parts of which the program is made).

`MemoLocations.keys` multiplies the numbers of the iterations of the counted
repetitions, which Ruby computed as bignums and C would overflow in 64 bits
(an assertion is not enough: a pattern reaches it). It stops multiplying once
the product passes `MAX_KEYS_OF_LOCATION` (it returns a number above it), as
a location with more keys is not memoized: `pass/ir/memo_locations.rb`
compares it with that limit, and `pass/lower.rb` sees only the locations
within it.

The decisions for the next batches:

- The operations and the terminators of the IR are a Data (a Struct) of each
  kind, with named fields, clearer in Ruby and in C than the Arrays of a
  Symbol and its operands (done: `IR::Str`, `IR::StrFoldBack`, `IR::Repeat`,
  ..., the types of their fields annotated as those of the members of a
  Struct). The modules read them by their classes (`case op when IR::Str`)
  and their fields (`op.str`).
- The tree of the parser is flattened into an array in pre-order, as
  `ClassSet::Node` is, and walked by indices: no recursion in C, and the Ruby
  stays iterative.
- The exception `Unsupported` of the automaton stays `raise` and `rescue` in
  Ruby (done: see [Exception classes](#exception-classes)). `raise
  Unsupported` returns an error code of the compiler, which the methods that
  may fail pass up, and `rescue Unsupported` (also of its subclass
  `TooLarge`) catches only that code, passing the other errors (of the arena)
  up.
