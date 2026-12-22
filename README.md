# Naraku benchmarks

[8cf2bd795](https://github.com/makenowjust/naraku/commit/8cf2bd79515475c2b2a1c76f8932c180d58e4ec9) (head only) · [Report](results/0000000005.md) · [JSON](results/0000000005.json)

**The base revision has no benchmark/main.c. Only head was measured. No comparison is available.**

## Measurements by case

Each row runs from oldest to newest, on its own scale from zero.
Times are medians. Heap is the peak increase in live bytes during the first operation.

<details><summary>compile/fallback</summary>

![compile/fallback times](charts/compile-fallback.svg)

![compile/fallback peak heap usage](charts/compile-fallback-heap.svg)

</details>

<details><summary>compile/fast</summary>

![compile/fast times](charts/compile-fast.svg)

![compile/fast peak heap usage](charts/compile-fast-heap.svg)

</details>

<details><summary>compile/full</summary>

![compile/full times](charts/compile-full.svg)

![compile/full peak heap usage](charts/compile-full-heap.svg)

</details>

<details><summary>compile/single-walk</summary>

![compile/single-walk times](charts/compile-single-walk.svg)

![compile/single-walk peak heap usage](charts/compile-single-walk-heap.svg)

</details>

<details><summary>match/backward</summary>

![match/backward times](charts/match-backward.svg)

![match/backward peak heap usage](charts/match-backward-heap.svg)

</details>

<details><summary>match/exists</summary>

![match/exists times](charts/match-exists.svg)

![match/exists peak heap usage](charts/match-exists-heap.svg)

</details>

<details><summary>match/first</summary>

![match/first times](charts/match-first.svg)

![match/first peak heap usage](charts/match-first-heap.svg)

</details>

<details><summary>match/groups</summary>

![match/groups times](charts/match-groups.svg)

![match/groups peak heap usage](charts/match-groups-heap.svg)

</details>

<details><summary>match/iter</summary>

![match/iter times](charts/match-iter.svg)

![match/iter peak heap usage](charts/match-iter-heap.svg)

</details>

<details><summary>match/whole</summary>

![match/whole times](charts/match-whole.svg)

![match/whole peak heap usage](charts/match-whole-heap.svg)

</details>

<details><summary>parse/fragments</summary>

![parse/fragments times](charts/parse-fragments.svg)

![parse/fragments peak heap usage](charts/parse-fragments-heap.svg)

</details>

<details><summary>parse/light</summary>

![parse/light times](charts/parse-light.svg)

![parse/light peak heap usage](charts/parse-light-heap.svg)

</details>

<details><summary>parse/tree</summary>

![parse/tree times](charts/parse-tree.svg)

![parse/tree peak heap usage](charts/parse-tree-heap.svg)

</details>

## Recent runs

| Measured (UTC) | Comparison | CPU | Results |
|---|---|---|---|
| 2026-12-22 06:38:42 | [8cf2bd795](https://github.com/makenowjust/naraku/commit/8cf2bd79515475c2b2a1c76f8932c180d58e4ec9) (head only) | AMD EPYC 7763 64-Core Processor | [Report](results/0000000005.md) · [JSON](results/0000000005.json) |
