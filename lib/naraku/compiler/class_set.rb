# frozen_string_literal: true

module Naraku
  class Compiler
    # A set of characters and sequences of characters under `(*class_sets)`:
    # a character class, or a property (`\p{...}`, `\P{...}`, also of
    # strings, as `\p{RGI_Emoji}`) out of a class.
    #
    # Under `i`, each item is closed by the case folding before the set
    # operations: an item has every character and every sequence whose case
    # folding is the case folding of one of its members, the items defined as
    # ASCII as the others. The sets are then sets of the case foldings (the
    # keys), and the operations work on the keys. Without `i`, the key of a
    # character or a sequence is itself.
    #
    # The set reads a character (`singles`), or a sequence of two or more
    # characters whose key is one of `sequences`. A complement of a set that
    # may have a sequence is an error of the pattern, at the span of the
    # complement.
    class ClassSet # :nodoc:
      # `NK_ERR_COMPLEMENT_OF_STRINGS`.
      ERR_COMPLEMENT_OF_STRINGS = 426

      NEGATABLE_ITEMS = %i[char_type posix_class char_prop].freeze

      # The characters the set reads, as code ranges.
      attr_reader :singles

      # The keys of two codes or more of the sequences the set reads, the
      # longer first.
      attr_reader :sequences

      def initialize(node, enc, names, char_sets, folds, errors)
        @enc = enc
        @names = names
        @char_sets = char_sets
        @folds = folds
        @errors = errors
        @mode = node[:charset_mode]
        @case_fold = node[:case_fold]
        @string_escapes = node[:string_escapes]
        @ignore_case = node[:is_ignore_case]
        @expr = expression(node)
        @candidates = candidates(@expr)
        check_complements(@expr)
        @singles = singles_of(@expr)
        @sequences = @candidates.select { member?(@expr, it) }.each_with_index.sort_by { |k, i| [-k.size, i] }.map(&:first)
      end

      private

      # The expression of the set, with the items made sets: `:ranges` (the
      # codes as written) or `:strings` (arrays of codes), and the negated
      # items made complements of the positive ones.
      def expression(node)
        case node[:type]
        when :char_class then item(node[:expr])
        when :char_prop then item(node)
        else raise ArgumentError, "not a set: #{node[:type]}"
        end
      end

      def item(expr)
        negated = NEGATABLE_ITEMS.include?(expr[:type]) && expr[:is_positive] == false
        return complement_of(item(expr.merge(is_positive: true)), expr) if negated

        case expr[:type]
        when :code then ranges([[expr[:code], expr[:code]]])
        when :range then ranges(@char_sets.range(expr, @mode, @string_escapes))
        when :char_type then ranges(@char_sets.named(expr[:char_type], expr[:is_ascii_only], true, @mode))
        when :posix_class then ranges(@char_sets.named(expr[:posix_class], expr[:is_ascii_only], true, @mode))
        when :char_prop
          kind, number = @names.prop(expr, @mode, true, @string_escapes)
          kind == :char ? ranges(@char_sets.prop(number, @mode)) : strings(@enc.string_prop_strings(number, mode: @mode))
        when :char_name
          kind, codes = @names.char_name(expr, @mode, @string_escapes)
          kind == :char ? ranges([[codes[0], codes[0]]]) : strings([codes])
        when :complement then complement_of(item(expr[:child]), expr)
        when :union, :intersection, :difference, :symmetric_difference
          { type: expr[:type], children: expr[:children].map { item(it) } }
        else raise NotImplementedError, "class item #{expr[:type]}"
        end
      end

      def ranges(codes) = { type: :ranges, ranges: codes }
      def strings(list) = { type: :strings, strings: list, keys: list.to_set { key(it) } }

      def complement_of(child, written)
        { type: :complement, span_offset: written[:span_offset], span_length: written[:span_length], child: }
      end

      # The key of a character or a sequence of characters (`codes`).
      def key(codes)
        @ignore_case ? codes.flat_map { @folds.fold(it, @case_fold, @mode) } : codes
      end

      # The keys of two codes or more that a sequence of characters may have
      # and the set may have: those of the strings written in the set, and,
      # under the full case folding, those of the characters whose case
      # folding is two or more codes.
      def candidates(expr)
        list = strings_in(expr).map { key(it) }
        list.concat(@folds.multi_folds(@case_fold, @mode).values) if @ignore_case && !@case_fold.simple?
        list.select { it.size >= 2 }.uniq
      end

      def strings_in(expr)
        case expr[:type]
        when :strings then expr[:strings]
        when :complement then strings_in(expr[:child])
        when :ranges then []
        else expr[:children].flat_map { strings_in(it) }
        end
      end

      # A complement of a set that has a sequence of characters (a string
      # written in it, or, under `i`, a sequence whose case folding is the
      # case folding of a character of it, as `ss` of `ß`) is an error of the
      # pattern.
      def check_complements(expr)
        case expr[:type]
        when :complement
          has_sequence = @candidates.any? { member?(expr[:child], it) }
          @errors.raise_at(ERR_COMPLEMENT_OF_STRINGS, expr[:span_offset], expr[:span_length]) if has_sequence
          check_complements(expr[:child])
        when :union, :intersection, :difference, :symmetric_difference
          expr[:children].each { check_complements(it) }
        end
      end

      # Whether the key `k` of a sequence is in the expression. A complement
      # does not read a sequence.
      def member?(expr, k)
        case expr[:type]
        when :ranges then chars_of(k).any? { CodeRanges.include?(expr[:ranges], it) }
        when :strings then expr[:keys].include?(k)
        when :union then expr[:children].any? { member?(it, k) }
        when :intersection then expr[:children].all? { member?(it, k) }
        when :difference
          first, *rest = expr[:children]
          member?(first, k) && rest.none? { member?(it, k) }
        when :symmetric_difference then expr[:children].count { member?(it, k) }.odd?
        when :complement then false
        end
      end

      # The characters whose key is `k`.
      def chars_of(k)
        return k.size == 1 ? [k[0]] : [] unless @ignore_case

        @folds.folding_to(k, @case_fold, @mode)
      end

      # The characters of the expression: the characters whose key is in it.
      # Under `i`, each item has the characters whose keys are those of its
      # members (it is closed), and so has each set made from them.
      def singles_of(expr)
        case expr[:type]
        when :ranges then @ignore_case ? close(expr[:ranges]) : expr[:ranges]
        when :strings
          codes = expr[:keys].flat_map { chars_of(it) }
          CodeRanges.normalize(codes.map { [it, it] })
        when :union then expr[:children].map { singles_of(it) }.reduce { |a, b| CodeRanges.union(a, b) }
        when :intersection then expr[:children].map { singles_of(it) }.reduce { |a, b| CodeRanges.intersection(a, b) }
        when :difference
          first, *rest = expr[:children].map { singles_of(it) }
          rest.reduce(first) { |a, b| CodeRanges.difference(a, b) }
        when :symmetric_difference
          expr[:children].map { singles_of(it) }.reduce do |a, b|
            CodeRanges.union(CodeRanges.difference(a, b), CodeRanges.difference(b, a))
          end
        when :complement then CodeRanges.complement(singles_of(expr[:child]))
        end
      end

      # The characters whose key is that of a character of `ranges`.
      def close(ranges)
        added = []
        @folds.classes(@case_fold, @mode).each do |codes|
          next unless codes.any? { CodeRanges.include?(ranges, it) }

          added.concat(codes.map { [it, it] })
        end
        CodeRanges.union(ranges, added)
      end
    end
  end
end
