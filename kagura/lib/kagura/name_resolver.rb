# frozen_string_literal: true

module Kagura
  # Resolves the names that the parser leaves in the tree, when a pattern is
  # compiled (see `Names`):
  #
  # - `\p{...}` becomes a property of characters (`char_prop`), or of
  #   strings (`string_prop`), by its number (see `Resolved`).
  # - `\N{...}` out of a class becomes a literal of its characters (of a
  #   named character sequence, all of them), joined to the literals next to
  #   it of the same settings (an escape does not cut a run of literals). In a
  #   class, it becomes a code, or a string (a named character sequence).
  # - A string in a class (`\u{61 62}`, `\q{ab}`) becomes the codes of its
  #   characters, a name in it giving all the characters it names.
  # - An end of a range given by `\N{...}` must be one character, and the
  #   ends must be in order.
  #
  # The switches that decide what a name may be are those of the node that
  # has it (the place): a named character sequence needs `(*string_escapes)`,
  # and a property of strings both `(*string_escapes)` and `(*class_sets)`.
  class NameResolver
    def initialize(enc)
      @enc = enc
    end

    def resolve(node)
      return nil if node.nil?

      case node.type
      when :char_prop then resolve_prop(node)
      when :char_name then literal_of(node)
      when :char_class then node.with(expr: resolve_expr(node.expr, node))
      when :concat then join_literals(node.with(children: node.children.map { resolve(it) }))
      when :alt then node.with(children: node.children.map { resolve(it) })
      when :assertion, :quantifier, :capture, :group, :atomic, :absence then node.with(child: resolve(node.child))
      when :conditional then node.with(yes_child: resolve(node.yes_child), no_child: resolve(node.no_child))
      else node
      end
    end

    private

    # The property of `\p{...}` (`written`, a node or an item of a class), by
    # its name, at the place `place`: `[:char, char_prop]` or `[:string,
    # string_prop]`.
    def prop(written, place)
      names(written) do
        Names.prop(@enc, place.charset_mode, written.name, string_escapes: place.string_escapes, class_sets: place.class_sets)
      end
    end

    # A node of `\p{...}`.
    def resolve_prop(node)
      kind, number = prop(node, node)
      fields = {
        span_offset: node.span_offset, span_length: node.span_length, ignore_case: node.ignore_case,
        case_fold: node.case_fold, charset_mode: node.charset_mode, is_positive: node.is_positive
      }
      if kind == :char
        Resolved::CharProp.new(**fields, class_sets: node.class_sets, char_prop: number)
      else
        Resolved::StringProp.new(**fields, string_prop: number)
      end
    end

    # An item of `\p{...}` of the class `place`.
    def resolve_prop_item(expr, place)
      kind, number = prop(expr, place)
      fields = { span_offset: expr.span_offset, span_length: expr.span_length, is_positive: expr.is_positive }
      kind == :char ? Resolved::CharPropItem.new(**fields, char_prop: number) : Resolved::StringPropItem.new(**fields, string_prop: number)
    end

    def literal_of(node)
      _, codes = char_name(node, node)
      Naraku::Node::Literal.new(
        span_offset: node.span_offset, span_length: node.span_length, buf: codes.map { @enc.encode(it) }.join.b,
        ignore_case: node.ignore_case, case_fold: node.case_fold, charset_mode: node.charset_mode
      )
    end

    # The characters of `\N{...}` (`written`) at the place `place`: `[:char,
    # [code]]` or `[:sequence, codes]`.
    def char_name(written, place)
      names(written) { Names.char_name(@enc, place.charset_mode, written.name, string_escapes: place.string_escapes) }
    end

    # An expression of the class `place`.
    def resolve_expr(expr, place)
      case expr.type
      when :char_prop then resolve_prop_item(expr, place)
      when :char_name
        kind, codes = char_name(expr, place)
        span = { span_offset: expr.span_offset, span_length: expr.span_length }
        kind == :char ? Naraku::ClassExpr::Code.new(**span, code: codes[0]) : Resolved::StringItem.new(**span, codes:)
      when :string
        codes = expr.children.flat_map { it.type == :code ? [it.code] : char_name(it, place)[1] }
        Resolved::StringItem.new(span_offset: expr.span_offset, span_length: expr.span_length, codes:)
      when :range then resolve_range(expr, place)
      when :complement then expr.with(child: resolve_expr(expr.child, place))
      when :union, :intersection, :difference, :symmetric_difference
        expr.with(children: expr.children.map { resolve_expr(it, place) })
      else expr
      end
    end

    def resolve_range(expr, place)
      begin_code = expr.begin_name ? range_end(expr.begin_name, begin_name_span(expr), place) : expr.begin_code
      end_code = expr.end_name ? range_end(expr.end_name, end_name_span(expr), place) : expr.end_code
      raise PatternError.new(Naraku::ErrorCode::CHAR_CLASS_RANGE_OUT_OF_ORDER, expr.span_offset, expr.span_length) if begin_code > end_code

      expr.with(begin_code:, end_code:)
    end

    # An end of a range given by a name: one character (a named character
    # sequence is a string, which is not an end of a range).
    def range_end(name, span, place)
      kind, codes = names_at(span) { Names.char_name(@enc, place.charset_mode, name, string_escapes: place.string_escapes) }
      raise PatternError.new(Naraku::ErrorCode::INVALID_CHAR_CLASS_RANGE, *span) unless kind == :char

      codes[0]
    end

    # Joins the literals next to each other of the same settings. A
    # concatenation left with one child becomes it.
    def join_literals(concat)
      children = concat.children.each_with_object([]) do |child, joined|
        last = joined.last
        if last && last.type == :literal && child.type == :literal && same_settings?(last, child)
          joined[-1] = last.with(buf: last.buf.b + child.buf.b, span_length: child.span_offset + child.span_length - last.span_offset)
        else
          joined << child
        end
      end
      children.size == 1 ? children[0] : concat.with(children:)
    end

    def same_settings?(a, b)
      a.ignore_case == b.ignore_case && a.case_fold == b.case_fold && a.charset_mode == b.charset_mode
    end

    # Runs a lookup of `Names` for the escape `written`, with the span of its
    # name for an error.
    def names(written, &)
      names_at(name_span(written), &)
    end

    def names_at(span)
      yield
    rescue Names::Unresolved => e
      raise PatternError.new(e.error_code, *span)
    end

    # The span of the name of `\N{...}` or `\p{...}`, as written, as the
    # parser gives it (also for a name alone in `\q{...}`).
    def name_span(written) = [written.name_offset, written.name_length]

    def begin_name_span(range) = [range.begin_name_offset, range.begin_name_length]

    def end_name_span(range) = [range.end_name_offset, range.end_name_length]
  end
end
