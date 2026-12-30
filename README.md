# Naraku benchmarks

[a6df02f8f → 4af1f1d80](https://github.com/makenowjust/naraku/compare/a6df02f8f8c0e8a6f65899caae5fbe202b6c6151...4af1f1d808c5428585d13a140972f61380ded19c) · [Report](report.md) · [JSON](results/0000000071.json)

**152 cases compared · 0 flagged for time regression**

Time ratio = head / base. Base = 1.000. Lower is faster. Each group shows the geometric mean of its case ratios.

![Cumulative time ratio of each group](charts/time-ratio.svg)

Each line multiplies the time ratios of the runs from oldest to newest, on one scale for all groups. Up is slower.
The number at its end is the total, and "vs best" is relative to the lowest point.
A line starts again from 1.000 after a missing run or base.

| Group (cases) | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|
| [compile/fallback](charts/compile-fallback.svg) (5) | 1.003 | 0 | 0 |
| [compile/fast](charts/compile-fast.svg) (17) | 1.002 | 0 | 0 |
| [compile/full](charts/compile-full.svg) (17) | 0.992 | 0 | 0 |
| [compile/single-walk](charts/compile-single-walk.svg) (6) | 1.002 | 0 | 0 |
| [match/backward](charts/match-backward.svg) (9) | 0.998 | 0 | 0 |
| [match/exists](charts/match-exists.svg) (24) | 1.000 | 0 | 0 |
| [match/first](charts/match-first.svg) (4) | 1.001 | 0 | 0 |
| [match/groups](charts/match-groups.svg) (30) | 1.002 | 0 | 0 |
| [match/iter](charts/match-iter.svg) (24) | 1.000 | 0 | 0 |
| [match/whole](charts/match-whole.svg) (8) | 1.000 | 0 | 0 |
| [parse/fragments](charts/parse-fragments.svg) (2) | 1.001 | 0 | 0 |
| [parse/light](charts/parse-light.svg) (3) | 0.997 | 0 | 0 |
| [parse/tree](charts/parse-tree.svg) (3) | 0.999 | 0 | 0 |

## Measurements by case

Each row runs from oldest to newest, on its own scale from zero.
Times are medians. Heap is the peak increase in live bytes during the first operation.

### Time

<details><summary>compile/fallback</summary>

![Time of compile/fallback](charts/compile-fallback.svg)

</details>

<details><summary>compile/fast</summary>

![Time of compile/fast](charts/compile-fast.svg)

</details>

<details><summary>compile/full</summary>

![Time of compile/full](charts/compile-full.svg)

</details>

<details><summary>compile/single-walk</summary>

![Time of compile/single-walk](charts/compile-single-walk.svg)

</details>

<details><summary>match/backward</summary>

![Time of match/backward](charts/match-backward.svg)

</details>

<details><summary>match/exists</summary>

![Time of match/exists](charts/match-exists.svg)

</details>

<details><summary>match/first</summary>

![Time of match/first](charts/match-first.svg)

</details>

<details><summary>match/groups</summary>

![Time of match/groups](charts/match-groups.svg)

</details>

<details><summary>match/iter</summary>

![Time of match/iter](charts/match-iter.svg)

</details>

<details><summary>match/whole</summary>

![Time of match/whole](charts/match-whole.svg)

</details>

<details><summary>parse/fragments</summary>

![Time of parse/fragments](charts/parse-fragments.svg)

</details>

<details><summary>parse/light</summary>

![Time of parse/light](charts/parse-light.svg)

</details>

<details><summary>parse/tree</summary>

![Time of parse/tree](charts/parse-tree.svg)

</details>

### Peak heap

<details><summary>compile/fallback</summary>

![Peak heap of compile/fallback](charts/compile-fallback-heap.svg)

</details>

<details><summary>compile/fast</summary>

![Peak heap of compile/fast](charts/compile-fast-heap.svg)

</details>

<details><summary>compile/full</summary>

![Peak heap of compile/full](charts/compile-full-heap.svg)

</details>

<details><summary>compile/single-walk</summary>

![Peak heap of compile/single-walk](charts/compile-single-walk-heap.svg)

</details>

<details><summary>match/backward</summary>

![Peak heap of match/backward](charts/match-backward-heap.svg)

</details>

<details><summary>match/exists</summary>

![Peak heap of match/exists](charts/match-exists-heap.svg)

</details>

<details><summary>match/first</summary>

![Peak heap of match/first](charts/match-first-heap.svg)

</details>

<details><summary>match/groups</summary>

![Peak heap of match/groups](charts/match-groups-heap.svg)

</details>

<details><summary>match/iter</summary>

![Peak heap of match/iter](charts/match-iter-heap.svg)

</details>

<details><summary>match/whole</summary>

![Peak heap of match/whole](charts/match-whole-heap.svg)

</details>

<details><summary>parse/fragments</summary>

![Peak heap of parse/fragments](charts/parse-fragments-heap.svg)

</details>

<details><summary>parse/light</summary>

![Peak heap of parse/light](charts/parse-light-heap.svg)

</details>

<details><summary>parse/tree</summary>

![Peak heap of parse/tree](charts/parse-tree-heap.svg)

</details>

## Recent runs

| Measured (UTC) | Comparison | CPU | JSON |
|---|---|---|---|
| 2026-12-30 12:46:45 | [a6df02f8f → 4af1f1d80](https://github.com/makenowjust/naraku/compare/a6df02f8f8c0e8a6f65899caae5fbe202b6c6151...4af1f1d808c5428585d13a140972f61380ded19c) | AMD EPYC 7763 64-Core Processor | [JSON](results/0000000071.json) |
| 2026-12-30 09:00:00 | [f65306ccf → a6df02f8f](https://github.com/makenowjust/naraku/compare/f65306ccf1eae0d1ec05ca2d96e2595b397f8837...a6df02f8f8c0e8a6f65899caae5fbe202b6c6151) | Intel(R) Xeon(R) Platinum 8370C CPU @ 2.80GHz | [JSON](results/0000000069.json) |
| 2026-12-27 12:41:36 | [ec39aee28 → f65306ccf](https://github.com/makenowjust/naraku/compare/ec39aee2836e23f3e1f581e7ca44fb10b1058fa8...f65306ccf1eae0d1ec05ca2d96e2595b397f8837) | Intel(R) Xeon(R) 6975P-C | [JSON](results/0000000050.json) |
| 2026-12-25 03:13:42 | [febe33f44 → ec39aee28](https://github.com/makenowjust/naraku/compare/febe33f445e9d7b321e131b58f20b09a8ae24508...ec39aee2836e23f3e1f581e7ca44fb10b1058fa8) | AMD EPYC 9V74 80-Core Processor | [JSON](results/0000000047.json) |
| 2026-12-25 01:27:57 | [73297398f → febe33f44](https://github.com/makenowjust/naraku/compare/73297398f958bb7f456f35f7b092fceb2f24c9dc...febe33f445e9d7b321e131b58f20b09a8ae24508) | AMD EPYC 9V45 96-Core Processor | [JSON](results/0000000045.json) |
| 2026-12-25 00:59:46 | [df638df5d → 73297398f](https://github.com/makenowjust/naraku/compare/df638df5d0b348b8c4ffb6bfa093704317f7473f...73297398f958bb7f456f35f7b092fceb2f24c9dc) | AMD EPYC 7763 64-Core Processor | [JSON](results/0000000043.json) |
| 2026-12-24 14:42:26 | [d5043c4a3 → df638df5d](https://github.com/makenowjust/naraku/compare/d5043c4a34faf6b1d06eeb4e5aeb9452dedc0280...df638df5d0b348b8c4ffb6bfa093704317f7473f) | AMD EPYC 9V45 96-Core Processor | [JSON](results/0000000036.json) |
| 2026-12-24 14:42:20 | [bb4cea6bb → d5043c4a3](https://github.com/makenowjust/naraku/compare/bb4cea6bb5c490bf3d6fd84adc351733c869b315...d5043c4a34faf6b1d06eeb4e5aeb9452dedc0280) | Intel(R) Xeon(R) 6973P-C | [JSON](results/0000000035.json) |
| 2026-12-23 04:29:01 | [65d76ef74 → bb4cea6bb](https://github.com/makenowjust/naraku/compare/65d76ef747f80774d89a8c7f37ac23c41908f5ac...bb4cea6bb5c490bf3d6fd84adc351733c869b315) | AMD EPYC 7763 64-Core Processor | [JSON](results/0000000032.json) |
| 2026-12-23 03:43:13 | [b758a91e6 → 65d76ef74](https://github.com/makenowjust/naraku/compare/b758a91e6de8d42b057c3cec3b3a4cf5d236e919...65d76ef747f80774d89a8c7f37ac23c41908f5ac) | INTEL(R) XEON(R) PLATINUM 8573C | [JSON](results/0000000030.json) |
| 2026-12-23 02:21:46 | [6ea61f9e7 → b758a91e6](https://github.com/makenowjust/naraku/compare/6ea61f9e7da583f1973ddab6c28b0f631b008571...b758a91e6de8d42b057c3cec3b3a4cf5d236e919) | AMD EPYC 7763 64-Core Processor | [JSON](results/0000000022.json) |
| 2026-12-23 02:08:31 | [7b60c5979 → 6ea61f9e7](https://github.com/makenowjust/naraku/compare/7b60c5979b66de27d1709767baeaf2eb4aaa937f...6ea61f9e7da583f1973ddab6c28b0f631b008571) | Intel(R) Xeon(R) 6975P-C | [JSON](results/0000000021.json) |
| 2026-12-23 00:57:14 | [30c28e211 → 7b60c5979](https://github.com/makenowjust/naraku/compare/30c28e21163f821a40d82c557091f0ceb86e44f9...7b60c5979b66de27d1709767baeaf2eb4aaa937f) | Intel(R) Xeon(R) 6975P-C | [JSON](results/0000000017.json) |
| 2026-12-22 23:02:39 | [0f7763595 → 30c28e211](https://github.com/makenowjust/naraku/compare/0f77635952da311ddd155983e817cc868b58dd41...30c28e21163f821a40d82c557091f0ceb86e44f9) | AMD EPYC 9V45 96-Core Processor | [JSON](results/0000000015.json) |
| 2026-12-22 17:12:48 | [d08005b18 → 0f7763595](https://github.com/makenowjust/naraku/compare/d08005b18a6f9cf393232edd09e7822d009eb5a3...0f77635952da311ddd155983e817cc868b58dd41) | AMD EPYC 9V74 80-Core Processor | [JSON](results/0000000013.json) |
| 2026-12-22 16:32:24 | [dd95fb1ff → d08005b18](https://github.com/makenowjust/naraku/compare/dd95fb1ff396fe6f1d837b65f5a4f12e89d2165e...d08005b18a6f9cf393232edd09e7822d009eb5a3) | Intel(R) Xeon(R) 6975P-C | [JSON](results/0000000010.json) |
| 2026-12-22 07:24:42 | [8cf2bd795 → dd95fb1ff](https://github.com/makenowjust/naraku/compare/8cf2bd79515475c2b2a1c76f8932c180d58e4ec9...dd95fb1ff396fe6f1d837b65f5a4f12e89d2165e) | Intel(R) Xeon(R) 6975P-C | [JSON](results/0000000007.json) |
| 2026-12-22 06:38:42 | [8cf2bd795](https://github.com/makenowjust/naraku/commit/8cf2bd79515475c2b2a1c76f8932c180d58e4ec9) (head only) | AMD EPYC 7763 64-Core Processor | [JSON](results/0000000005.json) |
