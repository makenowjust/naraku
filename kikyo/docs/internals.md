# Developing Kikyo

The [project](project.md) supplies sources and configuration. `Program`
resolves declarations, then `Checker` turns method bodies into typed IR.
Escape analysis determines storage lifetimes. The header writer collects
the helpers needed across all files, and the emitter generates each C body.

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
| `checks.rb` | Describe the preconditions of typed operations shared by C generation and Ruby tests. |
| `ruby_checks.rb` | Instrument the Ruby methods with runtime checks for tests. |

`types.rb` and `ir.rb` define the shared types and nodes. The C writers share naming rules in
`names.rb` and formatting in `c_code.rb`. The generator in `rakelib/generators/compiler_c.rb`
reuses the escape analysis across the header and all source files of a translation.

## Storage decisions

Kikyo can embed an Array, String, Hash or Set directly in an instance struct.
This requires a single assignment of a fresh collection in `initialize`,
outside any loop. The collection must have a single owner and stay within
its arena boundary. Reading the field returns its address.

A method takes a Struct or a Data that it does not assign as a `const` pointer.
A push of a Struct or a Data made of reads and arithmetic makes room in the array first and writes the item in its slot.
`map`, `Array.new(n) { ... }` and `flatten` allocate the items of their arrays at once, and a frozen array has its items in the same object as its struct.

## Built-in methods

The [RBS files](../runtime_sig/) describe ordinary calls on Array, Hash, Set, String and Integer.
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

* [Checker::BuiltinCalls](../lib/kikyo/checker/builtin_calls.rb) resolves the signature
  with the program's type resolver, checks constraints such as mutability and
  element comparability, and constructs IR. For example, `contains` uses `IR::Contains`.
* [CEmitter::BuiltinCalls](../lib/kikyo/c_emitter/builtin_calls.rb) emits expressions
  for `IR::Builtin` nodes. Operations that allocate, such as `dup`, reuse the
  existing allocation and arena handling in [CEmitter::Calls](../lib/kikyo/c_emitter/calls.rb).
* [BuiltinsTest](../test/builtins_test.rb) compiles a sample call for every signature
  and checks the generated C with Clang.

For a method with multiple arities, put the lowering on each overload.
For example, [Array#[]](../runtime_sig/array.rbs) selects an element or a slice.

```rbs
def []: %a{lower element} %a{lower indexed lookup} (usize) -> Elem
      | %a{lower slice} (usize, usize) -> Array[Elem]
```

Kikyo chooses a signature by Ruby class, method name, storage layout and
argument count. An indexed array supports only the first overload. A second
signature with the same four keys is an error. The argument types check the
selected call and do not participate in overload selection.

For an ordinary array, `items[start, count]` passes through four steps.

1. [Checker::Calls](../lib/kikyo/checker/calls.rb) resolves the receiver and asks
   [Builtins](../lib/kikyo/builtins.rb) for the two-argument overload.
   [Checker::CallPatterns](../lib/kikyo/checker/call_patterns.rb) handles syntax
   that needs the original AST, such as a chain of calls on `flatten`.
2. [Checker::BuiltinCalls](../lib/kikyo/checker/builtin_calls.rb) checks the two
   arguments against `usize` and builds `IR::Slice` with operation `slice`.
   When adding an operation that creates an array, check the allocation list
   in [IR](../lib/kikyo/ir.rb). Arena and ownership checks share this list.
3. [CHeader::Requirements](../lib/kikyo/c_header/requirements.rb) records the
   operation for the array's storage type during IR traversal.
   [CHeader::Arrays](../lib/kikyo/c_header/arrays.rb) writes the requested helper.
4. [CEmitter::Calls](../lib/kikyo/c_emitter/calls.rb) emits the call with its
   destination arena. The same IR node carries `remove_slice` for `slice!`,
   which also requires a mutable receiver.

From the repository root, run `bundle exec ruby kikyo/test/builtins_test.rb`
for signature coverage and `bundle exec rake test:kikyo` for the full suite.
Add a behavior test for a new operation and a rejection test for unsupported
arguments or layouts.

These signatures describe the Kikyo subset. Block forms, statement-only
operations and results that depend on integer ranges still have dedicated checks
in [checker/](../lib/kikyo/checker/). The `%a{lower ...}` annotation belongs in the
built-in RBS files. See [translation directives](annotations.md#translation-directives) for application code.

## Checking runtime assumptions

Load the original Ruby classes before installing checks. Pass the same
translation that generated the C files, including any external signatures,
generated methods and project-specific changes to method resolution.

```ruby
require 'kikyo/ruby_checks'

Kikyo::RubyChecks.with(translation) do
  # Exercise the Ruby implementation here.
end
```

The block temporarily redefines methods on their original owners. It
restores the definitions and removes added methods on exit, even if a check
raises `Kikyo::RubyChecks::CheckError`. Run these tests in isolation from
other threads using the same classes. The path-based form
`Kikyo::RubyChecks.with(paths, project: project)` translates the files again.

[Checks.for](../lib/kikyo/checks.rb) identifies the precondition and its
operands. For example, a slice read allows a short result. A slice write
requires room for the entire slice and an array source of matching length.
[CEmitter](../lib/kikyo/c_emitter/checks.rb) tests the start before
subtracting it from the unsigned size. The [Ruby rewriter](../lib/kikyo/ruby_checks/rewriter.rb)
wraps the receiver to check the arguments before the write, evaluating each
expression once. C can assume bounds for ordinary array reads while the
Ruby tests check them. Ruby instrumentation does not check C-only properties
such as the capacity of a host-supplied buffer.

When adding a precondition, include a call that exercises it in
[ruby_checks_test.rb](../test/ruby_checks_test.rb). Test the boundary and
an invalid input in both backends where the generated C rejects the input.
