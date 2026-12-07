# frozen_string_literal: true

require 'minitest/autorun'
require 'stringio'

require_relative '../../rakelib/generators/ruby_api_doc'

# The generator of the documentation of the API of the Ruby extension
# (rakelib/generators/ruby_api_doc.rb), on small sources: the module of the
# C API (`Geometry::Low`) in C, and the API in Ruby.
class RubyApiDocTest < Minitest::Test
  Doc = Generators::RubyApiDoc

  # The functions of a module in C (`rb_define_module_function`), the calls
  # of a definer, and a macro of the same name in each file.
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

      static VALUE low_point_distance(int argc, VALUE* argv, VALUE self) {
        return nk_point_distance(get(self), "a, b)");
      }

      static VALUE low_point_move(int argc, VALUE* argv, VALUE self) {
        VALUE dx, dy, options;
        rb_scan_args(argc, argv, "11:", &dx, &dy, &options);
        return self;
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
        rb_define_module_function(low, "point_distance", low_point_distance, -1);
        rb_define_module_function(low, "point_move", low_point_move, -1);

        rb_define_const(low, "AXES", INT2FIX(NK_AXES));
        DEFINE_CONSTANT(NK_ZERO);
        DEFINE_CONSTANT(NK_UNIT_METER);
        DEFINE_CONSTANT(NK_UNIT_KILOMETER);
        NK_UNITS(DEFINE_SCALE)
        NK_MORE_UNITS(DEFINE_SCALE)
        define_point("NORTH_EAST", 1, 1);
        define_point("SOUTH_WEST", -1, -1);

        /* :nodoc: */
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

    module Geometry
      class Error < StandardError
      end

      # A pair of points.
      Segment = Data.define(:from, :to)

      class Segment
        def initialize(from:, to: from)
          super
        end

        def length = from.distance(to)
      end

      # A point of the plane.
      class Point
        class Missing < Error
        end

        # rubocop:disable Style/MutableConstant
        NAMES = %w[x y]
        # rubocop:enable Style/MutableConstant

        # The names of the hidden things.
        HIDDEN = %w[z].freeze
        private_constant :HIDDEN

        # The coordinates, as `[x, y]`.
        attr_reader :coordinates, :tag

        attr_writer :tag

        # The value at an index (`nk_point_raw`).
        #
        # Raises `Geometry::Point::Missing` without one.
        def raw(index, default = nil, *rest, key:, other: 1, **options, &block)
          Low.point_raw(self, index)
        end

        # :call-seq:
        #   scale(factor) -> point
        #   scale(factor,
        #         origin: nil) -> point
        #
        # A point `factor` times as far.
        #--
        # A note for the developers.
        #++
        # In `NK_UNIT`.
        def scale(*args) = self

        def size = [NAMES.size, Geometry::Low.point_x(self), Unknown.point_x(self)].max

        def _helper = 1

        def internal = 1 # :nodoc:

        def old = 1
        private :old

        private def helper = 1

        def self.parse(text) = new

        def self.cache = @cache
        private_class_method :cache

        class << self
          def zero = parse('0')

          private

          def build = new
        end

        private

        def later = 1

        public

        def last = 1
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

      class Internal # :nodoc:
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
    # The file that defines it first, and the ones of its entries.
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

  def test_signatures
    signature = ->(kind, name) { entry('Geometry::Point', kind, name).signature }
    assert_equal ['raw(index, default = nil, *rest, key:, other: 1, **options, &block)'], signature.call(:instance_method, 'raw')
    # The line continuing a signature keeps its indentation under it.
    assert_equal ['scale(factor) -> point', 'scale(factor,', '      origin: nil) -> point'],
                 signature.call(:instance_method, 'scale')
    assert_equal ['last'], signature.call(:instance_method, 'last')
    assert_equal ['tag=(value)'], signature.call(:instance_method, 'tag=')
    assert_equal ['parse(text)'], signature.call(:class_method, 'parse')
    # Of a function in C: the names of its parameters, or the ones that
    # `rb_scan_args` sets.
    signature = ->(name) { entry('Geometry::Low', :class_method, name).signature }
    assert_equal ['point_x(point)'], signature.call('point_x')
    # The type of the function is on the line before its name.
    assert_equal ['point_raw(point, index)'], signature.call('point_raw')
    assert_equal ['point_distance(*args)'], signature.call('point_distance')
    assert_equal ['point_move(dx, dy = nil, **options)'], signature.call('point_move')
  end

  def test_parameters
    expected = [%i[req index], %i[opt default], %i[rest rest], %i[keyreq key], %i[key other], %i[keyrest options], %i[block block]]
    assert_equal expected, entry('Geometry::Point', :instance_method, 'raw').parameters
    assert_nil entry('Geometry::Point', :instance_method, 'scale').parameters
    assert_equal 2, entry('Geometry::Low', :class_method, 'point_raw').arity
    assert_equal(-1, entry('Geometry::Low', :class_method, 'point_move').arity)
  end

  def test_initialize_is_new
    constructor = entry('Geometry::Segment', :class_method, 'new')
    assert_equal ['new(from:, to: from)'], constructor.signature
    assert_equal :initialize, constructor.origin
    assert_equal %w[new], namespace('Geometry::Segment').class_methods.map(&:name)
    assert_equal %w[from length to], namespace('Geometry::Segment').instance_methods.map(&:name)
    assert_equal :member, entry('Geometry::Segment', :instance_method, 'from').origin
  end

  def test_functions_of_a_module
    low = namespace('Geometry::Low')
    assert_equal %w[point_distance point_move point_raw point_x], low.class_methods.map(&:name)
    assert_empty low.instance_methods
    assert_equal [:c], low.class_methods.map(&:origin).uniq
  end

  def test_constants_of_definers
    low = namespace('Geometry::Low')
    assert_equal %w[AXES KILOMETER METER MILE UNIT_KILOMETER UNIT_METER ZERO], low.constants.map(&:name)
    families = low.constants.group_by { it.family&.definer }.transform_values { it.map(&:name) }
    # The calls of the lists of a definer are of one family.
    assert_equal({ nil => %w[AXES], 'DEFINE_SCALE' => %w[KILOMETER METER MILE], 'DEFINE_CONSTANT' => %w[UNIT_KILOMETER UNIT_METER ZERO] },
                 families)
    corners = namespace('Geometry::Low::Point').constants
    assert_equal %w[NORTH_EAST SOUTH_WEST], corners.map(&:name)
    assert_equal %w[define_point], corners.map { it.family.definer }.uniq
    # A macro is of its file.
    assert_equal %w[NK_AXES], namespace('Geometry::Low::Other').constants.map(&:name)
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
    assert_includes text, "### The constants `UNIT_*` of `Geometry::Low` (2 constants)\n\n```ruby\n" \
                          "Low.constants.grep(/\\AUNIT_/).each { const_set(it.to_s.delete_prefix('UNIT_'), Low.const_get(it)) }\n```\n\n" \
                          "The units of [`Geometry::Low`](Low.md), by their names without `UNIT_`.\n\n`KILOMETER`,\n`METER`\n\n" \
                          'Defined in `lib/geometry.rb`, from the constants `UNIT_*` of [`Geometry::Low`](Low.md).'
    refute_includes text, 'Without a description'
  end

  # Without `grep`, all the constants of the module are taken, by their names.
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

  # What C defines is of the module of the C API, or out of the documentation
  # (in a module or a class with `:nodoc:` in the comment before it): another
  # definition is an error, at its line. A module around the module of the C
  # API is defined on the way to it.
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
          /* :nodoc: */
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
    assert_equal ['run(value)'], model.namespaces.fetch('M::Internal').definitions.fetch([:class_method, 'run']).signature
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
    # Without a module of the C API, also the module around it.
    error = assert_raises(NotImplementedError) { read.call(source.call(''), nil) }
    assert_equal 'ext/x.c:8: `M` is defined in C, out of the module of the C API', error.message
  end

  # A constant of a class (`Error = Low::Error`) is another name of it: a
  # `class` of that name reopens it, a superclass of that name is it, and a
  # name of it in a description links to its page. A method of C in it is
  # described by a comment of Ruby (`##` and `:attr_reader: NAME`).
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
      module Geometry
        # The errors of `Geometry::Low`.
        Error = Low::Error

        # An error of the geometry.
        class Error
          ##
          # :attr_reader: code
          #
          # The code of the error.

          # The error of a code.
          def self.of(code) = new(code)
        end

        # An error of a point, a `Geometry::Error`.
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
    assert_equal [:c, 'The code of the error.'], [code.origin, code.doc]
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
    assert_includes text, "# Geometry::Point\n\nA class, defined in `lib/geometry.rb`.\n\nA point of the plane.\n"
    assert_includes text, "## Modules and classes\n\n- [`Geometry::Point::Missing`](Point/Missing.md)\n"
    assert_equal %w[.parse .zero #coordinates #last #raw #scale #size #tag #tag=], text.scan(/^### `([.#][^`]+)`$/).flatten
    assert_includes text, "```ruby\nscale(factor) -> point\nscale(factor,\n      origin: nil) -> point\n```\n\nA point `factor` times as far.\n" \
                          'In [`NK_UNIT`](../../c/naraku/point.md#nk_unit_t).'
    assert_includes text, 'The value at an index ([`nk_point_raw`](../../c/naraku/point.md#nk_point_raw)).'
    assert_includes text, 'Raises [`Geometry::Point::Missing`](Point/Missing.md) without one.'
    # The functions of the C API that a method calls, through the functions
    # of the module of the C API.
    assert_includes text, 'Defined in `lib/geometry.rb`. Calls [`nk_point_raw`](../../c/naraku/point.md#nk_point_raw) ' \
                          '(through [`Geometry::Low.point_raw`](Low.md#point_raw)).'
    assert_includes text, 'Defined in `lib/geometry.rb`. Calls [`nk_point_x`](../../c/naraku/point.md#nk_point_x) ' \
                          '(through [`Geometry::Low.point_x`](Low.md#point_x)).'
    assert_includes text, "### `NAMES`\n\n```ruby\nNAMES = %w[x y]\n```\n\n(No description.)\n\nDefined in `lib/geometry.rb`.\n"
    assert_includes text, "An attribute, defined in `lib/geometry.rb`.\n"
    refute_match(/_helper|old|helper|internal|HIDDEN|cache|build|later|A note for the developers/, text)
    assert_includes text, "## Without a description\n\n- `NAMES`\n- `.parse`\n- `.zero`\n- `#last`\n- `#size`\n- `#tag=`\n"
    assert_includes page('Geometry::Segment'), "A member, defined in `lib/geometry.rb`.\n"
    assert_includes page('Geometry::Segment'), "Defined in `lib/geometry.rb` (`initialize`).\n"
  end

  # The files of a module or a class are listed with commas.
  def test_page_of_a_module_of_files
    sources = %w[a b c].to_h { ["lib/#{it}.rb", "module M\n  #{it.upcase} = 0\nend\n"] }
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
    assert_includes out.string, "| [Geometry::Point](Geometry/Point.md) | 1 | 2 | 7 | 6 |\n"
    assert_includes out.string, "| [Geometry::Low](Geometry/Low.md) | 7 | 4 | 0 | 0 |\n"
    assert_includes out.string, '- [Geometry::Error](Geometry/Error.md): the class itself'
    refute_includes out.string, 'Geometry::Internal'
    refute_includes out.string, 'Geometry::Hidden'
    refute_includes out.string, '- [Geometry::Low'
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
    end
    # A comment that only has a signature is a description too.
    source = C_API_SOURCE.sub('static VALUE low_point_x') { "/*\n * call-seq:\n *   point_x(point) -> integer\n */\nstatic VALUE low_point_x" }
    assert_raises(NotImplementedError) { c_api_model(source) }
  end

  # `Error` of the module of the C API (`CLASS_OF_RUBY_IN_C_API`), which Ruby
  # reopens, has the page of a class of the API, with the descriptions of
  # Ruby, also of a method that C defines. Another class of the C API with a
  # method of Ruby is an error.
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
          class Error
            ##
            # :attr_reader: code
            #
            # The code of the error.

            # The error of a code.
            def self.from_code(code) = new(code.to_s)
          end
        end
      end
    RUBY
    page = c_api_page('Geometry::Low::Error', c_api_model(source, ruby))
    assert_includes page, "A class, a subclass of `StandardError`, defined in `ext/low.c` and `lib/geometry.rb`.\n\nAn error of the geometry.\n"
    assert_includes page, "### `.from_code`\n\n```ruby\nfrom_code(code)\n```\n\nThe error of a code.\n"
    assert_includes page, "### `#code`\n\n```ruby\ncode\n```\n\nThe code of the error.\n"
    refute_includes page, 'c/naraku/'
    # The other classes of the C API link to it, also with a method of Ruby.
    ruby = "module Geometry\n  module Low\n    class Point\n      def x = 0\n    end\n  end\nend\n"
    assert_raises(NotImplementedError) { c_api_page('Geometry::Low::Point', c_api_model(C_API_SOURCE, ruby)) }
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
