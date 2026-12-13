#include <naraku/internal/compile.h>

#include <stdint.h>

#include "../engine/generated/insns.h"

// The Lowering has the opcodes of the engine in order, but not the internal
// ones, which are checked against themselves.
#define INK_LOWERING_OPCODE_SEARCH_NEXT INK_OP_SEARCH_NEXT
#define INK_LOWERING_OPCODE_NO_MATCH INK_OP_NO_MATCH
#define INK_LOWERING_OPCODE_RUN_BACK INK_OP_RUN_BACK
#define CHECK_OPCODE(NAME, name, n, units, k0, k1, k2, s0, s1, s2) \
  typedef char lowering_opcode_##name##_check_t[(int)INK_LOWERING_OPCODE_##NAME == (int)INK_OP_##NAME ? 1 : -1];
INK_INSNS(CHECK_OPCODE)
#undef CHECK_OPCODE
typedef char lowering_opcode_count_check_t[(int)INK_LOWERING_OPCODE_RETURN + 1 == (int)INK_OP_COUNT ? 1 : -1];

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
typedef char default_max_classes_check_t[NK_DEFAULT_MAX_ALPHABET_CLASSES == INK_ALPHABET_MAX_CLASSES ? 1 : -1];
typedef char default_max_builtins_check_t[NK_DEFAULT_MAX_ALPHABET_BUILTINS == INK_ALPHABET_MAX_BUILTINS ? 1 : -1];
typedef char max_parts_check_t[INK_PIPELINE_MAX_PARTS == (size_t)INK_SLOT_A_MAX + 1 ? 1 : -1];
typedef char no_memo_check_t[INK_LOWERING_NO_MEMO == INK_NO_MEMO ? 1 : -1];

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
  size_t num_units = 0;
  for (size_t i = 0; i < lowered->insns->len; i++) {
    num_units += ink_insn_units((size_t)lowered->insns->items[i].op);
  }
  ink_insn_t* insns = alloc_items(compiler, arena, num_units, sizeof(ink_insn_t));
  size_t unit = 0;
  for (size_t i = 0; i < lowered->insns->len; i++) {
    const ink_lowering_insn_t* insn = &lowered->insns->items[i];
    const uint32_t operands[3] = {insn->a, insn->b, insn->c};
    // The parts of the program are at most `Pipeline::MAX_PARTS`.
    if (!ink_insn_encode((size_t)insn->op, operands, &insns[unit])) {
      ink_compiler_throw(compiler, NK_ERR_INTERNAL_ERROR);
    }
    unit += ink_insn_units((size_t)insn->op);
  }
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

  size_t num_codes = 0;
  for (size_t i = 0; i < lowered->sets->len; i++) {
    if (lowered->sets->items[i]->len > (SIZE_MAX - num_codes) / 2) {
      ink_compiler_throw(compiler, NK_ERR_MEMORY_ALLOCATION_FAILED);
    }
    num_codes += 2 * lowered->sets->items[i]->len;
  }
  uint32_t* codes = alloc_items(compiler, arena, num_codes, sizeof(uint32_t));
  ink_code_set_t* sets = alloc_items(compiler, arena, lowered->sets->len, sizeof(ink_code_set_t));
  size_t k = 0;
  for (size_t i = 0; i < lowered->sets->len; i++) {
    const ink_range_array_t* ranges = lowered->sets->items[i];
    sets[i] = (ink_code_set_t){.num_ranges = ranges->len, .ranges = ranges->len == 0 ? NULL : &codes[k]};
    for (size_t j = 0; j < ranges->len; j++) {
      codes[k++] = ranges->items[j].first;
      codes[k++] = ranges->items[j].last;
    }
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

static nk_match_options_t match_options_of(const ink_parser_t* parser, const ink_compile_options_t* options) {
  const nk_execution_settings_t* settings = &parser->execution_settings;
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
settings_of(const ink_parser_t* parser, const ink_compile_options_t* options, bool checks) {
  nk_execution_setting_t specified = parser->execution_settings.specified;
  nk_match_options_t match_options = match_options_of(parser, options);
  return (ink_pipeline_settings_t){
    .optimize = options->optimize,
    .fast_compile = options->fast_compile && match_options.upgrade_len != 0 && match_options.upgrade_ticks != 0,
    .max_nfa_size = parser->limits.max_nfa_size,
    .max_alphabet_classes = parser->limits.max_alphabet_classes,
    .max_alphabet_builtins = parser->limits.max_alphabet_builtins,
    .max_linear_memo_keys_per_char = options->max_linear_memo_keys_per_char,
    .no_backtrack = checks && (options->no_backtrack || (specified & NK_EXECUTION_SETTING_NO_BACKTRACK) != 0),
    .must_be_memoizable =
      checks && (options->must_be_memoizable || (specified & NK_EXECUTION_SETTING_MUST_BE_MEMOIZABLE) != 0),
    .pattern_length = (size_t)(parser->pattern_bytes_end - parser->pattern_bytes_begin),
  };
}

static void lower_size(size_t* limit, size_t value) {
  if (value < *limit) {
    *limit = value;
  }
}

static nk_match_limits_t match_limits_of(const ink_parser_t* parser, const ink_compile_options_t* options) {
  const nk_execution_settings_t* settings = &parser->execution_settings;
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

// The tree is in `arena`, which the first stage of the flow frees; the parts
// lowered are in `arena` after the last stage.
static ink_program_desc_t lower(
  ink_compiler_t* compiler,
  ink_arena_t* arena,
  const ink_parser_t* parser,
  ink_tree_t* tree,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  ink_pipeline_settings_t settings,
  const ink_compile_options_t* options
) {
  ink_pipeline_lowered_t lowered =
    !options->no_tree_lowering && ink_pipeline_tree_lowering(compiler, arena, tree, &settings)
      ? ink_pipeline_compile_tree(compiler, arena, tree, enc, encoding_cache, parser->num_capture_groups, &settings)
      : ink_pipeline_compile(compiler, arena, tree, enc, encoding_cache, parser->num_capture_groups, &settings);
  return desc_of(compiler, arena, lowered);
}

static ink_tree_t* checked_tree_of(
  ink_compiler_t* compiler,
  const ink_parser_t* parser,
  const nk_node_t* root,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache
) {
  ink_tree_t* tree = ink_tree_of(compiler, &compiler->arenas[0], parser, root);
  ink_pipeline_check(compiler, &compiler->arenas[0], tree, enc, encoding_cache, false);
  return tree;
}

ink_program_desc_t ink_lower(
  ink_compiler_t* compiler,
  const ink_parser_t* parser,
  const nk_node_t* root,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options
) {
  ink_tree_t* tree = checked_tree_of(compiler, parser, root, enc, encoding_cache);
  return lower(
    compiler,
    &compiler->arenas[0],
    parser,
    tree,
    enc,
    encoding_cache,
    settings_of(parser, options, false),
    options
  );
}

nk_program_t* ink_program_of_tree(
  ink_compiler_t* compiler,
  const ink_parser_t* parser,
  ink_tree_t* tree,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options
) {
  ink_pipeline_settings_t settings = settings_of(parser, options, true);
  ink_program_desc_t desc = lower(compiler, &compiler->arenas[0], parser, tree, enc, encoding_cache, settings, options);
  nk_match_limits_t match_limits = match_limits_of(parser, options);
  nk_match_options_t match_options = match_options_of(parser, options);
  desc.no_backtrack = settings.no_backtrack;
  desc.pattern_limits = &parser->limits;
  desc.match_limits = &match_limits;
  desc.match_options = &match_options;
  desc.compiled = true;
  nk_program_t* prog;
  nk_error_t err = ink_program_new(enc, &desc, &prog);
  if (err != NK_SUCCESS) {
    ink_compiler_throw(compiler, err);
  }
  return prog;
}

typedef struct {
  const ink_parser_t* parser;
  const nk_node_t* root;
  const nk_encoding_t* enc;
  nk_encoding_cache_t* encoding_cache;
  const ink_compile_options_t* options;
  nk_program_t* prog;
} program_of_t;

static void program_of(ink_compiler_t* compiler, void* context) {
  program_of_t* args = context;
  ink_tree_t* tree = checked_tree_of(compiler, args->parser, args->root, args->enc, args->encoding_cache);
  args->prog = ink_program_of_tree(compiler, args->parser, tree, args->enc, args->encoding_cache, args->options);
}

nk_error_t ink_program_of(
  ink_compiler_t* compiler,
  const ink_parser_t* parser,
  const nk_node_t* root,
  const nk_encoding_t* enc,
  nk_encoding_cache_t* encoding_cache,
  const ink_compile_options_t* options,
  nk_program_t** out_prog
) {
  program_of_t args = {
    .parser = parser,
    .root = root,
    .enc = enc,
    .encoding_cache = encoding_cache,
    .options = options,
  };
  nk_error_t err = ink_compiler_run(compiler, program_of, &args);
  *out_prog = args.prog;
  return err;
}
