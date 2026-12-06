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
end
