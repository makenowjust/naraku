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

// The empty arrays are shared by all the nodes and expressions of the tree, which nothing changes.
typedef struct {
  ink_compiler_t* compiler;
  ink_arena_t* arena;
  const ink_parser_t* parser;
  ink_tree_class_expr_array_t* exprs;
  ink_u8_array_t* no_bytes;
  ink_u32_array_t* no_nums;
} builder_t;

static ink_u8_array_t* bytes_of(const builder_t* builder, const nk_pbuf_t* pbuf) {
  size_t len = pbuf->bytes == NULL ? 0 : (size_t)(pbuf->bytes_end - pbuf->bytes);
  if (len == 0) {
    return builder->no_bytes;
  }
  void* items;
  ink_u8_array_t* bytes =
    ink_compiler_alloc_with_items(builder->compiler, builder->arena, sizeof(ink_u8_array_t), len, 1, &items);
  memcpy(items, pbuf->bytes, len);
  *bytes = (ink_u8_array_t){.items = (uint8_t*)items, .len = len, .cap = len};
  return bytes;
}

static ink_u32_array_t* capture_nums_of(const builder_t* builder, const nk_node_t* node, size_t count) {
  if (count == 0) {
    return builder->no_nums;
  }
  void* items;
  ink_u32_array_t* nums = ink_compiler_alloc_with_items(
    builder->compiler,
    builder->arena,
    sizeof(ink_u32_array_t),
    count,
    sizeof(uint32_t),
    &items
  );
  *nums = (ink_u32_array_t){.items = (uint32_t*)items, .len = 0, .cap = count};
  nk_error_t err = ink_node_get_resolved_capture_nums(builder->parser, node, nums->items);
  if (err != NK_SUCCESS) {
    ink_compiler_throw(builder->compiler, err);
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

static ink_tree_class_expr_t range_end_of(const builder_t* builder, const nk_class_expr_t* range, int end) {
  const nk_char_name_ref_t* name = end == 1 ? range->data.range.begin_name : range->data.range.end_name;
  if (name == NULL) {
    ink_tree_class_expr_t written = class_expr(NK_CLASS_EXPR_CODE, 0, 0, builder->no_bytes);
    written.code = end == 1 ? range->data.range.begin_code : range->data.range.end_code;
    return written;
  }
  ink_tree_class_expr_t written = class_expr(NK_CLASS_EXPR_CHAR_NAME, 0, 0, bytes_of(builder, &name->name_buf));
  written.name_offset = name->name_offset;
  written.name_length = name->name_length;
  return written;
}

static ink_tree_class_expr_t class_expr_of(const builder_t* builder, const nk_class_expr_t* expr) {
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
  ink_tree_class_expr_t out = class_expr(expr->type, expr->span_offset, expr->span_length, bytes_of(builder, name));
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

static size_t count_class_exprs(const builder_t* builder, const nk_class_expr_t* root) {
  expr_stack_t stack;
  stack.items = NULL;
  stack.len = 0;
  stack.cap = 0;
  push_expr(builder->compiler, builder->arena, &stack, root, 0);
  size_t count = 0;
  while (stack.len > 0) {
    const nk_class_expr_t* expr = stack.items[--stack.len].expr;
    count++;
    switch (expr->type) {
      case NK_CLASS_EXPR_RANGE:
        count += 2;
        break;
      case NK_CLASS_EXPR_STRING:
      case NK_CLASS_EXPR_UNION:
      case NK_CLASS_EXPR_INTERSECTION:
      case NK_CLASS_EXPR_DIFFERENCE:
      case NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE:
        for (size_t k = 0; k < expr->data.nary.children_len; k++) {
          push_expr(builder->compiler, builder->arena, &stack, expr->data.nary.children[k], 0);
        }
        break;
      case NK_CLASS_EXPR_COMPLEMENT:
        push_expr(builder->compiler, builder->arena, &stack, expr->data.complement.child, 0);
        break;
      default:
        break;
    }
  }
  return count;
}

static size_t count_exprs(const builder_t* builder, const nk_node_t* node) {
  switch (node->type) {
    case NK_NODE_TYPE_CHAR_CLASS:
      return count_class_exprs(builder, ((const nk_char_class_node_t*)node)->expr);
    case NK_NODE_TYPE_CHAR_TYPE:
    case NK_NODE_TYPE_CHAR_PROP:
    case NK_NODE_TYPE_CHAR_NAME:
      return 1;
    default:
      return 0;
  }
}

static ink_tree_class_expr_t* next_expr(const builder_t* builder) {
  ink_tree_class_expr_array_t* exprs = builder->exprs;
  INK_ASSERT(exprs->len < exprs->cap);
  return &exprs->items[exprs->len++];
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
static size_t add_class_exprs(const builder_t* builder, const nk_class_expr_t* root, bool* out_has_empty_string) {
  ink_tree_class_expr_array_t* exprs = builder->exprs;
  size_t start = exprs->len;
  bool has_empty_leaf = false;
  expr_stack_t stack;
  stack.items = NULL;
  stack.len = 0;
  stack.cap = 0;
  push_expr(builder->compiler, builder->arena, &stack, root, 0);
  while (stack.len > 0) {
    expr_item_t item = stack.items[--stack.len];
    ink_tree_class_expr_t* written = next_expr(builder);
    *written = item.end == 0 ? class_expr_of(builder, item.expr) : range_end_of(builder, item.expr, item.end);
    size_t count = 0;
    if (item.end == 0) {
      switch (item.expr->type) {
        case NK_CLASS_EXPR_RANGE:
          count = 2;
          push_expr(builder->compiler, builder->arena, &stack, item.expr, 2);
          push_expr(builder->compiler, builder->arena, &stack, item.expr, 1);
          break;
        case NK_CLASS_EXPR_STRING:
        case NK_CLASS_EXPR_UNION:
        case NK_CLASS_EXPR_INTERSECTION:
        case NK_CLASS_EXPR_DIFFERENCE:
        case NK_CLASS_EXPR_SYMMETRIC_DIFFERENCE:
          count = item.expr->data.nary.children_len;
          if (
            count == 0 && (item.expr->type == NK_CLASS_EXPR_STRING || item.expr->type == NK_CLASS_EXPR_INTERSECTION)
          ) {
            has_empty_leaf = true;
          }
          for (size_t k = count; k-- > 0;) {
            push_expr(builder->compiler, builder->arena, &stack, item.expr->data.nary.children[k], 0);
          }
          break;
        case NK_CLASS_EXPR_COMPLEMENT:
          count = 1;
          push_expr(builder->compiler, builder->arena, &stack, item.expr->data.complement.child, 0);
          break;
        default:
          break;
      }
    }
    written->subtree_end = count;
  }
  close_subtrees(exprs, start);
  *out_has_empty_string = has_empty_leaf && has_empty_string(builder->compiler, builder->arena, exprs, start);
  return start;
}

// A character type, property or name out of a class is a class item of its
// own; returns its index.
static size_t add_item(const builder_t* builder, const nk_node_t* node) {
  const nk_pbuf_t empty = {0};
  const nk_pbuf_t* name = &empty;
  if (node->type == NK_NODE_TYPE_CHAR_PROP) {
    name = &((const nk_char_prop_node_t*)node)->name_buf;
  } else if (node->type == NK_NODE_TYPE_CHAR_NAME) {
    name = &((const nk_char_name_node_t*)node)->name.name_buf;
  }
  size_t index = builder->exprs->len;
  ink_tree_class_expr_t* item = next_expr(builder);
  *item = class_expr(NK_CLASS_EXPR_CODE, node->span_offset, node->span_length, bytes_of(builder, name));
  switch (node->type) {
    case NK_NODE_TYPE_CHAR_TYPE:
      item->type = NK_CLASS_EXPR_CHAR_TYPE;
      item->is_positive = ((const nk_char_type_node_t*)node)->is_positive;
      item->is_ascii_only = ((const nk_char_type_node_t*)node)->is_ascii_only;
      item->char_type = ((const nk_char_type_node_t*)node)->char_type;
      break;
    case NK_NODE_TYPE_CHAR_PROP:
      item->type = NK_CLASS_EXPR_CHAR_PROP;
      item->is_positive = ((const nk_char_prop_node_t*)node)->is_positive;
      item->name_offset = ((const nk_char_prop_node_t*)node)->name_offset;
      item->name_length = ((const nk_char_prop_node_t*)node)->name_length;
      break;
    default:
      item->type = NK_CLASS_EXPR_CHAR_NAME;
      item->name_offset = ((const nk_char_name_node_t*)node)->name.name_offset;
      item->name_length = ((const nk_char_name_node_t*)node)->name.name_length;
      break;
  }
  item->subtree_end = index + 1;
  return index;
}

// A node without its end, with the defaults of `Tree.node_of`.
static void node_of(const builder_t* builder, const nk_node_t* node, ink_tree_node_t* item) {
  const nk_pbuf_t empty = {0};
  *item = (ink_tree_node_t){
    .type = node->type,
    .buf = bytes_of(builder, node->type == NK_NODE_TYPE_LITERAL ? &((const nk_literal_node_t*)node)->buf : &empty),
    .capture_nums = builder->no_nums,
    .upper_bound = UINT64_MAX,
    .assertion_type = NK_ASSERTION_TYPE_BEGIN_OF_LINE,
    .case_fold = {.kind = NK_CASE_FOLD_FULL, .locale = NK_CASE_FOLD_LOCALE_NONE},
    .charset_mode = NK_CHARSET_COMPAT,
    .quantifier_type = NK_QUANTIFIER_TYPE_GREEDY,
    .span_offset = node->span_offset,
    .span_length = node->span_length,
  };
  const nk_char_settings_t* settings = NULL;
  switch (node->type) {
    case NK_NODE_TYPE_LITERAL:
      settings = &((const nk_literal_node_t*)node)->char_settings;
      break;
    case NK_NODE_TYPE_CHAR_CLASS:
      settings = &((const nk_char_class_node_t*)node)->char_settings;
      item->class_sets = ((const nk_char_class_node_t*)node)->class_sets;
      item->string_escapes = ((const nk_char_class_node_t*)node)->string_escapes;
      item->expr = add_class_exprs(builder, ((const nk_char_class_node_t*)node)->expr, &item->has_empty_string);
      break;
    case NK_NODE_TYPE_CHAR_TYPE:
      settings = &((const nk_char_type_node_t*)node)->char_settings;
      item->is_ascii_only = ((const nk_char_type_node_t*)node)->is_ascii_only;
      item->expr = add_item(builder, node);
      break;
    case NK_NODE_TYPE_CHAR_PROP:
      settings = &((const nk_char_prop_node_t*)node)->char_settings;
      item->class_sets = ((const nk_char_prop_node_t*)node)->class_sets;
      item->string_escapes = ((const nk_char_prop_node_t*)node)->string_escapes;
      item->expr = add_item(builder, node);
      break;
    case NK_NODE_TYPE_CHAR_NAME:
      settings = &((const nk_char_name_node_t*)node)->char_settings;
      item->string_escapes = ((const nk_char_name_node_t*)node)->string_escapes;
      item->expr = add_item(builder, node);
      break;
    case NK_NODE_TYPE_DOT:
      item->allows_newline = ((const nk_dot_node_t*)node)->allows_newline;
      break;
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
      item->charset_mode = ((const nk_grapheme_cluster_node_t*)node)->charset_mode;
      break;
    case NK_NODE_TYPE_BACK_REF:
      settings = &((const nk_back_ref_node_t*)node)->char_settings;
      item->capture_nums =
        capture_nums_of(builder, node, ((const nk_back_ref_node_t*)node)->resolved_capture_num_count);
      item->has_depth = ((const nk_back_ref_node_t*)node)->has_depth;
      item->depth = ((const nk_back_ref_node_t*)node)->has_depth ? ((const nk_back_ref_node_t*)node)->depth : 0;
      break;
    case NK_NODE_TYPE_CALL:
      item->capture_num = ((const nk_call_node_t*)node)->resolved_capture_num;
      break;
    case NK_NODE_TYPE_ASSERTION:
      item->assertion_type = ((const nk_assertion_node_t*)node)->type;
      item->charset_mode = ((const nk_assertion_node_t*)node)->charset_mode;
      item->is_ascii_only = ((const nk_assertion_node_t*)node)->is_ascii_only;
      break;
    case NK_NODE_TYPE_QUANTIFIER:
      item->lower_bound = ((const nk_quantifier_node_t*)node)->min;
      item->upper_bound =
        ((const nk_quantifier_node_t*)node)->has_max ? ((const nk_quantifier_node_t*)node)->max : UINT64_MAX;
      item->quantifier_type = ((const nk_quantifier_node_t*)node)->type;
      break;
    case NK_NODE_TYPE_CAPTURE:
      item->capture_num = ((const nk_capture_node_t*)node)->capture_num;
      break;
    case NK_NODE_TYPE_CONDITIONAL:
      item->capture_nums =
        capture_nums_of(builder, node, ((const nk_conditional_node_t*)node)->resolved_capture_num_count);
      item->has_depth = ((const nk_conditional_node_t*)node)->has_depth;
      item->depth = ((const nk_conditional_node_t*)node)->has_depth ? ((const nk_conditional_node_t*)node)->depth : 0;
      break;
    default:
      break;
  }
  if (settings != NULL) {
    item->ignore_case = settings->ignore_case;
    item->case_fold = settings->case_fold;
    item->charset_mode = settings->charset_mode;
  }
}

ink_tree_t*
ink_tree_of(ink_compiler_t* compiler, ink_arena_t* arena, const ink_parser_t* parser, const nk_node_t* root) {
  builder_t builder = {
    .compiler = compiler,
    .arena = arena,
    .parser = parser,
    .exprs = NULL,
    .no_bytes = ink_u8_array_new(compiler, arena),
    .no_nums = ink_u32_array_new(compiler, arena),
  };
  pointer_stack_t stack;
  stack.items = NULL;
  stack.len = 0;
  stack.cap = 0;
  written_array_t written = {0};
  size_t num_exprs = 0;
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
    num_exprs += count_exprs(&builder, node);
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
  ink_tree_class_expr_array_t* exprs = NULL;
  if (num_exprs == 0) {
    exprs = ink_tree_class_expr_array_new(compiler, arena);
  } else {
    exprs = ink_compiler_alloc_with_items(
      compiler,
      arena,
      sizeof(ink_tree_class_expr_array_t),
      num_exprs,
      sizeof(ink_tree_class_expr_t),
      &items
    );
    *exprs = (ink_tree_class_expr_array_t){.items = (ink_tree_class_expr_t*)items, .len = 0, .cap = num_exprs};
  }
  builder.exprs = exprs;
  for (size_t i = 0; i < written.len; i++) {
    node_of(&builder, written.items[i].node, &nodes->items[i]);
  }
  INK_ASSERT(exprs->len == num_exprs);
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
