#!/bin/sh
# Runs one proof with CBMC and records its result.
#
#   run_proof.sh <harness> <scheme> <bound> <unwind> <out-dir> <cbmc flags...>
#
# <bound> is the maximum length of the bytes (PROOF_BOUND), or `any` for a
# harness that takes any length.
#
# Writes <out-dir>/<harness>-<scheme>.log (the output of CBMC) and
# <out-dir>/<harness>-<scheme>.result (one line: harness, scheme, bound,
# seconds, result), and exits with the status of CBMC (0 when the proof holds).
#
# With PROOF_MODE=cover, it checks instead that every assertion of the harness
# is reached by some execution (`--cover assertion`; an assertion that no
# execution reaches holds vacuously, e.g. under contradicting assumptions).
# The assertions that are expected to be unreachable for a scheme are listed
# in unreachable_assertions.txt. The files are <name>.cover.log and
# <name>.cover.result.
set -u

harness=$1
scheme=$2
bound=$3
unwind=$4
out=$5
shift 5

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
mode=${PROOF_MODE:-prove}
name="$harness-$scheme"
if [ "$mode" = cover ]; then
  name="$name.cover"
fi
log="$out/$name.log"
mkdir -p "$out"

# The number of the rows of the UTF-8 automaton (see sources/scheme.c).
rows_program="$out/utf_8_trans_rows-$name"
"${CC:-cc}" -std=c99 -I"$root/include" -o "$rows_program" "$here/sources/utf_8_trans_rows.c" &&
  rows=$("$rows_program") || {
  echo "cannot count the rows of nk_scheme_utf_8_trans" >&2
  exit 2
}
rm -f "$rows_program"

defines="-DPROOF_SCHEME=NK_SCHEME_$scheme -DPROOF_UTF_8_TRANS_ROWS=$rows"
# CBMC preprocesses with the host compiler, which has
# __builtin_expect_with_probability, but has no model of it. The hint of
# NARAKU_PROBABLY (naraku/common.h) changes only the layout of the code.
defines="$defines -DNARAKU_PROBABLY(cond)=(cond)"
if [ "$bound" != any ]; then
  defines="$defines -DPROOF_BOUND=$bound"
fi

now() {
  perl -MTime::HiRes=time -e 'printf "%.2f\n", time'
}

# A harness of a static function includes sources/scheme.c itself.
sources="$here/sources/scheme.c"
if grep -q '^#include "../sources/scheme.c"' "$here/proofs/$harness.c"; then
  sources=
fi

if [ "$mode" = cover ]; then
  # Only the assertions of the harness, without the unwinding assertions
  # (they are goals of the proof, not of the coverage).
  set -- --no-standard-checks --cover assertion "$@"
  unwinding=
else
  unwinding=--unwinding-assertions
fi

# A harness may replace the calls of functions with other ones, with lines
# `// proof: replace calls <function> with <replacement>` (see
# include/proof_next_contract.h).
replacements=$(sed -n -E 's|^// proof: replace calls ([A-Za-z_0-9]+) with ([A-Za-z_0-9]+)$|--replace-calls \1:\2|p' "$here/proofs/$harness.c")

started=$(now)
# CBMC accepts a call of an undeclared function (and makes its result
# arbitrary), so first check the harness with the C compiler.
"${CC:-cc}" -fsyntax-only -std=c99 -Wall -Wextra -Werror \
  -D'__CPROVER_assume(c)=((void)(c))' -D'__CPROVER_assert(c, d)=((void)(c), (void)(d))' \
  -D'__CPROVER_same_object(a, b)=((a) == (b))' \
  -I"$root/include" -I"$here/include" \
  $defines \
  "$here/proofs/$harness.c" >"$log" 2>&1
status=$?
if [ $status -eq 0 ] && [ -n "$replacements" ]; then
  goto="$out/$name.goto"
  "${GOTO_CC:-goto-cc}" -o "$goto" --function harness \
    "$here/proofs/$harness.c" $sources \
    -I"$root/include" -I"$here/include" \
    $defines >>"$log" 2>&1 &&
    "${GOTO_INSTRUMENT:-goto-instrument}" $replacements "$goto" "$goto.replaced" >>"$log" 2>&1 &&
    "${CBMC:-cbmc}" "$goto.replaced" --unwind "$unwind" $unwinding "$@" >>"$log" 2>&1
  status=$?
  rm -f "$goto" "$goto.replaced"
elif [ $status -eq 0 ]; then
  "${CBMC:-cbmc}" \
    "$here/proofs/$harness.c" $sources \
    -I"$root/include" -I"$here/include" \
    $defines \
    --function harness --unwind "$unwind" $unwinding \
    "$@" >>"$log" 2>&1
  status=$?
fi
finished=$(now)
seconds=$(perl -e "printf '%.2f', $finished - $started")

# The failed properties that are not intended wraps (intended_wraps.txt).
unexpected_failures() {
  patterns=$(grep -v -e '^#' -e '^$' "$here/intended_wraps.txt")
  grep ': FAILURE$' "$log" | grep -v -E -e "${patterns:-^$}"
}

# The assertions that no execution reaches and that are not expected to be
# unreachable (unreachable_assertions.txt), as `<harness> <scheme> <description>`.
unexpected_unreachable() {
  patterns=$(grep -v -e '^#' -e '^$' "$here/unreachable_assertions.txt")
  grep -E '^\[harness\.coverage\.[0-9]+\] .*: FAILED$' "$log" |
    sed -E "s/^\[[^]]*\] file [^ ]* line [0-9]+ function [^ ]+ (.*): FAILED$/$harness $scheme \1/" |
    grep -v -E -e "${patterns:-^$}"
}

if [ "$mode" = cover ]; then
  if [ $status -ne 0 ] || ! grep -q 'coverage results' "$log"; then
    result=ERROR
    status=1
  elif unexpected_unreachable >"$out/$name.unreachable"; then
    result="UNREACHED ($(wc -l <"$out/$name.unreachable" | tr -d ' '))"
    status=1
  else
    result="$(grep -E '^\*\* [0-9]+ of [0-9]+ covered' "$log" | sed -E 's/^\*\* ([0-9]+ of [0-9]+) covered.*/REACHED \1/')"
    status=0
  fi
elif [ $status -eq 0 ]; then
  result=SUCCESSFUL
elif grep -q 'VERIFICATION FAILED' "$log" && ! unexpected_failures >/dev/null; then
  result="SUCCESSFUL (intended wraps only)"
  status=0
elif grep -q 'VERIFICATION FAILED' "$log"; then
  result=FAILED
else
  result=ERROR
fi
printf '%s\t%s\t%s\t%s\t%s\n' "$harness" "$scheme" "$bound" "$seconds" "$result" >"$out/$name.result"
printf '%-18s %-12s bound %2s %8ss %s\n' "$harness" "$scheme" "$bound" "$seconds" "$result"
exit $status
