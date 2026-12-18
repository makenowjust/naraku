# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'minitest/autorun'
require 'tmpdir'
require_relative '../../rakelib/doc_translations'

class DocTranslationsTest < Minitest::Test
  JA = <<~MD
    # 大文字・小文字の「区別」

    ## 文字列のitem (`(*string_escapes)`)

    [節](./sub/b.md#節-1)、[上](#大文字小文字の区別)、[README](../../../README.md)、[外](https://example.com/#x)

    > **テストケース**: `first`
    > * `/a/ =~ "a"` => MATCH `[(0, 1)]`
    > * `/b/ =~ "a"` => NO MATCH

    > **テストケース**: `second`
    > * `/c/ =~ "c"` => MATCH `[(0, 1)]`

    ```
    > * `/d/ =~ "d"` => NO MATCH
    [コード](./none.md)
    ```
  MD

  EN = <<~MD
    # Case-insensitive matching

    ## Items of strings (`(*string_escapes)`)

    [Section](./sub/b.md#節-1), [above](#case-insensitive-matching), [README](../../../README.md), `[code](./none.md)`

    > **Test case**: `first`
    > * `/a/ =~ "a"` => MATCH `[(0, 1)]`
    > * `/b/ =~ "a"` => NO MATCH

    > **Test case**: `second`
    > * `/c/ =~ "c"` => MATCH `[(0, 1)]`
  MD

  JA_B = <<~MD
    # 節

    # 節

    [戻る](../a.md#文字列のitem-string_escapes)
  MD

  EN_B = <<~MD
    # 節

    # 節

    [Back](../a.md#items-of-strings-string_escapes)
  MD

  def write(root, files)
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), text)
    end
  end

  def read(root, path) = File.read(File.join(root, path))

  def with_docs(files = {})
    Dir.mktmpdir do |root|
      write(root, {
        'README.md' => "# Naraku\n",
        'docs/ja/spec/a.md' => JA,
        'docs/en/spec/a.md' => EN,
        'docs/ja/spec/sub/b.md' => JA_B,
        'docs/en/spec/sub/b.md' => EN_B,
      }.merge(files).compact)
      yield root
    end
  end

  def stamp_all(root)
    DocTranslations.stamp(root, 'docs/ja/spec/a.md')
    DocTranslations.stamp(root, 'docs/en/spec/sub/b.md')
  end

  def test_stamped_pairs_are_in_sync
    with_docs do |root|
      assert_equal %w[docs/ja/spec/a.md docs/en/spec/a.md], DocTranslations.stamp(root, 'docs/ja/spec/a.md')
      assert_equal %w[docs/en/spec/sub/b.md docs/ja/spec/sub/b.md], DocTranslations.stamp(root, 'docs/en/spec/sub/b.md')
      assert_equal [], DocTranslations.check(root)
    end
  end

  def test_stamp_writes_the_frontmatter
    with_docs do |root|
      DocTranslations.stamp(root, File.join(root, 'docs/en/spec/a.md'))
      assert_equal "---\ntranslation: ../../en/spec/a.md\ntranslation_sha256: #{Digest::SHA256.hexdigest(EN)}\n---\n#{JA}",
                   read(root, 'docs/ja/spec/a.md')
      assert_equal "---\ntranslation: ../../ja/spec/a.md\ntranslation_sha256: #{Digest::SHA256.hexdigest(JA)}\n---\n#{EN}",
                   read(root, 'docs/en/spec/a.md')
    end
  end

  def test_stamp_keeps_the_other_fields
    ja = "---\ntitle: A\ntranslation_sha256: 0\n---\n#{JA}"
    with_docs('docs/ja/spec/a.md' => ja) do |root|
      DocTranslations.stamp(root, 'docs/ja/spec/a.md')
      assert_equal "---\ntitle: A\ntranslation_sha256: #{Digest::SHA256.hexdigest(EN)}\ntranslation: ../../en/spec/a.md\n---\n#{JA}",
                   read(root, 'docs/ja/spec/a.md')
    end
  end

  def test_stamp_rejects_a_file_without_its_partner_or_outside_the_docs
    with_docs('docs/en/spec/sub/b.md' => nil) do |root|
      error = assert_raises(DocTranslations::Error) { DocTranslations.stamp(root, 'docs/ja/spec/sub/b.md') }
      assert_equal 'docs/en/spec/sub/b.md: missing', error.message
      error = assert_raises(DocTranslations::Error) { DocTranslations.stamp(root, 'README.md') }
      assert_equal 'README.md: not a Markdown file of docs/ja or docs/en', error.message
    end
  end

  def test_missing_partners_and_frontmatter
    with_docs('docs/en/spec/sub/b.md' => nil, 'docs/en/spec/c.md' => "# C\n") do |root|
      DocTranslations.stamp(root, 'docs/ja/spec/a.md')
      assert_equal [
        'docs/en/spec/a.md:9: the link `./sub/b.md#節-1` leads to no file',
        'docs/ja/spec/c.md: missing (the translation of docs/en/spec/c.md)',
        'docs/en/spec/sub/b.md: missing (the translation of docs/ja/spec/sub/b.md)',
      ], DocTranslations.check(root)
    end
  end

  def test_frontmatter_without_the_fields
    with_docs do |root|
      stamp_all(root)
      write(root, 'docs/ja/spec/sub/b.md' => "---\ntranslation: ../en/spec/sub/b.md\n---\n#{JA_B}")
      assert_equal [
        'docs/ja/spec/sub/b.md: `translation` is `../en/spec/sub/b.md`, not `../../../en/spec/sub/b.md`',
        'docs/ja/spec/sub/b.md: no `translation_sha256` in the frontmatter',
      ], DocTranslations.check(root)
      write(root, 'docs/ja/spec/sub/b.md' => JA_B)
      assert_equal [
        'docs/ja/spec/sub/b.md: no `translation: ../../../en/spec/sub/b.md` in the frontmatter',
        'docs/ja/spec/sub/b.md: no `translation_sha256` in the frontmatter',
      ], DocTranslations.check(root)
    end
  end

  def test_changed_body
    with_docs do |root|
      stamp_all(root)
      write(root, 'docs/ja/spec/a.md' => read(root, 'docs/ja/spec/a.md').sub('文字列のitem', '文字列のitem。'))
      assert_equal [
        'docs/en/spec/a.md: `translation_sha256` is not the SHA-256 of the body of docs/ja/spec/a.md, which has changed',
      ], DocTranslations.check(root)
    end
  end

  def test_different_test_cases
    en = EN.sub('`second`', '`third`').sub('=> NO MATCH', '=>  NO MATCH')
    with_docs('docs/en/spec/a.md' => en) do |root|
      stamp_all(root)
      assert_equal [
        'docs/en/spec/a.md: no test case `second` of docs/ja/spec/a.md',
        'docs/en/spec/a.md: the test case `third` is not in docs/ja/spec/a.md',
        [
          'docs/en/spec/a.md: the lines of the test case `first` differ from docs/ja/spec/a.md:',
          '  - > * `/b/ =~ "a"` => NO MATCH',
          '  + > * `/b/ =~ "a"` =>  NO MATCH',
        ].join("\n"),
      ], DocTranslations.check(root)
    end
  end

  def test_test_cases_in_another_order
    en = EN.sub(%r{(> \* `/a.*\n)(> \* `/b.*\n)}) { "#{Regexp.last_match(2)}#{Regexp.last_match(1)}" }
    with_docs('docs/en/spec/a.md' => en) do |root|
      stamp_all(root)
      assert_equal [
        "docs/en/spec/a.md: the lines of the test case `first` differ from docs/ja/spec/a.md:\n  (in another order)",
      ], DocTranslations.check(root)
    end
  end

  def test_broken_links
    ja_b = "#{JA_B}\n[1](../a.md#文字列のitem)、[2](./none.md)、[3](../../../none.md#x)、[4](#節-2)、[5](../../../../../x.md)\n"
    with_docs('docs/ja/spec/sub/b.md' => ja_b) do |root|
      stamp_all(root)
      assert_equal [
        'docs/ja/spec/sub/b.md:11: the link `../a.md#文字列のitem` leads to no heading of docs/ja/spec/a.md',
        'docs/ja/spec/sub/b.md:11: the link `./none.md` leads to no file',
        'docs/ja/spec/sub/b.md:11: the link `../../../none.md#x` leads to no file',
        'docs/ja/spec/sub/b.md:11: the link `#節-2` leads to no heading of docs/ja/spec/sub/b.md',
        'docs/ja/spec/sub/b.md:11: the link `../../../../../x.md` leads out of the repository',
      ], DocTranslations.check(root)
    end
  end

  def test_line_numbers_of_links_count_the_frontmatter
    with_docs do |root|
      stamp_all(root)
      write(root, 'docs/en/spec/sub/b.md' => read(root, 'docs/en/spec/sub/b.md').sub('#items-of', '#item-of'))
      assert_equal [
        'docs/en/spec/sub/b.md:9: the link `../a.md#item-of-strings-string_escapes` leads to no heading of docs/en/spec/a.md',
        'docs/ja/spec/sub/b.md: `translation_sha256` is not the SHA-256 of the body of docs/en/spec/sub/b.md, which has changed',
      ], DocTranslations.check(root)
    end
  end

  def test_anchors
    text = <<~MD
      # 大文字・小文字の「区別」 (`(?i)`)
      ## Case_Folding *and* __Ä__ [link](./x.md) <b>tag</b> ##
      ### 範囲、否定、集合演算
      ```
      # コメント
      ```
      ## 範囲、否定、集合演算
      #not a heading
      ## \\*escaped\\_ snake_case
    MD
    assert_equal [
      '大文字小文字の区別-i', 'case_folding-and-ä-link-tag', '範囲否定集合演算', '範囲否定集合演算-1', 'escaped_-snake_case'
    ], DocTranslations.anchors_of(text)
  end
end
