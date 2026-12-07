# frozen_string_literal: true

module Kagura
  # A set of characters and sequences of characters under `(*class_sets)`.
  #
  # Under `i`, each item is closed by the case folding before the set
  # operations, the items defined as ASCII as the others: the sets are sets of
  # the case foldings (the keys), and the operations work on the keys.
  #
  # A complement of a set that may have a sequence of characters, or the
  # empty string, is an error.
  class ClassSet
    def initialize(node, sets)
      @sets = sets
      @mode = node.charset_mode
      @case_fold = node.case_fold
      @ignore_case = node.ignore_case?
      @expr = expression(node)
      @string_keys = {}
      check_complements(@expr)
      @sequence_keys = sequence_candidates.select { member?(@expr, it, single: false) }.uniq
    end

    def key(codes)
      @ignore_case ? codes.flat_map { @sets.fold(it, @case_fold, @mode) } : codes
    end

    def single?(code)
      !code.nil? && member?(@expr, key([code]), single: true)
    end

    attr_reader :sequence_keys

    private

    def expression(node)
      case node.type
      when :char_class then node.expr
      when :string_prop, :char_prop
        item = node.with(positive?: true)
        node.positive? ? item : complement_of(item, node)
      end
    end

    # Under the full case folding, a character whose case folding is two or
    # more codes is a candidate too.
    def sequence_candidates
      candidates = strings_in(@expr).map { key(it) }
      candidates.concat(@sets.multi_folds(@case_fold, @mode).values) if @ignore_case && !@case_fold.simple?
      candidates.reject { it.size == 1 }
    end

    def strings_in(expr)
      case expr.type
      when :string then [expr.codes]
      when :string_prop then prop_strings(expr.string_prop)
      when :union, :intersection, :difference, :symmetric_difference then expr.children.flat_map { strings_in(it) }
      when :complement then strings_in(expr.child)
      else []
      end
    end

    def prop_strings(string_prop)
      @sets.string_prop_strings(string_prop, @mode)
    end

    def negated_item?(expr)
      %i[char_type posix_class char_prop string_prop].include?(expr.type) && !expr.positive?
    end

    def complement_of(child, written)
      Naraku::ClassExpr::Complement.new(span_offset: written.span_offset, span_length: written.span_length, child:)
    end

    def check_complements(expr)
      return check_complements(complement_of(expr.with(positive?: true), expr)) if negated_item?(expr)

      case expr.type
      when :complement
        if sequence_candidates.any? { member?(expr.child, it, single: false) }
          raise PatternError.new(Naraku::ErrorCode::COMPLEMENT_OF_STRINGS, expr.span_offset, expr.span_length)
        end

        check_complements(expr.child)
      when :union, :intersection, :difference, :symmetric_difference
        expr.children.each { check_complements(it) }
      end
    end

    def chars_of(k)
      return [] if k.empty?
      return k.size == 1 ? [k[0]] : [] unless @ignore_case

      chars = @sets.unfold_exact(k, @case_fold, @mode)
      chars += [k[0]] if k.size == 1 && @sets.fold(k[0], @case_fold, @mode) == k
      chars
    end

    # A complement does not read a sequence.
    def member?(expr, k, single:)
      return member?(complement_of(expr.with(positive?: true), expr), k, single:) if negated_item?(expr)

      case expr.type
      when :code then k == key([expr.code])
      when :range then chars_of(k).any? { it.between?(expr.begin_code, expr.end_code) }
      when :char_type
        chars_of(k).any? do |c|
          @sets.char_type?(c, expr.char_type, expr.ascii_only?, expr.positive?, @mode)
        end
      when :posix_class
        chars_of(k).any? do |c|
          @sets.posix_class?(c, expr.posix_class, expr.ascii_only?, expr.positive?, @mode)
        end
      when :char_prop then chars_of(k).any? { @sets.has?(it, expr.char_prop, @mode) == expr.positive? }
      when :string then k == key(expr.codes)
      when :string_prop
        (@string_keys[expr.string_prop] ||= prop_strings(expr.string_prop).to_h { [key(it), true] }).key?(k)
      when :union then expr.children.any? { member?(it, k, single:) }
      when :intersection then expr.children.all? { member?(it, k, single:) }
      when :difference
        first, *rest = expr.children
        member?(first, k, single:) && rest.none? { member?(it, k, single:) }
      when :symmetric_difference then expr.children.count { member?(it, k, single:) }.odd?
      when :complement then single && !member?(expr.child, k, single:)
      else raise NotImplementedError, "class item #{expr.type}"
      end
    end
  end
end
