# frozen_string_literal: true

require 'fileutils'
require 'minitest/autorun'
require 'stringio'
require 'tmpdir'

require_relative '../../rakelib/generators/api_doc'

class ApiDocTest < Minitest::Test
  Doc = Generators::ApiDoc

  def self.clang? = system(Doc::CLANG, '--version', out: File::NULL, err: File::NULL)

  def setup
    skip "#{Doc::CLANG} is not found (the declarations of the headers are read with it)" unless ApiDocTest.clang?
  end

  def teardown
    Doc.read_headers_of(nil)
  end

  def with_headers(files)
    Dir.mktmpdir do |dir|
      files.each do |name, text|
        FileUtils.mkdir_p(File.dirname(File.join(dir, name)))
        File.write(File.join(dir, name), text)
      end
      Doc.read_headers_of(dir)
      yield
    end
  end

  TOP = <<~C
    /**
     * @file top.h
     */

    /**
     * @defgroup values Values
     * The values.
     */

    /** @defgroup calls Calls */

    #ifndef TOP_H
    #define TOP_H

    #include <naraku/common.h>
    #include <naraku/values.h>

    /**
     * Runs.
     * @group calls
     */
    int run(int value);

    #endif
  C

  OTHER = <<~C
    /**
     * @file other.h
     * @group calls
     */

    #ifndef OTHER_H
    #define OTHER_H

    #include <naraku/common.h>

    int stop(void);

    #endif
  C

  COMMON = <<~C
    /**
     * @file naraku/common.h
     * @group values
     */

    #ifndef NARAKU_COMMON_H
    #define NARAKU_COMMON_H

    /** A value. */
    typedef int value_t;

    #define VALUE_MAX 10

    #endif
  C

  VALUES = <<~C
    #ifndef NARAKU_VALUES_H
    #define NARAKU_VALUES_H

    #include <naraku/common.h>

    /**
     * Doubles.
     * @group values
     */
    value_t twice(value_t value);

    #endif
  C

  HEADERS = { 'top.h' => TOP, 'other.h' => OTHER, 'naraku/common.h' => COMMON, 'naraku/values.h' => VALUES }.freeze

  def test_groups_across_the_headers
    with_headers(HEADERS) do
      groups = Doc.groups
      assert_equal([%w[values Values top.h], %w[calls Calls top.h]], groups.map { [it.id, it.title, it.header] })
      assert_equal 'The values.', groups.first.intro
      assert_nil groups.last.intro
      assert_equal %w[value_t VALUE_MAX twice], groups.first.entries.map(&:name)
      assert_equal %w[stop run], groups.last.entries.map(&:name)
      assert_equal 'Runs.', groups.last.entries.last.doc
      assert_nil groups.last.entries.first.doc
    end
  end

  def test_top_level_headers_of_each_declaration
    with_headers(HEADERS) do
      entries = Doc.groups.flat_map(&:entries).to_h { [it.name, [it.file, it.headers]] }
      assert_equal ['naraku/common.h', %w[other.h top.h]], entries.fetch('value_t')
      assert_equal ['naraku/common.h', %w[other.h top.h]], entries.fetch('VALUE_MAX')
      assert_equal ['naraku/values.h', %w[top.h]], entries.fetch('twice')
      assert_equal ['other.h', %w[other.h]], entries.fetch('stop')
    end
  end

  def test_page_of_a_group
    with_headers(HEADERS) do
      out = StringIO.new
      Doc.group_page(out, 'values')
      assert_includes out.string, "# Values\n\nThe values.\n\n## `value_t`\n\n```c\ntypedef int value_t;\n```\n\nA value.\n\n" \
                                  "Use `#include <other.h>` or `#include <top.h>`; declared in `naraku/common.h`.\n"
      assert_includes out.string, "### `VALUE_MAX`\n\n```c\n#define VALUE_MAX 10\n```\n\n(No description.)\n"
      refute_includes out.string, 'without a description'
      out = StringIO.new
      Doc.index(out)
      assert_includes out.string, "| [Values](values.md) |  | `other.h`, `top.h` | 3 |\n| [Calls](calls.md) |  | `other.h`, `top.h` | 2 |\n"
      assert_equal(%w[values.md calls.md], Doc.group_ids.map { Doc.page_of(it) })
      assert_equal ['values.md', 'value_t'], Doc.targets.fetch('value_t').first(2)
      refute_includes out.string, 'without a description'
    end
  end

  def test_errors
    {
      VALUES.sub(" * @group values\n", '') => 'include/naraku/values.h: `twice` is in no group (write `@group ID` in its comment)',
      VALUES.sub('@group values', '@group nothing') => 'include/naraku/values.h: `twice` is in the group `nothing`, which is not declared',
    }.each do |values, message|
      with_headers(HEADERS.merge('naraku/values.h' => values)) do
        error = assert_raises(RuntimeError) { Doc.groups }
        assert_equal message, error.message
      end
    end
    with_headers(HEADERS.merge('other.h' => OTHER.sub('#include <naraku/common.h>', ''), 'naraku/unused.h' => "int unused(void);\n")) do
      error = assert_raises(RuntimeError) { Doc.groups }
      assert_equal 'no top-level header includes naraku/unused.h', error.message
    end
    with_headers(HEADERS.merge('top.h' => TOP.sub("/** @defgroup calls Calls */\n\n", "/** @defgroup calls Calls */\n"))) do
      error = assert_raises(RuntimeError) { Doc.groups }
      assert_match(/the comment of a @defgroup is followed by a declaration/, error.message)
    end
    with_headers(HEADERS.merge('other.h' => OTHER.sub("#endif\n", "/** @defgroup values Again */\n\n#endif\n"))) do
      error = assert_raises(RuntimeError) { Doc.groups }
      assert_equal 'the group `values` is declared twice', error.message
    end
  end

  SHAPES = <<~C
    /**
     * @file shapes.h
     * @group shapes
     */

    /** @defgroup shapes Shapes */

    /**
     * @defgroup shapes.points Points
     * The points.
     */

    /** @defgroup shapes.lines Lines */

    #ifndef SHAPES_H
    #define SHAPES_H

    /** @addtogroup shapes.points @{ */

    /** The kinds of the points. */
    typedef enum { POINT_PLAIN, POINT_MARKED } point_kind_t;

    /** A point. */
    typedef struct {
      point_kind_t kind;
      int x;
    } point_t;

    #define POINT_ORIGIN {0}

    /** Makes a point, which `point_free` frees. */
    point_t* point_new(int x);
    void point_free(point_t* point);
    int point_x(const point_t* point);
    /** @memberof point_t */
    int point_count(void);

    /** @} */

    /** @addtogroup shapes.lines @{ */

    typedef struct {
      point_t* from;
      point_t* to;
    } line_t;

    int line_length(const line_t* line);
    void line_move_point(const line_t* line, point_t* point);

    /** @} */

    int shapes_count(void);

    #endif
  C

  def page(id)
    out = StringIO.new
    Doc.group_page(out, id)
    out.string
  end

  def test_sections_of_types_and_subgroups
    with_headers('shapes.h' => SHAPES) do
      text = page('shapes')
      headings = [
        '# Shapes', '## `shapes_count`', '## Points', '### `point_t`', '#### `point_kind_t`', '#### `POINT_ORIGIN`', '#### `point_new`',
        '#### `point_free`', '#### `point_x`', '#### `point_count`', '## Lines', '### `line_t`', '#### `line_length`',
        '#### `line_move_point`'
      ]
      assert_equal headings, text.lines.grep(/\A#+ /).map(&:chomp)
      assert_includes text, "## Points\n\nThe points.\n\n### `point_t`\n\n" \
                            "Functions: [`point_new`](#point_new), [`point_free`](#point_free), [`point_x`](#point_x), [`point_count`](#point_count).\n"
      assert_includes text, 'Makes a point, which [`point_free`](#point_free) frees.'
      assert_includes text, "Used by: [`line_move_point`](#line_move_point).\n"
      assert_includes text, "} line_t;\n```\n\nTypes: [`point_t`](#point_t).\n"
      refute_includes text, 'Types: [`point_kind_t`]'
      index = StringIO.new
      Doc.index(index)
      assert_includes index.string, '| [Shapes](shapes.md) | [Points](shapes.md#points), [Lines](shapes.md#lines) | `shapes.h` | 11 |'
      assert_equal %w[shapes.md point_kind_t], Doc.targets.fetch('POINT_MARKED').first(2)
      assert_equal %w[shapes.md point_count], Doc.targets.fetch('point_count').first(2)
    end
  end

  def test_anchors_are_those_of_github
    require_relative '../../rakelib/doc_translations'
    with_headers('shapes.h' => SHAPES) do
      text = page('shapes')
      anchors = DocTranslations.anchors_of(text)
      Doc.targets.each_value { |page, anchor, _| assert_includes anchors, anchor if page == 'shapes.md' }
    end
  end

  def test_errors_of_the_sections
    {
      SHAPES.sub('/** @memberof point_t */', '/** @memberof circle_t */') =>
        'include/shapes.h: `point_count` is @memberof `circle_t`, not a type of the group `shapes`',
      SHAPES.sub('@defgroup shapes Shapes', '@defgroup shape Shapes') => 'the group `shapes.points` is in the group `shapes`, which is not declared',
      SHAPES.sub('@defgroup shapes.lines Lines',
                 '@defgroup shapes.lines.long Lines') => 'include/shapes.h: the group `shapes.lines.long` is of more than two levels',
      SHAPES.sub("int shapes_count(void);\n", "/** @addtogroup shapes.lines @{ */\n\nint shapes_count(void);\n") =>
        'include/shapes.h: @addtogroup shapes.lines without @}',
    }.each do |source, message|
      with_headers('shapes.h' => source) do
        error = assert_raises(RuntimeError) { page('shapes') }
        assert_equal message, error.message
      end
    end
  end

  def test_headings_go_one_level_deeper_at_most
    root = File.expand_path('../..', __dir__)
    Dir.glob('docs/api/c/**/*.md', base: root).each do |file|
      levels = File.read(File.join(root, file)).split(/^```.*?^```$/m).join.scan(/^(#+) /).map { it.first.size }
      levels.each_cons(2) { |a, b| assert_operator b, :<=, a + 1, "a heading of #{file} skips a level" }
    end
  end

  def test_links_of_the_documents_lead_to_headings
    require_relative '../../rakelib/doc_translations'
    root = File.expand_path('../..', __dir__)
    files = Dir.glob('docs/api/**/*.md', base: root)
    anchors = Hash.new { |cache, file| cache[file] = DocTranslations.anchors_of(File.read(File.join(root, file))) }
    failures = files.flat_map { DocTranslations.link_failures(root, it, File.read(File.join(root, it)), anchors) }
    assert_empty failures
  end

  def test_naraku_prism_h_has_only_the_declarations_for_prism
    entries = Doc.groups.flat_map(&:entries)
    from_prism = entries.select { it.headers.include?('naraku_prism.h') }.map(&:name)
    %w[nk_prism_parse_regexp nk_error_t nk_parser_options_t nk_parser_options_default nk_fragment_t nk_parse_light_encoding_t
       nk_case_fold_t nk_pattern_limits_t nk_scheme_t].each do |name|
      assert_includes from_prism, name
    end
    %w[nk_parse nk_parse_light nk_node_t nk_execution_settings_t nk_match_options_t nk_encoding_t nk_encoding_fold nk_pattern_new
       nk_match].each do |name|
      refute_includes from_prism, name
    end
    refute(entries.any? { it.headers.include?('naraku_prism.h') && %w[naraku/syntax.h naraku/encoding.h naraku/engine.h].include?(it.file) })
  end

  def test_every_public_header_is_in_the_groups
    files = Doc.groups.flat_map(&:entries).map(&:file).uniq
    assert_empty Doc.public_headers - files - ['naraku.h']
  end
end
