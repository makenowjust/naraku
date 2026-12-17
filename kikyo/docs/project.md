# Configuring a translation

Start with the [quick start](../README.md#quick-start). A project groups the
source selection, naming rules and runtime shared by a set of Ruby files.

## Compiling files

```ruby
require 'kikyo'

project = Kikyo::Project.new(root: 'Demo', prefix: 'demo')
files = Dir['lib/demo/**/*.rb']
translation = project.compile(files)
translation.verify!
File.write('demo.h', translation.header('demo.h'))
files.each do |path|
  File.write(path.delete_suffix('.rb') + '.c', translation.source(path, header: 'demo.h'))
end
translation.report($stdout)
```

Each source file includes the shared header. Add its directory to the C
compiler's include path. Pass `sources:` to supply Ruby text keyed by file
path. The root namespace is omitted from C names.

Use `project.translate(files)` to inspect the program and typed functions
directly. `Kikyo.translate(files)` uses the same interface with a default
prefix of `kikyo`.

For C dependencies, configure [header imports](c-api.md). For allocation
and error handling, see [runtime configuration](runtime.md).

## External signatures

Use a separate RBS file to compile Ruby files without editing them.

```ruby
project = Kikyo::Project.new(prefix: 'demo', signatures: Dir['sig/**/*.rbs'],
                             overlays: Dir['lib/overlay/**/*.rb'], skip_undeclared: true)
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

## Selecting declarations

With `skip_undeclared: true`, Kikyo translates only methods and constants
declared in the external RBS files listed in `signatures:`. Unlisted
Ruby code stays on the host. A call from translated code still needs a typed
implementation or binding.

If a base class omits a method signature, a subclass can declare the
inherited method in its own RBS. Kikyo checks the original body against
that receiver's fields and local types. Constants and `super` still use
the class that defines the Ruby method. Include both classes in the RBS.

To apply this selection only to upstream files, pass their paths as
`skip_undeclared: upstream_paths` and compile `upstream_paths + helper_paths`.
Use the same paths as in the argument to `compile`. Helper files follow the
default rules, so an untyped helper method raises an error.

## Recursion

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

## Adding generated instance methods

Use `Project#add_instance_methods` when a build-time generator produces
Ruby method definitions for an existing class.

```ruby
project.add_instance_methods('Machine') do
  Machine::Builder.new(0).build
end
```

The block runs once when registered, with the permissions of the build
process. Use a trusted generator. Return a string containing one or more
method definitions. Kikyo parses the string with Prism and never evaluates
it as Ruby. Both `def run` and `def self.run` define an instance method here.
The second form supports generators that normally install a singleton
method on each instance.

Generated methods can add new names or replace same-named instance methods
in the input files. Provide their types in external RBS or inline on the
generated definitions. Kikyo type-checks the bodies and emits them with
the class's first source file. A missing class or duplicate generated
definition is an error. No initializer or call to `eval` is required.

## Evaluating initialization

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
