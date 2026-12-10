// Reads the tree of the parser as `Tree.of` in Ruby does, to make the same nodes.

#include <naraku/internal/compile.h>

#include <stdint.h>
#include <string.h>

#define STACK_FIRST 32

// The first items of a stack are in `first`, out of the arena.
static void
grow_stack(ink_compiler_t* compiler, ink_arena_t* arena, void** items, size_t* cap, void* first, size_t item_size) {
  if (*items == NULL) {
    *items = first;
    *cap = STACK_FIRST;
    return;
  }
  if (*items != first) {
    ink_compiler_grow(compiler, arena, items, cap, *cap + 1, item_size);
    return;
  }
  void* grown = ink_compiler_alloc(compiler, arena, 2 * STACK_FIRST * item_size);
  memcpy(grown, first, STACK_FIRST * item_size);
  *items = grown;
  *cap = 2 * STACK_FIRST;
}

typedef struct {
  const void** items;
  size_t len;
  size_t cap;
  const void* first[STACK_FIRST];
} pointer_stack_t;

static void push_pointer(ink_compiler_t* compiler, ink_arena_t* arena, pointer_stack_t* stack, const void* pointer) {
  if (stack->len == stack->cap) {
    void* items = (void*)stack->items;
    grow_stack(compiler, arena, &items, &stack->cap, (void*)stack->first, sizeof(stack->items[0]));
    stack->items = (const void**)items;
  }
  stack->items[stack->len++] = pointer;
}

// A written node and the number of its children.
typedef struct {
  const nk_node_t* node;
  size_t count;
} written_t;

typedef struct {
  written_t* items;
  size_t len;
  size_t cap;
} written_array_t;

static void push_written(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  written_array_t* array,
  const nk_node_t* node,
  size_t count
) {
  if (array->len == array->cap) {
    void* items = array->items;
    ink_compiler_grow(compiler, arena, &items, &array->cap, array->len + 1, sizeof(written_t));
    array->items = (written_t*)items;
  }
  array->items[array->len++] = (written_t){.node = node, .count = count};
}

static ink_u8_array_t* bytes_of(ink_compiler_t* compiler, ink_arena_t* arena, const nk_pbuf_t* pbuf) {
  size_t len = pbuf->bytes == NULL ? 0 : (size_t)(pbuf->bytes_end - pbuf->bytes);
  if (len == 0) {
    return ink_u8_array_new(compiler, arena);
  }
  void* items;
  ink_u8_array_t* bytes = ink_compiler_alloc_with_items(compiler, arena, sizeof(ink_u8_array_t), len, 1, &items);
  memcpy(items, pbuf->bytes, len);
  *bytes = (ink_u8_array_t){.items = (uint8_t*)items, .len = len, .cap = len};
  return bytes;
}

static ink_u32_array_t* capture_nums_of(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const ink_parser_t* parser,
  const nk_node_t* node,
  size_t count
) {
  if (count == 0) {
    return ink_u32_array_new(compiler, arena);
  }
  void* items;
  ink_u32_array_t* nums =
    ink_compiler_alloc_with_items(compiler, arena, sizeof(ink_u32_array_t), count, sizeof(uint32_t), &items);
  *nums = (ink_u32_array_t){.items = (uint32_t*)items, .len = 0, .cap = count};
  nk_error_t err = ink_node_get_resolved_capture_nums(parser, node, nums->items);
  if (err != NK_SUCCESS) {
    ink_compiler_throw(compiler, err);
  }
  nums->len = count;
  return nums;
}

// A node of one or two children returns them in `pair`, `NULL` for a missing one.
static const nk_node_t* const* children_of(const nk_node_t* node, const nk_node_t* pair[2], size_t* out_len) {
  pair[0] = NULL;
  pair[1] = NULL;
  *out_len = 1;
  switch (node->type) {
    case NK_NODE_TYPE_CONCAT:
      *out_len = ((const nk_concat_node_t*)node)->children_len;
      return (const nk_node_t* const*)((const nk_concat_node_t*)node)->children;
    case NK_NODE_TYPE_ALT:
      *out_len = ((const nk_alt_node_t*)node)->children_len;
      return (const nk_node_t* const*)((const nk_alt_node_t*)node)->children;
    case NK_NODE_TYPE_ASSERTION:
      pair[0] = ((const nk_assertion_node_t*)node)->child;
      break;
    case NK_NODE_TYPE_QUANTIFIER:
      pair[0] = ((const nk_quantifier_node_t*)node)->child;
      break;
    case NK_NODE_TYPE_CAPTURE:
      pair[0] = ((const nk_capture_node_t*)node)->child;
      break;
    case NK_NODE_TYPE_GROUP:
      pair[0] = ((const nk_group_node_t*)node)->child;
      break;
    case NK_NODE_TYPE_ATOMIC:
      pair[0] = ((const nk_atomic_node_t*)node)->child;
      break;
    case NK_NODE_TYPE_ABSENCE:
      pair[0] = ((const nk_absence_node_t*)node)->child;
      break;
    case NK_NODE_TYPE_CONDITIONAL:
      pair[0] = ((const nk_conditional_node_t*)node)->yes_child;
      pair[1] = ((const nk_conditional_node_t*)node)->no_child;
      *out_len = 2;
      break;
    default:
      *out_len = 0;
      break;
  }
  return pair;
}

// The defaults are those of `Tree.add_exprs`.
static ink_tree_class_expr_t
class_expr(nk_class_expr_type_t type, size_t span_offset, size_t span_length, ink_u8_array_t* name) {
  return (ink_tree_class_expr_t){
    .type = type,
    .subtree_end = 0,
    .code = 0,
    .is_positive = true,
    .is_ascii_only = false,
    .char_type = NK_CHAR_TYPE_WORD,
    .posix_class = NK_POSIX_CHAR_CLASS_ALNUM,
    .name = name,
    .name_offset = 0,
    .name_length = 0,
    .span_offset = span_offset,
    .span_length = span_length,
  };
}

static ink_tree_class_expr_t
range_end_of(ink_compiler_t* compiler, ink_arena_t* arena, const nk_class_expr_t* range, int end) {
  const nk_char_name_ref_t* name = end == 1 ? range->data.range.begin_name : range->data.range.end_name;
  if (name == NULL) {
    ink_tree_class_expr_t written = class_expr(NK_CLASS_EXPR_CODE, 0, 0, ink_u8_array_new(compiler, arena));
    written.code = end == 1 ? range->data.range.begin_code : range->data.range.end_code;
    return written;
  }
  ink_tree_class_expr_t written = class_expr(NK_CLASS_EXPR_CHAR_NAME, 0, 0, bytes_of(compiler, arena, &name->name_buf));
  written.name_offset = name->name_offset;
  written.name_length = name->name_length;
  return written;
}

static ink_tree_class_expr_t class_expr_of(ink_compiler_t* compiler, ink_arena_t* arena, const nk_class_expr_t* expr) {
  const nk_pbuf_t* name = NULL;
  const nk_pbuf_t empty = {0};
  switch (expr->type) {
    case NK_CLASS_EXPR_CHAR_PROP:
      name = &expr->data.char_prop.name_buf;
      break;
    case NK_CLASS_EXPR_CHAR_NAME:
      name = &expr->data.char_name.name_buf;
      break;
    default:
      name = &empty;
      break;
  }
  ink_tree_class_expr_t out =
    class_expr(expr->type, expr->span_offset, expr->span_length, bytes_of(compiler, arena, name));
  switch (expr->type) {
    case NK_CLASS_EXPR_CODE:
      out.code = expr->data.code.code;
      break;
    case NK_CLASS_EXPR_CHAR_TYPE:
      out.is_positive = expr->data.char_type.is_positive;
      out.is_ascii_only = expr->data.char_type.is_ascii_only;
      out.char_type = expr->data.char_type.char_type;
      break;
    case NK_CLASS_EXPR_POSIX_CLASS:
      out.is_positive = expr->data.posix_class.is_positive;
      out.is_ascii_only = expr->data.posix_class.is_ascii_only;
      out.posix_class = expr->data.posix_class.posix_class;
      break;
    case NK_CLASS_EXPR_CHAR_PROP:
      out.is_positive = expr->data.char_prop.is_positive;
      out.name_offset = expr->data.char_prop.name_offset;
      out.name_length = expr->data.char_prop.name_length;
      break;
    case NK_CLASS_EXPR_CHAR_NAME:
      out.name_offset = expr->data.char_name.name_offset;
      out.name_length = expr->data.char_name.name_length;
      break;
    default:
      break;
  }
  return out;
}

// Each item from `start` has the number of its children as its `subtree_end`.
static void close_subtrees(ink_tree_class_expr_array_t* exprs, size_t start) {
  for (size_t i = exprs->len; i-- > start;) {
    size_t child = i + 1;
    size_t count = exprs->items[i].subtree_end;
    for (size_t k = 0; k < count; k++) {
      child = exprs->items[child].subtree_end;
    }
    exprs->items[i].subtree_end = child;
  }
}

// `end` is 0 for the expression, or 1 or 2 for the first or the last end of a range.
typedef struct {
  const nk_class_expr_t* expr;
  int end;
} expr_item_t;

typedef struct {
  expr_item_t* items;
  size_t len;
  size_t cap;
  expr_item_t first[STACK_FIRST];
} expr_stack_t;

static void
push_expr(ink_compiler_t* compiler, ink_arena_t* arena, expr_stack_t* stack, const nk_class_expr_t* expr, int end) {
  if (stack->len == stack->cap) {
    void* items = stack->items;
    grow_stack(compiler, arena, &items, &stack->cap, stack->first, sizeof(expr_item_t));
    stack->items = (expr_item_t*)items;
  }
  stack->items[stack->len++] = (expr_item_t){.expr = expr, .end = end};
}

static bool
has_empty_string(ink_compiler_t* compiler, ink_arena_t* arena, const ink_tree_class_expr_array_t* exprs, size_t start) {
  size_t len = exprs->len - start;
  bool* empty = ink_compiler_alloc(compiler, arena, len * sizeof(bool));
  for (size_t i = exprs->len; i-- > start;) {
    const ink_tree_class_expr_t* expr = &exprs->items[i];
    size_t count = 0;
    size_t found = 0;
    bool first = false;
    for (size_t child = i + 1; child < expr->subtree_end; child = exprs->items[child].subtree_end) {
      if (count == 0) {
        first = empty[child - start];
      }
      count++;
      found += empty[child - start] ? 1 : 0;
    }
    switch (expr->type) {
      case NK_CLASS_EXPR_STRING:
        empty[i - start] = count == 0;
        break;
      case NK_CLASS_EXPR_UNION:
        empty[i - start] = found > 0;
        break;
      case NK_CLASS_EXPR_INTERSECTION:
        empty[i - start] = found == count;
        break;
      case NK_CLASS_EXPR_DIFFERENCE:
        empty[i - start] = first && found == 1;
        break;
      case NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE:
        empty[i - start] = found % 2 != 0;
        break;
      default:
        empty[i - start] = false;
        break;
    }
  }
  return empty[0];
}

// Adds `root` to `exprs` in pre-order, and returns the index of the first.
static size_t add_class_exprs(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const nk_class_expr_t* root,
  ink_tree_class_expr_array_t* exprs,
  bool* out_has_empty_string
) {
  size_t start = exprs->len;
  expr_stack_t stack;
  stack.items = NULL;
  stack.len = 0;
  stack.cap = 0;
  push_expr(compiler, arena, &stack, root, 0);
  while (stack.len > 0) {
    expr_item_t item = stack.items[--stack.len];
    ink_tree_class_expr_t written =
      item.end == 0 ? class_expr_of(compiler, arena, item.expr) : range_end_of(compiler, arena, item.expr, item.end);
    size_t count = 0;
    if (item.end == 0) {
      switch (item.expr->type) {
        case NK_CLASS_EXPR_RANGE:
          count = 2;
          push_expr(compiler, arena, &stack, item.expr, 2);
          push_expr(compiler, arena, &stack, item.expr, 1);
          break;
        case NK_CLASS_EXPR_STRING:
        case NK_CLASS_EXPR_UNION:
        case NK_CLASS_EXPR_INTERSECTION:
        case NK_CLASS_EXPR_DIFFERENCE:
        case NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE:
          count = item.expr->data.nary.children_len;
          for (size_t k = count; k-- > 0;) {
            push_expr(compiler, arena, &stack, item.expr->data.nary.children[k], 0);
          }
          break;
        case NK_CLASS_EXPR_COMPLEMENT:
          count = 1;
          push_expr(compiler, arena, &stack, item.expr->data.complement.child, 0);
          break;
        default:
          break;
      }
    }
    written.subtree_end = count;
    ink_tree_class_expr_array_push(compiler, arena, exprs, written);
  }
  close_subtrees(exprs, start);
  *out_has_empty_string = has_empty_string(compiler, arena, exprs, start);
  return start;
}

// A character type, property or name out of a class is a class item of its
// own; returns its index.
static size_t
add_item(ink_compiler_t* compiler, ink_arena_t* arena, const nk_node_t* node, ink_tree_class_expr_array_t* exprs) {
  const nk_pbuf_t empty = {0};
  const nk_pbuf_t* name = &empty;
  if (node->type == NK_NODE_TYPE_CHAR_PROP) {
    name = &((const nk_char_prop_node_t*)node)->name_buf;
  } else if (node->type == NK_NODE_TYPE_CHAR_NAME) {
    name = &((const nk_char_name_node_t*)node)->name.name_buf;
  }
  ink_tree_class_expr_t item =
    class_expr(NK_CLASS_EXPR_CODE, node->span_offset, node->span_length, bytes_of(compiler, arena, name));
  switch (node->type) {
    case NK_NODE_TYPE_CHAR_TYPE:
      item.type = NK_CLASS_EXPR_CHAR_TYPE;
      item.is_positive = ((const nk_char_type_node_t*)node)->is_positive;
      item.is_ascii_only = ((const nk_char_type_node_t*)node)->is_ascii_only;
      item.char_type = ((const nk_char_type_node_t*)node)->char_type;
      break;
    case NK_NODE_TYPE_CHAR_PROP:
      item.type = NK_CLASS_EXPR_CHAR_PROP;
      item.is_positive = ((const nk_char_prop_node_t*)node)->is_positive;
      item.name_offset = ((const nk_char_prop_node_t*)node)->name_offset;
      item.name_length = ((const nk_char_prop_node_t*)node)->name_length;
      break;
    default:
      item.type = NK_CLASS_EXPR_CHAR_NAME;
      item.name_offset = ((const nk_char_name_node_t*)node)->name.name_offset;
      item.name_length = ((const nk_char_name_node_t*)node)->name.name_length;
      break;
  }
  size_t index = exprs->len;
  item.subtree_end = index + 1;
  ink_tree_class_expr_array_push(compiler, arena, exprs, item);
  return index;
}

// A node without its end, with the defaults of `Tree.node_of`.
static ink_tree_node_t node_of(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const ink_parser_t* parser,
  const nk_node_t* node,
  ink_tree_class_expr_array_t* exprs
) {
  ink_tree_node_t item = {
    .type = node->type,
    .upper_bound = UINT64_MAX,
    .assertion_type = NK_ASSERTION_TYPE_BEGIN_OF_LINE,
    .case_fold = {.kind = NK_CASE_FOLD_FULL, .locale = NK_CASE_FOLD_LOCALE_NONE},
    .charset_mode = NK_CHARSET_COMPAT,
    .quantifier_type = NK_QUANTIFIER_TYPE_GREEDY,
    .span_offset = node->span_offset,
    .span_length = node->span_length,
  };
  const nk_pbuf_t empty = {0};
  const nk_char_settings_t* settings = NULL;
  item.buf =
    bytes_of(compiler, arena, node->type == NK_NODE_TYPE_LITERAL ? &((const nk_literal_node_t*)node)->buf : &empty);
  switch (node->type) {
    case NK_NODE_TYPE_BACK_REF:
      item.capture_nums =
        capture_nums_of(compiler, arena, parser, node, ((const nk_back_ref_node_t*)node)->resolved_capture_num_count);
      break;
    case NK_NODE_TYPE_CONDITIONAL:
      item.capture_nums = capture_nums_of(
        compiler,
        arena,
        parser,
        node,
        ((const nk_conditional_node_t*)node)->resolved_capture_num_count
      );
      break;
    default:
      item.capture_nums = ink_u32_array_new(compiler, arena);
      break;
  }
  switch (node->type) {
    case NK_NODE_TYPE_LITERAL:
      settings = &((const nk_literal_node_t*)node)->char_settings;
      break;
    case NK_NODE_TYPE_CHAR_CLASS:
      settings = &((const nk_char_class_node_t*)node)->char_settings;
      item.class_sets = ((const nk_char_class_node_t*)node)->class_sets;
      item.string_escapes = ((const nk_char_class_node_t*)node)->string_escapes;
      item.expr =
        add_class_exprs(compiler, arena, ((const nk_char_class_node_t*)node)->expr, exprs, &item.has_empty_string);
      break;
    case NK_NODE_TYPE_CHAR_TYPE:
      settings = &((const nk_char_type_node_t*)node)->char_settings;
      item.is_ascii_only = ((const nk_char_type_node_t*)node)->is_ascii_only;
      item.expr = add_item(compiler, arena, node, exprs);
      break;
    case NK_NODE_TYPE_CHAR_PROP:
      settings = &((const nk_char_prop_node_t*)node)->char_settings;
      item.class_sets = ((const nk_char_prop_node_t*)node)->class_sets;
      item.string_escapes = ((const nk_char_prop_node_t*)node)->string_escapes;
      item.expr = add_item(compiler, arena, node, exprs);
      break;
    case NK_NODE_TYPE_CHAR_NAME:
      settings = &((const nk_char_name_node_t*)node)->char_settings;
      item.string_escapes = ((const nk_char_name_node_t*)node)->string_escapes;
      item.expr = add_item(compiler, arena, node, exprs);
      break;
    case NK_NODE_TYPE_DOT:
      item.allows_newline = ((const nk_dot_node_t*)node)->allows_newline;
      break;
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
      item.charset_mode = ((const nk_grapheme_cluster_node_t*)node)->charset_mode;
      break;
    case NK_NODE_TYPE_BACK_REF:
      settings = &((const nk_back_ref_node_t*)node)->char_settings;
      item.has_depth = ((const nk_back_ref_node_t*)node)->has_depth;
      item.depth = ((const nk_back_ref_node_t*)node)->has_depth ? ((const nk_back_ref_node_t*)node)->depth : 0;
      break;
    case NK_NODE_TYPE_CALL:
      item.capture_num = ((const nk_call_node_t*)node)->resolved_capture_num;
      break;
    case NK_NODE_TYPE_ASSERTION:
      item.assertion_type = ((const nk_assertion_node_t*)node)->type;
      item.charset_mode = ((const nk_assertion_node_t*)node)->charset_mode;
      item.is_ascii_only = ((const nk_assertion_node_t*)node)->is_ascii_only;
      break;
    case NK_NODE_TYPE_QUANTIFIER:
      item.lower_bound = ((const nk_quantifier_node_t*)node)->min;
      item.upper_bound =
        ((const nk_quantifier_node_t*)node)->has_max ? ((const nk_quantifier_node_t*)node)->max : UINT64_MAX;
      item.quantifier_type = ((const nk_quantifier_node_t*)node)->type;
      break;
    case NK_NODE_TYPE_CAPTURE:
      item.capture_num = ((const nk_capture_node_t*)node)->capture_num;
      break;
    case NK_NODE_TYPE_CONDITIONAL:
      item.has_depth = ((const nk_conditional_node_t*)node)->has_depth;
      item.depth = ((const nk_conditional_node_t*)node)->has_depth ? ((const nk_conditional_node_t*)node)->depth : 0;
      break;
    default:
      break;
  }
  if (settings != NULL) {
    item.ignore_case = settings->ignore_case;
    item.case_fold = settings->case_fold;
    item.charset_mode = settings->charset_mode;
  }
  return item;
}

ink_tree_t*
ink_tree_of(ink_compiler_t* compiler, ink_arena_t* arena, const ink_parser_t* parser, const nk_node_t* root) {
  pointer_stack_t stack;
  stack.items = NULL;
  stack.len = 0;
  stack.cap = 0;
  written_array_t written = {0};
  push_pointer(compiler, arena, &stack, root);
  while (stack.len > 0) {
    const nk_node_t* node = (const nk_node_t*)stack.items[--stack.len];
    const nk_node_t* pair[2];
    size_t len;
    const nk_node_t* const* children = children_of(node, pair, &len);
    size_t count = 0;
    for (size_t k = len; k-- > 0;) {
      if (children[k] != NULL) {
        push_pointer(compiler, arena, &stack, children[k]);
        count++;
      }
    }
    push_written(compiler, arena, &written, node, count);
  }
  void* items;
  ink_tree_node_array_t* nodes = ink_compiler_alloc_with_items(
    compiler,
    arena,
    sizeof(ink_tree_node_array_t),
    written.len,
    sizeof(ink_tree_node_t),
    &items
  );
  *nodes = (ink_tree_node_array_t){.items = (ink_tree_node_t*)items, .len = 0, .cap = written.len};
  ink_tree_class_expr_array_t* exprs = ink_tree_class_expr_array_new(compiler, arena);
  for (size_t i = 0; i < written.len; i++) {
    nodes->items[i] = node_of(compiler, arena, parser, written.items[i].node, exprs);
  }
  nodes->len = written.len;
  for (size_t i = nodes->len; i-- > 0;) {
    size_t child = i + 1;
    for (size_t k = 0; k < written.items[i].count; k++) {
      child = nodes->items[child].subtree_end;
    }
    nodes->items[i].subtree_end = child;
  }
  ink_tree_t* tree = ink_compiler_alloc(compiler, arena, sizeof(ink_tree_t));
  *tree = (ink_tree_t){0};
  ink_tree_init(compiler, arena, tree, nodes, exprs);
  return tree;
}
