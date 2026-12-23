# Naraku benchmarks

[6ea61f9e7 → b758a91e6](https://github.com/makenowjust/naraku/compare/6ea61f9e7da583f1973ddab6c28b0f631b008571...b758a91e6de8d42b057c3cec3b3a4cf5d236e919) · [Report](results/0000000022.md) · [JSON](results/0000000022.json)

**144 cases compared · 0 flagged for time regression**

Time ratio = head / base. Base = 1.000. Lower is faster. Each group shows the geometric mean of its case ratios.

| Group | Cases | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|---:|
| [compile/fallback](charts/compile-fallback.svg) | 5 | 1.004 | 0 | 0 |
| [compile/fast](charts/compile-fast.svg) | 17 | 0.990 | 0 | 0 |
| [compile/full](charts/compile-full.svg) | 17 | 1.001 | 0 | 0 |
| [compile/single-walk](charts/compile-single-walk.svg) | 6 | 0.986 | 0 | 0 |
| [match/backward](charts/match-backward.svg) | 1 | 1.000 | 0 | 0 |
| [match/exists](charts/match-exists.svg) | 24 | 0.999 | 0 | 0 |
| [match/first](charts/match-first.svg) | 4 | 1.000 | 0 | 0 |
| [match/groups](charts/match-groups.svg) | 30 | 1.002 | 0 | 0 |
| [match/iter](charts/match-iter.svg) | 24 | 1.000 | 0 | 0 |
| [match/whole](charts/match-whole.svg) | 8 | 0.996 | 0 | 0 |
| [parse/fragments](charts/parse-fragments.svg) | 2 | 0.952 | 0 | 0 |
| [parse/light](charts/parse-light.svg) | 3 | 0.982 | 0 | 0 |
| [parse/tree](charts/parse-tree.svg) | 3 | 0.995 | 0 | 0 |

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
| 2026-12-23 02:21:46 | [6ea61f9e7 → b758a91e6](https://github.com/makenowjust/naraku/compare/6ea61f9e7da583f1973ddab6c28b0f631b008571...b758a91e6de8d42b057c3cec3b3a4cf5d236e919) | AMD EPYC 7763 64-Core Processor | [Report](results/0000000022.md) · [JSON](results/0000000022.json) |
| 2026-12-23 02:08:31 | [7b60c5979 → 6ea61f9e7](https://github.com/makenowjust/naraku/compare/7b60c5979b66de27d1709767baeaf2eb4aaa937f...6ea61f9e7da583f1973ddab6c28b0f631b008571) | Intel(R) Xeon(R) 6975P-C | [Report](results/0000000021.md) · [JSON](results/0000000021.json) |
| 2026-12-23 00:57:14 | [30c28e211 → 7b60c5979](https://github.com/makenowjust/naraku/compare/30c28e21163f821a40d82c557091f0ceb86e44f9...7b60c5979b66de27d1709767baeaf2eb4aaa937f) | Intel(R) Xeon(R) 6975P-C | [Report](results/0000000017.md) · [JSON](results/0000000017.json) |
| 2026-12-22 23:02:39 | [0f7763595 → 30c28e211](https://github.com/makenowjust/naraku/compare/0f77635952da311ddd155983e817cc868b58dd41...30c28e21163f821a40d82c557091f0ceb86e44f9) | AMD EPYC 9V45 96-Core Processor | [Report](results/0000000015.md) · [JSON](results/0000000015.json) |
| 2026-12-22 17:12:48 | [d08005b18 → 0f7763595](https://github.com/makenowjust/naraku/compare/d08005b18a6f9cf393232edd09e7822d009eb5a3...0f77635952da311ddd155983e817cc868b58dd41) | AMD EPYC 9V74 80-Core Processor | [Report](results/0000000013.md) · [JSON](results/0000000013.json) |
| 2026-12-22 16:32:24 | [dd95fb1ff → d08005b18](https://github.com/makenowjust/naraku/compare/dd95fb1ff396fe6f1d837b65f5a4f12e89d2165e...d08005b18a6f9cf393232edd09e7822d009eb5a3) | Intel(R) Xeon(R) 6975P-C | [Report](results/0000000010.md) · [JSON](results/0000000010.json) |
| 2026-12-22 07:24:42 | [8cf2bd795 → dd95fb1ff](https://github.com/makenowjust/naraku/compare/8cf2bd79515475c2b2a1c76f8932c180d58e4ec9...dd95fb1ff396fe6f1d837b65f5a4f12e89d2165e) | Intel(R) Xeon(R) 6975P-C | [Report](results/0000000007.md) · [JSON](results/0000000007.json) |
| 2026-12-22 06:38:42 | [8cf2bd795](https://github.com/makenowjust/naraku/commit/8cf2bd79515475c2b2a1c76f8932c180d58e4ec9) (head only) | AMD EPYC 7763 64-Core Processor | [Report](results/0000000005.md) · [JSON](results/0000000005.json) |
