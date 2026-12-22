set -eu

for attempt in 1 2 3; do
  target="$RUNNER_TEMP/benchmark-$attempt"
  remote=$(git ls-remote --heads origin refs/heads/benchmark)
  if [ -n "$remote" ]; then
    git fetch --no-tags --depth=1 origin refs/heads/benchmark
    git worktree add --detach "$target" FETCH_HEAD
    test -d "$target/results"
  else
    git worktree add --orphan -b "results-$attempt" "$target"
  fi

  ruby benchmark/history.rb build/benchmark.json "$target"
  git -C "$target" add -- README.md results charts
  if git -C "$target" diff --cached --quiet; then
    exit 0
  fi
  git -C "$target" -c user.name=github-actions[bot] -c user.email=41898282+github-actions[bot]@users.noreply.github.com \
    commit -m "Record benchmarks for $GITHUB_SHA"
  commit=$(git -C "$target" rev-parse HEAD)
  if git push origin "$commit:refs/heads/benchmark"; then
    exit 0
  fi
done
exit 1
