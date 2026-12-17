# Calling C from translated Ruby

## Importing a header

To call functions declared in an existing header, give Kikyo the include
directory via `Kikyo::Project.new(prefix: 'demo', include_dirs: ['include'])`.
Set `CLANG` to select the Clang executable. Declare the module in an
[external signature](project.md#external-signatures).

```rbs
%a{kikyo:extern}
%a{kikyo:c_header display.h}
%a{kikyo:c_prefix display}
module Display
end
```

Kikyo reads the declarations and their documentation comments with Clang.
The prefix maps `Display.tick` to `display_tick`. See [C header directives](annotations.md#c-headers)
for conversion rules and [C extensions](cext.md) for exposing functions to Ruby.

## External implementations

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

## External constants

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
selected with `skip_undeclared`.

## Borrowed arrays

A set of bits given to an array of `uint64_t` of the C API is passed as its words.

A pointer field such as `const T* f` followed by `size_t f_len` supplies
an array view. Byte spans can supply strings. The view shares the original
storage. If the view escapes, Kikyo keeps the base object alive with it.
