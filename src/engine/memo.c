// The memo table of the virtual machine (vm.c) records how the matching went
// from the keys of the memo locations (`ink_memo_location_t`) that it
// reached: a matching that reaches a key again does the same. It is in chunks
// of 64 positions, each made when it is first written: the chunk `c` has a
// word for each key of the program, whose bit `pos % 64` is the record of the
// key at the position `pos` (from `64 * c`). A value of a location is in as
// many keys as its bits (0 for none):
//
// - 1 to `d`, for the `d` atomic groups around the location (in its
//   lookaround, if any): the matching went to the end of the atomic group
//   of the value (the outermost of those it went to the end of, from 1),
//   then failed below its beginning;
// - `d + 1`: the matching failed at the location;
// - `d + 2`: the matching went to the end of the lookaround.
//
// A location that depends on the iterations left of a repetition
// (`INK_MEMO_DEP_REMAINING`; its records are only failures) has a key for
// each number of the iterations under the lower bound that it keeps, whose
// value is a bit (failed), then one for the numbers from the lower bound,
// whose value is the most iterations left with which the matching from the
// location failed (0 for none): with fewer left, it fails too.
//
// The keys of the locations with groups are in the slots of the memo table
// instead, by their values (`ink_memo_slot_t`).
//
// Out of the atomic groups and the lookarounds, a matching that reaches a
// key without groups again has failed from it the first time (it would have
// ended otherwise), and records it when it reaches it. A key that depends on
// the iterations left reached with no more left than its record fails the
// same way; otherwise its record is raised to them. The matching from the
// location at the position does not reach the key again with as many left
// or fewer before it fails: from the lower bound on, an iteration of the
// repetition that ends where it began ends it (if it set groups, the
// location is not memoized while the iteration began at the position), and
// an iteration that begins at the position after one that did not is
// another key, by the dependency on the repetitions whose iteration began at
// the position (a repetition without it has no empty iteration). So does
// the repetition begun again in an iteration of one around it. The other
// keys are recorded when how the matching went from them is known: the key
// waits on the stack of the memo table (`stack`). The matching from it
// failed when the matching backtracks below its height, the height of the
// atomic group when it went to the end of one; and went to the end of the
// lookaround when the matching does. The keys still waiting when the search
// ends are not recorded.
//
// So the records are of the matchings that went so on the string, whatever
// search they were in, but the keys recorded when the matching reached them
// at the end of a match, where the matching from them was not over (before
// it, on its way, they are not read again in the searches from it on). A
// search again on the same string (`ink_search_again`) from the end of the
// last match or after keeps the records but those, unless the program reads
// where the matching began; and a program without memo locations in
// lookbehinds frees those before the position of a try, as it does not read
// them again.

#include <naraku/internal/allocator.h>
#include <naraku/internal/engine_memo.h>
#include <naraku/internal/engine_nfa.h>
#include <naraku/internal/engine_read.h>

#include <string.h>

void ink_memo_clear(ink_matching_state_t* state) {
  size_t bytes = state->memo.chunk_words * sizeof(uint64_t);
  for (size_t c = state->memo.lo; c < state->memo.hi; c++) {
    if (state->memo.chunks[c] != NULL) {
      NARAKU_XFREE_SIZED(state->memo.chunks[c], bytes);
      state->memo.chunks[c] = NULL;
    }
  }
  state->memo.lo = 0;
  state->memo.hi = 0;
  if (state->memo.slots_used > 0) {
    for (size_t i = 0; i < state->memo.slots_cap; i++) {
      state->memo.slots[i].key = SIZE_MAX;
    }
    state->memo.slots_used = 0;
  }
  state->memo.values_len = 0;
  state->memo.active = false;
  // With the tables of the nearest ends of the absence operators, which share
  // its limit.
  state->memo.bytes = state->memo.chunks_cap * sizeof(uint64_t*) + state->memo.slots_cap * sizeof(ink_memo_slot_t) +
                      state->memo.values_cap * sizeof(size_t) + state->memo.scratch_cap * sizeof(size_t) +
                      state->absences.bytes;
  state->memo.top = 0;
}

void ink_memo_free(ink_matching_state_t* state) {
  ink_memo_clear(state);
  NARAKU_XFREE_SIZED(state->memo.chunks, state->memo.chunks_cap * sizeof(uint64_t*));
  NARAKU_XFREE_SIZED(state->memo.stack, state->memo.stack_cap * sizeof(ink_memo_entry_t));
  NARAKU_XFREE_SIZED(state->memo.slots, state->memo.slots_cap * sizeof(ink_memo_slot_t));
  NARAKU_XFREE_SIZED(state->memo.values, state->memo.values_cap * sizeof(size_t));
  NARAKU_XFREE_SIZED(state->memo.scratch, state->memo.scratch_cap * sizeof(size_t));
}

nk_error_t ink_memo_start(ink_matching_state_t* state, const ink_program_t* prog, size_t len, bool* on) {
  *on = false;
  size_t need = (len >> INK_MEMO_CHUNK_SHIFT) + 1;
  if (prog->memo_keys > SIZE_MAX / sizeof(uint64_t) || need > SIZE_MAX / sizeof(uint64_t*)) {
    return state->memo.keeps ? NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED : NK_SUCCESS;
  }
  if (state->memo.chunks_cap < need) {
    if (need * sizeof(uint64_t*) > state->memo.limit) {
      return state->memo.keeps ? NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED : NK_SUCCESS;
    }
    uint64_t** chunks =
      NARAKU_XREALLOC_SIZED(state->memo.chunks, need * sizeof(uint64_t*), state->memo.chunks_cap * sizeof(uint64_t*));
    if (chunks == NULL) {
      return NK_ERR_MEMORY_ALLOCATION_FAILED;
    }
    for (size_t c = state->memo.chunks_cap; c < need; c++) {
      chunks[c] = NULL;
    }
    state->memo.chunks = chunks;
    state->memo.bytes += (need - state->memo.chunks_cap) * sizeof(uint64_t*);
    state->memo.chunks_cap = need;
  }
  state->memo.chunk_words = prog->memo_keys;
  state->memo.active = true;
  *on = true;
  return NK_SUCCESS;
}

void ink_memo_free_chunks_below(ink_matching_state_t* state, size_t pos) {
  size_t bytes = state->memo.chunk_words * sizeof(uint64_t);
  size_t end = pos >> INK_MEMO_CHUNK_SHIFT;
  while (state->memo.lo < state->memo.hi && state->memo.lo < end) {
    if (state->memo.chunks[state->memo.lo] != NULL) {
      NARAKU_XFREE_SIZED(state->memo.chunks[state->memo.lo], bytes);
      state->memo.chunks[state->memo.lo] = NULL;
      state->memo.bytes -= bytes;
    }
    state->memo.lo++;
  }
}

// Makes the chunk `c` of the memo table, within its limit: drops the chunks
// of the first positions unless the matching keeps the records.
static ink_memo_result_t memo_make_chunk(ink_matching_state_t* state, size_t c, nk_error_t* err) {
  size_t bytes = state->memo.chunk_words * sizeof(uint64_t);
  while (bytes > state->memo.limit || state->memo.bytes > state->memo.limit - bytes) {
    if (state->memo.keeps) {
      *err = NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED;
      return INK_MEMO_OFF;
    }
    while (state->memo.lo < state->memo.hi && state->memo.chunks[state->memo.lo] == NULL) {
      state->memo.lo++;
    }
    if (state->memo.lo == state->memo.hi) {
      return INK_MEMO_OFF;
    }
    NARAKU_XFREE_SIZED(state->memo.chunks[state->memo.lo], bytes);
    state->memo.chunks[state->memo.lo] = NULL;
    state->memo.bytes -= bytes;
  }
  uint64_t* chunk = NARAKU_XMALLOC(bytes);
  if (chunk == NULL) {
    *err = NK_ERR_MEMORY_ALLOCATION_FAILED;
    return INK_MEMO_OFF;
  }
  memset(chunk, 0, bytes);
  state->memo.chunks[c] = chunk;
  state->memo.bytes += bytes;
  if (state->memo.lo == state->memo.hi) {
    state->memo.lo = c;
    state->memo.hi = c + 1;
  } else if (c < state->memo.lo) {
    state->memo.lo = c;
  } else if (c >= state->memo.hi) {
    state->memo.hi = c + 1;
  }
  return INK_MEMO_NEW;
}

// The words of the chunk of `pos`, made if it is not.
static ink_memo_result_t memo_chunk(ink_matching_state_t* state, size_t pos, uint64_t** words, nk_error_t* err) {
  size_t c = pos >> INK_MEMO_CHUNK_SHIFT;
  if (state->memo.chunks[c] == NULL) {
    ink_memo_result_t made = memo_make_chunk(state, c, err);
    if (made != INK_MEMO_NEW) {
      return made;
    }
  }
  *words = state->memo.chunks[c];
  return INK_MEMO_NEW;
}

// The value of `bits` bits of the keys from `key` at `pos` in `words`.
static uint32_t memo_read(const uint64_t* words, size_t key, uint32_t bits, size_t pos) {
  uint32_t value = 0;
  for (uint32_t j = 0; j < bits; j++) {
    value |= (uint32_t)((words[key + j] >> (pos & 63)) & 1) << j;
  }
  return value;
}

// Sets the value of `bits` bits of the keys from `key` at `pos` in `words`.
static void memo_store(uint64_t* words, size_t key, uint32_t bits, size_t pos, uint32_t value) {
  uint64_t b = UINT64_C(1) << (pos & 63);
  for (uint32_t j = 0; j < bits; j++) {
    words[key + j] = ((value >> j) & 1) != 0 ? words[key + j] | b : words[key + j] & ~b;
  }
}

// Records the value of a key of the location `m` (the first of its bits) at
// `pos`, if it has none.
static ink_memo_result_t memo_write(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t m,
  size_t key,
  size_t pos,
  uint32_t value,
  nk_error_t* err
) {
  uint64_t* words;
  ink_memo_result_t got = memo_chunk(state, pos, &words, err);
  if (got != INK_MEMO_NEW) {
    return got;
  }
  uint32_t bits = prog->memo_value_bits[m];
  if (memo_read(words, key, bits, pos) == 0) {
    for (uint32_t j = 0; j < bits; j++) {
      words[key + j] |= (uint64_t)((value >> j) & 1) << (pos & 63);
    }
  }
  return INK_MEMO_NEW;
}

uint32_t ink_memo_atomics(const ink_program_t* prog, uint32_t m, uint32_t level, uint32_t* count) {
  const ink_memo_location_t* loc = &prog->memo_locations[m];
  uint32_t n = 0;
  uint32_t found = INK_NO_MEMO;
  for (size_t i = loc->dep_begin; i < loc->dep_begin + loc->num_deps; i++) {
    if (prog->memo_deps[i].kind == INK_MEMO_DEP_ATOMIC && ++n == level) {
      found = prog->memo_deps[i].index;
    }
  }
  *count = n;
  return found;
}

// The value of the key waiting in `entry` whose matching failed: at the
// location, or below the outermost atomic group it went to the end of. 0 if
// the atomic group is not around the location.
static uint32_t memo_failed_value(const ink_program_t* prog, const ink_memo_entry_t* entry) {
  const ink_memo_location_t* loc = &prog->memo_locations[entry->location];
  uint32_t level = 0;
  uint32_t found = 0;
  for (size_t i = loc->dep_begin; i < loc->dep_begin + loc->num_deps; i++) {
    if (prog->memo_deps[i].kind == INK_MEMO_DEP_ATOMIC) {
      level++;
      if (found == 0 && prog->memo_deps[i].index == entry->atomic) {
        found = level;
      }
    }
  }
  return entry->atomic == INK_NO_MEMO ? level + 1 : found;
}

// Whether `extra` more bytes of the memo table are within its limit.
static bool memo_fits(const ink_matching_state_t* state, size_t extra) {
  return extra <= state->memo.limit && state->memo.bytes <= state->memo.limit - extra;
}

// What the memo table does when it cannot hold more in its slots: the
// matching goes on without recording it, unless it keeps the records (by the
// strategy of its memo table).
static ink_memo_result_t memo_full(const ink_matching_state_t* state, nk_error_t* err) {
  if (state->memo.keeps) {
    *err = NK_ERR_MATCH_MEMO_LIMIT_EXCEEDED;
    return INK_MEMO_OFF;
  }
  return INK_MEMO_SKIP;
}

// The hash of the key `key` at `pos` with the `nvals` values `vals`.
static uint64_t memo_hash(size_t key, size_t pos, const size_t* vals, uint32_t nvals) {
  uint64_t h = (uint64_t)key * UINT64_C(0x9E3779B97F4A7C15) ^ (uint64_t)pos * UINT64_C(0xC2B2AE3D27D4EB4F);
  for (uint32_t i = 0; i < nvals; i++) {
    h = (h ^ (uint64_t)vals[i]) * UINT64_C(0x9E3779B97F4A7C15);
    h ^= h >> 32;
  }
  return h ^ (h >> 29);
}

// The slot of the key `key` at `pos` with the `nvals` values `vals`, or the
// one it goes to.
static size_t memo_slot(const ink_matching_state_t* state, size_t key, size_t pos, const size_t* vals, uint32_t nvals) {
  size_t mask = state->memo.slots_cap - 1;
  size_t i = (size_t)memo_hash(key, pos, vals, nvals) & mask;
  for (;;) {
    const ink_memo_slot_t* slot = &state->memo.slots[i];
    if (
      slot->key == SIZE_MAX ||
      (slot->key == key && slot->pos == pos && slot->nvals == nvals &&
       (nvals == 0 || memcmp(state->memo.values + slot->vals, vals, nvals * sizeof(size_t)) == 0))
    ) {
      return i;
    }
    i = (i + 1) & mask;
  }
}

// The slot of the key `key` at `pos` with the `nvals` values `vals`, or
// `SIZE_MAX` if it has none.
static size_t memo_find(const ink_matching_state_t* state, size_t key, size_t pos, const size_t* vals, uint32_t nvals) {
  if (state->memo.slots_cap == 0) {
    return SIZE_MAX;
  }
  size_t i = memo_slot(state, key, pos, vals, nvals);
  return state->memo.slots[i].key == SIZE_MAX ? SIZE_MAX : i;
}

// Makes the slots of the memo table hold one more (at most half of them
// used).
static ink_memo_result_t memo_reserve_slot(ink_matching_state_t* state, nk_error_t* err) {
  if (state->memo.slots_used < state->memo.slots_cap / 2) {
    return INK_MEMO_NEW;
  }
  size_t old_cap = state->memo.slots_cap;
  size_t cap = old_cap == 0 ? 64 : 2 * old_cap;
  if (cap < old_cap || cap > SIZE_MAX / sizeof(ink_memo_slot_t) || !memo_fits(state, cap * sizeof(ink_memo_slot_t))) {
    return memo_full(state, err);
  }
  ink_memo_slot_t* slots = NARAKU_XMALLOC(cap * sizeof(ink_memo_slot_t));
  if (slots == NULL) {
    *err = NK_ERR_MEMORY_ALLOCATION_FAILED;
    return INK_MEMO_OFF;
  }
  for (size_t i = 0; i < cap; i++) {
    slots[i].key = SIZE_MAX;
  }
  ink_memo_slot_t* old = state->memo.slots;
  state->memo.slots = slots;
  state->memo.slots_cap = cap;
  for (size_t i = 0; i < old_cap; i++) {
    if (old[i].key != SIZE_MAX) {
      slots[memo_slot(state, old[i].key, old[i].pos, state->memo.values + old[i].vals, old[i].nvals)] = old[i];
    }
  }
  NARAKU_XFREE_SIZED(old, old_cap * sizeof(ink_memo_slot_t));
  state->memo.bytes += cap * sizeof(ink_memo_slot_t) - old_cap * sizeof(ink_memo_slot_t);
  return INK_MEMO_NEW;
}

// Grows the array `*items` of `*cap` values of the memo table to hold at
// least `need`.
static ink_memo_result_t
memo_reserve_values(ink_matching_state_t* state, size_t** items, size_t* cap, size_t need, nk_error_t* err) {
  if (need <= *cap) {
    return INK_MEMO_NEW;
  }
  size_t new_cap = *cap < 64 ? 64 : *cap;
  while (new_cap < need && new_cap <= SIZE_MAX / 2) {
    new_cap *= 2;
  }
  if (new_cap < need || new_cap > SIZE_MAX / sizeof(size_t) || !memo_fits(state, (new_cap - *cap) * sizeof(size_t))) {
    return memo_full(state, err);
  }
  size_t* grown = NARAKU_XREALLOC_SIZED(*items, new_cap * sizeof(size_t), *cap * sizeof(size_t));
  if (grown == NULL) {
    *err = NK_ERR_MEMORY_ALLOCATION_FAILED;
    return INK_MEMO_OFF;
  }
  state->memo.bytes += (new_cap - *cap) * sizeof(size_t);
  *items = grown;
  *cap = new_cap;
  return INK_MEMO_NEW;
}

// Adds `n` values to the values of the memo table: their index in `*at`.
static ink_memo_result_t memo_add_values(ink_matching_state_t* state, size_t n, size_t* at, nk_error_t* err) {
  if (n > SIZE_MAX - state->memo.values_len) {
    return memo_full(state, err);
  }
  ink_memo_result_t reserved =
    memo_reserve_values(state, &state->memo.values, &state->memo.values_cap, state->memo.values_len + n, err);
  if (reserved != INK_MEMO_NEW) {
    return reserved;
  }
  *at = state->memo.values_len;
  state->memo.values_len += n;
  return INK_MEMO_NEW;
}

// Adds a slot for the key `key` at `pos` with the `nvals` values `vals`
// (not in the values of the memo table), which has none: its index in
// `*index`.
static ink_memo_result_t memo_insert(
  ink_matching_state_t* state,
  size_t key,
  size_t pos,
  const size_t* vals,
  uint32_t nvals,
  size_t* index,
  nk_error_t* err
) {
  ink_memo_result_t reserved = memo_reserve_slot(state, err);
  if (reserved != INK_MEMO_NEW) {
    return reserved;
  }
  size_t at = 0;
  reserved = memo_add_values(state, nvals, &at, err);
  if (reserved != INK_MEMO_NEW) {
    return reserved;
  }
  if (nvals > 0) {
    memcpy(state->memo.values + at, vals, nvals * sizeof(size_t));
  }
  size_t i = memo_slot(state, key, pos, vals, nvals);
  ink_memo_slot_t* slot = &state->memo.slots[i];
  slot->key = key;
  slot->pos = pos;
  slot->vals = at;
  slot->nvals = nvals;
  slot->value = 0;
  slot->at = SIZE_MAX;
  slot->count = 0;
  state->memo.slots_used++;
  *index = i;
  return INK_MEMO_NEW;
}

// Records in the slot `i` the values in `caps` of the `count` groups in
// `list` (4 times each, plus 1 if it was set last at its end at the depth of
// the key, plus 2 if reading backward), with those entered at that depth
// after the key stamped `stamp` in `entered`. A group set last at its end
// there, and not entered there after the key, begins (or ends, backward)
// where it was entered at the key: a matching that reaches the key again
// takes that from its own registers.
static ink_memo_result_t memo_record_groups(
  ink_matching_state_t* state,
  size_t i,
  const size_t* list,
  size_t count,
  const size_t* entered,
  size_t stamp,
  const size_t* caps,
  nk_error_t* err
) {
  if (state->memo.slots[i].at != SIZE_MAX) {
    // Recorded before its chunk was dropped: the matching from the key set
    // the same groups.
    return INK_MEMO_NEW;
  }
  size_t at;
  if (count > SIZE_MAX / 3) {
    return memo_full(state, err);
  }
  ink_memo_result_t added = memo_add_values(state, 3 * count, &at, err);
  if (added != INK_MEMO_NEW) {
    return added;
  }
  size_t* values = state->memo.values + at;
  for (size_t j = 0; j < count; j++) {
    size_t n = list[j] / 4;
    values[3 * j] = entered[n] == stamp ? 4 * n : list[j];
    values[3 * j + 1] = caps[2 * n];
    values[3 * j + 2] = caps[2 * n + 1];
  }
  state->memo.slots[i].at = at;
  state->memo.slots[i].count = count;
  return INK_MEMO_NEW;
}

// The slot of the key waiting in `entry`, made if it has none (for a key
// in the bits): `SIZE_MAX` if the memo table cannot hold it.
static ink_memo_result_t memo_entry_slot(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  const ink_memo_entry_t* entry,
  size_t* index,
  nk_error_t* err
) {
  uint32_t nvals = 2 * prog->memo_location_groups[entry->location];
  // The values of the key are in the values of the memo table: they do not
  // move while the slot is found.
  const size_t* vals = nvals == 0 ? NULL : state->memo.values + entry->vals;
  *index = memo_find(state, entry->key, entry->pos, vals, nvals);
  if (*index != SIZE_MAX) {
    return INK_MEMO_NEW;
  }
  if (nvals != 0) {
    return INK_MEMO_SKIP;
  }
  return memo_insert(state, entry->key, entry->pos, NULL, 0, index, err);
}

ink_memo_result_t ink_memo_settle(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  size_t height,
  bool ended,
  const ink_trail_t* trail,
  size_t ttop,
  const size_t* caps,
  nk_error_t* err
) {
  // The groups set after the keys, read back in the trail from `scanned`
  // (the keys are reached at heights of the trail that do not go down): in
  // the list of the last third of the scratch, by how each was set last (see
  // `memo_record_groups`), stamped in its first third, with those entered at
  // the depth of the keys after them stamped in its second. The keys waiting
  // are at the depth of the calls of the end of the lookaround (those reached
  // deeper, in the lookarounds of the calls, were recorded before the calls
  // returned), and the trail read is at `deeper` depths below it: a group
  // that a call from a key entered is not entered at the depth of the key,
  // whose matching still takes the start of the group from where it was
  // entered before the key at its end.
  size_t scanned = ttop;
  size_t deeper = 0;
  size_t listed = 0;
  size_t groups = prog->num_captures + 1;
  if (ended) {
    state->memo.stamp++;
  }
  while (state->memo.top > height) {
    const ink_memo_entry_t* entry = &state->memo.stack[state->memo.top - 1];
    const ink_memo_location_t* loc = &prog->memo_locations[entry->location];
    bool in_slot = prog->memo_location_groups[entry->location] != 0;
    uint32_t value;
    if (ended) {
      uint32_t count;
      ink_memo_atomics(prog, entry->location, 0, &count);
      value = loc->look_end == INK_NO_MEMO ? 0 : count + 2;
      if (value != 0 && loc->look_captures) {
        if (state->memo.scratch_groups != groups) {
          // Laid out for another number of the groups (by another program
          // of the state), the scratch may have the values of its list where
          // the stamps are now, one of which may be the stamp: the stamps
          // are cleared (none is 0).
          ink_memo_result_t reserved =
            memo_reserve_values(state, &state->memo.scratch, &state->memo.scratch_cap, 3 * groups, err);
          if (reserved != INK_MEMO_NEW) {
            return reserved == INK_MEMO_SKIP ? INK_MEMO_OFF : reserved;
          }
          memset(state->memo.scratch, 0, 2 * groups * sizeof(size_t));
          state->memo.scratch_groups = groups;
        }
        size_t* stamps = state->memo.scratch;
        size_t* entered = state->memo.scratch + groups;
        size_t* list = state->memo.scratch + 2 * groups;
        for (size_t t = scanned; t > entry->trail; t--) {
          const ink_trail_t* e = &trail[t - 1];
          if (e->kind == INK_TRAIL_RETURN) {
            deeper++;
          } else if (e->kind == INK_TRAIL_CALL) {
            deeper--;
          } else if (e->kind == INK_TRAIL_CAPTURE || e->kind == INK_TRAIL_CAPTURE_ENTER) {
            size_t n = e->index;
            if (stamps[n] != state->memo.stamp) {
              // Its last change: at its end at the depth of the keys (from
              // where it was entered there, as in a record replayed there),
              // or to a range of its own (deeper, or replayed).
              stamps[n] = state->memo.stamp;
              bool at_end = e->kind == INK_TRAIL_CAPTURE && deeper == 0 && e->c != INK_TRAIL_SET_REPLAYED;
              list[listed++] = 4 * n + (at_end ? (e->c == INK_TRAIL_SET_BACKWARD ? 3 : 1) : 0);
            }
            if (e->kind == INK_TRAIL_CAPTURE_ENTER && deeper == 0) {
              entered[n] = state->memo.stamp;
            }
          }
        }
        if (entry->trail < scanned) {
          scanned = entry->trail;
        }
        size_t i;
        ink_memo_result_t recorded = memo_entry_slot(state, prog, entry, &i, err);
        if (recorded == INK_MEMO_NEW) {
          recorded = memo_record_groups(state, i, list, listed, entered, state->memo.stamp, caps, err);
        }
        if (recorded == INK_MEMO_SKIP) {
          value = 0;
        } else if (recorded != INK_MEMO_NEW) {
          return recorded;
        }
      }
    } else {
      value = memo_failed_value(prog, entry);
    }
    if (value != 0) {
      if (in_slot) {
        size_t i;
        ink_memo_result_t found = memo_entry_slot(state, prog, entry, &i, err);
        if (found == INK_MEMO_NEW && state->memo.slots[i].value == 0) {
          state->memo.slots[i].value = value;
        } else if (found != INK_MEMO_NEW && found != INK_MEMO_SKIP) {
          return found;
        }
      } else {
        ink_memo_result_t written = memo_write(state, prog, entry->location, entry->key, entry->pos, value, err);
        if (written != INK_MEMO_NEW) {
          return written;
        }
      }
    }
    state->memo.top--;
  }
  return INK_MEMO_NEW;
}

ink_memo_result_t
ink_memo_settle_failed(ink_matching_state_t* state, const ink_program_t* prog, size_t ctop, nk_error_t* err) {
  size_t height = state->memo.top;
  while (height > 0 && state->memo.stack[height - 1].height > ctop) {
    height--;
  }
  return ink_memo_settle(state, prog, height, false, NULL, 0, NULL, err);
}

void ink_memo_commit(ink_matching_state_t* state, size_t height, uint32_t atomic, size_t cut) {
  for (size_t i = height; i < state->memo.top; i++) {
    ink_memo_entry_t* entry = &state->memo.stack[i];
    entry->atomic = atomic;
    if (cut < entry->height) {
      entry->height = cut;
    }
  }
}

// The groups that the matching from the key of the slot `i` set, for a
// matching that reaches it again (`replay` of the memo table): `INK_MEMO_SKIP`
// if they are not recorded.
static ink_memo_result_t memo_replay_of(ink_matching_state_t* state, size_t i) {
  if (i == SIZE_MAX || state->memo.slots[i].at == SIZE_MAX) {
    return INK_MEMO_SKIP;
  }
  state->memo.replay = state->memo.slots[i].at;
  state->memo.replay_count = state->memo.slots[i].count;
  return INK_MEMO_HIT;
}

ink_memo_result_t ink_memo_visit(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t m,
  const size_t* counts,
  const size_t* loop_pos,
  const size_t* caps,
  const size_t* starts,
  const size_t* nearest,
  size_t nearest_stride,
  size_t pos,
  size_t height,
  size_t trail,
  uint32_t* value,
  nk_error_t* err
) {
  const ink_memo_location_t* loc = &prog->memo_locations[m];
  size_t x = 0;
  // With a dependency on the iterations left: the key of the number among
  // those for a value of the other dependencies, and the iterations left
  // from the lower bound on (0 under it).
  const ink_memo_dep_t* remaining = NULL;
  size_t offset = 0;
  size_t left = 0;
  for (size_t i = loc->dep_begin; i < loc->dep_begin + loc->num_deps; i++) {
    const ink_memo_dep_t* dep = &prog->memo_deps[i];
    if (dep->kind == INK_MEMO_DEP_COUNT) {
      size_t n = counts[dep->index];
      x += (n < dep->radix ? n : dep->radix - 1) * prog->memo_strides[i];
    } else if (dep->kind == INK_MEMO_DEP_REMAINING) {
      const ink_repeat_t* rep = &prog->repeats[dep->index];
      size_t n = counts[dep->index];
      remaining = dep;
      if (n >= rep->min && n < rep->max) {
        offset = dep->radix - 1;
        left = (size_t)(rep->max - n);
      } else if (n < (size_t)dep->radix - 1) {
        offset = n;
      } else {
        // Not in the programs of the compiler.
        return INK_MEMO_SKIP;
      }
    } else if (dep->kind == INK_MEMO_DEP_EMPTY && loop_pos[dep->index] == pos) {
      x += prog->memo_strides[i];
    } else if (dep->kind == INK_MEMO_DEP_EMPTY_SKIP && loop_pos[dep->index] == pos) {
      return INK_MEMO_SKIP;
    } else if (dep->kind == INK_MEMO_DEP_GROUP_EMPTY) {
      // A group not entered has no beginning (`INK_UNSET`).
      const size_t* cap = &caps[2 * dep->index];
      if (cap[0] == INK_UNSET ? starts[dep->index] == pos : cap[0] == pos && cap[1] == pos) {
        x += prog->memo_strides[i];
      }
    } else if (dep->kind == INK_MEMO_DEP_GROUP_SET && caps[2 * dep->index] != INK_UNSET) {
      x += prog->memo_strides[i];
    }
  }
  uint32_t bits = prog->memo_value_bits[m];
  size_t key = remaining == NULL ? prog->memo_bases[m] + x * bits
                                 : prog->memo_bases[m] + x * ((size_t)remaining->radix - 1 + bits) + offset;
  // The slot of a key with groups, and its values.
  size_t slot = SIZE_MAX;
  size_t vals_at = 0;
  if (prog->memo_location_groups[m] == 0) {
    uint64_t* words;
    ink_memo_result_t got = memo_chunk(state, pos, &words, err);
    if (got != INK_MEMO_NEW) {
      return got;
    }
    if (remaining != NULL) {
      // The matching failed (at the location) from the key with as many
      // iterations left or more (a number under the lower bound is a bit,
      // as with 1 left); otherwise it is recorded with these, as it fails
      // with them when the key is reached again.
      uint32_t width = left == 0 ? 1 : bits;
      uint32_t need = left == 0 ? 1 : (uint32_t)left;
      if (memo_read(words, key, width, pos) >= need) {
        *value = 1;
        return INK_MEMO_HIT;
      }
      memo_store(words, key, width, pos, need);
      return INK_MEMO_NEW;
    }
    *value = memo_read(words, key, bits, pos);
    if (*value == 0 && bits == 1) {
      words[key] |= UINT64_C(1) << (pos & 63);
      return INK_MEMO_NEW;
    }
  } else {
    // A group not set has the value it gets at its end: where it was
    // entered.
    size_t vals[2 * INK_MEMO_MAX_GROUPS];
    uint32_t nvals = 0;
    for (size_t i = loc->dep_begin; i < loc->dep_begin + loc->num_deps; i++) {
      const ink_memo_dep_t* dep = &prog->memo_deps[i];
      if (dep->kind == INK_MEMO_DEP_GROUP) {
        size_t n = dep->index;
        vals[nvals++] = caps[2 * n];
        vals[nvals++] = caps[2 * n] == INK_UNSET ? starts[n] : caps[2 * n + 1];
      } else if (dep->kind == INK_MEMO_DEP_GROUP_ENTERED) {
        // A pair as for a group: where it was entered at the depth.
        vals[nvals++] = starts[dep->index];
        vals[nvals++] = INK_UNSET;
      } else if (dep->kind == INK_MEMO_DEP_NEAREST_END) {
        // The same: the nearest end.
        vals[nvals++] = nearest[nearest_stride * dep->index];
        vals[nvals++] = INK_UNSET;
      }
    }
    slot = memo_find(state, key, pos, vals, nvals);
    if (slot == SIZE_MAX) {
      ink_memo_result_t inserted = memo_insert(state, key, pos, vals, nvals, &slot, err);
      if (inserted != INK_MEMO_NEW) {
        return inserted;
      }
    }
    *value = state->memo.slots[slot].value;
    vals_at = state->memo.slots[slot].vals;
  }
  if (*value != 0) {
    if (loc->look_captures) {
      uint32_t count;
      ink_memo_atomics(prog, m, 0, &count);
      if (*value == count + 2) {
        return memo_replay_of(state, slot != SIZE_MAX ? slot : memo_find(state, key, pos, NULL, 0));
      }
    }
    return INK_MEMO_HIT;
  }
  if (state->memo.top == state->memo.stack_cap) {
    // Out of the limit of the stacks, the matching goes on without the memo
    // table, unless it keeps the records.
    nk_error_t grown =
      ink_matching_state_grow(state, (void**)&state->memo.stack, &state->memo.stack_cap, sizeof(ink_memo_entry_t));
    if (grown != NK_SUCCESS && (grown != NK_ERR_MATCH_STACK_LIMIT_EXCEEDED || state->memo.keeps)) {
      *err = grown;
    }
    if (grown != NK_SUCCESS) {
      return INK_MEMO_OFF;
    }
  }
  ink_memo_entry_t* entry = &state->memo.stack[state->memo.top++];
  entry->key = key;
  entry->pos = pos;
  entry->height = height;
  entry->trail = trail;
  entry->vals = vals_at;
  entry->location = m;
  entry->atomic = INK_NO_MEMO;
  return INK_MEMO_NEW;
}

// ============================================================================
//
// The nearest ends of the shortest matches of the absence operators
//
// ============================================================================

// Frees the tables of the absence operators (not their DFAs).
static void absences_clear(ink_matching_state_t* state) {
  ink_absences_t* a = &state->absences;
  for (size_t k = 0; k < a->cap; k++) {
    if (a->tables[k].ends != NULL) {
      NARAKU_XFREE_SIZED(a->tables[k].ends, (a->len + 1) * sizeof(size_t));
    }
    a->tables[k] = (ink_absence_table_t){.ends = NULL};
  }
  state->memo.bytes -= a->bytes;
  a->bytes = 0;
  a->reads = 0;
}

void ink_absences_free(ink_matching_state_t* state) {
  ink_absences_t* a = &state->absences;
  absences_clear(state);
  NARAKU_XFREE_SIZED(a->tables, a->cap * sizeof(ink_absence_table_t));
  a->tables = NULL;
  a->cap = 0;
  ink_dfa_free(&a->dfas[0]);
  ink_dfa_free(&a->dfas[1]);
}

void ink_absences_begin_search(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  const uint8_t* str,
  size_t len,
  size_t start,
  bool again
) {
  ink_absences_t* a = &state->absences;
  if (!again || a->prog != prog || a->str != str || a->len != len) {
    absences_clear(state);
    a->prog = prog;
    a->str = str;
    a->len = len;
  }
  a->start = start < len ? start : len;
}

// The table of the absence operator `k` of `prog` (made with no value known),
// or NULL if it cannot be made within what the memo table and the other
// tables leave of their limit (or on an error, in `*err`).
static ink_absence_table_t*
absence_table(ink_matching_state_t* state, const ink_program_t* prog, uint32_t k, nk_error_t* err) {
  ink_absences_t* a = &state->absences;
  if (a->cap < prog->num_shortest_matches) {
    size_t n = prog->num_shortest_matches;
    ink_absence_table_t* tables =
      NARAKU_XREALLOC_SIZED(a->tables, n * sizeof(ink_absence_table_t), a->cap * sizeof(ink_absence_table_t));
    if (tables == NULL) {
      *err = NK_ERR_MEMORY_ALLOCATION_FAILED;
      return NULL;
    }
    for (size_t i = a->cap; i < n; i++) {
      tables[i] = (ink_absence_table_t){.ends = NULL};
    }
    a->tables = tables;
    a->cap = n;
  }
  ink_absence_table_t* t = &a->tables[k];
  if (t->ends == NULL) {
    if (a->len >= SIZE_MAX / sizeof(size_t)) {
      return NULL;
    }
    size_t bytes = (a->len + 1) * sizeof(size_t);
    if (bytes > state->memo.limit || state->memo.bytes > state->memo.limit - bytes) {
      return NULL;
    }
    size_t* ends = NARAKU_XMALLOC(bytes);
    if (ends == NULL) {
      *err = NK_ERR_MEMORY_ALLOCATION_FAILED;
      return NULL;
    }
    a->bytes += bytes;
    state->memo.bytes += bytes;
    *t = (ink_absence_table_t){.ends = ends, .set_lo = a->start, .set_hi = a->start, .lo = a->start, .hi = a->start};
  }
  return t;
}

// The value of the table at `pos`.
static size_t absence_value(const ink_absence_table_t* t, size_t pos) {
  return pos >= t->set_lo && pos < t->set_hi ? t->ends[pos] : INK_ABSENCE_UNKNOWN;
}

// Sets the values of the table from `from` to `to` (included): those not set
// before are not known.
static void absence_set(ink_absence_table_t* t, size_t from, size_t to) {
  if (t->set_lo == t->set_hi) {
    t->set_lo = from;
    t->set_hi = from;
  }
  while (t->set_lo > from) {
    t->ends[--t->set_lo] = INK_ABSENCE_UNKNOWN;
  }
  while (t->set_hi <= to) {
    t->ends[t->set_hi++] = INK_ABSENCE_UNKNOWN;
  }
}

// A string of a matching, read in its scheme.
typedef struct {
  const uint8_t* str;
  size_t len;
  nk_scheme_t s;
  bool ascii;
} absence_string_t;

// Sets the nearest end `end` at the boundaries of the characters (read from
// `from`) from `from` to `to` (at most the length of the string).
static void absence_fill(ink_absence_table_t* t, const absence_string_t* x, size_t from, size_t to, size_t end) {
  absence_set(t, from, to);
  for (size_t q = from; q <= to; q = ink_char_end(x->s, x->ascii, x->str, x->len, q)) {
    t->ends[q] = end;
    if (q == x->len) {
      break;
    }
  }
}

// The DFAs of the absence operator `k` of `prog` find the nearest end N from
// `pos` (X read forward), and the last beginning A of a match of X that ends
// at N: the positions from `pos` to A have it (to the end of the string if
// there is none). `*next` is the position after A (after the end of the
// string at the end); `*gave_up` if the DFAs gave up.
static nk_error_t absence_ahead(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t k,
  ink_absence_table_t* t,
  const absence_string_t* x,
  size_t pos,
  size_t* next,
  bool* gave_up
) {
  ink_absences_t* a = &state->absences;
  const ink_program_t* automata = prog->absences_program;
  const ink_absence_t* absence = &prog->absences[k];
  size_t limit = state->dfa_limit;
  size_t end;
  ink_dfa_result_t result;
  nk_error_t err = ink_dfa_first(
    automata,
    &a->dfas[0],
    &state->check,
    limit,
    x->str,
    x->len,
    false,
    absence->search,
    pos,
    pos,
    &end,
    &result
  );
  if (err != NK_SUCCESS || result == INK_DFA_GAVE_UP) {
    *gave_up = true;
    return err;
  }
  if (result == INK_DFA_NO_MATCH) {
    a->reads += x->len - pos;
    absence_fill(t, x, pos, x->len, INK_UNSET);
    *next = x->len + 1;
    return NK_SUCCESS;
  }
  a->reads += end - pos;
  size_t begin;
  err = ink_dfa_first(
    automata,
    &a->dfas[1],
    &state->check,
    limit,
    x->str,
    x->len,
    true,
    absence->start,
    end,
    pos,
    &begin,
    &result
  );
  if (err != NK_SUCCESS || result != INK_DFA_MATCH || begin < pos || begin > end) {
    *gave_up = true;
    return err;
  }
  a->reads += end - begin;
  absence_fill(t, x, pos, begin, end);
  *next = begin < x->len ? ink_char_end(x->s, x->ascii, x->str, x->len, begin) : x->len + 1;
  return NK_SUCCESS;
}

// The DFAs of the absence operator `k` of `prog` (X read backward) fill its
// table, from the end of the string: the nearest end N from a position (the
// first beginning of a match of X read backward from it), and the first end
// A of a match of X from N: the positions from A to the position have it
// (from the beginning of the string if there is none).
static nk_error_t absence_behind(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t k,
  ink_absence_table_t* t,
  const absence_string_t* x
) {
  ink_absences_t* a = &state->absences;
  const ink_program_t* automata = prog->absences_program;
  const ink_absence_t* absence = &prog->absences[k];
  size_t limit = state->dfa_limit;
  size_t pos = x->len;
  for (;;) {
    size_t end;
    ink_dfa_result_t result;
    nk_error_t err = ink_dfa_first(
      automata,
      &a->dfas[1],
      &state->check,
      limit,
      x->str,
      x->len,
      true,
      absence->search,
      pos,
      0,
      &end,
      &result
    );
    if (err != NK_SUCCESS || result == INK_DFA_GAVE_UP) {
      t->gave_up = true;
      return err;
    }
    size_t from = 0;
    if (result == INK_DFA_NO_MATCH) {
      a->reads += pos;
      end = INK_UNSET;
    } else {
      a->reads += pos - end;
      err = ink_dfa_first(
        automata,
        &a->dfas[0],
        &state->check,
        limit,
        x->str,
        x->len,
        false,
        absence->start,
        end,
        end,
        &from,
        &result
      );
      if (err != NK_SUCCESS || result != INK_DFA_MATCH || from < end || from > pos) {
        t->gave_up = true;
        return err;
      }
      a->reads += from - end;
    }
    absence_fill(t, x, from, pos, end);
    if (from == 0) {
      break;
    }
    pos = nk_scheme_char_head_inline(x->s, x->str, x->len, from - 1);
  }
  t->lo = 0;
  t->hi = x->len + 1;
  return NK_SUCCESS;
}

bool ink_absence_nearest(
  ink_matching_state_t* state,
  const ink_program_t* prog,
  uint32_t k,
  const uint8_t* str,
  size_t len,
  size_t pos,
  size_t* end,
  nk_error_t* err
) {
  const ink_absence_t* absence = &prog->absences[k];
  if ((absence->flags & (INK_ABSENCE_DFA | INK_ABSENCE_REUSABLE)) == 0) {
    return false;
  }
  ink_absence_table_t* t = absence_table(state, prog, k, err);
  if (t == NULL) {
    return false;
  }
  *end = absence_value(t, pos);
  if (*end != INK_ABSENCE_UNKNOWN || (absence->flags & INK_ABSENCE_DFA) == 0 || t->gave_up) {
    return *end != INK_ABSENCE_UNKNOWN;
  }
  nk_scheme_t s = prog->enc->scheme;
  absence_string_t x = {
    .str = str,
    .len = len,
    .s = s,
    .ascii = (nk_scheme_info(s)->flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0,
  };
  if ((absence->flags & INK_ABSENCE_BACKWARD) != 0) {
    if (t->lo != 0 || t->hi != len + 1) {
      *err = absence_behind(state, prog, k, t, &x);
    }
  } else if (pos < t->lo || pos >= t->hi) {
    // From where the DFAs stopped, or from the beginning of the string up to
    // where they began.
    bool before = pos < t->lo;
    size_t from = before ? 0 : t->hi;
    size_t until = before ? t->lo : pos + 1;
    bool gave_up = false;
    while (from < until && !gave_up && *err == NK_SUCCESS) {
      *err = absence_ahead(state, prog, k, t, &x, from, &from, &gave_up);
    }
    t->gave_up = gave_up;
    if (!gave_up && *err == NK_SUCCESS) {
      t->hi = before && t->hi > from ? t->hi : from;
      t->lo = before ? 0 : t->lo;
    }
  }
  if (*err != NK_SUCCESS) {
    return false;
  }
  *end = absence_value(t, pos);
  return *end != INK_ABSENCE_UNKNOWN;
}

nk_error_t
ink_absence_keep(ink_matching_state_t* state, const ink_program_t* prog, uint32_t k, size_t pos, size_t end) {
  if ((prog->absences[k].flags & INK_ABSENCE_REUSABLE) == 0) {
    return NK_SUCCESS;
  }
  nk_error_t err = NK_SUCCESS;
  ink_absence_table_t* t = absence_table(state, prog, k, &err);
  if (t != NULL && pos <= state->absences.len) {
    absence_set(t, pos, pos);
    t->ends[pos] = end;
  }
  return err;
}
