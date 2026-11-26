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
set -u

harness=$1
scheme=$2
bound=$3
unwind=$4
out=$5
shift 5

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
name="$harness-$scheme"
log="$out/$name.log"
mkdir -p "$out"

defines="-DPROOF_SCHEME=NK_SCHEME_$scheme"
if [ "$bound" != any ]; then
  defines="$defines -DPROOF_BOUND=$bound"
fi

now() {
  perl -MTime::HiRes=time -e 'printf "%.2f\n", time'
}

started=$(now)
# CBMC accepts a call of an undeclared function (and makes its result
# arbitrary), so first check the harness with the C compiler.
"${CC:-cc}" -fsyntax-only -std=c99 -Wall -Wextra -Werror \
  -D'__CPROVER_assume(c)=((void)(c))' -D'__CPROVER_assert(c, d)=((void)(c), (void)(d))' \
  -I"$root/include" -I"$here/include" \
  $defines \
  "$here/proofs/$harness.c" >"$log" 2>&1 &&
"${CBMC:-cbmc}" \
  "$here/proofs/$harness.c" "$here/sources/scheme.c" \
  -I"$root/include" -I"$here/include" \
  $defines \
  --function harness --unwind "$unwind" --unwinding-assertions \
  "$@" >>"$log" 2>&1
status=$?
finished=$(now)
seconds=$(perl -e "printf '%.2f', $finished - $started")

# The failed properties that are not intended wraps (intended_wraps.txt).
unexpected_failures() {
  patterns=$(grep -v -e '^#' -e '^$' "$here/intended_wraps.txt")
  grep ': FAILURE$' "$log" | grep -v -E -e "$patterns"
}

if [ $status -eq 0 ]; then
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
