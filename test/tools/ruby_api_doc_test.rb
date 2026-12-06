# frozen_string_literal: true

require 'minitest/autorun'
require 'stringio'

require_relative '../../rakelib/generators/ruby_api_doc'

# The generator of the documentation of the API of the Ruby extension
# (rakelib/generators/ruby_api_doc.rb), on small sources.
class RubyApiDocTest < Minitest::Test
  Doc = Generators::RubyApiDoc

  C_SOURCE = <<~C
    #include <ruby.h>

    static VALUE cPoint;

    // Not a description: RDoc does not read this comment.
    static VALUE point_x(VALUE self) {
      return nk_point_x(get(self));
    }

    /*
     * call-seq:
     *   distance(other) -> float
     *   distance(x, y) -> float
     *
     * The distance to a point (`nk_point_distance`).
     *--
     * A note for the developers.
     *++
     * In `NK_UNIT`.
     */
    static VALUE point_distance(int argc, VALUE* argv, VALUE self) {
      return nk_point_distance(get(self), "a, b)");
    }

    static VALUE point_move(int argc, VALUE* argv, VALUE self) {
      VALUE dx, dy, options;
      rb_scan_args(argc, argv, "11:", &dx, &dy, &options);
      return self;
    }

    /* :nodoc: */
    static VALUE point_debug(VALUE self) {
      return self;
    }

    static VALUE point_raw(
      VALUE self,
      VALUE index
    ) {
      return nk_point_raw(get(self), index);
    }

    static VALUE point_s_origin(VALUE klass) {
      return klass;
    }

    /* A corner of the plane. */
    static void define_corner(const char* name, int x, int y) {
      rb_define_const(cPoint, name, make(x, y));
    }

    #define DEFINE_UNIT(code, scale) rb_define_const(units, &(#code)[sizeof("NK_UNIT_") - 1], INT2FIX(code));

    void Init_point(void) {
      VALUE geometry = rb_define_module("Geometry");
      /* A point of the plane. */
      cPoint = rb_define_class_under(geometry, "Point", rb_cObject);
      VALUE error = rb_define_class_under(geometry, "Error", rb_eStandardError);
      rb_define_class_under(cPoint, "Missing", error);
      rb_define_alloc_func(cPoint, point_alloc);

      rb_define_method(cPoint, "x", point_x, 0);
      rb_define_method(cPoint, "distance", point_distance, -1);
      rb_define_method(cPoint, "move", point_move, -1);
      rb_define_method(cPoint, "debug", point_debug, 0);
      rb_define_method(cPoint, "_raw", point_raw, 1);
      rb_define_method(cPoint, "_hidden", point_raw, 1);
      rb_define_private_method(cPoint, "secret", point_x, 0);
      rb_define_singleton_method(cPoint, "origin", point_s_origin, 0);

      /* The number of the axes. */
      rb_define_const(cPoint, "AXES", INT2FIX(NK_AXES));
      rb_define_const(cPoint, "_INTERNAL", INT2FIX(0));
      define_corner("NORTH_EAST", 1, 1);
      define_corner("SOUTH_WEST", -1, -1);

      VALUE units = rb_define_module_under(geometry, "Unit");
      NK_UNITS(DEFINE_UNIT)
    }
  C

  HEADER = <<~C
    #define NK_UNITS(X)             \\
      /* Lengths: */                \\
      X(NK_UNIT_METER, 1)           \\
      X(NK_UNIT_KILOMETER, 1000)
  C

  RUBY_SOURCE = <<~RUBY
    # frozen_string_literal: true

    module Geometry
      # A pair of points.
      Segment = Data.define(:from, :to)

      class Segment
        def initialize(from:, to: from)
          super
        end

        def length = from.distance(to)
      end

      class Point
        # rubocop:disable Style/MutableConstant
        NAMES = %w[x y]
        # rubocop:enable Style/MutableConstant

        # The names of the hidden things.
        HIDDEN = %w[z].freeze
        private_constant :HIDDEN

        # The coordinates, as `[x, y]`.
        attr_reader :coordinates, :tag

        attr_writer :tag

        # The value at an index.
        #
        # Raises `Geometry::Point::Missing` without one.
        def raw(index, default = nil, *rest, key:, other: 1, **options, &block)
          _raw(index)
        end

        # :call-seq:
        #   scale(factor) -> point
        #   scale(factor,
        #         origin: nil) -> point
        #
        # A point `factor` times as far.
        def scale(*args) = self

        def _helper = 1

        def internal = 1 # :nodoc:

        def old = 1
        private :old, :_hidden

        private def helper = 1

        def self.parse(text) = new

        def self.cache = @cache
        private_class_method :cache

        class << self
          def zero = origin

          private

          def build = new
        end

        private

        def later = 1

        public

        def last = 1
      end

      class Internal # :nodoc:
        def run = 1

        class Inner
        end
      end
    end
  RUBY

  def model
    @model ||= Doc.read(c_sources: { 'ext/point.c' => C_SOURCE }, ruby_sources: { 'lib/geometry.rb' => RUBY_SOURCE },
                        headers: { 'include/units.h' => HEADER })
  end

  def namespace(path) = model.namespaces.fetch(path)

  def entry(path, kind, name) = namespace(path).definitions.fetch([kind, name])

  def test_modules_and_classes_of_both_sides
    assert_equal %w[Geometry Geometry::Error Geometry::Point Geometry::Point::Missing Geometry::Segment Geometry::Unit],
                 model.public_namespaces.map(&:path)
    assert_equal :module, namespace('Geometry').kind
    assert_equal :class, namespace('Geometry::Point').kind
    assert_nil namespace('Geometry::Point').superclass
    assert_equal 'StandardError', namespace('Geometry::Error').superclass
    assert_equal 'Geometry::Error', namespace('Geometry::Point::Missing').superclass
    assert_equal 'Data', namespace('Geometry::Segment').superclass
    assert_equal %w[ext/point.c lib/geometry.rb], namespace('Geometry::Point').files
  end

  def test_public_methods_only
    point = namespace('Geometry::Point')
    assert_equal %w[coordinates distance last move raw scale tag tag= x], point.instance_methods.map(&:name)
    assert_equal %w[origin parse zero], point.class_methods.map(&:name)
    assert_equal %w[AXES NAMES NORTH_EAST SOUTH_WEST], point.constants.map(&:name)
  end

  def test_hidden_entries_are_read
    assert_equal :private, entry('Geometry::Point', :instance_method, 'secret').visibility
    assert_equal :private, entry('Geometry::Point', :instance_method, '_hidden').visibility
    assert_equal :private, entry('Geometry::Point', :instance_method, 'later').visibility
    assert_equal :private, entry('Geometry::Point', :class_method, 'build').visibility
    assert entry('Geometry::Point', :instance_method, 'debug').nodoc
    assert entry('Geometry::Point', :instance_method, 'internal').nodoc
    assert namespace('Geometry::Internal').hidden
    assert namespace('Geometry::Internal::Inner').hidden
  end

  def test_descriptions_of_ruby
    assert_equal 'A pair of points.', namespace('Geometry::Segment').doc
    assert_nil entry('Geometry::Point', :constant, 'NAMES').doc
    assert_equal 'The coordinates, as `[x, y]`.', entry('Geometry::Point', :instance_method, 'coordinates').doc
    assert_equal 'The coordinates, as `[x, y]`.', entry('Geometry::Point', :instance_method, 'tag').doc
    assert_nil entry('Geometry::Point', :instance_method, 'tag=').doc
    assert_equal "The value at an index.\n\nRaises `Geometry::Point::Missing` without one.",
                 entry('Geometry::Point', :instance_method, 'raw').doc
    assert_equal 'A point `factor` times as far.', entry('Geometry::Point', :instance_method, 'scale').doc
  end

  def test_descriptions_of_c
    assert_equal 'A point of the plane.', namespace('Geometry::Point').doc
    assert_nil namespace('Geometry').doc
    assert_nil entry('Geometry::Point', :instance_method, 'x').doc
    assert_equal "The distance to a point (`nk_point_distance`).\nIn `NK_UNIT`.",
                 entry('Geometry::Point', :instance_method, 'distance').doc
    assert_equal 'The number of the axes.', entry('Geometry::Point', :constant, 'AXES').doc
  end

  def test_signatures
    signature = ->(kind, name) { entry('Geometry::Point', kind, name).signature }
    assert_equal ['raw(index, default = nil, *rest, key:, other: 1, **options, &block)'], signature.call(:instance_method, 'raw')
    # The line continuing a signature keeps its indentation under it.
    assert_equal ['scale(factor) -> point', 'scale(factor,', '      origin: nil) -> point'],
                 signature.call(:instance_method, 'scale')
    assert_equal ['last'], signature.call(:instance_method, 'last')
    assert_equal ['tag=(value)'], signature.call(:instance_method, 'tag=')
    assert_equal ['x'], signature.call(:instance_method, 'x')
    assert_equal ['distance(other) -> float', 'distance(x, y) -> float'], signature.call(:instance_method, 'distance')
    assert_equal ['move(dx, dy = nil, **options)'], signature.call(:instance_method, 'move')
    assert_equal ['_raw(index)'], signature.call(:instance_method, '_raw')
    assert_equal ['origin'], signature.call(:class_method, 'origin')
    assert_equal ['parse(text)'], signature.call(:class_method, 'parse')
  end

  def test_parameters
    expected = [%i[req index], %i[opt default], %i[rest rest], %i[keyreq key], %i[key other], %i[keyrest options], %i[block block]]
    assert_equal expected, entry('Geometry::Point', :instance_method, 'raw').parameters
    assert_nil entry('Geometry::Point', :instance_method, 'scale').parameters
    assert_equal 1, entry('Geometry::Point', :instance_method, '_raw').arity
    assert_equal(-1, entry('Geometry::Point', :instance_method, 'move').arity)
  end

  def test_initialize_is_new
    constructor = entry('Geometry::Segment', :class_method, 'new')
    assert_equal ['new(from:, to: from)'], constructor.signature
    assert_equal :initialize, constructor.origin
    assert_equal %w[new], namespace('Geometry::Segment').class_methods.map(&:name)
    assert_equal %w[from length to], namespace('Geometry::Segment').instance_methods.map(&:name)
    assert_equal :member, entry('Geometry::Segment', :instance_method, 'from').origin
  end

  def test_constants_of_definers
    corners = namespace('Geometry::Point').constants.select(&:family)
    assert_equal %w[NORTH_EAST SOUTH_WEST], corners.map(&:name)
    assert_equal 'define_corner', corners.first.family.definer
    assert_equal 'A corner of the plane.', corners.first.family.doc
    assert_equal ['define_corner("NORTH_EAST", 1, 1);', 'define_corner("SOUTH_WEST", -1, -1);'], corners.first.family.uses
    assert corners.first.family.names_in_uses

    units = namespace('Geometry::Unit').constants
    assert_equal %w[KILOMETER METER], units.map(&:name)
    assert_equal ['NK_UNITS(DEFINE_UNIT)'], units.first.family.uses
    refute units.first.family.names_in_uses
  end

  # A variable declared in a function names its module in the function only,
  # also for the macro called there.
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
    model = Doc.read(c_sources: { 'ext/top.c' => source }, ruby_sources: {}, headers: {})
    assert_equal %w[ONE], model.namespaces.fetch('Top::A').constants.map(&:name)
    assert_equal %w[TWO ZERO], model.namespaces.fetch('Top::B').constants.map(&:name)
  end

  def test_c_names_and_calls
    assert_includes entry('Geometry::Point', :instance_method, 'x').c_names, 'nk_point_x'
    assert_equal %w[_raw], entry('Geometry::Point', :instance_method, 'raw').calls
    assert_includes entry('Geometry::Point', :constant, 'AXES').c_names, 'NK_AXES'
  end

  # The functions of a module in C (`rb_define_module_function`), the groups
  # of the calls of a definer, and a macro of the same name in each file.
  MODULE_C_SOURCES = {
    'ext/low.c' => <<~C,
      #define DEFINE_CONSTANT(name) rb_define_const(low, &(#name)[sizeof("NK_") - 1], INT2FIX(name))
      #define DEFINE_SCALE(code, scale) rb_define_const(low, &(#code)[sizeof("NK_UNIT_") - 1], INT2FIX(scale));

      /*
       * call-seq:
       *   point_x(point) -> integer
       *
       * `nk_point_x`.
       */
      static VALUE low_point_x(VALUE self, VALUE point) {
        return nk_point_x(get(point));
      }

      /* `nk_point_raw`. */
      static VALUE
      low_point_raw(VALUE self, VALUE point, VALUE index) {
        return nk_point_raw(get(point), index);
      }

      void Init_low(void) {
        VALUE geometry = rb_define_module("Geometry");
        /* The functions of the C API. */
        VALUE low = rb_define_module_under(geometry, "Low");
        rb_define_module_function(low, "point_x", low_point_x, 1);
        rb_define_module_function(low, "point_raw", low_point_raw, 2);

        DEFINE_CONSTANT(NK_ZERO);
        /* The units (`NK_UNIT`). */
        DEFINE_CONSTANT(NK_UNIT_METER);
        DEFINE_CONSTANT(NK_UNIT_KILOMETER);

        /* The number of the axes. */
        DEFINE_CONSTANT(NK_AXES);

        /* The scales of the units. */
        NK_UNITS(DEFINE_SCALE)
        NK_MORE_UNITS(DEFINE_SCALE)
      }
    C
    'ext/other.c' => <<~C,
      #define DEFINE_CONSTANT(name) rb_define_const(other, #name, INT2FIX(name))

      void Init_other(void) {
        VALUE geometry = rb_define_module("Geometry");
        VALUE other = rb_define_module_under(geometry, "Other");
        DEFINE_CONSTANT(NK_AXES);
      }
    C
  }.freeze

  MODULE_RUBY_SOURCE = <<~RUBY
    module Geometry
      # A point.
      class Point
        # The value of the point at an index.
        def raw(index) = Low.point_raw(self, index)

        def size = [NAMES.size, Geometry::Low.point_x(self), Unknown.point_x(self)].max
      end

      # The units by their names.
      module Unit
        # The units of `Geometry::Low`, by their names without `UNIT_`.
        Low.constants.grep(/\\AUNIT_/).each { const_set(it.to_s.delete_prefix('UNIT_'), Low.const_get(it)) }

        Low.constants.each { freeze }
      end

      # All that is low.
      module All
        # The constants of `Geometry::Low`, by their names.
        Low.constants.each { const_set(it, Low.const_get(it)) }
      end
    end
  RUBY

  def module_model
    more = "#define NK_MORE_UNITS(X) X(NK_UNIT_MILE, 1609)\n"
    @module_model ||= Doc.read(c_sources: MODULE_C_SOURCES, ruby_sources: { 'lib/geometry.rb' => MODULE_RUBY_SOURCE },
                               headers: { 'include/units.h' => HEADER + more })
  end

  def module_page(path)
    out = StringIO.new
    Doc::Writer.new(module_model, C_INDEX).write_page(out, path)
    out.string
  end

  def test_functions_of_a_module
    low = module_model.namespaces.fetch('Geometry::Low')
    assert_equal %w[point_raw point_x], low.class_methods.map(&:name)
    assert_empty low.instance_methods
    assert_equal ['point_x(point) -> integer'], low.definitions.fetch([:class_method, 'point_x']).signature
    assert_equal ['point_raw(point, index)'], low.definitions.fetch([:class_method, 'point_raw']).signature
    assert_equal 2, low.definitions.fetch([:class_method, 'point_raw']).arity
    # The type of the function is on the line before its name.
    assert_equal '`nk_point_raw`.', low.definitions.fetch([:class_method, 'point_raw']).doc
    assert_includes module_page('Geometry::Low'), 'Defined in `ext/low.c` (`low_point_x`). Calls [`nk_point_x`](../../c/naraku/point.md#nk_point_x).'
    # The files of a module or a class are listed with commas.
    source = "void Init_%s(void) {\n  VALUE m = rb_define_module(\"M\");\n  rb_define_const(m, \"%s\", INT2FIX(0));\n}\n"
    sources = %w[a b c].to_h { ["ext/#{it}.c", format(source, it, it.upcase)] }
    out = StringIO.new
    Doc::Writer.new(Doc.read(c_sources: sources, ruby_sources: {}, headers: {}), {}).write_page(out, 'M')
    assert_includes out.string, "A module, defined in `ext/a.c`, `ext/b.c` and `ext/c.c`.\n"
  end

  def test_groups_of_the_calls_of_a_definer
    low = module_model.namespaces.fetch('Geometry::Low')
    assert_equal %w[AXES KILOMETER METER MILE UNIT_KILOMETER UNIT_METER ZERO], low.constants.map(&:name)
    families = low.constants.group_by(&:family).transform_values { it.map(&:name) }
    assert_equal [%w[AXES], %w[KILOMETER METER MILE], %w[UNIT_KILOMETER UNIT_METER], %w[ZERO]], families.values
    assert_equal ['The number of the axes.', 'The scales of the units.', 'The units (`NK_UNIT`).', nil], families.keys.map(&:doc)
    assert_equal [true, true, true, false], families.keys.map(&:by_prefix)
    # The calls of the lists of a group are one group.
    assert_equal ['NK_UNITS(DEFINE_SCALE)', 'NK_MORE_UNITS(DEFINE_SCALE)'], families.keys[1].uses
    # A macro is of its file.
    assert_equal %w[NK_AXES], module_model.namespaces.fetch('Geometry::Other').constants.map(&:name)

    text = module_page('Geometry::Low')
    assert_includes text, "### `AXES`\n\n```c\nDEFINE_CONSTANT(NK_AXES);\n```\n\nThe number of the axes.\n\n`AXES`\n"
    assert_includes text, "### `UNIT_*` (2 constants)\n\n```c\nDEFINE_CONSTANT(NK_UNIT_METER);\nDEFINE_CONSTANT(NK_UNIT_KILOMETER);\n```\n\n" \
                          "The units ([`NK_UNIT`](../../c/naraku/point.md#nk_unit_t)).\n\n`UNIT_KILOMETER`,\n`UNIT_METER`\n"
    assert_includes text, "### The constants of `DEFINE_CONSTANT` (1 constants)\n\n```c\nDEFINE_CONSTANT(NK_ZERO);\n```\n\n(No description.)\n"
    assert_includes text, "## Without a description\n\n- the constants of `DEFINE_CONSTANT` (1 constants)\n"
  end

  def test_calls_of_the_functions_of_a_module
    point = module_model.namespaces.fetch('Geometry::Point')
    assert_equal %w[Low.point_raw], point.definitions.fetch([:instance_method, 'raw']).calls
    assert_equal %w[NAMES.size Geometry::Low.point_x Unknown.point_x], point.definitions.fetch([:instance_method, 'size']).calls
    text = module_page('Geometry::Point')
    assert_includes text, 'Defined in `lib/geometry.rb`. Calls [`nk_point_raw`](../../c/naraku/point.md#nk_point_raw) ' \
                          '(through [`Geometry::Low.point_raw`](Low.md#point_raw)).'
    assert_includes text, 'Defined in `lib/geometry.rb`. Calls [`nk_point_x`](../../c/naraku/point.md#nk_point_x) ' \
                          '(through [`Geometry::Low.point_x`](Low.md#point_x)).'
  end

  def test_constants_taken_from_a_module
    unit = module_model.namespaces.fetch('Geometry::Unit')
    assert_equal %w[KILOMETER METER], unit.constants.map(&:name)
    family = unit.constants.first.family
    assert_equal 'Geometry::Low', family.source
    assert_equal 'UNIT_', family.prefix
    assert_equal 'The units of `Geometry::Low`, by their names without `UNIT_`.', family.doc
    text = module_page('Geometry::Unit')
    assert_includes text, "### The constants `UNIT_*` of `Geometry::Low` (2 constants)\n\n```ruby\n" \
                          "Low.constants.grep(/\\AUNIT_/).each { const_set(it.to_s.delete_prefix('UNIT_'), Low.const_get(it)) }\n```\n\n" \
                          "The units of [`Geometry::Low`](Low.md), by their names without `UNIT_`.\n\n`KILOMETER`,\n`METER`\n\n" \
                          'Defined in `lib/geometry.rb`, from the constants `UNIT_*` of [`Geometry::Low`](Low.md).'
    refute_includes text, 'Without a description'
  end

  # Without `grep`, all the constants of the module are taken, by their names.
  def test_all_constants_taken_from_a_module
    all = module_model.namespaces.fetch('Geometry::All')
    assert_equal module_model.namespaces.fetch('Geometry::Low').constants.map(&:name), all.constants.map(&:name)
    assert_includes all.constants.map(&:name), 'UNIT_METER'
    family = all.constants.first.family
    assert_equal 'Geometry::Low', family.source
    assert_equal '', family.prefix
    text = module_page('Geometry::All')
    assert_includes text, "### The constants of `Geometry::Low` (#{all.constants.size} constants)\n\n```ruby\n" \
                          "Low.constants.each { const_set(it, Low.const_get(it)) }\n```\n\n" \
                          "The constants of [`Geometry::Low`](Low.md), by their names.\n\n"
    assert_includes text, 'Defined in `lib/geometry.rb`, from the constants of [`Geometry::Low`](Low.md).'
    refute_includes text, 'Without a description'
  end

  # The members of a `Data.define` and of a `Struct.new` are described by the
  # comments of their own (`##` and `:attr_reader: NAME`), as the attributes
  # that the code does not define by an `attr_reader`.
  def test_descriptions_of_members
    source = <<~RUBY
      module Geometry
        # A pair of points.
        Segment = Data.define(:from, :to, :tag)

        class Segment
          ##
          # :attr_reader: from
          #
          # The point that it begins at,
          # a `Geometry::Point`.

          ##
          # :attr_reader: to
          # The point that it ends at.

          ##
          # The length.
          def length = 1

          ##
          # :attr_reader: color
          #
          # The color, which `method_missing` answers.

          def inner
            ##
            # :attr_reader: hidden
            #
            # Not a comment of the class.
          end
        end

        # A box.
        Box = Struct.new(:width) do
          ##
          # :attr_accessor: width
          #
          # The width.
        end
      end
    RUBY
    model = Doc.read(c_sources: {}, ruby_sources: { 'lib/geometry.rb' => source }, headers: {})
    segment = model.namespaces.fetch('Geometry::Segment')
    assert_equal %w[color from inner length tag to], segment.instance_methods.map(&:name)
    assert_equal "The point that it begins at,\na `Geometry::Point`.", segment.definitions.fetch([:instance_method, 'from']).doc
    assert_equal :member, segment.definitions.fetch([:instance_method, 'from']).origin
    assert_equal 'The point that it ends at.', segment.definitions.fetch([:instance_method, 'to']).doc
    assert_nil segment.definitions.fetch([:instance_method, 'tag']).doc
    assert_equal 'The length.', segment.definitions.fetch([:instance_method, 'length']).doc
    assert_equal 'The color, which `method_missing` answers.', segment.definitions.fetch([:instance_method, 'color']).doc
    assert_equal :attr_reader, segment.definitions.fetch([:instance_method, 'color']).origin
    box = model.namespaces.fetch('Geometry::Box')
    assert_equal %w[width width=], box.instance_methods.map(&:name)
    assert_equal ['The width.', 'The width.'], box.instance_methods.map(&:doc)
  end

  def test_forms_that_are_not_read
    source = "void Init_x(void) {\n  VALUE m = rb_define_module(\"M\");\n  rb_define_alias(m, \"a\", \"b\");\n}\n"
    error = assert_raises(NotImplementedError) { Doc.read(c_sources: { 'ext/x.c' => source }, ruby_sources: {}, headers: {}) }
    assert_equal 'ext/x.c:3: `rb_define_alias` is not read', error.message

    source = "void Init_x(void) {\n  VALUE m = rb_define_module(\"M\");\n  rb_define_method(m, name, f, 0);\n}\n"
    error = assert_raises(NotImplementedError) { Doc.read(c_sources: { 'ext/x.c' => source }, ruby_sources: {}, headers: {}) }
    assert_equal 'ext/x.c:3: the name of the method is not a string literal', error.message
  end

  C_INDEX = {
    'nk_point_x' => Doc::Target.new(page: 'c/naraku/point.md', anchor: 'nk_point_x', callable: true),
    'nk_point_raw' => Doc::Target.new(page: 'c/naraku/point.md', anchor: 'nk_point_raw', callable: true),
    'nk_point_distance' => Doc::Target.new(page: 'c/naraku/point.md', anchor: 'nk_point_distance', callable: true),
    'NK_UNIT' => Doc::Target.new(page: 'c/naraku/point.md', anchor: 'nk_unit_t', callable: false),
    'NK_AXES' => Doc::Target.new(page: 'c/naraku/point.md', anchor: 'nk_axes', callable: false),
  }.freeze

  def page(path)
    out = StringIO.new
    Doc::Writer.new(model, C_INDEX).write_page(out, path)
    out.string
  end

  def test_page
    text = page('Geometry::Point')
    assert_includes text, "# Geometry::Point\n\nA class, defined in `ext/point.c` and `lib/geometry.rb`.\n\nA point of the plane.\n"
    assert_equal %w[.origin .parse .zero #coordinates #distance #last #move #raw #scale #tag #tag= #x],
                 text.scan(/^### `([.#][^`]+)`$/).flatten
    assert_includes text, "```ruby\ndistance(other) -> float\ndistance(x, y) -> float\n```\n\n" \
                          'The distance to a point ([`nk_point_distance`](../../c/naraku/point.md#nk_point_distance)).'
    assert_includes text, 'In [`NK_UNIT`](../../c/naraku/point.md#nk_unit_t).'
    assert_includes text, 'Defined in `ext/point.c` (`point_x`). Calls [`nk_point_x`](../../c/naraku/point.md#nk_point_x).'
    assert_includes text, 'Defined in `lib/geometry.rb`. Calls [`nk_point_raw`](../../c/naraku/point.md#nk_point_raw) (through `_raw`).'
    assert_includes text, 'Raises [`Geometry::Point::Missing`](Point/Missing.md) without one.'
    assert_includes text, "```c\nrb_define_const(cPoint, \"AXES\", INT2FIX(NK_AXES));\n```\n\nThe number of the axes.\n\n" \
                          'Defined in `ext/point.c`, from [`NK_AXES`](../../c/naraku/point.md#nk_axes).'
    assert_includes text, "### The constants of `define_corner` (2 constants)\n"
    refute_match(/_raw\(|_hidden|secret|debug|internal|HIDDEN|_INTERNAL|A note for the developers/, text)
    assert_includes text, "## Without a description\n\n- `NAMES`\n- `.origin`\n- `.parse`\n- `.zero`\n- `#last`\n- `#move`\n- `#tag=`\n- `#x`\n"
  end

  def test_page_of_constants_of_a_list
    text = page('Geometry::Unit')
    assert_includes text, "### The constants of `DEFINE_UNIT` (2 constants)\n\n```c\nNK_UNITS(DEFINE_UNIT)\n```\n\n" \
                          "(No description.)\n\n`KILOMETER`,\n`METER`\n"
  end

  def test_page_of_a_hidden_class
    assert_raises(ArgumentError) { page('Geometry::Internal') }
  end

  def test_index
    out = StringIO.new
    Doc::Writer.new(model, {}).write_index(out)
    assert_includes out.string, "| [Geometry::Point](Geometry/Point.md) | 4 | 3 | 9 | 8 |\n"
    assert_includes out.string, '- [Geometry::Unit](Geometry/Unit.md): the module itself, the constants of `DEFINE_UNIT` (2 constants)'
    refute_includes out.string, 'Geometry::Internal'
  end

  # ---- The module of the C API: no descriptions, and the links to the C API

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
    'nk_point_t' => Doc::Target.new(page: 'c/naraku/point.md', anchor: 'nk_point_t', callable: false),
    'nk_point_origin' => Doc::Target.new(page: 'c/naraku/point.md', anchor: 'nk_point_', callable: false),
    **%w[METER KILOMETER MILE FOOT INCH].to_h { ["NK_UNIT_#{it}", Doc::Target.new(page: 'c/naraku/point.md', anchor: 'nk_unit_t', callable: false)] }
  ).freeze

  def c_api_model(source = C_API_SOURCE, ruby = '')
    Doc.read(c_sources: { 'ext/low.c' => source }, ruby_sources: { 'lib/geometry.rb' => ruby }, headers: {}, c_api: 'Geometry::Low')
  end

  def c_api_page(path, model = c_api_model, index = C_API_INDEX)
    out = StringIO.new
    Doc::Writer.new(model, index).write_page(out, path)
    out.string
  end

  # The page of the module of the C API has each function with the function
  # (or the type) of the C API of its name, and each constant with its
  # constant, the ones of one place of the C API together.
  def test_page_of_the_module_of_the_c_api
    assert_equal <<~MARKDOWN, c_api_page('Geometry::Low')
      <!-- #{Doc::NOTICE} -->

      # Geometry::Low

      A module, defined in `ext/low.c`.

      ## Modules and classes

      - [`Geometry::Low::Point`](Low/Point.md)

      ## Constants

      - `AXES`: [`NK_AXES`](../../c/naraku/point.md#nk_axes)

      ### `UNIT_*` (5 constants)

      - `UNIT_FOOT`: [`NK_UNIT_FOOT`](../../c/naraku/point.md#nk_unit_t)
      - `UNIT_INCH`: [`NK_UNIT_INCH`](../../c/naraku/point.md#nk_unit_t)
      - `UNIT_KILOMETER`: [`NK_UNIT_KILOMETER`](../../c/naraku/point.md#nk_unit_t)
      - `UNIT_METER`: [`NK_UNIT_METER`](../../c/naraku/point.md#nk_unit_t)
      - `UNIT_MILE`: [`NK_UNIT_MILE`](../../c/naraku/point.md#nk_unit_t)

      ## Class methods

      ### `.point_t`

      ```ruby
      point_t(point)
      ```

      [`nk_point_t`](../../c/naraku/point.md#nk_point_t)

      ### `.point_x`

      ```ruby
      point_x(point)
      ```

      [`nk_point_x`](../../c/naraku/point.md#nk_point_x)

    MARKDOWN
  end

  # A class in the module of the C API is of the type of its name, and its
  # constants of the variables of the type.
  def test_page_of_a_class_of_the_c_api
    assert_equal <<~MARKDOWN, c_api_page('Geometry::Low::Point')
      <!-- #{Doc::NOTICE} -->

      # Geometry::Low::Point

      A class, defined in `ext/low.c`.

      [`nk_point_t`](../../../c/naraku/point.md#nk_point_t)

      ## Constants

      - `ORIGIN`: [`nk_point_origin`](../../../c/naraku/point.md#nk_point_)

    MARKDOWN
  end

  # An item without its item of the C API is an error, not an item without a
  # link.
  def test_item_of_the_c_api_that_is_not_found
    {
      'nk_point_x' => 'Geometry::Low.point_x', 'nk_point_t' => 'Geometry::Low.point_t', 'NK_AXES' => 'Geometry::Low::AXES',
      'NK_UNIT_MILE' => 'Geometry::Low::UNIT_MILE'
    }.each do |name, item|
      error = assert_raises(NotImplementedError) { c_api_page('Geometry::Low', c_api_model, C_API_INDEX.except(name)) }
      assert_equal "the C API has no `#{name}`, for `#{item}`", error.message
    end
    error = assert_raises(NotImplementedError) { c_api_page('Geometry::Low::Point', c_api_model, C_API_INDEX.except('nk_point_t')) }
    assert_equal 'the C API has no `nk_point_t`, for `Geometry::Low::Point`', error.message
    error = assert_raises(NotImplementedError) { c_api_page('Geometry::Low::Point', c_api_model, C_API_INDEX.except('nk_point_origin')) }
    assert_equal 'the C API has no `nk_point_origin`, for `Geometry::Low::Point::ORIGIN`', error.message
    # A method of a class has no item of the C API.
    source = C_API_SOURCE.sub('rb_define_module_function(low, "point_x", low_point_x, 1);', 'rb_define_method(cPoint, "x", low_point_x, 0);')
                         .sub('low_point_x(VALUE self, VALUE point)', 'low_point_x(VALUE self)')
    assert_raises(NotImplementedError) { c_api_page('Geometry::Low::Point', c_api_model(source)) }
  end

  # A description in the module of the C API is an error, at its comment: of
  # the module, of a class, of a function, of a constant, of what defines
  # constants, and of a call of it.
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
      # The comment is at the line where the code was.
      line = C_API_SOURCE[0...C_API_SOURCE.index(code)].count("\n") + 1
      source = C_API_SOURCE.sub(code) { "/* A description. */\n#{code}" }
      error = assert_raises(NotImplementedError, code) { c_api_model(source) }
      assert_equal "ext/low.c:#{line}: a description in `Geometry::Low` (remove the comment: the page links to the C API)", error.message, code
      # Not in another module.
      assert Doc.read(c_sources: { 'ext/low.c' => source }, ruby_sources: {}, headers: {}, c_api: 'Geometry::Other')
    end
    # A comment that only has a signature is a description too.
    source = C_API_SOURCE.sub('static VALUE low_point_x') { "/*\n * call-seq:\n *   point_x(point) -> integer\n */\nstatic VALUE low_point_x" }
    assert_raises(NotImplementedError) { c_api_model(source) }
  end

  # The module of the C API and the classes in it are not counted as without
  # a description.
  def test_index_with_the_module_of_the_c_api
    ruby = "module Geometry\n  class Point\n    def x = 0\n  end\nend\n"
    out = StringIO.new
    Doc::Writer.new(c_api_model(C_API_SOURCE, ruby), {}).write_index(out)
    assert_includes out.string, "| [Geometry::Low](Geometry/Low.md) | 6 | 2 | 0 | 0 |\n"
    assert_includes out.string, "| [Geometry::Low::Point](Geometry/Low/Point.md) | 1 | 0 | 0 | 0 |\n"
    assert_includes out.string, "| [Geometry::Point](Geometry/Point.md) | 0 | 0 | 1 | 2 |\n"
    assert_includes out.string, "## Without a description\n\n- [Geometry](Geometry.md): the module itself\n" \
                                "- [Geometry::Point](Geometry/Point.md): the class itself, `#x`\n\n"
  end
end
