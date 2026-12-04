#include <naraku_syntax.h>
#include <internal/naraku_arena_internal.h>
#include <internal/naraku_syntax_internal.h>

#include <stdint.h>
#include <string.h>

static inline void set_error_span_from_node(nk_parser_t* parser, nk_node_t* node) {
  parser->error_bytes = parser->pattern_bytes_begin + node->base.span_offset;
  parser->error_bytes_end = parser->error_bytes + node->base.span_length;
}

static nk_error_t set_capture_num_impl(nk_node_t* node, uint32_t* next_capture_num) {
  if (node == NULL) {
    return NK_SUCCESS;
  }
  switch (node->base.type) {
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
      return set_capture_num_impl(node->assertion.child, next_capture_num);
    case NK_NODE_TYPE_QUANTIFIER:
      return set_capture_num_impl(node->quantifier.child, next_capture_num);
    case NK_NODE_TYPE_CAPTURE:
    {
      if (node->capture.has_name) {
        node->capture.capture_num = *next_capture_num;
        if (*next_capture_num == UINT32_MAX) {
          return NK_ERR_TOO_MANY_CAPTURE_GROUPS;
        }
        *next_capture_num += 1;
        return set_capture_num_impl(node->capture.child, next_capture_num);
      }

      nk_node_t* child = node->capture.child;
      node->base.type = NK_NODE_TYPE_GROUP;
      node->group.child = child;
      return set_capture_num_impl(node->group.child, next_capture_num);
    }
    case NK_NODE_TYPE_GROUP:
      return set_capture_num_impl(node->group.child, next_capture_num);
    case NK_NODE_TYPE_ATOMIC:
      return set_capture_num_impl(node->atomic.child, next_capture_num);
    case NK_NODE_TYPE_ABSENCE:
      return set_capture_num_impl(node->absence.child, next_capture_num);
    case NK_NODE_TYPE_CONDITIONAL:
    {
      nk_error_t err = set_capture_num_impl(node->conditional.yes_child, next_capture_num);
      if (err != NK_SUCCESS) {
        return err;
      }
      return set_capture_num_impl(node->conditional.no_child, next_capture_num);
    }
    case NK_NODE_TYPE_CONCAT:
      for (size_t i = 0; i < node->concat.children_len; i++) {
        nk_error_t err = set_capture_num_impl(node->concat.children[i], next_capture_num);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    case NK_NODE_TYPE_ALT:
      for (size_t i = 0; i < node->alt.children_len; i++) {
        nk_error_t err = set_capture_num_impl(node->alt.children[i], next_capture_num);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
  }
  return NK_ERR_PARSER_BUG;
}

static nk_error_t set_capture_num(nk_parser_t* parser, nk_node_t* root_node) {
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

static nk_error_t collect_named_capture_entries_impl(nk_parser_t* parser, nk_node_t* node) {
  if (node == NULL) {
    return NK_SUCCESS;
  }

  switch (node->base.type) {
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
      return collect_named_capture_entries_impl(parser, node->assertion.child);
    case NK_NODE_TYPE_QUANTIFIER:
      return collect_named_capture_entries_impl(parser, node->quantifier.child);
    case NK_NODE_TYPE_CAPTURE:
    {
      size_t entry_index = SIZE_MAX;
      nk_error_t err = ink_capture_entry_for_name(parser, &node->capture.name_buf, &entry_index);
      if (err != NK_SUCCESS) {
        return err;
      }
      nk_capture_entry_t* entry = &parser->capture_entries[entry_index];
      if (entry->capture_nums_len == 0) {  // the first group of the name
        entry->name_offset = node->capture.name_offset;
        entry->name_length = node->capture.name_length;
      }
      err = ink_append_capture_num(&parser->arena, entry, node->capture.capture_num);
      if (err != NK_SUCCESS) {
        return err;
      }
      return collect_named_capture_entries_impl(parser, node->capture.child);
    }
    case NK_NODE_TYPE_GROUP:
      return collect_named_capture_entries_impl(parser, node->group.child);
    case NK_NODE_TYPE_ATOMIC:
      return collect_named_capture_entries_impl(parser, node->atomic.child);
    case NK_NODE_TYPE_ABSENCE:
      return collect_named_capture_entries_impl(parser, node->absence.child);
    case NK_NODE_TYPE_CONDITIONAL:
    {
      nk_error_t err = collect_named_capture_entries_impl(parser, node->conditional.yes_child);
      if (err != NK_SUCCESS) {
        return err;
      }
      return collect_named_capture_entries_impl(parser, node->conditional.no_child);
    }
    case NK_NODE_TYPE_CONCAT:
      for (size_t i = 0; i < node->concat.children_len; i++) {
        nk_error_t err = collect_named_capture_entries_impl(parser, node->concat.children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    case NK_NODE_TYPE_ALT:
      for (size_t i = 0; i < node->alt.children_len; i++) {
        nk_error_t err = collect_named_capture_entries_impl(parser, node->alt.children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
  }
  return NK_ERR_PARSER_BUG;
}

static nk_error_t build_capture_entries(nk_parser_t* parser, nk_node_t* root_node) {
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

static inline bool is_valid_numeric_capture_ref(const nk_parser_t* parser, uint32_t capture_num) {
  return capture_num > 0 && capture_num <= parser->num_capture_groups;
}

static void clear_resolved_refs_impl(nk_node_t* node) {
  if (node == NULL) {
    return;
  }
  switch (node->base.type) {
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
      node->back_ref.resolved_capture_name_map_entry_index = NK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED;
      node->back_ref.resolved_capture_num_count = 0;
      return;
    case NK_NODE_TYPE_CALL:
      node->call.resolved_capture_num = 0;
      return;
    case NK_NODE_TYPE_ASSERTION:
      clear_resolved_refs_impl(node->assertion.child);
      return;
    case NK_NODE_TYPE_QUANTIFIER:
      clear_resolved_refs_impl(node->quantifier.child);
      return;
    case NK_NODE_TYPE_CAPTURE:
      clear_resolved_refs_impl(node->capture.child);
      return;
    case NK_NODE_TYPE_GROUP:
      clear_resolved_refs_impl(node->group.child);
      return;
    case NK_NODE_TYPE_ATOMIC:
      clear_resolved_refs_impl(node->atomic.child);
      return;
    case NK_NODE_TYPE_ABSENCE:
      clear_resolved_refs_impl(node->absence.child);
      return;
    case NK_NODE_TYPE_CONDITIONAL:
      node->conditional.resolved_capture_name_map_entry_index = NK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED;
      node->conditional.resolved_capture_num_count = 0;
      clear_resolved_refs_impl(node->conditional.yes_child);
      clear_resolved_refs_impl(node->conditional.no_child);
      return;
    case NK_NODE_TYPE_CONCAT:
      for (size_t i = 0; i < node->concat.children_len; i++) clear_resolved_refs_impl(node->concat.children[i]);
      return;
    case NK_NODE_TYPE_ALT:
      for (size_t i = 0; i < node->alt.children_len; i++) clear_resolved_refs_impl(node->alt.children[i]);
      return;
  }
}

// The references (back-references, conditions, and calls) are resolved by
// the same rules, with the same errors: in a pattern with named groups, only
// by names; without them, only by numbers (a name refers to no group).

static nk_error_t resolve_back_ref(nk_parser_t* parser, nk_node_t* node) {
  if (parser->has_named_captures) {
    if (node->back_ref.target_kind != NK_REF_TARGET_KIND_NAME) {
      set_error_span_from_node(parser, node);
      return NK_ERR_NUMBERED_REF_WITH_NAMED_GROUPS;
    }
    size_t entry_index = SIZE_MAX;
    if (ink_find_capture_entry(parser, &node->back_ref.name_buf, &entry_index) != NK_SUCCESS) {
      set_error_span_from_node(parser, node);
      return NK_ERR_UNDEFINED_GROUP;
    }
    // All the groups of the name are the candidates, also the ones defined
    // after the reference, as `MatchData` resolves the name.
    node->back_ref.resolved_capture_name_map_entry_index = entry_index;
    node->back_ref.resolved_capture_num_count = parser->capture_entries[entry_index].capture_nums_len;
    return NK_SUCCESS;
  }

  if (
    node->back_ref.target_kind != NK_REF_TARGET_KIND_CAPTURE_NUM ||
    !is_valid_numeric_capture_ref(parser, node->back_ref.capture_num)
  ) {
    set_error_span_from_node(parser, node);
    return NK_ERR_UNDEFINED_GROUP;
  }
  node->back_ref.resolved_capture_name_map_entry_index = (size_t)node->back_ref.capture_num - 1;
  node->back_ref.resolved_capture_num_count = 1;
  return NK_SUCCESS;
}

static nk_error_t resolve_conditional(nk_parser_t* parser, nk_node_t* node) {
  if (parser->has_named_captures) {
    if (node->conditional.target_kind != NK_REF_TARGET_KIND_NAME) {
      set_error_span_from_node(parser, node);
      return NK_ERR_NUMBERED_REF_WITH_NAMED_GROUPS;
    }
    size_t entry_index = SIZE_MAX;
    if (ink_find_capture_entry(parser, &node->conditional.name_buf, &entry_index) != NK_SUCCESS) {
      set_error_span_from_node(parser, node);
      return NK_ERR_UNDEFINED_GROUP;
    }
    // All the groups of the name are the candidates, also the ones defined
    // after the reference, as `MatchData` resolves the name.
    node->conditional.resolved_capture_name_map_entry_index = entry_index;
    node->conditional.resolved_capture_num_count = parser->capture_entries[entry_index].capture_nums_len;
    return NK_SUCCESS;
  }

  if (
    node->conditional.target_kind != NK_REF_TARGET_KIND_CAPTURE_NUM ||
    !is_valid_numeric_capture_ref(parser, node->conditional.capture_num)
  ) {
    set_error_span_from_node(parser, node);
    return NK_ERR_UNDEFINED_GROUP;
  }
  node->conditional.resolved_capture_name_map_entry_index = (size_t)node->conditional.capture_num - 1;
  node->conditional.resolved_capture_num_count = 1;
  return NK_SUCCESS;
}

static nk_error_t resolve_call(nk_parser_t* parser, nk_node_t* node) {
  if (node->call.target_kind == NK_CALL_TARGET_KIND_ROOT) {
    node->call.resolved_capture_num = 0;
    return NK_SUCCESS;
  }

  if (parser->has_named_captures) {
    if (node->call.target_kind != NK_CALL_TARGET_KIND_NAME) {
      set_error_span_from_node(parser, node);
      return NK_ERR_NUMBERED_REF_WITH_NAMED_GROUPS;
    }
    size_t entry_index = SIZE_MAX;
    if (ink_find_capture_entry(parser, &node->call.name_buf, &entry_index) != NK_SUCCESS) {
      set_error_span_from_node(parser, node);
      return NK_ERR_UNDEFINED_GROUP;
    }
    nk_capture_entry_t* entry = &parser->capture_entries[entry_index];
    if (entry->capture_nums_len != 1) {
      set_error_span_from_node(parser, node);
      return NK_ERR_AMBIGUOUS_SUBEXP_CALL;
    }
    node->call.resolved_capture_num = entry->capture_nums[0];
    return NK_SUCCESS;
  }

  if (
    node->call.target_kind != NK_CALL_TARGET_KIND_CAPTURE_NUM ||
    !is_valid_numeric_capture_ref(parser, node->call.capture_num)
  ) {
    set_error_span_from_node(parser, node);
    return NK_ERR_UNDEFINED_GROUP;
  }
  node->call.resolved_capture_num = node->call.capture_num;
  return NK_SUCCESS;
}

static nk_error_t resolve_refs_impl(nk_parser_t* parser, nk_node_t* node) {
  if (node == NULL) {
    return NK_SUCCESS;
  }
  switch (node->base.type) {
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
      return resolve_refs_impl(parser, node->assertion.child);
    case NK_NODE_TYPE_QUANTIFIER:
      return resolve_refs_impl(parser, node->quantifier.child);
    case NK_NODE_TYPE_CAPTURE:
      return resolve_refs_impl(parser, node->capture.child);
    case NK_NODE_TYPE_GROUP:
      return resolve_refs_impl(parser, node->group.child);
    case NK_NODE_TYPE_ATOMIC:
      return resolve_refs_impl(parser, node->atomic.child);
    case NK_NODE_TYPE_ABSENCE:
      return resolve_refs_impl(parser, node->absence.child);
    case NK_NODE_TYPE_CONDITIONAL:
    {
      nk_error_t err = resolve_conditional(parser, node);
      if (err != NK_SUCCESS) {
        return err;
      }
      err = resolve_refs_impl(parser, node->conditional.yes_child);
      if (err != NK_SUCCESS) {
        return err;
      }
      return resolve_refs_impl(parser, node->conditional.no_child);
    }
    case NK_NODE_TYPE_CONCAT:
      for (size_t i = 0; i < node->concat.children_len; i++) {
        nk_error_t err = resolve_refs_impl(parser, node->concat.children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
    case NK_NODE_TYPE_ALT:
      for (size_t i = 0; i < node->alt.children_len; i++) {
        nk_error_t err = resolve_refs_impl(parser, node->alt.children[i]);
        if (err != NK_SUCCESS) {
          return err;
        }
      }
      return NK_SUCCESS;
  }
  return NK_ERR_PARSER_BUG;
}

static nk_error_t resolve_refs(nk_parser_t* parser, nk_node_t* root_node) {
  if (root_node == NULL) {
    return NK_SUCCESS;
  }
  return resolve_refs_impl(parser, root_node);
}

nk_error_t nk_parser_postprocess(nk_parser_t* parser, nk_node_t* root_node) {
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
nk_node_get_resolved_capture_nums(const nk_parser_t* parser, const nk_node_t* node, uint32_t* out_capture_nums) {
  if (parser == NULL || node == NULL || out_capture_nums == NULL) {
    return NK_ERR_INTERNAL_ERROR;
  }

  size_t entry_index = NK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED;
  size_t count = 0;
  switch (node->base.type) {
    case NK_NODE_TYPE_BACK_REF:
      entry_index = node->back_ref.resolved_capture_name_map_entry_index;
      count = node->back_ref.resolved_capture_num_count;
      break;
    case NK_NODE_TYPE_CONDITIONAL:
      entry_index = node->conditional.resolved_capture_name_map_entry_index;
      count = node->conditional.resolved_capture_num_count;
      break;
    default:
      return NK_ERR_INTERNAL_ERROR;
  }

  if (count == 0) {
    return NK_SUCCESS;
  }
  if (entry_index == NK_CAPTURE_NAME_MAP_ENTRY_INDEX_UNRESOLVED || entry_index >= parser->capture_entries_len) {
    return NK_ERR_INTERNAL_ERROR;
  }

  const nk_capture_entry_t* entry = &parser->capture_entries[entry_index];
  if (count > entry->capture_nums_len) {
    return NK_ERR_INTERNAL_ERROR;
  }
  memcpy(out_capture_nums, entry->capture_nums, sizeof(uint32_t) * count);
  return NK_SUCCESS;
}
