// Reads the flat nodes of the parser as `Tree.of` in Ruby reads the tree, to make the same nodes.

#include <naraku/internal/compile.h>
#include <naraku/internal/syntax.h>

#include <stdint.h>
#include <string.h>

// The empty arrays are shared by all the nodes and expressions of the tree, which nothing changes.
typedef struct {
  ink_compiler_t* compiler;
  ink_arena_t* arena;
  ink_u8_array_t* no_bytes;
  ink_u32_array_t* no_nums;
} builder_t;

static ink_u8_array_t* bytes_of(const builder_t* builder, const uint8_t* bytes, size_t len) {
  if (len == 0) {
    return builder->no_bytes;
  }
  void* items;
  ink_u8_array_t* array =
    ink_compiler_alloc_with_items(builder->compiler, builder->arena, sizeof(ink_u8_array_t), len, 1, &items);
  memcpy(items, bytes, len);
  *array = (ink_u8_array_t){.items = (uint8_t*)items, .len = len, .cap = len};
  return array;
}

static ink_u32_array_t* nums_of(const builder_t* builder, const uint32_t* nums, size_t len) {
  if (len == 0) {
    return builder->no_nums;
  }
  void* items;
  ink_u32_array_t* array = ink_compiler_alloc_with_items(
    builder->compiler,
    builder->arena,
    sizeof(ink_u32_array_t),
    len,
    sizeof(uint32_t),
    &items
  );
  memcpy(items, nums, len * sizeof(uint32_t));
  *array = (ink_u32_array_t){.items = (uint32_t*)items, .len = len, .cap = len};
  return array;
}

static ink_tree_node_t node_of(const builder_t* builder, const ink_flat_node_t* node) {
  return (ink_tree_node_t){
    .type = node->type,
    .subtree_end = node->subtree_end,
    .buf = bytes_of(builder, node->buf, node->buf_len),
    .lower_bound = node->lower_bound,
    .capture_num = node->capture_num,
    .capture_nums = nums_of(builder, node->capture_nums, node->capture_nums_len),
    .has_empty_string = node->has_empty_string,
    .has_depth = node->has_depth,
    .upper_bound = node->has_upper_bound ? node->upper_bound : UINT64_MAX,
    .assertion_type = node->assertion_type,
    .expr = node->expr,
    .ignore_case = node->ignore_case,
    .case_fold = node->case_fold,
    .charset_mode = node->charset_mode,
    .string_escapes = node->string_escapes,
    .class_sets = node->class_sets,
    .allows_newline = node->allows_newline,
    .quantifier_type = node->quantifier_type,
    .is_ascii_only = node->is_ascii_only,
    .depth = node->has_depth ? node->depth : 0,
    .span_offset = node->span_offset,
    .span_length = node->span_length,
  };
}

static ink_tree_class_expr_t class_expr_of(const builder_t* builder, const ink_flat_class_expr_t* expr) {
  return (ink_tree_class_expr_t){
    .type = expr->type,
    .subtree_end = expr->subtree_end,
    .code = expr->code,
    .is_positive = expr->is_positive,
    .is_ascii_only = expr->is_ascii_only,
    .char_type = expr->char_type,
    .posix_class = expr->posix_class,
    .name = bytes_of(builder, expr->name, expr->name_len),
    .name_offset = expr->name_offset,
    .name_length = expr->name_length,
    .span_offset = expr->span_offset,
    .span_length = expr->span_length,
  };
}

ink_tree_t* ink_tree_of(ink_compiler_t* compiler, ink_arena_t* arena, const nk_parse_result_t* result) {
  const ink_flat_node_t* flat_nodes;
  size_t nodes_len;
  const ink_flat_class_expr_t* flat_exprs;
  size_t exprs_len;
  nk_error_t err = ink_parse_result_flat_nodes(result, &flat_nodes, &nodes_len);
  if (err == NK_SUCCESS) {
    err = ink_parse_result_flat_class_exprs(result, &flat_exprs, &exprs_len);
  }
  if (err != NK_SUCCESS) {
    ink_compiler_throw(compiler, err);
  }
  builder_t builder = {
    .compiler = compiler,
    .arena = arena,
    .no_bytes = ink_u8_array_new(compiler, arena),
    .no_nums = ink_u32_array_new(compiler, arena),
  };
  void* items;
  ink_tree_node_array_t* nodes = ink_compiler_alloc_with_items(
    compiler,
    arena,
    sizeof(ink_tree_node_array_t),
    nodes_len,
    sizeof(ink_tree_node_t),
    &items
  );
  *nodes = (ink_tree_node_array_t){.items = (ink_tree_node_t*)items, .len = nodes_len, .cap = nodes_len};
  for (size_t i = 0; i < nodes_len; i++) {
    nodes->items[i] = node_of(&builder, &flat_nodes[i]);
  }
  ink_tree_class_expr_array_t* exprs = NULL;
  if (exprs_len == 0) {
    exprs = ink_tree_class_expr_array_new(compiler, arena);
  } else {
    exprs = ink_compiler_alloc_with_items(
      compiler,
      arena,
      sizeof(ink_tree_class_expr_array_t),
      exprs_len,
      sizeof(ink_tree_class_expr_t),
      &items
    );
    *exprs = (ink_tree_class_expr_array_t){.items = (ink_tree_class_expr_t*)items, .len = exprs_len, .cap = exprs_len};
    for (size_t i = 0; i < exprs_len; i++) {
      exprs->items[i] = class_expr_of(&builder, &flat_exprs[i]);
    }
  }
  ink_tree_t* tree = ink_compiler_alloc(compiler, arena, sizeof(ink_tree_t));
  *tree = (ink_tree_t){0};
  ink_tree_init(compiler, arena, tree, nodes, exprs);
  return tree;
}
