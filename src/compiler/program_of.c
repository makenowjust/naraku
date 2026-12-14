#include <naraku/internal/allocator.h>
#include <naraku/internal/compile.h>
#include <naraku/internal/syntax.h>

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define CHECK_MEMO_DEP(NAME) \
  typedef char memo_dep_##NAME##_check_t[INK_MEMO_LOCATIONS_##NAME == (uint32_t)INK_MEMO_DEP_##NAME ? 1 : -1];
CHECK_MEMO_DEP(COUNT)
CHECK_MEMO_DEP(EMPTY)
CHECK_MEMO_DEP(EMPTY_SKIP)
CHECK_MEMO_DEP(ATOMIC)
CHECK_MEMO_DEP(GROUP)
CHECK_MEMO_DEP(REMAINING)
CHECK_MEMO_DEP(GROUP_EMPTY)
CHECK_MEMO_DEP(GROUP_SET)
CHECK_MEMO_DEP(GROUP_ENTERED)
CHECK_MEMO_DEP(NEAREST_END)
#undef CHECK_MEMO_DEP

typedef char memo_max_groups_check_t[INK_MEMO_LOCATIONS_MAX_GROUPS_OF_LOCATION == INK_MEMO_MAX_GROUPS ? 1 : -1];
typedef char teddy_max_literals_check_t[INK_PREFILTER_LITERALS_MAX_LITERALS == INK_TEDDY_MAX_LITERALS ? 1 : -1];
typedef char max_classes_check_t[INK_ALPHABET_MAX_CLASSES == INK_MAX_CLASSES ? 1 : -1];
typedef char max_parts_check_t[INK_PIPELINE_MAX_PARTS == (size_t)INK_SLOT_A_MAX + 1 ? 1 : -1];
typedef char no_memo_check_t[INK_LOWERING_NO_MEMO == INK_NO_MEMO ? 1 : -1];
// The ranges of a code set are those of the Lowering, read as `first, last, ...`.
typedef char range_size_check_t[sizeof(nk_range_t) == 2 * sizeof(uint32_t) ? 1 : -1];
typedef char range_first_check_t[offsetof(nk_range_t, first) == 0 ? 1 : -1];
typedef char range_last_check_t[offsetof(nk_range_t, last) == sizeof(uint32_t) ? 1 : -1];

static void* alloc_items(ink_compiler_t* compiler, ink_arena_t* arena, size_t n, size_t size) {
  if (n == 0) {
    return NULL;
  }
  if (n > SIZE_MAX / size) {
    ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);
  }
  return ink_compiler_alloc(compiler, arena, n * size);
}

static ink_nfa_t
nfa_of(ink_compiler_t* compiler, ink_arena_t* arena, const ink_alphabet_nfa_state_array_t* states, uint32_t start) {
  ink_nfa_state_t* nfa_states = alloc_items(compiler, arena, states->len, sizeof(ink_nfa_state_t));
  for (size_t i = 0; i < states->len; i++) {
    const ink_alphabet_nfa_state_t* state = &states->items[i];
    nfa_states[i] = (ink_nfa_state_t){
      .op = (uint32_t)state->op,
      .arg = state->arg,
      .next = state->next,
    };
  }
  return (ink_nfa_t){.states = nfa_states, .num_states = states->len, .start = start, .search_start = start};
}

static ink_alphabet_t alphabet_of(ink_alphabet_classes_optional_t classes) {
  if (!classes.present) {
    return (ink_alphabet_t){.num_classes = 0};
  }
  return (ink_alphabet_t){
    .num_classes = classes.value.num_classes,
    .invalid = classes.value.invalid,
    .end = classes.value.end,
    .final_newline = classes.value.final_newline,
    .ranges = classes.value.ranges->items,
    .num_ranges = classes.value.ranges->len / 2,
  };
}

static void parts_of(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const ink_pipeline_lowered_t* lowered,
  ink_program_desc_t* desc
) {
  size_t num_units = lowered->num_units;
  ink_insn_t* insns = alloc_items(compiler, arena, num_units, sizeof(ink_insn_t));
  size_t unit = 0;
  for (size_t i = 0; i < lowered->insns->len; i++) {
    const ink_lowering_insn_t* insn = &lowered->insns->items[i];
    const uint32_t operands[3] = {insn->a, insn->b, insn->c};
    INK_ASSERT(unit + ink_insn_units((size_t)insn->op) <= num_units);
    // The parts of the program are at most `Pipeline::MAX_PARTS`.
    if (!ink_insn_encode((size_t)insn->op, operands, &insns[unit])) {
      ink_compiler_throw(compiler, NK_ERR_INTERNAL_ERROR);
    }
    unit += ink_insn_units((size_t)insn->op);
  }
  INK_ASSERT(unit == num_units);
  desc->insns = insns;
  desc->num_insns = num_units;

  ink_bytes_t* strs = alloc_items(compiler, arena, lowered->strs->len, sizeof(ink_bytes_t));
  for (size_t i = 0; i < lowered->strs->len; i++) {
    strs[i] = (ink_bytes_t){.bytes = lowered->strs->items[i]->items, .len = lowered->strs->items[i]->len};
  }
  desc->strs = strs;
  desc->num_strs = lowered->strs->len;

  ink_codes_t* fold_strs = alloc_items(compiler, arena, lowered->fold_strs->len, sizeof(ink_codes_t));
  for (size_t i = 0; i < lowered->fold_strs->len; i++) {
    fold_strs[i] =
      (ink_codes_t){.codes = lowered->fold_strs->items[i]->items, .len = lowered->fold_strs->items[i]->len};
  }
  desc->fold_strs = fold_strs;
  desc->num_fold_strs = lowered->fold_strs->len;

  ink_fold_t* folds = alloc_items(compiler, arena, lowered->folds->len, sizeof(ink_fold_t));
  for (size_t i = 0; i < lowered->folds->len; i++) {
    const ink_ir_fold_t* fold = &lowered->folds->items[i];
    folds[i].mode = fold->charset_mode;
    folds[i].case_fold.kind = fold->kind;
    folds[i].case_fold.locale = fold->locale;
  }
  desc->folds = folds;
  desc->num_folds = lowered->folds->len;

  ink_code_set_t* sets = alloc_items(compiler, arena, lowered->sets->len, sizeof(ink_code_set_t));
  for (size_t i = 0; i < lowered->sets->len; i++) {
    const ink_range_array_t* ranges = lowered->sets->items[i];
    sets[i] = (ink_code_set_t){.num_ranges = ranges->len, .ranges = ranges->len == 0 ? NULL : &ranges->items[0].first};
  }
  desc->sets = sets;
  desc->num_sets = lowered->sets->len;

  ink_groups_t* group_lists = alloc_items(compiler, arena, lowered->group_lists->len, sizeof(ink_groups_t));
  for (size_t i = 0; i < lowered->group_lists->len; i++) {
    group_lists[i] =
      (ink_groups_t){.nums = lowered->group_lists->items[i]->items, .len = lowered->group_lists->items[i]->len};
  }
  desc->group_lists = group_lists;
  desc->num_group_lists = lowered->group_lists->len;

  // No upper bound is `UINT64_MAX` in both, as `INK_REPEAT_INFINITE`.
  ink_repeat_t* repeats = alloc_items(compiler, arena, lowered->repeats->len, sizeof(ink_repeat_t));
  for (size_t i = 0; i < lowered->repeats->len; i++) {
    const ink_ir_repetition_t* repeat = &lowered->repeats->items[i];
    if (lowered->repeat_exits->items[i] > UINT32_MAX) {
      ink_compiler_throw(compiler, NK_ERR_INTERNAL_ERROR);
    }
    repeats[i] = (ink_repeat_t){
      .max = repeat->max,
      .min = repeat->min,
      .exit = (uint32_t)lowered->repeat_exits->items[i],
      .checks_empty = repeat->checks_empty,
    };
  }
  desc->repeats = repeats;
  desc->num_repeats = lowered->repeats->len;
  desc->num_atomics = lowered->num_atomics;
  desc->num_looks = lowered->num_looks;
  desc->num_shortest_matches = lowered->num_shortest_matches;
  desc->num_captures = lowered->num_captures;
}

static void
memo_of(ink_compiler_t* compiler, ink_arena_t* arena, const ink_pipeline_lowered_t* lowered, ink_program_desc_t* desc) {
  ink_lowering_memoization_t memo = lowered->memo;
  ink_memo_location_t* locations = alloc_items(compiler, arena, memo.locations->len, sizeof(ink_memo_location_t));
  for (size_t i = 0; i < memo.locations->len; i++) {
    const ink_lowering_memo_location_t* location = &memo.locations->items[i];
    size_t look_end = location->look_end == SIZE_MAX ? INK_NO_MEMO : location->look_end;
    if (location->dep_begin > UINT32_MAX || location->num_deps > UINT32_MAX || look_end > UINT32_MAX) {
      ink_compiler_throw(compiler, NK_ERR_INTERNAL_ERROR);
    }
    locations[i] = (ink_memo_location_t){
      .dep_begin = (uint32_t)location->dep_begin,
      .num_deps = (uint32_t)location->num_deps,
      .look_end = (uint32_t)look_end,
      .look_captures = location->captures,
    };
  }
  ink_memo_dep_t* deps = alloc_items(compiler, arena, memo.deps->len, sizeof(ink_memo_dep_t));
  for (size_t i = 0; i < memo.deps->len; i++) {
    const ink_memo_locations_dep_t* dep = &memo.deps->items[i];
    if (dep->index > UINT32_MAX || dep->radix > UINT32_MAX) {
      ink_compiler_throw(compiler, NK_ERR_INTERNAL_ERROR);
    }
    deps[i] = (ink_memo_dep_t){.kind = dep->kind, .index = (uint32_t)dep->index, .radix = (uint32_t)dep->radix};
  }
  desc->memo_locations = locations;
  desc->num_memo_locations = memo.locations->len;
  desc->memo_deps = deps;
  desc->num_memo_deps = memo.deps->len;
  desc->memo_linear = memo.linear;
  desc->memo_backward = lowered->memo_backward;
}

static void automata_of(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const ink_pipeline_lowered_t* lowered,
  ink_program_desc_t* desc
) {
  if (lowered->nfa.present) {
    const ink_automaton_nfa_t* nfa = &lowered->nfa.value;
    desc->nfa = nfa_of(compiler, arena, nfa->states, nfa->start);
    desc->nfa.search_start = nfa->search_start;
    desc->reverse_nfa = nfa_of(compiler, arena, nfa->reverse_states, nfa->reverse_start);
    desc->reverse_nfa.search_start = nfa->reverse_search_start;
    desc->alphabet = alphabet_of(nfa->alphabet);
  }
  if (!lowered->absences.present) {
    return;
  }
  const ink_automaton_absences_t* absences = &lowered->absences.value;
  if (absences->absences->len != desc->num_shortest_matches) {
    ink_compiler_throw(compiler, NK_ERR_INTERNAL_ERROR);
  }
  ink_absence_t* out = alloc_items(compiler, arena, absences->absences->len, sizeof(ink_absence_t));
  for (size_t i = 0; i < absences->absences->len; i++) {
    const ink_automaton_absence_t* absence = &absences->absences->items[i];
    out[i] = (ink_absence_t){.flags = absence->flags, .search = absence->search, .start = absence->reverse};
  }
  desc->absences = out;
  desc->absences_nfa = nfa_of(compiler, arena, absences->forward_states, 0);
  desc->absences_reverse_nfa = nfa_of(compiler, arena, absences->backward_states, 0);
  desc->absences_alphabet = alphabet_of(absences->alphabet);
}

static ink_program_desc_t desc_of(ink_compiler_t* compiler, ink_arena_t* arena, ink_pipeline_lowered_t lowered) {
  ink_program_desc_t desc = {
    .prefilter = {
      .kind = (ink_prefilter_kind_t)lowered.prefilter.kind,
      .str = lowered.prefilter.str,
      .offset = lowered.prefilter.offset,
      .offset2 = lowered.prefilter.offset2,
      .min_distance = lowered.prefilter.min_distance,
      .max_distance = lowered.prefilter.max_distance,
      .flags = lowered.prefilter.flags,
      .head = lowered.prefilter.head,
      .min_len = lowered.prefilter.min_len,
      .max_to_end = lowered.prefilter.max_to_end,
      .max_reach = lowered.prefilter.max_reach,
    },
  };
  desc.fast_compile = lowered.fast_compile;
  desc.num_places = lowered.num_places;
  parts_of(compiler, arena, &lowered, &desc);
  memo_of(compiler, arena, &lowered, &desc);
  automata_of(compiler, arena, &lowered, &desc);
  return desc;
}

static nk_match_options_t match_options_of(const nk_parse_result_t* result, const ink_compile_options_t* options) {
  const nk_execution_settings_t* settings = nk_parse_result_execution_settings(result);
  nk_match_options_t match_options =
    options->match_options != NULL ? *options->match_options : nk_match_options_default();
  if ((settings->specified & NK_EXECUTION_SETTING_MEMO_TABLE) != 0) {
    match_options.memo_table = settings->match_options.memo_table;
  }
  if ((settings->specified & NK_EXECUTION_SETTING_UPGRADE_LEN) != 0) {
    match_options.upgrade_len = settings->match_options.upgrade_len;
  }
  if ((settings->specified & NK_EXECUTION_SETTING_UPGRADE_TICKS) != 0) {
    match_options.upgrade_ticks = settings->match_options.upgrade_ticks;
  }
  return match_options;
}

// No fast compile if the matchings upgrade it from the start.
static ink_pipeline_settings_t
settings_of(const nk_parse_result_t* result, const ink_compile_options_t* options, bool checks) {
  nk_execution_setting_t specified = nk_parse_result_execution_settings(result)->specified;
  nk_match_options_t match_options = match_options_of(result, options);
  return (ink_pipeline_settings_t){
    .optimize = options->optimize,
    .fast_compile = options->fast_compile && match_options.upgrade_len != 0 && match_options.upgrade_ticks != 0,
    .max_nfa_size = nk_parse_result_limits(result)->max_nfa_size,
    .max_linear_memo_keys_per_char = options->max_linear_memo_keys_per_char,
    .no_backtrack = checks && (options->no_backtrack || (specified & NK_EXECUTION_SETTING_NO_BACKTRACK) != 0),
    .must_be_memoizable =
      checks && (options->must_be_memoizable || (specified & NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE) != 0),
    .pattern_length = ink_parse_result_pattern_length(result),
  };
}

static void lower_size(size_t* limit, size_t value) {
  if (value < *limit) {
    *limit = value;
  }
}

static nk_match_limits_t match_limits_of(const nk_parse_result_t* result, const ink_compile_options_t* options) {
  const nk_execution_settings_t* settings = nk_parse_result_execution_settings(result);
  nk_match_limits_t limits = options->match_limits != NULL ? *options->match_limits : nk_match_limits_default();
  if ((settings->specified & NK_EXECUTION_SETTING_MAX_MATCH_STACK_SIZE) != 0) {
    lower_size(&limits.max_match_stack_size, settings->match_limits.max_match_stack_size);
  }
  if ((settings->specified & NK_EXECUTION_SETTING_MAX_MEMO_TABLE_SIZE) != 0) {
    lower_size(&limits.max_memo_table_size, settings->match_limits.max_memo_table_size);
  }
  // A timeout of 0 is none, the longest.
  uint64_t timeout_ns = settings->match_limits.match_timeout_ns;
  if (
    (settings->specified & NK_EXECUTION_SETTING_MATCH_TIMEOUT_NS) != 0 &&
    (limits.match_timeout_ns == 0 || timeout_ns < limits.match_timeout_ns)
  ) {
    limits.match_timeout_ns = timeout_ns;
  }
  return limits;
}

void ink_flat_nodes_of(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const nk_parse_result_t* result,
  ink_flat_node_array_t** out_nodes,
  ink_flat_class_expr_array_t** out_exprs
) {
  const ink_flat_node_t* nodes;
  size_t nodes_len;
  const ink_flat_class_expr_t* exprs;
  size_t exprs_len;
  nk_error_t err = ink_parse_result_flat_nodes(result, &nodes, &nodes_len);
  if (err == NK_SUCCESS) {
    err = ink_parse_result_flat_class_exprs(result, &exprs, &exprs_len);
  }
  if (err != NK_SUCCESS) {
    ink_compiler_throw(compiler, err);
  }
  *out_nodes = ink_compiler_alloc(compiler, arena, sizeof(ink_flat_node_array_t));
  **out_nodes = (ink_flat_node_array_t){.items = (ink_flat_node_t*)nodes, .len = nodes_len, .cap = nodes_len};
  *out_exprs = ink_compiler_alloc(compiler, arena, sizeof(ink_flat_class_expr_array_t));
  **out_exprs =
    (ink_flat_class_expr_array_t){.items = (ink_flat_class_expr_t*)exprs, .len = exprs_len, .cap = exprs_len};
}

bool ink_onepass_allowed(const ink_pipeline_settings_t* settings, const nk_encoding_t* enc) {
  nk_scheme_t scheme = enc->scheme;
  return settings->fast_compile && settings->optimize && !settings->no_backtrack && !settings->must_be_memoizable &&
         (scheme == NK_SCHEME_UTF_8 || scheme == NK_SCHEME_US_ASCII || scheme == NK_SCHEME_SINGLE_BYTE);
}

static nk_program_t* program_of_desc(
  ink_compiler_t* compiler,
  const nk_parse_result_t* result,
  ink_program_desc_t desc,
  ink_pipeline_settings_t settings,
  const nk_encoding_t* enc,
  const ink_compile_options_t* options
) {
  nk_match_limits_t match_limits = match_limits_of(result, options);
  nk_match_options_t match_options = match_options_of(result, options);
  desc.no_backtrack = settings.no_backtrack;
  desc.pattern_limits = nk_parse_result_limits(result);
  desc.match_limits = &match_limits;
  desc.match_options = &match_options;
  desc.compiled = true;
  nk_program_t* prog;
  nk_error_t err = ink_program_new_with_tail(enc, &desc, options->program_tail_size, &prog);
  if (err != NK_SUCCESS) {
    ink_compiler_throw(compiler, err);
  }
  return prog;
}

// The arrays of the nodes are in `arena`, which the first stage of the flow
// frees; the parts lowered are in `arena` after the last stage.
static ink_program_desc_t lower(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const nk_parse_result_t* result,
  ink_flat_node_array_t* nodes,
  ink_flat_class_expr_array_t* exprs,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  ink_pipeline_settings_t settings
) {
  uint32_t num_captures = nk_parse_result_num_capture_groups(result);
  ink_pipeline_lowered_t lowered =
    ink_pipeline_tree_lowering(compiler, arena, nodes, &settings)
      ? ink_pipeline_compile_tree(compiler, arena, nodes, exprs, enc, encoding_cache, num_captures, &settings)
      : ink_pipeline_compile(compiler, arena, nodes, exprs, enc, encoding_cache, num_captures, &settings);
  return desc_of(compiler, arena, lowered);
}

static void checked_flat_nodes_of(
  ink_compiler_t* compiler,
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  ink_flat_node_array_t** out_nodes,
  ink_flat_class_expr_array_t** out_exprs
) {
  ink_flat_nodes_of(compiler, &compiler->arenas[0], result, out_nodes, out_exprs);
  ink_pipeline_check(compiler, &compiler->arenas[0], *out_nodes, *out_exprs, enc, encoding_cache, false);
}

ink_program_desc_t ink_lower(
  ink_compiler_t* compiler,
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options
) {
  ink_flat_node_array_t* nodes;
  ink_flat_class_expr_array_t* exprs;
  checked_flat_nodes_of(compiler, result, enc, encoding_cache, &nodes, &exprs);
  return lower(
    compiler,
    &compiler->arenas[0],
    result,
    nodes,
    exprs,
    enc,
    encoding_cache,
    settings_of(result, options, false)
  );
}

nk_program_t* ink_program_of_flat_nodes(
  ink_compiler_t* compiler,
  const nk_parse_result_t* result,
  ink_flat_node_array_t* nodes,
  ink_flat_class_expr_array_t* exprs,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options
) {
  ink_pipeline_settings_t settings = settings_of(result, options, true);
  ink_program_desc_t desc = lower(compiler, &compiler->arenas[0], result, nodes, exprs, enc, encoding_cache, settings);
  return program_of_desc(compiler, result, desc, settings, enc, options);
}

ink_pipeline_settings_t ink_compile_settings_of(const nk_parse_result_t* result, const ink_compile_options_t* options) {
  return settings_of(result, options, true);
}

typedef struct {
  const nk_parse_result_t* result;
  const nk_encoding_t* enc;
  nk_encoding_cache_t* encoding_cache;
  const ink_compile_options_t* options;
  nk_program_t* prog;
} program_of_t;

static void program_of(ink_compiler_t* compiler, void* context) {
  program_of_t* args = context;
  ink_flat_node_array_t* nodes;
  ink_flat_class_expr_array_t* exprs;
  checked_flat_nodes_of(compiler, args->result, args->enc, args->encoding_cache, &nodes, &exprs);
  args->prog =
    ink_program_of_flat_nodes(compiler, args->result, nodes, exprs, args->enc, args->encoding_cache, args->options);
}

nk_error_t ink_program_of(
  ink_compiler_t* compiler,
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options,
  nk_program_t** out_prog
) {
  ink_pipeline_settings_t settings = settings_of(result, options, true);
  if (ink_onepass_allowed(&settings, enc)) {
    nk_error_t err = ink_onepass_program(result, enc, options, NULL, NULL, out_prog);
    if (err != NK_SUCCESS || *out_prog != NULL) {
      return err;
    }
  }
  program_of_t args = {
    .result = result,
    .enc = enc,
    .encoding_cache = encoding_cache,
    .options = options,
  };
  nk_error_t err = ink_compiler_run(compiler, program_of, &args);
  *out_prog = args.prog;
  return err;
}

static ink_prefilter_t no_prefilter(void) {
  return (ink_prefilter_t){
    .kind = INK_PREFILTER_NONE,
    .max_to_end = INK_PREFILTER_NO_BOUND,
    .max_reach = INK_PREFILTER_NO_BOUND,
  };
}

// As `Prefilter.of_first_bytes`, which may add a string after the `*num_strs`
// strings; a literal of one byte is a string of the byte alone, so that the
// search takes a program of only it as a literal.
static ink_prefilter_t
onepass_prefilter(ink_onepass_facts_t facts, ink_str_t* strs, uint8_t* bytes, size_t* num_strs, size_t* num_bytes) {
  ink_prefilter_t pf = no_prefilter();
  if (facts.nullable) {
    return pf;
  }
  ink_first_bytes_byte_set_t first = facts.first;
  ink_first_bytes_byte_set_t first_bytes = ink_first_bytes_byte_set_and(first, INK_FIRST_BYTES_ALL_BYTES);
  size_t count = ink_first_bytes_byte_set_count(first_bytes);
  if ((first.words[4] & 1) == 0 && count == 1) {
    size_t byte = ink_first_bytes_byte_set_bit_length(first_bytes) - 1;
    size_t str = 0;
    while (str < *num_strs && !(strs[str].len == 1 && bytes[strs[str].offset] == byte)) {
      str++;
    }
    if (str == *num_strs) {
      strs[str] = (ink_str_t){.offset = (uint32_t)*num_bytes, .len = 1};
      bytes[*num_bytes] = (uint8_t)byte;
      *num_strs += 1;
      *num_bytes += 1;
    }
    pf.kind = INK_PREFILTER_LITERAL;
    pf.str = (uint32_t)str;
    return pf;
  }
  if (count == 256) {
    return pf;
  }
  strs[*num_strs] = (ink_str_t){.offset = (uint32_t)*num_bytes, .len = INK_PEEK_TABLE_LEN};
  ink_peek_table(first.words, 5, NULL, 0, bytes + *num_bytes);
  pf.flags = INK_PREFILTER_HEAD;
  pf.head = (uint32_t)*num_strs;
  *num_strs += 1;
  *num_bytes += INK_PEEK_TABLE_LEN;
  return pf;
}

// With room for the string of the prefilter.
static ink_program_body_counts_t onepass_counts(size_t units, size_t strs, size_t bytes, size_t sets, size_t ranges) {
  return (ink_program_body_counts_t){
    .num_insns = units,
    .num_strs = strs + 1,
    .num_bytes = bytes + INK_PEEK_TABLE_LEN,
    .num_sets = sets,
    .num_ranges = ranges / 2,
    .has_head = true,
    .entries_in_head = true,
  };
}

static void move_array(uint8_t* block, size_t to, size_t from, size_t size) {
  if (size > 0 && to != from) {
    memmove(block + to, block + from, size);
  }
}

nk_error_t ink_onepass_program_of_walk(
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  const ink_compile_options_t* options,
  uint8_t* block,
  size_t block_size,
  const ink_program_body_layout_t* bound,
  const ink_onepass_parts_t* parts,
  ink_onepass_walked_t walked,
  nk_program_t** out_program
) {
  *out_program = NULL;
  ink_onepass_counts_t counts = walked.counts;
  ink_str_t* strs = (ink_str_t*)(void*)(block + bound->strs_at);
  uint8_t* bytes = block + bound->bytes_at;
  for (size_t k = 0; k < counts.peeks; k++) {
    const ink_onepass_peek_t* peek = &parts->peeks->items[k];
    ink_peek_table(peek->way_bytes.words, 5, peek->exit_bytes.words, 5, bytes + strs[peek->str].offset);
  }
  size_t num_places = ink_onepass_places(parts->words, counts.units);
  size_t num_strs = counts.strs;
  size_t num_bytes = counts.bytes;
  ink_prefilter_t pf = onepass_prefilter(walked.facts, strs, bytes, &num_strs, &num_bytes);

  ink_program_body_counts_t fitted = {
    .num_insns = counts.units,
    .num_strs = num_strs,
    .num_bytes = num_bytes,
    .num_sets = counts.sets,
    .num_ranges = counts.ranges / 2,
    .prefilter_kind = pf.kind,
    .has_head = (pf.flags & INK_PREFILTER_HEAD) != 0,
    .entries_in_head = (pf.flags & INK_PREFILTER_HEAD) != 0,
    .head_offset = (pf.flags & INK_PREFILTER_HEAD) != 0 ? strs[pf.head].offset : 0,
  };
  ink_program_body_layout_t layout;
  bool laid_out = ink_program_body_layout(enc, &fitted, &layout);
  INK_ASSERT(laid_out && layout.size <= bound->size);
  (void)laid_out;
  // The arrays are in the same order in both, each no further than in `bound`.
  move_array(block, layout.insns_at, bound->insns_at, counts.units * sizeof(ink_insn_t));
  move_array(block, layout.strs_at, bound->strs_at, num_strs * sizeof(ink_str_t));
  move_array(block, layout.ranges_at, bound->ranges_at, counts.ranges * sizeof(uint32_t));
  move_array(block, layout.bytes_at, bound->bytes_at, num_bytes);
  // The sets are at the same place in both layouts, and `parts` may be in the block after `layout.size`.
  ink_code_set_t* sets = (ink_code_set_t*)(void*)(block + layout.sets_at);
  size_t start = 0;
  for (size_t i = 0; i < counts.sets; i++) {
    size_t end = parts->set_ends->items[i];
    sets[i].num_ranges = (end - start) / 2;
    start = end;
  }
  if (layout.size < block_size) {
    uint8_t* fitted_block = NARAKU_XREALLOC_SIZED(block, layout.size, block_size);
    if (fitted_block == NULL) {
      NARAKU_XFREE_SIZED(block, block_size);
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    block = fitted_block;
  }
  ink_program_body_t* body = ink_program_body_init(block, enc, &layout);
  body->num_captures = nk_parse_result_num_capture_groups(result);
  body->prefilter = pf;
  body->fast_compile = true;
  const uint32_t* ranges = (const uint32_t*)(const void*)(block + layout.ranges_at);
  for (size_t i = 0; i < counts.sets; i++) {
    body->sets[i].ranges = ranges;
    ranges += 2 * body->sets[i].num_ranges;
  }
  nk_error_t err = ink_program_body_finish(body, &layout, true, num_places);
  if (err != NK_SUCCESS) {
    return err;
  }
  nk_match_limits_t match_limits = match_limits_of(result, options);
  nk_match_options_t match_options = match_options_of(result, options);
  return ink_program_of_body(
    body,
    nk_parse_result_limits(result),
    &match_limits,
    &match_options,
    true,
    options->program_tail_size,
    out_program
  );
}

#define WORK_ALIGN 8

static size_t work_size(size_t n, size_t size) {
  return (n * size + WORK_ALIGN - 1) / WORK_ALIGN * WORK_ALIGN;
}

static nk_error_t onepass_warnings(
  const ink_onepass_warning_array_t* warnings,
  size_t num_warnings,
  nk_parser_warning_t** out_warnings,
  size_t* out_num_warnings
) {
  *out_warnings = NULL;
  *out_num_warnings = 0;
  if (num_warnings == 0) {
    return NK_SUCCESS;
  }
  nk_parser_warning_t* made = NARAKU_XMALLOC(num_warnings * sizeof(nk_parser_warning_t));
  if (made == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  for (size_t k = 0; k < num_warnings; k++) {
    made[k] = (nk_parser_warning_t){
      .warning = NK_WARN_DUPLICATE_RANGE_IN_CHAR_CLASS,
      .offset = warnings->items[k].span_offset,
      .length = warnings->items[k].span_length,
    };
  }
  *out_warnings = made;
  *out_num_warnings = num_warnings;
  return NK_SUCCESS;
}

nk_error_t ink_onepass_program(
  const nk_parse_result_t* result,
  const nk_encoding_t* enc,
  const ink_compile_options_t* options,
  nk_parser_warning_t** out_warnings,
  size_t* out_num_warnings,
  nk_program_t** out_program
) {
  *out_program = NULL;
  const ink_flat_node_t* node_items;
  size_t num_nodes;
  const ink_flat_class_expr_t* expr_items;
  size_t num_exprs;
  nk_error_t err = ink_parse_result_flat_nodes(result, &node_items, &num_nodes);
  if (err == NK_SUCCESS) {
    err = ink_parse_result_flat_class_exprs(result, &expr_items, &num_exprs);
  }
  if (err != NK_SUCCESS) {
    return err;
  }
  ink_flat_node_array_t nodes = {.items = (ink_flat_node_t*)node_items, .len = num_nodes, .cap = num_nodes};
  ink_flat_class_expr_array_t exprs = {.items = (ink_flat_class_expr_t*)expr_items, .len = num_exprs, .cap = num_exprs};
  ink_onepass_bounds_t b = ink_onepass_bounds(&nodes, &exprs);
  ink_program_body_layout_t bound;
  // Larger parts are an error of the other compile, which says where.
  if (
    !b.kinds || b.units > INK_PIPELINE_MAX_PARTS || b.strs + 1 > INK_PIPELINE_MAX_PARTS ||
    b.sets > INK_PIPELINE_MAX_PARTS || b.bytes > UINT32_MAX - INK_PEEK_TABLE_LEN
  ) {
    return NK_SUCCESS;
  }
  ink_program_body_counts_t bound_counts = onepass_counts(b.units, b.strs, b.bytes, b.sets, b.ranges);
  if (!ink_program_body_layout(enc, &bound_counts, &bound)) {
    return NK_SUCCESS;
  }
  size_t frames_size = work_size(b.frames, sizeof(ink_onepass_frame_t));
  size_t class_frames_size = work_size(b.class_frames, sizeof(ink_onepass_class_frame_t));
  size_t peeks_size = work_size(b.peeks, sizeof(ink_onepass_peek_t));
  size_t warnings_size = work_size(b.warnings, sizeof(ink_onepass_warning_t));
  size_t set_ends_size = work_size(b.sets, sizeof(size_t));
  size_t work_at = work_size(bound.size, 1);
  size_t size = work_at + frames_size + class_frames_size + peeks_size + warnings_size + set_ends_size;
  uint8_t* block = NARAKU_XMALLOC(size);
  if (block == NULL) {
    return NK_ERR_MEMORY_ALLOCATION_FAILED;
  }
  uint8_t* work = block + work_at;
  ink_onepass_frame_array_t frames = {.items = (ink_onepass_frame_t*)(void*)work, .len = b.frames, .cap = b.frames};
  uint8_t* at = work + frames_size;
  ink_onepass_class_frame_array_t class_frames = {
    .items = (ink_onepass_class_frame_t*)(void*)at,
    .len = b.class_frames,
    .cap = b.class_frames
  };
  at += class_frames_size;
  ink_onepass_peek_array_t peeks = {.items = (ink_onepass_peek_t*)(void*)at, .len = b.peeks, .cap = b.peeks};
  at += peeks_size;
  ink_onepass_warning_array_t warnings = {
    .items = (ink_onepass_warning_t*)(void*)at,
    .len = b.warnings,
    .cap = b.warnings
  };
  at += warnings_size;
  ink_usize_array_t set_ends = {.items = (size_t*)(void*)at, .len = b.sets, .cap = b.sets};
  ink_u32_array_t words = {.items = (uint32_t*)(void*)(block + bound.insns_at), .len = 2 * b.units, .cap = 2 * b.units};
  ink_u32_array_t strs = {.items = (uint32_t*)(void*)(block + bound.strs_at), .len = 2 * b.strs, .cap = 2 * b.strs};
  ink_u8_array_t bytes = {.items = block + bound.bytes_at, .len = b.bytes, .cap = b.bytes};
  ink_u32_array_t ranges = {.items = (uint32_t*)(void*)(block + bound.ranges_at), .len = b.ranges, .cap = b.ranges};
  ink_onepass_parts_t parts = {
    .words = &words,
    .strs = &strs,
    .bytes = &bytes,
    .ranges = &ranges,
    .set_ends = &set_ends,
    .peeks = &peeks,
    .warnings = &warnings,
    .frames = &frames,
    .class_frames = &class_frames,
  };
  ink_onepass_walked_optional_t walked = ink_onepass_walk(&nodes, &exprs, &parts);
  if (!walked.present) {
    NARAKU_XFREE_SIZED(block, size);
    return NK_SUCCESS;
  }
  err = out_warnings != NULL ? onepass_warnings(&warnings, walked.value.counts.warnings, out_warnings, out_num_warnings)
                             : NK_SUCCESS;
  if (err == NK_SUCCESS) {
    err = ink_onepass_program_of_walk(result, enc, options, block, size, &bound, &parts, walked.value, out_program);
  } else {
    NARAKU_XFREE_SIZED(block, size);
  }
  if (err != NK_SUCCESS && out_warnings != NULL) {
    NARAKU_XFREE_SIZED(*out_warnings, *out_num_warnings * sizeof(nk_parser_warning_t));
    *out_warnings = NULL;
    *out_num_warnings = 0;
  }
  return err;
}
