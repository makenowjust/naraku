# frozen_string_literal: true

module Kagura
  # A set of characters and sequences of characters under `(*class_sets)`: a
  # character class, a property (`\p{...}`, `\P{...}`) or a property of
  # strings (`\p{RGI_Emoji}`).
  #
  # Under `i`, each item is closed by the case folding before the set
  # operations: an item has every character and every sequence whose case
  # folding is the case folding of one of its members. The items defined as
  # ASCII (`\w` under `a`, `[:ascii:]`, ...) are closed as the others. The
  # sets are then sets of the case foldings (the keys), and the operations
  # work on the keys. Without `i`, the key of a character or a sequence is
  # itself.
  #
  # The set reads a character, a sequence of two or more characters, or the
  # empty string (`\q{}`), whose key is in the set. The longer sequences are
  # tried first (in characters), then a character, then the empty string.
  #
  # A complement of a set that may have a sequence of characters, or the
  # empty string, is an error of the pattern, at the span of the complement.
  class ClassSet
    def initialize(node, sets)
      @sets = sets
      @mode = node[:charset_mode]
      @case_fold = node[:case_fold]
      @ignore_case = node[:is_ignore_case]
      @expr = expression(node)
      @string_keys = {}
      check_complements(@expr)
      @sequence_keys = sequence_candidates.select { member?(@expr, it, single: false) }.uniq
    end

    # The key of a character or a sequence of characters (`codes`).
    def key(codes)
      @ignore_case ? codes.flat_map { @sets.fold(it, @case_fold, @mode) } : codes
    end

    # Whether the set has the character `code`.
    def single?(code)
      !code.nil? && member?(@expr, key([code]), single: true)
    end

    # The keys of the sequences of two or more characters, and of the empty
    # string, the set reads.
    attr_reader :sequence_keys

    private

    def expression(node)
      case node[:type]
      when :char_class then node[:expr]
      when :string_prop
        item = { type: :string_prop, string_prop: node[:string_prop], is_positive: true }
        node[:is_positive] == false ? complement_of(item, node) : item
      when :char_prop
        item = { type: :char_prop, char_prop: node[:char_prop], is_positive: true }
        node[:is_positive] ? item : complement_of(item, node)
      end
    end

    # The keys of two or more codes that a sequence of characters may have
    # and the set may have, and the key of the empty string (no codes):
    # those of the strings written in the class, and, under the full case
    # folding, those of the characters whose case folding is two or more
    # codes. A key of one code is of a character.
    def sequence_candidates
      candidates = strings_in(@expr).map { key(it) }
      candidates.concat(@sets.multi_folds(@case_fold, @mode).values) if @ignore_case && !@case_fold.simple?
      candidates.reject { it.size == 1 }
    end

    def strings_in(expr)
      case expr[:type]
      when :string then [expr[:codes]]
      when :string_prop then prop_strings(expr[:string_prop])
      when :union, :intersection, :difference, :symmetric_difference then expr[:children].flat_map { strings_in(it) }
      when :complement then strings_in(expr[:child])
      else []
      end
    end

    def prop_strings(string_prop)
      @sets.string_prop_strings(string_prop, @mode)
    end

    # A negated item: `\W`, `[:^alpha:]`, `\P{...}` (also of a property of
    # strings).
    def negated_item?(expr)
      %i[char_type posix_class char_prop string_prop].include?(expr[:type]) && expr[:is_positive] == false
    end

    # The complement of `child`, written at the span of `written`.
    def complement_of(child, written)
      { type: :complement, span_offset: written[:span_offset], span_length: written[:span_length], child: }
    end

    # A complement of a set that has a sequence of characters (a string
    # written in it, or, under `i`, a sequence whose case folding is the
    # case folding of a character of it, as `ss` of `ß`), or the empty
    # string, is an error of the pattern.
    def check_complements(expr)
      return check_complements(complement_of(expr.merge(is_positive: true), expr)) if negated_item?(expr)

      case expr[:type]
      when :complement
        if sequence_candidates.any? { member?(expr[:child], it, single: false) }
          raise PatternError.new(Naraku::ErrorCode::COMPLEMENT_OF_STRINGS, expr[:span_offset], expr[:span_length])
        end

        check_complements(expr[:child])
      when :union, :intersection, :difference, :symmetric_difference
        expr[:children].each { check_complements(it) }
      end
    end

    # The characters whose key is `k` (none for the empty string).
    def chars_of(k)
      return [] if k.empty?
      return k.size == 1 ? [k[0]] : [] unless @ignore_case

      chars = @sets.unfold_exact(k, @case_fold, @mode)
      chars += [k[0]] if k.size == 1 && @sets.fold(k[0], @case_fold, @mode) == k
      chars
    end

    # Whether the key `k` is in the expression. `single` tells whether the
    # key is of one character of the string, or of a sequence of two or more.
    # A complement has the characters whose keys are not in its operand; a
    # complement does not read a sequence.
    def member?(expr, k, single:)
      # A negated item (`\W`, `[:^alpha:]`, `\P{...}`) is the complement of
      # the positive one.
      return member?(complement_of(expr.merge(is_positive: true), expr), k, single:) if negated_item?(expr)

      case expr[:type]
      when :code then k == key([expr[:code]])
      when :range then chars_of(k).any? { it.between?(expr[:begin_code], expr[:end_code]) }
      when :char_type
        chars_of(k).any? do |c|
          @sets.char_type?(c, expr[:char_type], expr[:is_ascii_only], expr[:is_positive], @mode)
        end
      when :posix_class
        chars_of(k).any? do |c|
          @sets.posix_class?(c, expr[:posix_class], expr[:is_ascii_only], expr[:is_positive], @mode)
        end
      when :char_prop then chars_of(k).any? { @sets.has?(it, expr[:char_prop], @mode) == expr[:is_positive] }
      when :string then k == key(expr[:codes])
      when :string_prop
        (@string_keys[expr[:string_prop]] ||= prop_strings(expr[:string_prop]).to_h { [key(it), true] }).key?(k)
      when :union then expr[:children].any? { member?(it, k, single:) }
      when :intersection then expr[:children].all? { member?(it, k, single:) }
      when :difference
        first, *rest = expr[:children]
        member?(first, k, single:) && rest.none? { member?(it, k, single:) }
      when :symmetric_difference then expr[:children].count { member?(it, k, single:) }.odd?
      when :complement then single && !member?(expr[:child], k, single:)
      else raise NotImplementedError, "class item #{expr[:type]}"
      end
    end
  end
end
