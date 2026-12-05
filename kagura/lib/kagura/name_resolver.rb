# frozen_string_literal: true

module Kagura
  # Resolves the names that the parser leaves in the tree, when a pattern is
  # compiled (see `Names`):
  #
  # - `\p{...}` becomes a property of characters (`char_prop`), or of
  #   strings (`type: :string_prop`).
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
      # The length of `}` (and of `\`, `x`, `{`) in the encoding.
      @unit = enc.encode(0x7D).bytesize
    end

    def resolve(node)
      return nil if node.nil?

      case node[:type]
      when :char_prop then resolve_prop(node, node)
      when :char_name then literal_of(node)
      when :char_class then node.merge(expr: resolve_expr(node[:expr], node))
      when :concat then join_literals(node.merge(children: node[:children].map { resolve(it) }))
      else
        resolved = node.dup
        %i[child yes_child no_child].each { resolved[it] = resolve(node[it]) if node.key?(it) }
        resolved[:children] = node[:children].map { resolve(it) } if node.key?(:children)
        resolved
      end
    end

    private

    # A node or a class item of `\p{...}`, by its name, at the place `place`.
    def resolve_prop(item, place)
      kind, number = names(item) do
        Names.prop(@enc, place[:charset_mode], item[:name], string_escapes: place[:string_escapes], class_sets: place[:class_sets])
      end
      kind == :char ? item.merge(char_prop: number) : item.merge(type: :string_prop, string_prop: number)
    end

    def literal_of(node)
      _, codes = char_name(node, node)
      {
        type: :literal, span_offset: node[:span_offset], span_length: node[:span_length],
        buf: codes.map { @enc.encode(it) }.join.b,
        is_ignore_case: node[:is_ignore_case], case_fold: node[:case_fold], charset_mode: node[:charset_mode]
      }
    end

    # The characters of `\N{...}` (`written`) at the place `place`: `[:char,
    # [code]]` or `[:sequence, codes]`.
    def char_name(written, place)
      names(written) { Names.char_name(@enc, place[:charset_mode], written[:name], string_escapes: place[:string_escapes]) }
    end

    # An expression of the class `place`.
    def resolve_expr(expr, place)
      case expr[:type]
      when :char_prop then resolve_prop(expr, place)
      when :char_name
        kind, codes = char_name(expr, place)
        kind == :char ? expr.merge(type: :code, code: codes[0]) : expr.merge(type: :string, codes:)
      when :string
        codes = expr[:children].flat_map { it[:type] == :code ? [it[:code]] : char_name(it, place)[1] }
        expr.except(:children).merge(codes:)
      when :range then resolve_range(expr, place)
      when :complement then expr.merge(child: resolve_expr(expr[:child], place))
      when :union, :intersection, :difference, :symmetric_difference
        expr.merge(children: expr[:children].map { resolve_expr(it, place) })
      else expr
      end
    end

    def resolve_range(expr, place)
      begin_code = expr[:begin_name] ? range_end(expr[:begin_name], begin_name_span(expr), place) : expr[:begin_code]
      end_code = expr[:end_name] ? range_end(expr[:end_name], end_name_span(expr), place) : expr[:end_code]
      raise PatternError.new(Naraku::ErrorCode::CHAR_CLASS_RANGE_OUT_OF_ORDER, expr[:span_offset], expr[:span_length]) if begin_code > end_code

      expr.merge(begin_code:, end_code:)
    end

    # An end of a range given by a name: one character (a named character
    # sequence is a string, which is not an end of a range).
    def range_end(name, span, place)
      kind, codes = names_at(span) { Names.char_name(@enc, place[:charset_mode], name, string_escapes: place[:string_escapes]) }
      raise PatternError.new(Naraku::ErrorCode::INVALID_CHAR_CLASS_RANGE, *span) unless kind == :char

      codes[0]
    end

    # Joins the literals next to each other of the same settings. A
    # concatenation left with one child becomes it.
    def join_literals(concat)
      children = concat[:children].each_with_object([]) do |child, joined|
        last = joined.last
        if last && last[:type] == :literal && child[:type] == :literal && same_settings?(last, child)
          joined[-1] = last.merge(
            buf: last[:buf].b + child[:buf].b,
            span_length: child[:span_offset] + child[:span_length] - last[:span_offset]
          )
        else
          joined << child
        end
      end
      children.size == 1 ? children[0] : concat.merge(children:)
    end

    def same_settings?(a, b)
      %i[is_ignore_case case_fold charset_mode].all? { a[it] == b[it] }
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

    # The span of the name of `\p{...}` or `\N{...}`: the name ends before the
    # closing brace of the escape. A name alone in `\q{...}` spans
    # `\q{\N{name}}` (four units more than `\N{name}`), and its name ends
    # before the two closing braces.
    def name_span(written)
      length = written[:name].bytesize
      braces = written[:span_length] - length == 8 * @unit ? 2 : 1
      name_end = written[:span_offset] + written[:span_length] - (braces * @unit)
      [name_end - length, length]
    end

    # The name of the beginning of a range starts after `\N{`.
    def begin_name_span(range)
      [range[:span_offset] + (3 * @unit), range[:begin_name].bytesize]
    end

    def end_name_span(range)
      length = range[:end_name].bytesize
      [range[:span_offset] + range[:span_length] - @unit - length, length]
    end
  end
end
