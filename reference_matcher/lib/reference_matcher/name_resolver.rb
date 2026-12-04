# frozen_string_literal: true

module ReferenceMatcher
  # Resolves the names that the parser leaves in the tree, when a pattern is
  # compiled (see `Names`):
  #
  # - `\p{...}` becomes a property of characters (`char_prop`), or of
  #   strings (`type: :string_prop`).
  # - `\x{...}` out of a class becomes a literal of its characters, joined to
  #   the literals next to it of the same settings (an escape does not cut a
  #   run of literals). In a class, it becomes a code, or a string (a named
  #   character sequence).
  # - An end of a range given by `\x{...}` must be one character, and the
  #   ends must be in order.
  class NameResolver
    # The error codes of the ranges (`NK_ERR_*` of `naraku_error.h`).
    ERR_INVALID_CHAR_CLASS_RANGE = 421
    ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER = 422

    def initialize(enc)
      @enc = enc
      # The length of `}` (and of `\`, `x`, `{`) in the encoding.
      @unit = enc.encode(0x7D).bytesize
    end

    def resolve(node)
      return nil if node.nil?

      case node[:type]
      when :char_prop then resolve_prop(node, node, node[:charset_mode], node[:class_sets])
      when :char_name then literal_of(node)
      when :char_class then node.merge(expr: resolve_expr(node[:expr], node[:charset_mode], node[:class_sets]))
      when :concat then join_literals(node.merge(children: node[:children].map { resolve(it) }))
      else
        resolved = node.dup
        %i[child yes_child no_child].each { resolved[it] = resolve(node[it]) if node.key?(it) }
        resolved[:children] = node[:children].map { resolve(it) } if node.key?(:children)
        resolved
      end
    end

    private

    # A node or a class item of `\p{...}`, by its name (`written` has the span
    # of the escape).
    def resolve_prop(item, written, mode, class_sets)
      kind, number = names(written) { Names.prop(@enc, mode, class_sets, item[:name]) }
      kind == :char ? item.merge(char_prop: number) : item.merge(type: :string_prop, string_prop: number)
    end

    def literal_of(node)
      _, codes = names(node) { Names.char_name(@enc, node[:charset_mode], node[:class_sets], node[:name]) }
      {
        type: :literal, span_offset: node[:span_offset], span_length: node[:span_length],
        buf: codes.map { @enc.encode(it) }.join.b,
        is_ignore_case: node[:is_ignore_case], fold_flags: node[:fold_flags], charset_mode: node[:charset_mode]
      }
    end

    def resolve_expr(expr, mode, class_sets)
      case expr[:type]
      when :char_prop then resolve_prop(expr, expr, mode, class_sets)
      when :char_name
        kind, codes = names(expr) { Names.char_name(@enc, mode, class_sets, expr[:name]) }
        kind == :char ? expr.merge(type: :code, code: codes[0]) : expr.merge(type: :string, codes:)
      when :range then resolve_range(expr, mode, class_sets)
      when :complement then expr.merge(child: resolve_expr(expr[:child], mode, class_sets))
      when :union, :intersection, :difference, :symmetric_difference
        expr.merge(children: expr[:children].map { resolve_expr(it, mode, class_sets) })
      else expr
      end
    end

    def resolve_range(expr, mode, class_sets)
      begin_code = expr[:begin_name] ? range_end(expr[:begin_name], begin_name_span(expr), mode, class_sets) : expr[:begin_code]
      end_code = expr[:end_name] ? range_end(expr[:end_name], end_name_span(expr), mode, class_sets) : expr[:end_code]
      raise PatternError.new(ERR_CHAR_CLASS_RANGE_OUT_OF_ORDER, expr[:span_offset], expr[:span_length]) if begin_code > end_code

      expr.merge(begin_code:, end_code:)
    end

    # An end of a range given by a name: one character.
    def range_end(name, span, mode, class_sets)
      kind, codes = names_at(span) { Names.char_name(@enc, mode, class_sets, name) }
      raise PatternError.new(ERR_INVALID_CHAR_CLASS_RANGE, *span) unless kind == :char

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
      %i[is_ignore_case fold_flags charset_mode].all? { a[it] == b[it] }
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

    # The span of the name of `\p{...}` or `\x{...}`: the name ends before the
    # closing brace of the escape.
    def name_span(written)
      name_end = written[:span_offset] + written[:span_length] - @unit
      length = written[:name].bytesize
      [name_end - length, length]
    end

    # The name of the beginning of a range starts after `\x{`.
    def begin_name_span(range)
      [range[:span_offset] + (3 * @unit), range[:begin_name].bytesize]
    end

    def end_name_span(range)
      length = range[:end_name].bytesize
      [range[:span_offset] + range[:span_length] - @unit - length, length]
    end
  end
end
