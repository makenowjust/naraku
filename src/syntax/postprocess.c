#include <naraku/syntax.h>
#include <naraku/internal/allocator.h>
#include <naraku/internal/arena.h>
#include <naraku/internal/syntax.h>

#include <stdint.h>
#include <string.h>

static inline void set_error_span_from_node(ink_parser_t* parser, nk_node_t* node) {
  parser->error_bytes = parser->pattern_bytes_begin + node->span_offset;
  parser->error_bytes_end = parser->error_bytes + node->span_length;
}

static nk_error_t set_capture_num_impl(nk_node_t* node, uint32_t* next_capture_num) {
  if (node == NULL) {
    return NK_SUCCESS;
  }
  switch (node->type) {
    case NK_NODE_TYPE_UNKNOWN:
    case NK_NODE_TYPE_LITERAL:
    case NK_NODE_TYPE_CHAR_CLASS:
    case NK_NODE_TYPE_CHAR_TYPE:
    case NK_NODE_TYPE_CHAR_PROP:
    case NK_NODE_TYPE_CHAR_NAME:
    case NK_NODE_TYPE_DOT:
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
    case NK_NODE_TYPE_KEEP:
    case NK_NODE_TYPE_BACK_REF:
    case NK_NODE_TYPE_CALL:
      return NK_SUCCESS;
    case NK_NODE_TYPE_ASSERTION:
      return set_capture_num_impl(((nk_assertion_node_t*)node)->child, next_capture_num);
    case NK_NODE_TYPE_QUANTIFIER:
      return set_capture_num_impl(((nk_quantifier_node_t*)node)->child, next_capture_num);
    case NK_NODE_TYPE_CAPTURE:
    {
      nk_capture_node_t* capture = (nk_capture_node_t*)node;
      if (capture->has_name) {
        capture->capture_num = *next_capture_num;
        if (*next_capture_num == UINT32_MAX) {
          return NK_ERR_TOO_MANY_CAPTURE_GROUPS;
        }
        *next_capture_num += 1;
        return set_capture_num_impl(capture->child, next_capture_num);
      }

      // An unnamed group does not capture in a pattern with named groups. A
      // group's struct fits in a capture's.
      nk_node_t* child = capture->child;
      nk_group_node_t* group = (nk_group_node_t*)node;
      group->base.type = NK_NODE_TYPE_GROUP;
      group->has_flags = false;
      group->child = child;
      return set_capture_num_impl(child, next_capture_num);
    }
    case NK_NODE_TYPE_GROUP:
      return set_capture_num_impl(((nk_group_node_t*)node)->child, next_capture_num);
    case NK_NODE_TYPE_ATOMIC:
      return set_capture_num_impl(((nk_atomic_node_t*)node)->child, next_capture_num);
    case NK_NODE_TYPE_ABSENCE:
      return set_capture_num_impl(((nk_absence_node_t*)node)->child, next_capture_num);
    case NK_NODE_TYPE_CONDITIONAL:
    {
      nk_error_t err = set_capture_num_impl(((nk_conditional_node_t*)node)->yes_child, next_capture_num);
      if (err != NK_SUCCESS) {
        return err;
      }
      return set_capture_num_impl(((nk_conditional_node_t*)node)->no_child, next_capture_num);
    }
    case NK_NODE_TYPE_CONCAT:
    {
      const nk_concat_node_t* concat = (const nk_concat_node_t*)node;
      for (size_t i = 0; i < concat->children_len; i++) {
        nk_error_t err = set_capture_num_impl(concat->children[i], next_capture_num);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    }
    case NK_NODE_TYPE_ALT:
    {
      const nk_alt_node_t* alt = (const nk_alt_node_t*)node;
      for (size_t i = 0; i < alt->children_len; i++) {
        nk_error_t err = set_capture_num_impl(alt->children[i], next_capture_num);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    }
  }
  return NK_ERR_PARSER_BUG;
}

static nk_error_t set_capture_num(ink_parser_t* parser, nk_node_t* root_node) {
  if (!parser->has_named_captures) {
    return NK_SUCCESS;
  }

  uint32_t next_capture_num = 1;
  nk_error_t err = set_capture_num_impl(root_node, &next_capture_num);
  if (err != NK_SUCCESS) {
    return err;
  }

  parser->num_capture_groups = next_capture_num - 1;
  return NK_SUCCESS;
}

static nk_error_t collect_named_capture_entries_impl(ink_parser_t* parser, nk_node_t* node) {
  if (node == NULL) {
    return NK_SUCCESS;
  }

  switch (node->type) {
    case NK_NODE_TYPE_UNKNOWN:
    case NK_NODE_TYPE_LITERAL:
    case NK_NODE_TYPE_CHAR_CLASS:
    case NK_NODE_TYPE_CHAR_TYPE:
    case NK_NODE_TYPE_CHAR_PROP:
    case NK_NODE_TYPE_CHAR_NAME:
    case NK_NODE_TYPE_DOT:
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
    case NK_NODE_TYPE_KEEP:
    case NK_NODE_TYPE_BACK_REF:
    case NK_NODE_TYPE_CALL:
      return NK_SUCCESS;
    case NK_NODE_TYPE_ASSERTION:
      return collect_named_capture_entries_impl(parser, ((nk_assertion_node_t*)node)->child);
    case NK_NODE_TYPE_QUANTIFIER:
      return collect_named_capture_entries_impl(parser, ((nk_quantifier_node_t*)node)->child);
    case NK_NODE_TYPE_CAPTURE:
    {
      const nk_capture_node_t* capture = (const nk_capture_node_t*)node;
      size_t entry_index = SIZE_MAX;
      nk_error_t err = ink_capture_entry_for_name(parser, &capture->name_buf, &entry_index);
      if (err != NK_SUCCESS) {
        return err;
      }
      ink_capture_entry_t* entry = &parser->capture_entries[entry_index];
      if (entry->capture_nums_len == 0) {
        entry->name_offset = capture->name_offset;
        entry->name_length = capture->name_length;
      }
      err = ink_append_capture_num(&parser->arena, entry, capture->capture_num);
      if (err != NK_SUCCESS) {
        return err;
      }
      return collect_named_capture_entries_impl(parser, capture->child);
    }
    case NK_NODE_TYPE_GROUP:
      return collect_named_capture_entries_impl(parser, ((nk_group_node_t*)node)->child);
    case NK_NODE_TYPE_ATOMIC:
      return collect_named_capture_entries_impl(parser, ((nk_atomic_node_t*)node)->child);
    case NK_NODE_TYPE_ABSENCE:
      return collect_named_capture_entries_impl(parser, ((nk_absence_node_t*)node)->child);
    case NK_NODE_TYPE_CONDITIONAL:
    {
      nk_error_t err = collect_named_capture_entries_impl(parser, ((nk_conditional_node_t*)node)->yes_child);
      if (err != NK_SUCCESS) {
        return err;
      }
      return collect_named_capture_entries_impl(parser, ((nk_conditional_node_t*)node)->no_child);
    }
    case NK_NODE_TYPE_CONCAT:
    {
      const nk_concat_node_t* concat = (const nk_concat_node_t*)node;
      for (size_t i = 0; i < concat->children_len; i++) {
        nk_error_t err = collect_named_capture_entries_impl(parser, concat->children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    }
    case NK_NODE_TYPE_ALT:
    {
      const nk_alt_node_t* alt = (const nk_alt_node_t*)node;
      for (size_t i = 0; i < alt->children_len; i++) {
        nk_error_t err = collect_named_capture_entries_impl(parser, alt->children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    }
  }
  return NK_ERR_PARSER_BUG;
}

static nk_error_t build_capture_entries(ink_parser_t* parser, nk_node_t* root_node) {
  if (root_node == NULL) {
    return NK_SUCCESS;
  }
  if (parser->has_named_captures) {
    return collect_named_capture_entries_impl(parser, root_node);
  }

  for (uint32_t capture_num = 1; capture_num <= parser->num_capture_groups; capture_num++) {
    size_t entry_index = SIZE_MAX;
    nk_error_t err = ink_append_capture_entry(parser, &entry_index);
    if (err != NK_SUCCESS) {
      return err;
    }
    err = ink_append_capture_num(&parser->arena, &parser->capture_entries[entry_index], capture_num);
    if (err != NK_SUCCESS) {
      return err;
    }
  }
  return NK_SUCCESS;
}

static inline bool is_valid_numeric_capture_ref(const ink_parser_t* parser, uint32_t capture_num) {
  return capture_num > 0 && capture_num <= parser->num_capture_groups;
}

static void clear_resolved_refs_impl(nk_node_t* node) {
  if (node == NULL) {
    return;
  }
  switch (node->type) {
    case NK_NODE_TYPE_UNKNOWN:
    case NK_NODE_TYPE_LITERAL:
    case NK_NODE_TYPE_CHAR_CLASS:
    case NK_NODE_TYPE_CHAR_TYPE:
    case NK_NODE_TYPE_CHAR_PROP:
    case NK_NODE_TYPE_CHAR_NAME:
    case NK_NODE_TYPE_DOT:
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
    case NK_NODE_TYPE_KEEP:
      return;
    case NK_NODE_TYPE_BACK_REF:
    {
      nk_back_ref_node_t* back_ref = (nk_back_ref_node_t*)node;
      back_ref->resolved_capture_name_map_entry_index = INK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED;
      back_ref->resolved_capture_num_count = 0;
      return;
    }
    case NK_NODE_TYPE_CALL:
      ((nk_call_node_t*)node)->resolved_capture_num = 0;
      return;
    case NK_NODE_TYPE_ASSERTION:
      clear_resolved_refs_impl(((nk_assertion_node_t*)node)->child);
      return;
    case NK_NODE_TYPE_QUANTIFIER:
      clear_resolved_refs_impl(((nk_quantifier_node_t*)node)->child);
      return;
    case NK_NODE_TYPE_CAPTURE:
      clear_resolved_refs_impl(((nk_capture_node_t*)node)->child);
      return;
    case NK_NODE_TYPE_GROUP:
      clear_resolved_refs_impl(((nk_group_node_t*)node)->child);
      return;
    case NK_NODE_TYPE_ATOMIC:
      clear_resolved_refs_impl(((nk_atomic_node_t*)node)->child);
      return;
    case NK_NODE_TYPE_ABSENCE:
      clear_resolved_refs_impl(((nk_absence_node_t*)node)->child);
      return;
    case NK_NODE_TYPE_CONDITIONAL:
    {
      nk_conditional_node_t* conditional = (nk_conditional_node_t*)node;
      conditional->resolved_capture_name_map_entry_index = INK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED;
      conditional->resolved_capture_num_count = 0;
      clear_resolved_refs_impl(conditional->yes_child);
      clear_resolved_refs_impl(conditional->no_child);
      return;
    }
    case NK_NODE_TYPE_CONCAT:
    {
      const nk_concat_node_t* concat = (const nk_concat_node_t*)node;
      for (size_t i = 0; i < concat->children_len; i++) clear_resolved_refs_impl(concat->children[i]);
      return;
    }
    case NK_NODE_TYPE_ALT:
    {
      const nk_alt_node_t* alt = (const nk_alt_node_t*)node;
      for (size_t i = 0; i < alt->children_len; i++) clear_resolved_refs_impl(alt->children[i]);
      return;
    }
  }
}

// In a pattern with named groups, the references are resolved only by names;
// without them, only by numbers.

static nk_error_t resolve_back_ref(ink_parser_t* parser, nk_node_t* node) {
  nk_back_ref_node_t* back_ref = (nk_back_ref_node_t*)node;
  if (parser->has_named_captures) {
    if (back_ref->target_kind != NK_REF_TARGET_KIND_NAME) {
      set_error_span_from_node(parser, node);
      return NK_ERR_NUMBERED_REF_WITH_NAMED_GROUPS;
    }
    size_t entry_index = SIZE_MAX;
    if (ink_find_capture_entry(parser, &back_ref->name_buf, &entry_index) != NK_SUCCESS) {
      set_error_span_from_node(parser, node);
      return NK_ERR_UNDEFINED_GROUP;
    }
    // All the groups of the name are the candidates, also the ones defined
    // after the reference, as `MatchData` resolves the name.
    back_ref->resolved_capture_name_map_entry_index = entry_index;
    back_ref->resolved_capture_num_count = parser->capture_entries[entry_index].capture_nums_len;
    return NK_SUCCESS;
  }

  if (
    back_ref->target_kind != NK_REF_TARGET_KIND_CAPTURE_NUM ||
    !is_valid_numeric_capture_ref(parser, back_ref->capture_num)
  ) {
    set_error_span_from_node(parser, node);
    return NK_ERR_UNDEFINED_GROUP;
  }
  back_ref->resolved_capture_name_map_entry_index = (size_t)back_ref->capture_num - 1;
  back_ref->resolved_capture_num_count = 1;
  return NK_SUCCESS;
}

static nk_error_t resolve_conditional(ink_parser_t* parser, nk_node_t* node) {
  nk_conditional_node_t* conditional = (nk_conditional_node_t*)node;
  if (parser->has_named_captures) {
    if (conditional->target_kind != NK_REF_TARGET_KIND_NAME) {
      set_error_span_from_node(parser, node);
      return NK_ERR_NUMBERED_REF_WITH_NAMED_GROUPS;
    }
    size_t entry_index = SIZE_MAX;
    if (ink_find_capture_entry(parser, &conditional->name_buf, &entry_index) != NK_SUCCESS) {
      set_error_span_from_node(parser, node);
      return NK_ERR_UNDEFINED_GROUP;
    }
    conditional->resolved_capture_name_map_entry_index = entry_index;
    conditional->resolved_capture_num_count = parser->capture_entries[entry_index].capture_nums_len;
    return NK_SUCCESS;
  }

  if (
    conditional->target_kind != NK_REF_TARGET_KIND_CAPTURE_NUM ||
    !is_valid_numeric_capture_ref(parser, conditional->capture_num)
  ) {
    set_error_span_from_node(parser, node);
    return NK_ERR_UNDEFINED_GROUP;
  }
  conditional->resolved_capture_name_map_entry_index = (size_t)conditional->capture_num - 1;
  conditional->resolved_capture_num_count = 1;
  return NK_SUCCESS;
}

static nk_error_t resolve_call(ink_parser_t* parser, nk_node_t* node) {
  nk_call_node_t* call = (nk_call_node_t*)node;
  if (call->target_kind == NK_CALL_TARGET_KIND_ROOT) {
    call->resolved_capture_num = 0;
    return NK_SUCCESS;
  }

  if (parser->has_named_captures) {
    if (call->target_kind != NK_CALL_TARGET_KIND_NAME) {
      set_error_span_from_node(parser, node);
      return NK_ERR_NUMBERED_REF_WITH_NAMED_GROUPS;
    }
    size_t entry_index = SIZE_MAX;
    if (ink_find_capture_entry(parser, &call->name_buf, &entry_index) != NK_SUCCESS) {
      set_error_span_from_node(parser, node);
      return NK_ERR_UNDEFINED_GROUP;
    }
    ink_capture_entry_t* entry = &parser->capture_entries[entry_index];
    if (entry->capture_nums_len != 1) {
      set_error_span_from_node(parser, node);
      return NK_ERR_AMBIGUOUS_SUBEXP_CALL;
    }
    call->resolved_capture_num = entry->capture_nums[0];
    return NK_SUCCESS;
  }

  if (
    call->target_kind != NK_CALL_TARGET_KIND_CAPTURE_NUM || !is_valid_numeric_capture_ref(parser, call->capture_num)
  ) {
    set_error_span_from_node(parser, node);
    return NK_ERR_UNDEFINED_GROUP;
  }
  call->resolved_capture_num = call->capture_num;
  return NK_SUCCESS;
}

static nk_error_t resolve_refs_impl(ink_parser_t* parser, nk_node_t* node) {
  if (node == NULL) {
    return NK_SUCCESS;
  }
  switch (node->type) {
    case NK_NODE_TYPE_UNKNOWN:
    case NK_NODE_TYPE_LITERAL:
    case NK_NODE_TYPE_CHAR_CLASS:
    case NK_NODE_TYPE_CHAR_TYPE:
    case NK_NODE_TYPE_CHAR_PROP:
    case NK_NODE_TYPE_CHAR_NAME:
    case NK_NODE_TYPE_DOT:
    case NK_NODE_TYPE_NEWLINE:
    case NK_NODE_TYPE_GRAPHEME_CLUSTER:
    case NK_NODE_TYPE_KEEP:
      return NK_SUCCESS;
    case NK_NODE_TYPE_BACK_REF:
      return resolve_back_ref(parser, node);
    case NK_NODE_TYPE_CALL:
      return resolve_call(parser, node);
    case NK_NODE_TYPE_ASSERTION:
      return resolve_refs_impl(parser, ((nk_assertion_node_t*)node)->child);
    case NK_NODE_TYPE_QUANTIFIER:
      return resolve_refs_impl(parser, ((nk_quantifier_node_t*)node)->child);
    case NK_NODE_TYPE_CAPTURE:
      return resolve_refs_impl(parser, ((nk_capture_node_t*)node)->child);
    case NK_NODE_TYPE_GROUP:
      return resolve_refs_impl(parser, ((nk_group_node_t*)node)->child);
    case NK_NODE_TYPE_ATOMIC:
      return resolve_refs_impl(parser, ((nk_atomic_node_t*)node)->child);
    case NK_NODE_TYPE_ABSENCE:
      return resolve_refs_impl(parser, ((nk_absence_node_t*)node)->child);
    case NK_NODE_TYPE_CONDITIONAL:
    {
      nk_error_t err = resolve_conditional(parser, node);
      if (err != NK_SUCCESS) {
        return err;
      }
      err = resolve_refs_impl(parser, ((nk_conditional_node_t*)node)->yes_child);
      if (err != NK_SUCCESS) {
        return err;
      }
      return resolve_refs_impl(parser, ((nk_conditional_node_t*)node)->no_child);
    }
    case NK_NODE_TYPE_CONCAT:
    {
      const nk_concat_node_t* concat = (const nk_concat_node_t*)node;
      for (size_t i = 0; i < concat->children_len; i++) {
        nk_error_t err = resolve_refs_impl(parser, concat->children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    }
    case NK_NODE_TYPE_ALT:
    {
      const nk_alt_node_t* alt = (const nk_alt_node_t*)node;
      for (size_t i = 0; i < alt->children_len; i++) {
        nk_error_t err = resolve_refs_impl(parser, alt->children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    }
  }
  return NK_ERR_PARSER_BUG;
}

static nk_error_t resolve_refs(ink_parser_t* parser, nk_node_t* root_node) {
  if (root_node == NULL) {
    return NK_SUCCESS;
  }
  return resolve_refs_impl(parser, root_node);
}

nk_error_t ink_parser_postprocess(ink_parser_t* parser, nk_node_t* root_node) {
  parser->error_bytes = NULL;
  parser->error_bytes_end = NULL;
  ink_clear_capture_data(parser);
  clear_resolved_refs_impl(root_node);

  nk_error_t err = set_capture_num(parser, root_node);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = build_capture_entries(parser, root_node);
  if (err != NK_SUCCESS) {
    return err;
  }

  err = resolve_refs(parser, root_node);
  if (err != NK_SUCCESS) {
    return err;
  }
  return parser->warnings_error;
}

nk_error_t
ink_node_get_resolved_capture_nums(const ink_parser_t* parser, const nk_node_t* node, uint32_t* out_capture_nums) {
  if (parser == NULL || node == NULL || out_capture_nums == NULL) {
    return NK_ERR_INTERNAL_ERROR;
  }

  size_t entry_index = INK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED;
  size_t count = 0;
  switch (node->type) {
    case NK_NODE_TYPE_BACK_REF:
    {
      const nk_back_ref_node_t* back_ref = (const nk_back_ref_node_t*)node;
      entry_index = back_ref->resolved_capture_name_map_entry_index;
      count = back_ref->resolved_capture_num_count;
      break;
    }
    case NK_NODE_TYPE_CONDITIONAL:
    {
      const nk_conditional_node_t* conditional = (const nk_conditional_node_t*)node;
      entry_index = conditional->resolved_capture_name_map_entry_index;
      count = conditional->resolved_capture_num_count;
      break;
    }
    default:
      return NK_ERR_INTERNAL_ERROR;
  }

  if (count == 0) {
    return NK_SUCCESS;
  }
  if (entry_index == INK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED || entry_index >= parser->capture_entries_len) {
    return NK_ERR_INTERNAL_ERROR;
  }

  const ink_capture_entry_t* entry = &parser->capture_entries[entry_index];
  if (count > entry->capture_nums_len) {
    return NK_ERR_INTERNAL_ERROR;
  }
  memcpy(out_capture_nums, entry->capture_nums, sizeof(uint32_t) * count);
  return NK_SUCCESS;
}

static nk_error_t set_error(nk_parser_error_t* out_error, nk_error_t err, size_t offset, size_t length) {
  if (out_error != NULL) {
    *out_error = (nk_parser_error_t){.error = err, .offset = offset, .length = length};
  }
  return err;
}

nk_error_t ink_parse(ink_parser_t* parser, nk_node_t** out_root, nk_parser_error_t* out_error) {
  nk_error_t err = ink_parser_parse(parser, out_root);
  if (err == NK_SUCCESS && *out_root != NULL) {
    err = ink_parser_postprocess(parser, *out_root);
  }
  if (err == NK_SUCCESS) {
    return NK_SUCCESS;
  }
  if (parser->error_bytes == NULL) {
    return set_error(out_error, err, 0, 0);
  }
  size_t length = parser->error_bytes_end != NULL && parser->error_bytes_end >= parser->error_bytes
                    ? (size_t)(parser->error_bytes_end - parser->error_bytes)
                    : 0;
  return set_error(out_error, err, (size_t)(parser->error_bytes - parser->pattern_bytes_begin), length);
}

static nk_error_t capture_entries_of(nk_parse_result_t* result) {
  const ink_parser_t* parser = &result->parser;
  size_t len = parser->capture_entries_len;
  if (len == 0) {
    return NK_SUCCESS;
  }
  if (len > SIZE_MAX / sizeof(nk_capture_entry_t)) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  nk_capture_entry_t* entries = NARAKU_XMALLOC(len * sizeof(nk_capture_entry_t));
  if (entries == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  for (size_t i = 0; i < len; i++) {
    const ink_capture_entry_t* entry = &parser->capture_entries[i];
    bool named = parser->has_named_captures;
    entries[i] = (nk_capture_entry_t){
      .name_bytes = named ? entry->name_buf.bytes : NULL,
      .name_bytes_end = named ? entry->name_buf.bytes_end : NULL,
      .name_offset = named ? entry->name_offset : 0,
      .name_length = named ? entry->name_length : 0,
      .capture_nums = entry->capture_nums,
      .capture_nums_len = entry->capture_nums_len,
    };
  }
  result->capture_entries = entries;
  result->capture_entries_len = len;
  return NK_SUCCESS;
}

nk_error_t nk_parse(
  const uint8_t* pattern_bytes,
  const uint8_t* pattern_bytes_end,
  const nk_encoding_t* enc,
  nk_parser_options_t options,
  nk_parser_error_t* out_error,
  nk_parse_result_t** out_result
) {
  *out_result = NULL;
  set_error(out_error, NK_SUCCESS, 0, 0);
  nk_parse_result_t* result = NARAKU_XMALLOC(sizeof(nk_parse_result_t));
  if (result == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  result->root = NULL;
  result->capture_entries = NULL;
  result->capture_entries_len = 0;
  nk_error_t err = ink_parser_init(pattern_bytes, pattern_bytes_end, enc, enc->scheme, options, &result->parser);
  if (err != NK_SUCCESS) {
    NARAKU_XFREE_SIZED(result, sizeof(nk_parse_result_t));
    return err;
  }
  err = ink_parse(&result->parser, &result->root, out_error);
  if (err == NK_SUCCESS) {
    err = capture_entries_of(result);
    if (err != NK_SUCCESS) {
      nk_parse_result_free(result);
      return err;
    }
  } else {
    result->root = NULL;
  }
  *out_result = result;
  return err;
}

const nk_node_t* nk_parse_result_root(const nk_parse_result_t* result) {
  return result->root;
}

const nk_parser_warning_t* nk_parse_result_warnings(const nk_parse_result_t* result, size_t* out_len) {
  return ink_parser_warnings(&result->parser, out_len);
}

const nk_execution_settings_t* nk_parse_result_execution_settings(const nk_parse_result_t* result) {
  return ink_parser_execution_settings(&result->parser);
}

nk_error_t
nk_node_get_resolved_capture_nums(const nk_parse_result_t* result, const nk_node_t* node, uint32_t* out_capture_nums) {
  return ink_node_get_resolved_capture_nums(result != NULL ? &result->parser : NULL, node, out_capture_nums);
}

const nk_pattern_limits_t* nk_parse_result_limits(const nk_parse_result_t* result) {
  return &result->parser.limits;
}

uint32_t nk_parse_result_num_capture_groups(const nk_parse_result_t* result) {
  return result->parser.num_capture_groups;
}

bool nk_parse_result_has_named_captures(const nk_parse_result_t* result) {
  return result->parser.has_named_captures;
}

const nk_capture_entry_t* nk_parse_result_capture_entries(const nk_parse_result_t* result, size_t* out_len) {
  *out_len = result->capture_entries_len;
  return result->capture_entries;
}

void nk_parse_result_free(nk_parse_result_t* result) {
  if (result == NULL) {
    return;
  }
  NARAKU_XFREE_SIZED(result->capture_entries, result->capture_entries_len * sizeof(nk_capture_entry_t));
  ink_parser_free(&result->parser);
  NARAKU_XFREE_SIZED(result, sizeof(nk_parse_result_t));
}
