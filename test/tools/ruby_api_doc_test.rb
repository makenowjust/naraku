# frozen_string_literal: true

require 'minitest/autorun'
require 'stringio'

require_relative '../../rakelib/generators/ruby_api_doc'

class RubyApiDocTest < Minitest::Test
  Doc = Generators::RubyApiDoc

  C_SOURCES = {
    'ext/low.c' => <<~C,
      #include <ruby.h>

      static VALUE cPoint;

      #define DEFINE_CONSTANT(name) rb_define_const(low, &(#name)[sizeof("NK_") - 1], INT2FIX(name))
      #define DEFINE_SCALE(code, scale) rb_define_const(low, &(#code)[sizeof("NK_UNIT_") - 1], INT2FIX(scale));

      static VALUE low_point_x(VALUE self, VALUE point) {
        return nk_point_x(get(point));
      }

      static VALUE
      low_point_raw(VALUE self, VALUE point, VALUE index) {
        return nk_point_raw(get(point), index);
      }

      static VALUE hidden_run(VALUE self) {
        return self;
      }

      static void define_point(const char* name, int x, int y) {
        rb_define_const(cPoint, name, make(x, y));
      }

      void Init_low(void) {
        VALUE geometry = rb_define_module("Geometry");
        VALUE low = rb_define_module_under(geometry, "Low");
        cPoint = rb_define_class_under(low, "Point", rb_cObject);
        rb_define_alloc_func(cPoint, point_alloc);
        rb_define_module_function(low, "point_x", low_point_x, 1);
        rb_define_module_function(low, "point_raw", low_point_raw, 2);

        rb_define_const(low, "AXES", INT2FIX(NK_AXES));
        DEFINE_CONSTANT(NK_ZERO);
        DEFINE_CONSTANT(NK_UNIT_METER);
        DEFINE_CONSTANT(NK_UNIT_KILOMETER);
        NK_UNITS(DEFINE_SCALE)
        NK_MORE_UNITS(DEFINE_SCALE)
        define_point("NORTH_EAST", 1, 1);
        define_point("SOUTH_WEST", -1, -1);

        /* @nodoc */
        VALUE hidden = rb_define_class_under(geometry, "Hidden", rb_eStandardError);
        rb_define_method(hidden, "run", hidden_run, 0);
        rb_define_const(hidden, "LIMIT", INT2FIX(0));
      }
    C
    'ext/other.c' => <<~C,
      #define DEFINE_CONSTANT(name) rb_define_const(other, #name, INT2FIX(name))

      void Init_other(void) {
        VALUE geometry = rb_define_module("Geometry");
        VALUE low = rb_define_module_under(geometry, "Low");
        VALUE other = rb_define_module_under(low, "Other");
        DEFINE_CONSTANT(NK_AXES);
      }
    C
  }.freeze

  HEADER = <<~C
    #define NK_UNITS(X)             \\
      /* Lengths: */                \\
      X(NK_UNIT_METER, 1)           \\
      X(NK_UNIT_KILOMETER, 1000)
    #define NK_MORE_UNITS(X) X(NK_UNIT_MILE, 1609)
  C

  RUBY_SOURCE = <<~RUBY
    # frozen_string_literal: true

    # @defgroup errors Errors
    # @group errors
    module Geometry
      class Error < StandardError
      end

      # A pair of points.
      # @defgroup members Members
      # @group members
      Segment = Data.define(
        :from, #: Point
        :to #: Point
      )

      class Segment
        #: (from: Point, ?to: Point) -> void
        def initialize(from:, # rubocop:disable Style/Example
                       to: from)
          super
        end

        #: () -> Integer
        def length = from.distance(to)
      end

      # A point of the plane.
      # @defgroup coordinates Coordinates
      # The coordinates of the point.
      # @defgroup moves Moves
      # @group coordinates
      class Point
        # @group errors
        class Missing < Error
        end

        # rubocop:disable Style/MutableConstant
        NAMES = %w[x y]
        # rubocop:enable Style/MutableConstant

        # The names of the hidden things.
        HIDDEN = %w[z].freeze
        private_constant :HIDDEN

        # The coordinates, as `[x, y]`.
        attr_reader :coordinates, :tag #: Array[Integer]

        attr_writer :tag #: Array[Integer]

        # The value at an index (`nk_point_raw`).
        #
        # Raises `Geometry::Point::Missing` without one.
        # @rbs (Integer index, ?Integer? default, *Integer rest, key: Symbol, ?other: Integer, **untyped options) { () -> void } -> Integer
        def raw(index, default = nil, *rest, key:, other: 1, **options, &block)
          Low.point_raw(self, index)
        end

        # A point `factor` times as far.
        # In `NK_UNIT`.
        # @group moves
        #: (Integer) -> Point
        #: (Integer, origin: Point?) -> Point
        def scale(*args) = self

        #: () -> Integer
        def size = [NAMES.size, Geometry::Low.point_x(self), Unknown.point_x(self)].max

        def _helper = 1

        # @nodoc
        def internal = 1

        def trailing = 1 # @nodoc

        def old = 1
        private :old

        private def helper = 1

        #: (String text) -> Point
        def self.parse(text) = new

        def self.cache = @cache
        private_class_method :cache

        class << self
          #: () -> Point
          def zero = parse('0')

          private

          def build = new
        end

        private

        def later = 1

        public

        #: () -> Integer
        def last = 1
      end

      # The units by their names.
      # @defgroup units Units
      module Unit
        # The units of `Geometry::Low`, by their names without `UNIT_`.
        # @group units
        Low.constants.grep(/\\AUNIT_/).each { const_set(it.to_s.delete_prefix('UNIT_'), Low.const_get(it)) }

        Low.constants.each { freeze }
      end

      # All that is low.
      # @defgroup all All
      # @group all
      module All
        # The constants of `Geometry::Low`, by their names.
        Low.constants.each { const_set(it, Low.const_get(it)) }
      end

      # @nodoc
      class Internal
        def run = 1

        class Inner
        end
      end
    end
  RUBY

  def model
    @model ||= Doc.read(c_sources: C_SOURCES, ruby_sources: { 'lib/geometry.rb' => RUBY_SOURCE }, headers: { 'include/units.h' => HEADER },
                        c_api: 'Geometry::Low')
  end

  def namespace(path) = model.namespaces.fetch(path)

  def entry(path, kind, name) = namespace(path).definitions.fetch([kind, name])

  def test_modules_and_classes_of_both_sides
    assert_equal %w[Geometry Geometry::All Geometry::Error Geometry::Low Geometry::Low::Other Geometry::Low::Point Geometry::Point
                    Geometry::Point::Missing Geometry::Segment Geometry::Unit], model.public_namespaces.map(&:path)
    assert_equal :module, namespace('Geometry').kind
    assert_equal :class, namespace('Geometry::Point').kind
    assert_equal :class, namespace('Geometry::Low::Point').kind
    assert_nil namespace('Geometry::Point').superclass
    assert_equal 'StandardError', namespace('Geometry::Error').superclass
    assert_equal 'Geometry::Error', namespace('Geometry::Point::Missing').superclass
    assert_equal 'Data', namespace('Geometry::Segment').superclass
    assert_equal 'StandardError', namespace('Geometry::Hidden').superclass
    assert_equal %w[ext/low.c], namespace('Geometry').files
    assert_equal %w[ext/other.c], namespace('Geometry::Low::Other').files
  end

  def test_public_methods_only
    point = namespace('Geometry::Point')
    assert_equal %w[coordinates last raw scale size tag tag=], point.instance_methods.map(&:name)
    assert_equal %w[parse zero], point.class_methods.map(&:name)
    assert_equal %w[NAMES], point.constants.map(&:name)
  end

  def test_hidden_entries_are_read
    assert_equal :private, entry('Geometry::Point', :instance_method, 'old').visibility
    assert_equal :private, entry('Geometry::Point', :instance_method, 'helper').visibility
    assert_equal :private, entry('Geometry::Point', :instance_method, 'later').visibility
    assert_equal :private, entry('Geometry::Point', :class_method, 'build').visibility
    assert_equal :private, entry('Geometry::Point', :class_method, 'cache').visibility
    assert entry('Geometry::Point', :instance_method, 'internal').nodoc
    assert entry('Geometry::Point', :instance_method, 'trailing').nodoc
    assert namespace('Geometry::Internal').hidden
    assert namespace('Geometry::Internal::Inner').hidden
  end

  def test_descriptions_of_ruby
    assert_equal 'A pair of points.', namespace('Geometry::Segment').doc
    assert_equal 'A point of the plane.', namespace('Geometry::Point').doc
    assert_nil namespace('Geometry').doc
    assert_nil entry('Geometry::Point', :constant, 'NAMES').doc
    assert_equal 'The coordinates, as `[x, y]`.', entry('Geometry::Point', :instance_method, 'coordinates').doc
    assert_equal 'The coordinates, as `[x, y]`.', entry('Geometry::Point', :instance_method, 'tag').doc
    assert_nil entry('Geometry::Point', :instance_method, 'tag=').doc
    assert_equal "The value at an index (`nk_point_raw`).\n\nRaises `Geometry::Point::Missing` without one.",
                 entry('Geometry::Point', :instance_method, 'raw').doc
    assert_equal "A point `factor` times as far.\nIn `NK_UNIT`.", entry('Geometry::Point', :instance_method, 'scale').doc
  end

  def test_groups
    point = namespace('Geometry::Point')
    assert_equal([%w[coordinates Coordinates], %w[moves Moves]], point.groups.map { [it.id, it.title] })
    assert_equal 'The coordinates of the point.', point.groups.first.intro
    assert_nil point.groups.last.intro
    assert_equal 'coordinates', point.group
    assert_equal 'moves', entry('Geometry::Point', :instance_method, 'scale').group
    assert_nil entry('Geometry::Point', :instance_method, 'size').group
    assert_equal 'errors', namespace('Geometry::Point::Missing').group
    assert_equal 'members', namespace('Geometry::Segment').group
    assert_equal 'units', namespace('Geometry::Unit').constants.first.family.group
  end

  def test_types
    types = ->(kind, name) { entry('Geometry::Point', kind, name).types }
    assert_equal ['(Integer index, ?Integer? default, *Integer rest, key: Symbol, ?other: Integer, **untyped options) { () -> void } -> Integer'],
                 types.call(:instance_method, 'raw')
    assert_equal ['(Integer) -> Point', '(Integer, origin: Point?) -> Point'], types.call(:instance_method, 'scale')
    assert_equal ['() -> Integer'], types.call(:instance_method, 'last')
    assert_equal 'Array[Integer]', types.call(:instance_method, 'tag')
    assert_equal 'Array[Integer]', types.call(:instance_method, 'tag=')
    assert_equal ['(String text) -> Point'], types.call(:class_method, 'parse')
    assert_equal 'Point', entry('Geometry::Segment', :instance_method, 'from').types
    assert_nil entry('Geometry::Low', :class_method, 'point_x').types
  end

  def test_names_of_the_parameters_in_the_types
    source = "module M\n  # @group g\n  # @defgroup g G\n  class C\n    #: (Integer, ?String) -> void\n    def run(a, b = nil) = nil\n  end\nend\n"
    model = Doc.read(c_sources: {}, ruby_sources: { 'lib/m.rb' => source }, headers: {})
    assert_equal ['(Integer a, ?String b) -> void'], model.namespaces.fetch('M::C').definitions.fetch([:instance_method, 'run']).types
  end

  def test_parameters
    expected = [%i[req index], %i[opt default], %i[rest rest], %i[keyreq key], %i[key other], %i[keyrest options], %i[block block]]
    assert_equal expected, entry('Geometry::Point', :instance_method, 'raw').parameters
    assert_equal [%i[rest args]], entry('Geometry::Point', :instance_method, 'scale').parameters
    assert_equal 2, entry('Geometry::Low', :class_method, 'point_raw').arity
    assert_equal [%i[req point], %i[req index]], entry('Geometry::Low', :class_method, 'point_raw').parameters
  end

  def test_initialize_is_new
    constructor = entry('Geometry::Segment', :class_method, 'new')
    assert_equal ['(from: Point, ?to: Point) -> void'], constructor.types
    assert_equal :initialize, constructor.origin
    assert_equal %w[new], namespace('Geometry::Segment').class_methods.map(&:name)
    assert_equal %w[from length to], namespace('Geometry::Segment').instance_methods.map(&:name)
    assert_equal :member, entry('Geometry::Segment', :instance_method, 'from').origin
  end

  def test_functions_of_a_module
    low = namespace('Geometry::Low')
    assert_equal %w[point_raw point_x], low.class_methods.map(&:name)
    assert_empty low.instance_methods
    assert_equal [:c], low.class_methods.map(&:origin).uniq
  end

  def test_constants_of_definers
    low = namespace('Geometry::Low')
    assert_equal %w[AXES KILOMETER METER MILE UNIT_KILOMETER UNIT_METER ZERO], low.constants.map(&:name)
    families = low.constants.group_by { it.family&.definer }.transform_values { it.map(&:name) }
    assert_equal({ nil => %w[AXES], 'DEFINE_SCALE' => %w[KILOMETER METER MILE], 'DEFINE_CONSTANT' => %w[UNIT_KILOMETER UNIT_METER ZERO] },
                 families)
    corners = namespace('Geometry::Low::Point').constants
    assert_equal %w[NORTH_EAST SOUTH_WEST], corners.map(&:name)
    assert_equal %w[define_point], corners.map { it.family.definer }.uniq
    assert_equal %w[NK_AXES], namespace('Geometry::Low::Other').constants.map(&:name)
  end

  def test_variables_of_functions
    source = <<~C
      VALUE mTop;
      #define DEFINE_A(code) rb_define_const(module, #code, INT2FIX(code));
      static void define_a(void) {
        VALUE module = rb_define_module_under(mTop, "A");
        DEFINE_A(ONE)
      }
      #define DEFINE_B(code) rb_define_const(module, #code, INT2FIX(code));
      static void define_b(void) {
        VALUE module = rb_define_module_under(mTop, "B");
        rb_define_const(module, "ZERO", INT2FIX(0));
        DEFINE_B(TWO)
      }
      void Init_top(void) {
        mTop = rb_define_module("Top");
        define_a();
        define_b();
      }
    C
    model = Doc.read(c_sources: { 'ext/top.c' => source }, ruby_sources: {}, headers: {}, c_api: 'Top')
    assert_equal %w[ONE], model.namespaces.fetch('Top::A').constants.map(&:name)
    assert_equal %w[TWO ZERO], model.namespaces.fetch('Top::B').constants.map(&:name)
  end

  def test_c_names_and_calls
    assert_includes entry('Geometry::Low', :class_method, 'point_x').c_names, 'nk_point_x'
    assert_equal %w[Low.point_raw], entry('Geometry::Point', :instance_method, 'raw').calls
    assert_equal %w[NAMES.size Geometry::Low.point_x Unknown.point_x], entry('Geometry::Point', :instance_method, 'size').calls
  end

  def test_constants_taken_from_a_module
    unit = namespace('Geometry::Unit')
    assert_equal %w[KILOMETER METER], unit.constants.map(&:name)
    family = unit.constants.first.family
    assert_equal 'Geometry::Low', family.source
    assert_equal 'UNIT_', family.prefix
    assert_equal 'The units of `Geometry::Low`, by their names without `UNIT_`.', family.doc
    text = page('Geometry::Unit')
    assert_includes text, "## Units\n\n### The constants `UNIT_*` of `Geometry::Low` (2 constants)\n\n```ruby\n" \
                          "Low.constants.grep(/\\AUNIT_/).each { const_set(it.to_s.delete_prefix('UNIT_'), Low.const_get(it)) }\n```\n\n" \
                          "The units of [`Geometry::Low`](Low.md), by their names without `UNIT_`.\n\n`KILOMETER`,\n`METER`\n\n" \
                          'Defined in `lib/geometry.rb`, from the constants `UNIT_*` of [`Geometry::Low`](Low.md).'
  end

  def test_all_constants_taken_from_a_module
    all = namespace('Geometry::All')
    assert_equal namespace('Geometry::Low').constants.map(&:name), all.constants.map(&:name)
    assert_includes all.constants.map(&:name), 'UNIT_METER'
    family = all.constants.first.family
    assert_equal 'Geometry::Low', family.source
    assert_equal '', family.prefix
    text = page('Geometry::All')
    assert_includes text, "### The constants of `Geometry::Low` (#{all.constants.size} constants)\n\n```ruby\n" \
                          "Low.constants.each { const_set(it, Low.const_get(it)) }\n```\n\n" \
                          "The constants of [`Geometry::Low`](Low.md), by their names.\n\n"
    assert_includes text, 'Defined in `lib/geometry.rb`, from the constants of [`Geometry::Low`](Low.md).'
  end

  def test_members
    source = <<~RUBY
      module Geometry
        # A pair of points.
        # @defgroup members Members
        # @defgroup size Size
        # @group members
        Segment = Data.define(
          # The point that it begins at,
          # a `Geometry::Point`.
          :from, #: Point
          # The point that it ends at.
          # @group size
          :to, #: Point
          :tag #: Symbol?
        )

        class Segment
          # The length.
          #: () -> Integer
          def length = 1

          # The color, which `method_missing` answers.
          # @group size
          # @rbs!
          #   attr_reader color: Symbol
          #   def paint: (Symbol color) -> Segment
          #            | () -> Segment

          # The colors.
          # @group size
          # @rbs!
          #   type color = :red
          #              | :blue

          #: () -> void
          def inner
            # @rbs!
            #   attr_reader hidden: Integer
          end
        end

        # A box.
        # @defgroup members Members
        # @group members
        Box = Struct.new(
          # The width.
          :width #: Integer
        )
      end
    RUBY
    model = Doc.read(c_sources: {}, ruby_sources: { 'lib/geometry.rb' => source }, headers: {})
    segment = model.namespaces.fetch('Geometry::Segment')
    assert_equal %w[color from inner length paint tag to], segment.instance_methods.map(&:name)
    from = segment.definitions.fetch([:instance_method, 'from'])
    assert_equal ["The point that it begins at,\na `Geometry::Point`.", 'Point', :member, nil], [from.doc, from.types, from.origin, from.group]
    to = segment.definitions.fetch([:instance_method, 'to'])
    assert_equal ['The point that it ends at.', 'size'], [to.doc, to.group]
    assert_nil segment.definitions.fetch([:instance_method, 'tag']).doc
    color = segment.definitions.fetch([:instance_method, 'color'])
    assert_equal ['The color, which `method_missing` answers.', 'Symbol', :attr_reader, 'size'],
                 [color.doc, color.types, color.origin, color.group]
    assert_equal ['(Symbol color) -> Segment', '() -> Segment'], segment.definitions.fetch([:instance_method, 'paint']).types
    alias_entry = segment.definitions.fetch([:type, 'color'])
    assert_equal [:type_alias, ':red | :blue', 'The colors.', 'size'], [alias_entry.origin, alias_entry.types, alias_entry.doc, alias_entry.group]
    assert_equal %w[color], segment.types.map(&:name)
    box = model.namespaces.fetch('Geometry::Box')
    assert_equal %w[width width=], box.instance_methods.map(&:name)
    assert_equal ['The width.', 'The width.'], box.instance_methods.map(&:doc)
    out = StringIO.new
    Doc::Writer.new(model, {}).write_page(out, 'Geometry::Segment')
    assert_equal ['## Members', '## Size'], out.string.scan(/^## .*$/).first(2)
    assert_includes out.string, "```rbs\nattr_reader from: Point\n```\n"
    assert_includes out.string, "```rbs\ndef paint: (Symbol color) -> Segment\n         | () -> Segment\n```\n"
    assert_includes out.string, "## Size\n\n### `color`\n\n```rbs\ntype color = :red | :blue\n```\n\nThe colors.\n\n" \
                                "A type, declared in `lib/geometry.rb`.\n"
    out = StringIO.new
    Doc::Writer.new(model, {}).write_page(out, 'Geometry::Box')
    assert_includes out.string, "```rbs\nattr_writer width: Integer\n```\n"
  end

  def write_one(source, path)
    model = Doc.read(c_sources: {}, ruby_sources: { 'lib/m.rb' => source }, headers: {})
    Doc::Writer.new(model, {}).write_page(StringIO.new, path)
  end

  def test_errors_of_types_and_groups
    head = "module M\n  # @defgroup g G\n  class C\n"
    error = assert_raises(NotImplementedError) { write_one("#{head}    # @group g\n    def run = 1\n  end\nend\n", 'M::C') }
    assert_equal 'lib/m.rb:5: `M::C#run` has no type', error.message
    error = assert_raises(NotImplementedError) { write_one("#{head}    #: () -> Integer\n    def run = 1\n  end\nend\n", 'M::C') }
    assert_equal 'lib/m.rb:5: `M::C#run` is in no group', error.message
    error = assert_raises(NotImplementedError) { write_one("#{head}    # @group h\n    #: () -> Integer\n    def run = 1\n  end\nend\n", 'M::C') }
    assert_equal 'lib/m.rb:6: `M::C#run` is in the group `h`, which is not declared', error.message
    error = assert_raises(NotImplementedError) do
      write_one("#{head}    # @group g\n    # @rbs a: Integer\n    def run(a, b) = 1\n  end\nend\n", 'M::C')
    end
    assert_equal 'lib/m.rb:6: a parameter of `run` has no type', error.message
    error = assert_raises(NotImplementedError) { write_one("#{head}    # @group g\n    #: (Integer -> void\n    def run(a) = 1\n  end\nend\n", 'M::C') }
    assert_match(%r{\Alib/m.rb:5: Syntax error}, error.message)
    error = assert_raises(NotImplementedError) do
      write_one("module M\n  # @defgroup g G\n  # @group g\n  D = Data.define(\n    :a #: Array[\n  )\nend\n", 'M::D')
    end
    assert_match(%r{\Alib/m.rb:5: the type is not RBS: Array\[}, error.message)
    error = assert_raises(NotImplementedError) { write_one("#{head}    # @groop g\n    def run = 1\n  end\nend\n", 'M::C') }
    assert_equal 'lib/m.rb:5: an unknown tag `@groop`', error.message
  end

  def test_definitions_in_c_out_of_the_module_of_the_c_api
    source = lambda do |body, top = ''|
      <<~C
        static VALUE m;
        #{top}
        static VALUE run(VALUE self, VALUE value) {
          return value;
        }

        void Init_x(void) {
          m = rb_define_module("M");
          VALUE low = rb_define_module_under(m, "Low");
          /* @nodoc */
          VALUE internal = rb_define_module_under(m, "Internal");
          VALUE inner = rb_define_class_under(internal, "Inner", rb_cObject);
          #{body}
        }
      C
    end
    read = ->(text, c_api = 'M::Low') { Doc.read(c_sources: { 'ext/x.c' => text }, ruby_sources: {}, headers: {}, c_api:) }

    model = read.call(source.call(<<~C.lines.join('  ')))
      rb_define_module_function(low, "run", run, 1);
      rb_define_module_function(internal, "run", run, 1);
      rb_define_method(inner, "run", run, 1);
      rb_define_const(inner, "ZERO", INT2FIX(0));
    C
    assert_equal %w[M M::Low], model.public_namespaces.map(&:path)
    assert model.namespaces.fetch('M::Internal').hidden
    assert model.namespaces.fetch('M::Internal::Inner').hidden
    assert_equal [%i[req value]], model.namespaces.fetch('M::Internal').definitions.fetch([:class_method, 'run']).parameters
    assert_equal %w[ZERO], model.namespaces.fetch('M::Internal::Inner').definitions.values.select { it.kind == :constant }.map(&:name)

    macro = '#define DEFINE_CODE(code) rb_define_const(m, #code, INT2FIX(code));'
    function = "static void define_item(const char* name) {\n  rb_define_const(m, name, INT2FIX(0));\n}"
    [
      ['VALUE shown = rb_define_module_under(m, "Shown");', 'M::Shown'],
      ['rb_define_class_under(m, "Shown", rb_cObject);', 'M::Shown'],
      ['rb_define_module("Other");', 'Other'],
      ['rb_define_module_function(m, "run", run, 1);', 'M.run'],
      ['rb_define_method(m, "run", run, 1);', 'M#run'],
      ['rb_define_private_method(m, "run", run, 1);', 'M#run'],
      ['rb_define_const(m, "ZERO", INT2FIX(0));', 'M::ZERO'],
      ['DEFINE_CODE(TWO)', 'M::TWO', macro],
      ['define_item("ONE");', 'M::ONE', function],
    ].each do |body, what, top|
      text = source.call(body, top.to_s)
      line = text.lines.index { it.strip == body } + 1
      error = assert_raises(NotImplementedError, body) { read.call(text) }
      assert_equal "ext/x.c:#{line}: `#{what}` is defined in C, out of `M::Low`", error.message, body
    end
    error = assert_raises(NotImplementedError) { read.call(source.call(''), nil) }
    assert_equal 'ext/x.c:8: `M` is defined in C, out of the module of the C API', error.message
  end

  def test_class_of_c_reopened_in_ruby
    c_source = <<~C
      static VALUE cError;

      static VALUE error_code(VALUE self) {
        return self;
      }

      void Init_low(void) {
        VALUE geometry = rb_define_module("Geometry");
        VALUE low = rb_define_module_under(geometry, "Low");
        cError = rb_define_class_under(low, "Error", rb_eStandardError);
        rb_define_method(cError, "code", error_code, 0);
      }
    C
    ruby_source = <<~RUBY
      # @defgroup errors Errors
      module Geometry
        # The errors of `Geometry::Low`.
        # @group errors
        Error = Low::Error

        # An error of the geometry.
        # @defgroup errors Errors
        # @group errors
        class Error
          # The code of the error.
          # @rbs!
          #   attr_reader code: Integer?

          # The error of a code.
          #: (Integer code) -> Error
          def self.of(code) = new(code)
        end

        # An error of a point, a `Geometry::Error`.
        # @defgroup errors Errors
        # @group errors
        class PointError < Error
        end
      end
    RUBY
    model = Doc.read(c_sources: { 'ext/low.c' => c_source }, ruby_sources: { 'lib/geometry.rb' => ruby_source }, headers: {},
                     c_api: 'Geometry::Low')
    assert_equal %w[Geometry Geometry::Low Geometry::Low::Error Geometry::PointError], model.public_namespaces.map(&:path)
    error = model.namespaces.fetch('Geometry::Low::Error')
    assert_equal 'StandardError', error.superclass
    assert_equal 'An error of the geometry.', error.doc
    assert_equal %w[ext/low.c lib/geometry.rb], error.files
    assert_equal %w[of], error.class_methods.map(&:name)
    code = error.definitions.fetch([:instance_method, 'code'])
    assert_equal [:c, 'The code of the error.', ['() -> Integer?']], [code.origin, code.doc, code.types]
    assert_equal 'errors', error.group
    assert_equal 'The errors of `Geometry::Low`.', model.namespaces.fetch('Geometry').definitions.fetch([:constant, 'Error']).doc
    assert_equal 'Geometry::Low::Error', model.namespaces.fetch('Geometry::PointError').superclass
    out = StringIO.new
    Doc::Writer.new(model, {}).write_page(out, 'Geometry::PointError')
    assert_includes out.string, 'A class, a subclass of [`Geometry::Low::Error`](Low/Error.md), defined in `lib/geometry.rb`.'
    assert_includes out.string, 'An error of a point, a [`Geometry::Error`](Low/Error.md).'
  end

  def test_forms_that_are_not_read
    source = "void Init_x(void) {\n  VALUE m = rb_define_module(\"M\");\n  rb_define_alias(m, \"a\", \"b\");\n}\n"
    error = assert_raises(NotImplementedError) { Doc.read(c_sources: { 'ext/x.c' => source }, ruby_sources: {}, headers: {}, c_api: 'M') }
    assert_equal 'ext/x.c:3: `rb_define_alias` is not read', error.message

    source = "void Init_x(void) {\n  VALUE m = rb_define_module(\"M\");\n  rb_define_method(m, name, f, 0);\n}\n"
    error = assert_raises(NotImplementedError) { Doc.read(c_sources: { 'ext/x.c' => source }, ruby_sources: {}, headers: {}, c_api: 'M') }
    assert_equal 'ext/x.c:3: the name of the method is not a string literal', error.message
  end

  C_GROUP = Generators::ApiDoc::Group.new(id: 'point', title: 'Points', intro: nil, header: 'geometry.h', entries: [], subgroups: [])
  C_TYPES = Generators::ApiDoc::Group.new(id: 'unit', title: 'Units', intro: nil, header: 'geometry.h', entries: [], subgroups: [])

  def self.target(anchor, callable: false, group: C_GROUP)
    Doc::Target.new(page: "c/#{group.id}.md", anchor:, callable:, group:)
  end

  C_INDEX = {
    'nk_point_x' => target('nk_point_x', callable: true),
    'nk_point_raw' => target('nk_point_raw', callable: true),
    'NK_UNIT' => target('nk_unit_t', group: C_TYPES),
    'NK_AXES' => target('nk_axes'),
  }.freeze

  def page(path)
    out = StringIO.new
    Doc::Writer.new(model, C_INDEX).write_page(out, path)
    out.string
  end

  def test_page
    text = page('Geometry::Point')
    assert_includes text, "# Geometry::Point\n\nA class, defined in `lib/geometry.rb`.\n\nA point of the plane.\n"
    assert_includes text, "## Modules and classes\n\n- [`Geometry::Point::Missing`](Point/Missing.md)\n"
    assert_equal ['## Modules and classes', '## Coordinates', '## Moves'], text.scan(/^## .*$/)
    assert_includes text, "## Coordinates\n\nThe coordinates of the point.\n\n### `NAMES`\n"
    assert_equal %w[.parse .zero #coordinates #last #raw #size #tag #tag= #scale], text.scan(/^### `([.#][^`]+)`$/).flatten
    assert_includes text, "```rbs\ndef scale: (Integer) -> Point\n         | (Integer, origin: Point?) -> Point\n```\n\n" \
                          "A point `factor` times as far.\nIn [`NK_UNIT`](../../c/unit.md#nk_unit_t)."
    assert_includes text, "```rbs\ndef raw: (\n  Integer index,\n  ?Integer? default,\n"
    assert_includes text, "```rbs\nattr_reader coordinates: Array[Integer]\n```\n"
    assert_includes text, "```rbs\nattr_writer tag: Array[Integer]\n```\n"
    assert_includes text, 'The value at an index ([`nk_point_raw`](../../c/point.md#nk_point_raw)).'
    assert_includes text, 'Raises [`Geometry::Point::Missing`](Point/Missing.md) without one.'
    assert_includes text, 'Defined in `lib/geometry.rb`. Calls [`nk_point_raw`](../../c/point.md#nk_point_raw) ' \
                          '(through [`Geometry::Low.point_raw`](Low.md#point_raw)).'
    assert_includes text, 'Defined in `lib/geometry.rb`. Calls [`nk_point_x`](../../c/point.md#nk_point_x) ' \
                          '(through [`Geometry::Low.point_x`](Low.md#point_x)).'
    assert_includes text, "### `NAMES`\n\n```ruby\nNAMES = %w[x y]\n```\n\n(No description.)\n\nDefined in `lib/geometry.rb`.\n"
    assert_includes text, "An attribute, defined in `lib/geometry.rb`.\n"
    refute_match(/_helper|old|helper|internal|trailing|HIDDEN|cache|build|later/, text)
    refute_includes text, 'Without a description'
    assert_includes page('Geometry::Segment'), "A member, defined in `lib/geometry.rb`.\n"
    assert_includes page('Geometry::Segment'), "```rbs\ndef initialize: (from: Point, ?to: Point) -> void\n```\n"
    assert_includes page('Geometry::Segment'), "Defined in `lib/geometry.rb` (`initialize`).\n"
  end

  def test_page_of_a_module_of_files
    sources = %w[a b c].to_h { ["lib/#{it}.rb", "#{"# @defgroup g G\n# @group g\n" if it == 'a'}module M\n  #{it.upcase} = 0\nend\n"] }
    out = StringIO.new
    Doc::Writer.new(Doc.read(c_sources: {}, ruby_sources: sources, headers: {}), {}).write_page(out, 'M')
    assert_includes out.string, "A module, defined in `lib/a.rb`, `lib/b.rb` and `lib/c.rb`.\n"
  end

  def test_page_of_a_hidden_class
    assert_raises(ArgumentError) { page('Geometry::Internal') }
    assert_raises(ArgumentError) { page('Geometry::Hidden') }
  end

  def test_index
    out = StringIO.new
    Doc::Writer.new(model, {}).write_index(out)
    assert_includes out.string, "| [Geometry::Point](Geometry/Point.md) | 1 | 2 | 7 |\n"
    assert_includes out.string, "| [Geometry::Low](Geometry/Low.md) | 7 | 2 | 0 |\n"
    refute_includes out.string, 'Geometry::Internal'
    refute_includes out.string, 'Geometry::Hidden'
    refute_includes out.string, '- [Geometry::Low'
  end

  C_API_SOURCE = <<~C
    #define DEFINE_CONSTANT(name) rb_define_const(low, &(#name)[sizeof("NK_") - 1], INT2FIX(name))

    static VALUE low_point_x(VALUE self, VALUE point) {
      return nk_point_x(get(point));
    }

    static VALUE low_point_t(VALUE self, VALUE point) {
      return fields(point);
    }

    static void define_point(const char* name, const nk_point_t* point) {
      rb_define_const(cPoint, name, wrap(point));
    }

    void Init_low(void) {
      VALUE geometry = rb_define_module("Geometry");
      VALUE low = rb_define_module_under(geometry, "Low");
      // Not a description.
      cPoint = rb_define_class_under(low, "Point", rb_cObject);
      rb_define_module_function(low, "point_x", low_point_x, 1);
      rb_define_module_function(low, "point_t", low_point_t, 1);
      rb_define_const(low, "AXES", INT2FIX(NK_AXES));
      DEFINE_CONSTANT(NK_UNIT_METER);
      DEFINE_CONSTANT(NK_UNIT_KILOMETER);
      DEFINE_CONSTANT(NK_UNIT_MILE);
      DEFINE_CONSTANT(NK_UNIT_FOOT);
      DEFINE_CONSTANT(NK_UNIT_INCH);
      define_point("ORIGIN", &nk_point_origin);
    }
  C

  C_API_INDEX = C_INDEX.merge(
    'nk_point_t' => target('nk_point_t'),
    'nk_point_origin' => target('nk_point_'),
    **%w[METER KILOMETER MILE FOOT INCH].to_h { ["NK_UNIT_#{it}", target('nk_unit_t', group: C_TYPES)] }
  ).freeze

  C_API_TYPES = {
    methods: { 'point_x' => '(Geometry::Low::Point point) -> Integer' },
    aliases: { 'point_t' => ['nk_point_t', '{ x: Integer, y: Integer }'] },
    reader: ->(name, param) { "(Geometry::Low::Point #{param}) -> point_t" if name == 'point_t' },
  }.freeze

  def c_api_model(source = C_API_SOURCE, ruby = '')
    Doc.read(c_sources: { 'ext/low.c' => source }, ruby_sources: { 'lib/geometry.rb' => ruby }, headers: {}, c_api: 'Geometry::Low')
  end

  def c_api_page(path, model = c_api_model, index = C_API_INDEX, types = C_API_TYPES)
    out = StringIO.new
    Doc::Writer.new(model, index, types).write_page(out, path)
    out.string
  end

  def test_page_of_the_module_of_the_c_api
    assert_equal <<~MARKDOWN, c_api_page('Geometry::Low')
      <!-- #{Doc::NOTICE} -->

      # Geometry::Low

      A module, defined in `ext/low.c`.

      ## Modules and classes

      - [`Geometry::Low::Point`](Low/Point.md)

      ## Points

      - `AXES`: [`NK_AXES`](../../c/point.md#nk_axes)

      ### `point_t`

      ```rbs
      type point_t = { x: Integer, y: Integer }
      ```

      [`nk_point_t`](../../c/point.md#nk_point_t)

      ### `.point_t`

      ```rbs
      def self.point_t: (Geometry::Low::Point point) -> point_t
      ```

      [`nk_point_t`](../../c/point.md#nk_point_t)

      ### `.point_x`

      ```rbs
      def self.point_x: (Geometry::Low::Point point) -> Integer
      ```

      [`nk_point_x`](../../c/point.md#nk_point_x)

      ## Units

      ### `UNIT_*` (5 constants)

      - `UNIT_FOOT`: [`NK_UNIT_FOOT`](../../c/unit.md#nk_unit_t)
      - `UNIT_INCH`: [`NK_UNIT_INCH`](../../c/unit.md#nk_unit_t)
      - `UNIT_KILOMETER`: [`NK_UNIT_KILOMETER`](../../c/unit.md#nk_unit_t)
      - `UNIT_METER`: [`NK_UNIT_METER`](../../c/unit.md#nk_unit_t)
      - `UNIT_MILE`: [`NK_UNIT_MILE`](../../c/unit.md#nk_unit_t)

    MARKDOWN
  end

  def test_page_of_a_class_of_the_c_api
    assert_equal <<~MARKDOWN, c_api_page('Geometry::Low::Point')
      <!-- #{Doc::NOTICE} -->

      # Geometry::Low::Point

      A class, defined in `ext/low.c`.

      [`nk_point_t`](../../../c/point.md#nk_point_t)

      ## Points

      - `ORIGIN`: [`nk_point_origin`](../../../c/point.md#nk_point_)

    MARKDOWN
  end

  def test_item_of_the_c_api_that_is_not_found
    {
      'nk_point_x' => 'Geometry::Low.point_x', 'nk_point_t' => 'point_t', 'NK_AXES' => 'Geometry::Low::AXES',
      'NK_UNIT_MILE' => 'Geometry::Low::UNIT_MILE'
    }.each do |name, item|
      error = assert_raises(NotImplementedError) { c_api_page('Geometry::Low', c_api_model, C_API_INDEX.except(name)) }
      assert_equal "the C API has no `#{name}`, for `#{item}`", error.message
    end
    error = assert_raises(NotImplementedError) { c_api_page('Geometry::Low::Point', c_api_model, C_API_INDEX.except('nk_point_t')) }
    assert_equal 'the C API has no `nk_point_t`, for `Geometry::Low::Point`', error.message
    error = assert_raises(NotImplementedError) { c_api_page('Geometry::Low::Point', c_api_model, C_API_INDEX.except('nk_point_origin')) }
    assert_equal 'the C API has no `nk_point_origin`, for `Geometry::Low::Point::ORIGIN`', error.message
    error = assert_raises(NotImplementedError) do
      c_api_page('Geometry::Low', c_api_model, C_API_INDEX, C_API_TYPES.merge(methods: {}))
    end
    assert_equal 'ext/low.c:3: no type of `Geometry::Low.point_x` from the C API', error.message
    source = C_API_SOURCE.sub('rb_define_module_function(low, "point_x", low_point_x, 1);', 'rb_define_method(cPoint, "x", low_point_x, 0);')
                         .sub('low_point_x(VALUE self, VALUE point)', 'low_point_x(VALUE self)')
    assert_raises(NotImplementedError) { c_api_page('Geometry::Low::Point', c_api_model(source)) }
  end

  def test_description_in_the_module_of_the_c_api
    [
      '  VALUE low = rb_define_module_under(geometry, "Low");',
      '  cPoint = rb_define_class_under(low, "Point", rb_cObject);',
      'static VALUE low_point_x(VALUE self, VALUE point) {',
      'static VALUE low_point_t(VALUE self, VALUE point) {',
      '  rb_define_const(low, "AXES", INT2FIX(NK_AXES));',
      '#define DEFINE_CONSTANT(name)',
      'static void define_point(const char* name, const nk_point_t* point) {',
      '  DEFINE_CONSTANT(NK_UNIT_MILE);',
      '  define_point("ORIGIN", &nk_point_origin);',
    ].each do |code|
      line = C_API_SOURCE[0...C_API_SOURCE.index(code)].count("\n") + 1
      source = C_API_SOURCE.sub(code) { "/* A description. */\n#{code}" }
      error = assert_raises(NotImplementedError, code) { c_api_model(source) }
      assert_equal "ext/low.c:#{line}: a description in `Geometry::Low` (remove the comment: the page links to the C API)", error.message, code
    end
  end

  def test_group_in_the_module_of_the_c_api
    source = C_API_SOURCE.sub('static VALUE low_point_t') { "/* @group unit */\nstatic VALUE low_point_t" }
    assert_equal 'unit', c_api_model(source).namespaces.fetch('Geometry::Low').definitions.fetch([:class_method, 'point_t']).group
  end

  def test_class_of_ruby_in_the_c_api
    source = C_API_SOURCE.sub("void Init_low(void) {\n", "static VALUE low_error_code(VALUE self) {\n  return self;\n}\n\nvoid Init_low(void) {\n")
                         .sub('  rb_define_module_function(low, "point_t"', <<~C.chomp)
                           cError = rb_define_class_under(low, "Error", rb_eStandardError);
                             rb_define_method(cError, "code", low_error_code, 0);
                             rb_define_module_function(low, "point_t"
                         C
    ruby = <<~RUBY
      module Geometry
        module Low
          # An error of the geometry.
          # @defgroup errors Errors
          # @group errors
          class Error
            # The code of the error.
            # @rbs!
            #   attr_reader code: String

            # The error of a code.
            #: (Integer code) -> Error
            def self.from_code(code) = new(code.to_s)
          end
        end
      end
    RUBY
    page = c_api_page('Geometry::Low::Error', c_api_model(source, ruby))
    assert_includes page, "A class, a subclass of `StandardError`, defined in `ext/low.c` and `lib/geometry.rb`.\n\nAn error of the geometry.\n"
    assert_includes page, "### `.from_code`\n\n```rbs\ndef self.from_code: (Integer code) -> Error\n```\n\nThe error of a code.\n"
    assert_includes page, "### `#code`\n\n```rbs\ndef code: () -> String\n```\n\nThe code of the error.\n"
    refute_includes page, 'c/point'
    ruby = "module Geometry\n  module Low\n    class Point\n      def x = 0\n    end\n  end\nend\n"
    assert_raises(NotImplementedError) { c_api_page('Geometry::Low::Point', c_api_model(C_API_SOURCE, ruby)) }
  end

  def test_index_with_the_module_of_the_c_api
    ruby = "# @defgroup g G\n# @group g\nmodule Geometry\n  # @defgroup g G\n  # @group g\n  class Point\n    #: () -> Integer\n    def x = 0\n  end\nend\n"
    out = StringIO.new
    Doc::Writer.new(c_api_model(C_API_SOURCE, ruby), {}).write_index(out)
    assert_includes out.string, "| [Geometry::Low](Geometry/Low.md) | 6 | 2 | 0 |\n"
    assert_includes out.string, "| [Geometry::Low::Point](Geometry/Low/Point.md) | 1 | 0 | 0 |\n"
    assert_includes out.string, "| [Geometry::Point](Geometry/Point.md) | 0 | 0 | 1 |\n"
    refute_includes out.string, 'Without a description'
  end

  def test_wrap
    assert_equal 'def run: () -> Integer', Doc::Writer.wrap('def run: () -> Integer')
    long = "type t = { #{(1..12).map { "field#{it}: Integer" }.join(', ')} }"
    assert_equal "type t = {\n#{(1..12).map { "  field#{it}: Integer" }.join(",\n")}\n}", Doc::Writer.wrap(long)
    long = "def run: () -> { #{(1..12).map { "field#{it}: Integer" }.join(', ')} }"
    assert_equal "def run: () -> {\n#{(1..12).map { "  field#{it}: Integer" }.join(",\n")}\n}", Doc::Writer.wrap(long)
    long = "type t = #{(1..12).map { "variant#{it}_t" }.join(' | ')}"
    assert_equal "type t = #{(1..12).map { "variant#{it}_t" }.join("\n       | ")}", Doc::Writer.wrap(long)
    long = "type t = #{(1..12).map { "{ field#{it}: Integer | String }" }.join(' | ')}"
    assert_equal 12, Doc::Writer.wrap(long).lines.size
  end
end
