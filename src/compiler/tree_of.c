// Reads the tree of the parser as `Tree.of` in Ruby does, to make the same nodes.

#include <naraku/internal/compile.h>

#include <stdint.h>
#include <string.h>

#define STACK_FIRST 32

// The first items of a stack are in `first`, out of the arena.
static nk_error_t
grow_stack(ink_compiler_t* compiler, ink_arena_t* arena, void** items, size_t* cap, void* first, size_t item_size) {
  if (*items == NULL) {
    *items = first;
    *cap = STACK_FIRST;
    return NK_SUCCESS;
  }
  if (*items != first) {
    return ink_compiler_grow(compiler, arena, items, cap, *cap + 1, item_size);
  }
  void* grown;
  nk_error_t err = ink_compiler_alloc(compiler, arena, 2 * STACK_FIRST * item_size, &grown);
  if (err != NK_SUCCESS) {
    return err;
  }
  memcpy(grown, first, STACK_FIRST * item_size);
  *items = grown;
  *cap = 2 * STACK_FIRST;
  return NK_SUCCESS;
}

typedef struct {
  const void** items;
  size_t len;
  size_t cap;
  const void* first[STACK_FIRST];
} pointer_stack_t;

static nk_error_t
push_pointer(ink_compiler_t* compiler, ink_arena_t* arena, pointer_stack_t* stack, const void* pointer) {
  if (stack->len == stack->cap) {
    void* items = (void*)stack->items;
    nk_error_t err = grow_stack(compiler, arena, &items, &stack->cap, (void*)stack->first, sizeof(stack->items[0]));
    if (err != NK_SUCCESS) {
      return err;
    }
    stack->items = (const void**)items;
  }
  stack->items[stack->len++] = pointer;
  return NK_SUCCESS;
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

static nk_error_t push_written(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  written_array_t* array,
  const nk_node_t* node,
  size_t count
) {
  if (array->len == array->cap) {
    void* items = array->items;
    nk_error_t err = ink_compiler_grow(compiler, arena, &items, &array->cap, array->len + 1, sizeof(written_t));
    if (err != NK_SUCCESS) {
      return err;
    }
    array->items = (written_t*)items;
  }
  array->items[array->len++] = (written_t){.node = node, .count = count};
  return NK_SUCCESS;
}

static nk_error_t
bytes_of(ink_compiler_t* compiler, ink_arena_t* arena, const nk_pbuf_t* pbuf, ink_u8_array_t** out_bytes) {
  size_t len = pbuf->bytes == NULL ? 0 : (size_t)(pbuf->bytes_end - pbuf->bytes);
  if (len == 0) {
    return ink_u8_array_new(compiler, arena, out_bytes);
  }
  void* array;
  void* items;
  nk_error_t err = ink_compiler_alloc_with_items(compiler, arena, sizeof(ink_u8_array_t), len, 1, &array, &items);
  if (err != NK_SUCCESS) {
    return err;
  }
  memcpy(items, pbuf->bytes, len);
  *out_bytes = (ink_u8_array_t*)array;
  **out_bytes = (ink_u8_array_t){.items = (uint8_t*)items, .len = len, .cap = len};
  return NK_SUCCESS;
}

static nk_error_t capture_nums_of(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const ink_parser_t* parser,
  const nk_node_t* node,
  size_t count,
  ink_u32_array_t** out_nums
) {
  if (count == 0) {
    return ink_u32_array_new(compiler, arena, out_nums);
  }
  void* array;
  void* items;
  nk_error_t err =
    ink_compiler_alloc_with_items(compiler, arena, sizeof(ink_u32_array_t), count, sizeof(uint32_t), &array, &items);
  if (err != NK_SUCCESS) {
    return err;
  }
  *out_nums = (ink_u32_array_t*)array;
  **out_nums = (ink_u32_array_t){.items = (uint32_t*)items, .len = 0, .cap = count};
  err = ink_node_get_resolved_capture_nums(parser, node, (*out_nums)->items);
  if (err != NK_SUCCESS) {
    return err;
  }
  (*out_nums)->len = count;
  return NK_SUCCESS;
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

static nk_error_t range_end_of(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const nk_class_expr_t* range,
  int end,
  ink_tree_class_expr_t* out
) {
  const nk_char_name_ref_t* name = end == 1 ? range->data.range.begin_name : range->data.range.end_name;
  ink_u8_array_t* bytes;
  nk_error_t err =
    name == NULL ? ink_u8_array_new(compiler, arena, &bytes) : bytes_of(compiler, arena, &name->name_buf, &bytes);
  if (err != NK_SUCCESS) {
    return err;
  }
  if (name == NULL) {
    *out = class_expr(NK_CLASS_EXPR_CODE, 0, 0, bytes);
    out->code = end == 1 ? range->data.range.begin_code : range->data.range.end_code;
  } else {
    *out = class_expr(NK_CLASS_EXPR_CHAR_NAME, 0, 0, bytes);
    out->name_offset = name->name_offset;
    out->name_length = name->name_length;
  }
  return NK_SUCCESS;
}

static nk_error_t
class_expr_of(ink_compiler_t* compiler, ink_arena_t* arena, const nk_class_expr_t* expr, ink_tree_class_expr_t* out) {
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
  ink_u8_array_t* bytes;
  nk_error_t err = bytes_of(compiler, arena, name, &bytes);
  if (err != NK_SUCCESS) {
    return err;
  }
  *out = class_expr(expr->type, expr->span_offset, expr->span_length, bytes);
  switch (expr->type) {
    case NK_CLASS_EXPR_CODE:
      out->code = expr->data.code.code;
      break;
    case NK_CLASS_EXPR_CHAR_TYPE:
      out->is_positive = expr->data.char_type.is_positive;
      out->is_ascii_only = expr->data.char_type.is_ascii_only;
      out->char_type = expr->data.char_type.char_type;
      break;
    case NK_CLASS_EXPR_POSIX_CLASS:
      out->is_positive = expr->data.posix_class.is_positive;
      out->is_ascii_only = expr->data.posix_class.is_ascii_only;
      out->posix_class = expr->data.posix_class.posix_class;
      break;
    case NK_CLASS_EXPR_CHAR_PROP:
      out->is_positive = expr->data.char_prop.is_positive;
      out->name_offset = expr->data.char_prop.name_offset;
      out->name_length = expr->data.char_prop.name_length;
      break;
    case NK_CLASS_EXPR_CHAR_NAME:
      out->name_offset = expr->data.char_name.name_offset;
      out->name_length = expr->data.char_name.name_length;
      break;
    default:
      break;
  }
  return NK_SUCCESS;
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

static nk_error_t
push_expr(ink_compiler_t* compiler, ink_arena_t* arena, expr_stack_t* stack, const nk_class_expr_t* expr, int end) {
  if (stack->len == stack->cap) {
    void* items = stack->items;
    nk_error_t err = grow_stack(compiler, arena, &items, &stack->cap, stack->first, sizeof(expr_item_t));
    if (err != NK_SUCCESS) {
      return err;
    }
    stack->items = (expr_item_t*)items;
  }
  stack->items[stack->len++] = (expr_item_t){.expr = expr, .end = end};
  return NK_SUCCESS;
}

static nk_error_t has_empty_string(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const ink_tree_class_expr_array_t* exprs,
  size_t start,
  bool* out
) {
  size_t len = exprs->len - start;
  void* allocated = NULL;
  nk_error_t err = ink_compiler_alloc(compiler, arena, len * sizeof(bool), &allocated);
  if (err != NK_SUCCESS) {
    return err;
  }
  bool* empty = (bool*)allocated;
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
  *out = empty[0];
  return NK_SUCCESS;
}

// Adds `root` to `exprs` in pre-order.
static nk_error_t add_class_exprs(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const nk_class_expr_t* root,
  ink_tree_class_expr_array_t* exprs,
  size_t* out_index,
  bool* out_has_empty_string
) {
  size_t start = exprs->len;
  expr_stack_t stack;
  stack.items = NULL;
  stack.len = 0;
  stack.cap = 0;
  nk_error_t err = push_expr(compiler, arena, &stack, root, 0);
  while (err == NK_SUCCESS && stack.len > 0) {
    expr_item_t item = stack.items[--stack.len];
    ink_tree_class_expr_t written;
    err = item.end == 0 ? class_expr_of(compiler, arena, item.expr, &written)
                        : range_end_of(compiler, arena, item.expr, item.end, &written);
    if (err != NK_SUCCESS) {
      break;
    }
    size_t count = 0;
    if (item.end == 0) {
      switch (item.expr->type) {
        case NK_CLASS_EXPR_RANGE:
          count = 2;
          err = push_expr(compiler, arena, &stack, item.expr, 2);
          if (err == NK_SUCCESS) {
            err = push_expr(compiler, arena, &stack, item.expr, 1);
          }
          break;
        case NK_CLASS_EXPR_STRING:
        case NK_CLASS_EXPR_UNION:
        case NK_CLASS_EXPR_INTERSECTION:
        case NK_CLASS_EXPR_DIFFERENCE:
        case NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE:
          count = item.expr->data.nary.children_len;
          for (size_t k = count; err == NK_SUCCESS && k-- > 0;) {
            err = push_expr(compiler, arena, &stack, item.expr->data.nary.children[k], 0);
          }
          break;
        case NK_CLASS_EXPR_COMPLEMENT:
          count = 1;
          err = push_expr(compiler, arena, &stack, item.expr->data.complement.child, 0);
          break;
        default:
          break;
      }
    }
    if (err == NK_SUCCESS) {
      written.subtree_end = count;
      err = ink_tree_class_expr_array_push(compiler, arena, exprs, written);
    }
  }
  if (err == NK_SUCCESS) {
    close_subtrees(exprs, start);
    *out_index = start;
    err = has_empty_string(compiler, arena, exprs, start, out_has_empty_string);
  }
  return err;
}

// A character type, property or name out of a class is a class item of its own.
static nk_error_t add_item(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const nk_node_t* node,
  ink_tree_class_expr_array_t* exprs,
  size_t* out_index
) {
  const nk_pbuf_t empty = {0};
  const nk_pbuf_t* name = &empty;
  if (node->type == NK_NODE_TYPE_CHAR_PROP) {
    name = &((const nk_char_prop_node_t*)node)->name_buf;
  } else if (node->type == NK_NODE_TYPE_CHAR_NAME) {
    name = &((const nk_char_name_node_t*)node)->name.name_buf;
  }
  ink_u8_array_t* bytes;
  nk_error_t err = bytes_of(compiler, arena, name, &bytes);
  if (err != NK_SUCCESS) {
    return err;
  }
  ink_tree_class_expr_t item = class_expr(NK_CLASS_EXPR_CODE, node->span_offset, node->span_length, bytes);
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
  item.subtree_end = exprs->len + 1;
  *out_index = exprs->len;
  return ink_tree_class_expr_array_push(compiler, arena, exprs, item);
}

// A node without its end, with the defaults of `Tree.node_of`.
static nk_error_t node_of(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const ink_parser_t* parser,
  const nk_node_t* node,
  ink_tree_class_expr_array_t* exprs,
  ink_tree_node_t* out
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
  nk_error_t err = bytes_of(
    compiler,
    arena,
    node->type == NK_NODE_TYPE_LITERAL ? &((const nk_literal_node_t*)node)->buf : &empty,
    &item.buf
  );
  if (err != NK_SUCCESS) {
    return err;
  }
  switch (node->type) {
    case NK_NODE_TYPE_BACK_REF:
      err = capture_nums_of(
        compiler,
        arena,
        parser,
        node,
        ((const nk_back_ref_node_t*)node)->resolved_capture_num_count,
        &item.capture_nums
      );
      break;
    case NK_NODE_TYPE_CONDITIONAL:
      err = capture_nums_of(
        compiler,
        arena,
        parser,
        node,
        ((const nk_conditional_node_t*)node)->resolved_capture_num_count,
        &item.capture_nums
      );
      break;
    default:
      err = ink_u32_array_new(compiler, arena, &item.capture_nums);
      break;
  }
  if (err != NK_SUCCESS) {
    return err;
  }
  switch (node->type) {
    case NK_NODE_TYPE_LITERAL:
      settings = &((const nk_literal_node_t*)node)->char_settings;
      break;
    case NK_NODE_TYPE_CHAR_CLASS:
      settings = &((const nk_char_class_node_t*)node)->char_settings;
      item.class_sets = ((const nk_char_class_node_t*)node)->class_sets;
      item.string_escapes = ((const nk_char_class_node_t*)node)->string_escapes;
      err = add_class_exprs(
        compiler,
        arena,
        ((const nk_char_class_node_t*)node)->expr,
        exprs,
        &item.expr,
        &item.has_empty_string
      );
      break;
    case NK_NODE_TYPE_CHAR_TYPE:
      settings = &((const nk_char_type_node_t*)node)->char_settings;
      item.is_ascii_only = ((const nk_char_type_node_t*)node)->is_ascii_only;
      err = add_item(compiler, arena, node, exprs, &item.expr);
      break;
    case NK_NODE_TYPE_CHAR_PROP:
      settings = &((const nk_char_prop_node_t*)node)->char_settings;
      item.class_sets = ((const nk_char_prop_node_t*)node)->class_sets;
      item.string_escapes = ((const nk_char_prop_node_t*)node)->string_escapes;
      err = add_item(compiler, arena, node, exprs, &item.expr);
      break;
    case NK_NODE_TYPE_CHAR_NAME:
      settings = &((const nk_char_name_node_t*)node)->char_settings;
      item.string_escapes = ((const nk_char_name_node_t*)node)->string_escapes;
      err = add_item(compiler, arena, node, exprs, &item.expr);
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
  if (err != NK_SUCCESS) {
    return err;
  }
  if (settings != NULL) {
    item.ignore_case = settings->ignore_case;
    item.case_fold = settings->case_fold;
    item.charset_mode = settings->charset_mode;
  }
  *out = item;
  return NK_SUCCESS;
}

nk_error_t ink_tree_of(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const ink_parser_t* parser,
  const nk_node_t* root,
  ink_tree_t** out_tree
) {
  pointer_stack_t stack;
  stack.items = NULL;
  stack.len = 0;
  stack.cap = 0;
  written_array_t written = {0};
  nk_error_t err = push_pointer(compiler, arena, &stack, root);
  while (err == NK_SUCCESS && stack.len > 0) {
    const nk_node_t* node = (const nk_node_t*)stack.items[--stack.len];
    const nk_node_t* pair[2];
    size_t len;
    const nk_node_t* const* children = children_of(node, pair, &len);
    size_t count = 0;
    for (size_t k = len; err == NK_SUCCESS && k-- > 0;) {
      if (children[k] != NULL) {
        err = push_pointer(compiler, arena, &stack, children[k]);
        count++;
      }
    }
    if (err == NK_SUCCESS) {
      err = push_written(compiler, arena, &written, node, count);
    }
  }
  ink_tree_node_array_t* nodes = NULL;
  ink_tree_class_expr_array_t* exprs = NULL;
  if (err == NK_SUCCESS) {
    void* array;
    void* items;
    err = ink_compiler_alloc_with_items(
      compiler,
      arena,
      sizeof(ink_tree_node_array_t),
      written.len,
      sizeof(ink_tree_node_t),
      &array,
      &items
    );
    if (err == NK_SUCCESS) {
      nodes = (ink_tree_node_array_t*)array;
      *nodes = (ink_tree_node_array_t){.items = (ink_tree_node_t*)items, .len = 0, .cap = written.len};
    }
  }
  if (err == NK_SUCCESS) {
    err = ink_tree_class_expr_array_new(compiler, arena, &exprs);
  }
  for (size_t i = 0; err == NK_SUCCESS && i < written.len; i++) {
    err = node_of(compiler, arena, parser, written.items[i].node, exprs, &nodes->items[i]);
  }
  if (err != NK_SUCCESS) {
    return err;
  }
  nodes->len = written.len;
  for (size_t i = nodes->len; i-- > 0;) {
    size_t child = i + 1;
    for (size_t k = 0; k < written.items[i].count; k++) {
      child = nodes->items[child].subtree_end;
    }
    nodes->items[i].subtree_end = child;
  }
  void* allocated = NULL;
  err = ink_compiler_alloc(compiler, arena, sizeof(ink_tree_t), &allocated);
  if (err != NK_SUCCESS) {
    return err;
  }
  ink_tree_t* tree = (ink_tree_t*)allocated;
  *tree = (ink_tree_t){0};
  err = ink_tree_init(compiler, arena, tree, nodes, exprs);
  if (err != NK_SUCCESS) {
    return err;
  }
  *out_tree = tree;
  return NK_SUCCESS;
}
