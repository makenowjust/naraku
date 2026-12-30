[a6df02f8f → 4af1f1d80](https://github.com/makenowjust/naraku/compare/a6df02f8f8c0e8a6f65899caae5fbe202b6c6151...4af1f1d808c5428585d13a140972f61380ded19c)

## Naraku benchmarks

Time ratio = head / base. Base = 1.000. Lower is faster. Times are medians per operation.
Cases use the median paired ratio. Groups use the geometric mean of their case ratios.

| Group (cases) | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|
| compile/fallback (5) | 1.003 | 0 | 0 |
| compile/fast (17) | 1.002 | 0 | 0 |
| compile/full (17) | 0.992 | 0 | 0 |
| compile/single-walk (6) | 1.002 | 0 | 0 |
| match/backward (9) | 0.998 | 0 | 0 |
| match/exists (24) | 1.000 | 0 | 0 |
| match/first (4) | 1.001 | 0 | 0 |
| match/groups (30) | 1.002 | 0 | 0 |
| match/iter (24) | 1.000 | 0 | 0 |
| match/whole (8) | 1.000 | 0 | 0 |
| parse/fragments (2) | 1.001 | 0 | 0 |
| parse/light (3) | 0.997 | 0 | 0 |
| parse/tree (3) | 0.999 | 0 | 0 |

| Case | Base | Head | Time ratio | Ratio interval | Result |
|---|---:|---:|---:|---:|---|
| match/groups/backreference/minimal | 88.99 ns | 94.69 ns | 1.064 | 1.061 to 1.074 | slower |
| compile/fast/class | 1.29 µs | 1.31 µs | 1.020 | 1.015 to 1.028 | small |
| compile/fast/grapheme | 2.08 µs | 2.10 µs | 1.018 | 0.998 to 1.025 | small |
| match/groups/backreference/long | 320.87 ns | 325.17 ns | 1.017 | 1.007 to 1.023 | small |
| compile/fallback/unicode | 4.67 µs | 4.68 µs | 1.013 | 1.000 to 1.025 | small |
| compile/fast/nullable-loop | 3.53 µs | 3.57 µs | 1.012 | 1.004 to 1.021 | small |
| compile/single-walk/anchored | 2.37 µs | 2.39 µs | 1.010 | 0.997 to 1.031 | small |
| match/iter/run/24 | 59.39 µs | 60.13 µs | 1.010 | 1.007 to 1.023 | small |
| match/iter/run/4 | 31.34 µs | 31.63 µs | 1.008 | 0.981 to 1.020 | small |
| match/first/date/4096 | 5.49 µs | 5.53 µs | 1.008 | 0.990 to 1.019 | small |
| match/first/backreference/named | 7.16 µs | 7.20 µs | 1.007 | 0.996 to 1.027 | small |
| match/groups/usual/zone | 128.00 ns | 128.51 ns | 1.007 | 0.987 to 1.011 | small |
| match/iter/run/15 | 48.87 µs | 49.07 µs | 1.007 | 1.002 to 1.014 | small |
| match/iter/read-ahead/5000 | 585.56 µs | 588.38 µs | 1.006 | 0.996 to 1.031 | small |
| match/iter/words/ascii | 150.89 µs | 151.71 µs | 1.006 | 1.000 to 1.013 | small |
| compile/single-walk/literal | 677.49 ns | 678.82 ns | 1.005 | 0.991 to 1.017 | small |
| compile/full/boundaries | 579.63 µs | 583.17 µs | 1.005 | 0.996 to 1.013 | small |
| match/groups/backreference/hit | 131.97 ns | 132.52 ns | 1.005 | 0.996 to 1.008 | small |
| match/groups/memo/no-hits | 17.36 ms | 17.41 ms | 1.005 | 0.990 to 1.009 | small |
| compile/fallback/counted | 5.36 µs | 5.34 µs | 1.004 | 0.988 to 1.039 | small |
| compile/fast/anchored | 1.45 µs | 1.46 µs | 1.004 | 0.997 to 1.035 | small |
| compile/single-walk/optional | 1.16 µs | 1.16 µs | 1.003 | 0.991 to 1.012 | small |
| match/exists/usual/html | 16.51 ns | 16.57 ns | 1.003 | 0.995 to 1.011 | small |
| compile/fast/backreference | 5.47 µs | 5.48 µs | 1.003 | 0.986 to 1.018 | small |
| match/exists/usual/platform | 36.52 ns | 36.39 ns | 1.003 | 0.979 to 1.015 | small |
| match/first/single-walk | 3.04 µs | 3.05 µs | 1.003 | 0.992 to 1.009 | small |
| match/exists/prefilter/1000 | 126.46 ns | 126.58 ns | 1.002 | 0.997 to 1.013 | small |
| compile/fast/optional-chain/16000 | 7.32 ms | 7.33 ms | 1.002 | 0.969 to 1.013 | small |
| match/groups/capture | 52.97 ns | 53.16 ns | 1.002 | 1.000 to 1.008 | small |
| compile/fast/counted | 4.10 µs | 4.10 µs | 1.002 | 0.980 to 1.009 | small |
| match/groups/scanner/quoted/16 | 32.40 ns | 32.51 ns | 1.002 | 0.999 to 1.006 | small |
| compile/fallback/nullable-loop | 4.59 µs | 4.62 µs | 1.002 | 0.996 to 1.015 | small |
| parse/tree/long-literal | 2.15 µs | 2.15 µs | 1.002 | 0.998 to 1.006 | small |
| match/whole/alternation | 1.55 µs | 1.55 µs | 1.002 | 0.999 to 1.021 | small |
| match/exists/date/bytes-15 | 32.10 ns | 32.18 ns | 1.002 | 0.991 to 1.015 | small |
| match/backward/long/tries | 9.85 µs | 9.88 µs | 1.002 | 1.000 to 1.006 | small |
| match/iter/usual/newlines | 26.51 ns | 26.52 ns | 1.002 | 0.999 to 1.005 | small |
| match/exists/date/bytes-16 | 33.03 ns | 33.13 ns | 1.002 | 0.996 to 1.005 | small |
| match/groups/scanner/field | 28.05 ns | 28.11 ns | 1.001 | 1.000 to 1.004 | small |
| parse/light/long-literal | 2.00 µs | 2.00 µs | 1.001 | 0.999 to 1.012 | small |
| match/iter/run/100 | 216.26 µs | 216.49 µs | 1.001 | 0.995 to 1.004 | small |
| match/groups/scanner/number | 11.86 ns | 11.85 ns | 1.001 | 0.996 to 1.008 | small |
| match/iter/spaces | 147.45 µs | 147.83 µs | 1.001 | 0.994 to 1.009 | small |
| parse/fragments/warnings/10000 | 241.36 µs | 241.35 µs | 1.001 | 0.997 to 1.006 | small |
| match/iter/run/16 | 50.35 µs | 50.53 µs | 1.001 | 0.997 to 1.014 | small |
| match/backward/digits | 25.88 ns | 25.94 ns | 1.001 | 0.997 to 1.016 | small |
| compile/full/backreference | 20.45 µs | 20.50 µs | 1.001 | 0.998 to 1.013 | small |
| match/groups/failed-first | 161.60 ns | 162.14 ns | 1.001 | 0.986 to 1.013 | small |
| match/whole/date/hit | 80.64 ns | 80.43 ns | 1.001 | 0.983 to 1.021 | small |
| compile/fast/optional-chain/4000 | 1.74 ms | 1.74 ms | 1.001 | 0.991 to 1.010 | small |
| match/backward/long/literal | 202.26 ns | 202.43 ns | 1.001 | 0.997 to 1.003 | small |
| match/exists/prefilter/miss | 992.57 ns | 993.96 ns | 1.001 | 0.997 to 1.003 | small |
| match/groups/usual/charset | 6.49 ns | 6.51 ns | 1.001 | 0.991 to 1.012 | small |
| match/groups/scanner/quoted/1 | 29.99 ns | 30.06 ns | 1.001 | 0.996 to 1.005 | small |
| compile/fast/optional-chain/1000 | 446.63 µs | 446.76 µs | 1.001 | 0.988 to 1.007 | small |
| compile/fast/shared-ends | 40.70 µs | 40.88 µs | 1.000 | 0.989 to 1.012 | small |
| match/whole/date/miss | 29.67 ns | 29.71 ns | 1.000 | 0.981 to 1.007 | small |
| match/groups/scanner/quoted/8 | 27.43 ns | 27.45 ns | 1.000 | 0.998 to 1.006 | small |
| match/iter/run/17 | 52.58 µs | 52.56 µs | 1.000 | 0.993 to 1.006 | small |
| match/exists/date/long-miss | 27.94 µs | 27.97 µs | 1.000 | 0.993 to 1.010 | small |
| match/groups/scanner/quoted/100 | 38.57 ns | 38.58 ns | 1.000 | 0.996 to 1.003 | small |
| parse/tree/named | 784.06 ns | 781.45 ns | 1.000 | 0.986 to 1.005 | small |
| match/exists/date/bytes-32 | 70.76 ns | 70.77 ns | 1.000 | 0.995 to 1.005 | small |
| match/exists/date/bytes-17 | 34.01 ns | 34.02 ns | 1.000 | 0.996 to 1.004 | small |
| compile/fast/unicode | 3.74 µs | 3.75 µs | 1.000 | 0.992 to 1.030 | small |
| match/backward/extension | 125.70 ns | 125.61 ns | 1.000 | 0.987 to 1.003 | small |
| match/whole/unicode | 27.54 µs | 27.51 µs | 1.000 | 0.996 to 1.004 | small |
| match/iter/prefilter/digit-space/hit/32 | 639.10 µs | 638.62 µs | 1.000 | 0.998 to 1.007 | small |
| match/exists/date/bytes-33 | 74.37 ns | 74.38 ns | 1.000 | 0.997 to 1.004 | small |
| match/iter/prefilter/digit-space/miss/1024 | 8.73 µs | 8.73 µs | 1.000 | 0.996 to 1.004 | small |
| match/groups/scanner/spaces | 24.08 ns | 24.08 ns | 1.000 | 0.991 to 1.004 | small |
| match/groups/usual/definition | 123.22 ns | 122.81 ns | 1.000 | 0.989 to 1.006 | small |
| match/whole/literal/end | 144.74 ns | 145.02 ns | 1.000 | 0.992 to 1.016 | small |
| match/iter/read-ahead/40000 | 4.68 ms | 4.68 ms | 1.000 | 0.990 to 1.011 | small |
| match/groups/scanner/quoted/4 | 25.11 ns | 25.10 ns | 1.000 | 0.991 to 1.007 | small |
| match/whole/literal/start | 29.14 ns | 29.12 ns | 1.000 | 0.996 to 1.002 | small |
| parse/fragments/warnings/40000 | 980.16 µs | 979.58 µs | 1.000 | 0.996 to 1.005 | small |
| compile/single-walk/capture | 2.86 µs | 2.86 µs | 1.000 | 0.982 to 1.008 | small |
| match/backward/separator | 31.84 ns | 31.86 ns | 1.000 | 0.994 to 1.003 | small |
| compile/full/shared-ends | 1.39 ms | 1.39 ms | 1.000 | 0.991 to 1.003 | small |
| parse/light/literal | 71.18 ns | 71.18 ns | 1.000 | 0.991 to 1.014 | small |
| match/exists/usual/blank | 41.79 ns | 41.76 ns | 1.000 | 0.996 to 1.005 | small |
| match/exists/prefilter/100 | 97.05 ns | 97.08 ns | 1.000 | 0.992 to 1.011 | small |
| match/iter/prefilter/separator-digit | 666.10 µs | 664.44 µs | 0.999 | 0.991 to 1.006 | small |
| match/exists/prefilter/control | 1.01 µs | 1.01 µs | 0.999 | 0.996 to 1.002 | small |
| match/groups/at-zero | 27.18 ns | 27.14 ns | 0.999 | 0.992 to 1.006 | small |
| match/exists/year | 60.32 ns | 60.40 ns | 0.999 | 0.864 to 1.013 | small |
| match/iter/usual/separator | 196.51 ns | 196.46 ns | 0.999 | 0.996 to 1.010 | small |
| match/iter/words/japanese | 497.43 µs | 496.84 µs | 0.999 | 0.966 to 1.005 | small |
| match/exists/usual/present | 25.27 ns | 25.24 ns | 0.999 | 0.995 to 1.004 | small |
| match/groups/memo/late-hits | 13.05 ms | 13.02 ms | 0.999 | 0.990 to 1.003 | small |
| match/groups/non-one-pass | 195.19 ns | 194.52 ns | 0.999 | 0.993 to 1.002 | small |
| match/exists/usual/capital | 28.70 ns | 28.67 ns | 0.999 | 0.994 to 1.002 | small |
| match/exists/loop/early | 15.06 ns | 15.01 ns | 0.999 | 0.996 to 1.000 | small |
| compile/full/empty-ways/4000 | 13.23 ms | 13.12 ms | 0.999 | 0.981 to 1.010 | small |
| compile/single-walk/class | 1.96 µs | 1.95 µs | 0.999 | 0.990 to 1.001 | small |
| match/whole/literal/miss | 140.68 ns | 140.56 ns | 0.999 | 0.993 to 1.005 | small |
| match/groups/date/hit | 86.96 ns | 86.90 ns | 0.998 | 0.973 to 1.003 | small |
| compile/fallback/late-assertion | 116.75 µs | 116.90 µs | 0.998 | 0.992 to 1.011 | small |
| match/iter/prefilter/digit-space/miss/32 | 8.71 µs | 8.71 µs | 0.998 | 0.996 to 1.008 | small |
| match/whole/ignore-case | 554.50 ns | 552.87 ns | 0.998 | 0.991 to 1.001 | small |
| match/groups/date/miss | 36.44 ns | 36.43 ns | 0.998 | 0.997 to 1.004 | small |
| match/groups/scanner/quoted/2 | 23.93 ns | 23.88 ns | 0.998 | 0.991 to 1.005 | small |
| match/exists/usual/identifier | 44.76 ns | 44.67 ns | 0.998 | 0.995 to 1.009 | small |
| match/groups/scanner/newline | 11.89 ns | 11.86 ns | 0.998 | 0.995 to 1.004 | small |
| compile/fast/literal | 370.24 ns | 369.84 ns | 0.998 | 0.980 to 1.002 | small |
| match/exists/date/hit | 79.65 ns | 79.61 ns | 0.998 | 0.986 to 1.004 | small |
| match/exists/prefilter/5000 | 264.36 ns | 263.78 ns | 0.998 | 0.993 to 1.000 | small |
| match/backward/long/miss | 1.41 µs | 1.41 µs | 0.998 | 0.985 to 1.011 | small |
| match/exists/loop/miss | 13.46 µs | 13.45 µs | 0.997 | 0.992 to 1.003 | small |
| match/iter/words/russian | 465.79 µs | 464.77 µs | 0.997 | 0.987 to 1.003 | small |
| match/iter/prefilter/space-capital | 382.99 µs | 384.78 µs | 0.997 | 0.992 to 1.003 | small |
| compile/fast/ignore-case | 3.06 µs | 3.03 µs | 0.997 | 0.972 to 1.006 | small |
| match/groups/grapheme | 1.91 µs | 1.91 µs | 0.997 | 0.992 to 1.000 | small |
| match/groups/scanner/quoted/32 | 36.53 ns | 36.45 ns | 0.997 | 0.995 to 1.001 | small |
| match/exists/usual/comment | 22.24 ns | 22.18 ns | 0.997 | 0.992 to 1.001 | small |
| match/iter/words/irregular | 52.35 µs | 52.19 µs | 0.997 | 0.986 to 1.013 | small |
| match/exists/date/miss | 34.72 ns | 34.51 ns | 0.997 | 0.991 to 1.002 | small |
| match/iter/prefilter/digit-space/hit/1024 | 28.47 µs | 28.40 µs | 0.996 | 0.992 to 1.005 | small |
| compile/full/empty-ways/2000 | 6.14 ms | 6.13 ms | 0.996 | 0.978 to 1.008 | small |
| compile/fallback/lookahead | 2.77 µs | 2.77 µs | 0.996 | 0.980 to 1.016 | small |
| compile/full/counted | 13.10 µs | 12.99 µs | 0.996 | 0.985 to 1.011 | small |
| match/iter/prefilter/space-digit | 661.70 µs | 660.08 µs | 0.996 | 0.984 to 1.007 | small |
| compile/fast/capture | 2.05 µs | 2.04 µs | 0.996 | 0.988 to 0.999 | small |
| compile/fast/lookahead | 1.90 µs | 1.89 µs | 0.995 | 0.990 to 1.008 | small |
| compile/fast/alternation | 689.28 ns | 681.67 ns | 0.995 | 0.961 to 1.007 | small |
| parse/tree/literal | 135.52 ns | 135.19 ns | 0.995 | 0.965 to 1.021 | small |
| match/exists/usual/word | 48.18 ns | 48.11 ns | 0.995 | 0.971 to 1.008 | small |
| compile/single-walk/alternation | 1.19 µs | 1.19 µs | 0.995 | 0.981 to 1.034 | small |
| match/groups/memo/hits | 2.12 ms | 2.12 ms | 0.995 | 0.991 to 1.008 | small |
| match/groups/backreference/miss | 1.36 µs | 1.35 µs | 0.995 | 0.988 to 0.997 | small |
| compile/full/capture | 19.45 µs | 19.36 µs | 0.995 | 0.967 to 1.020 | small |
| match/backward/unicode | 164.36 ns | 163.58 ns | 0.994 | 0.988 to 1.003 | small |
| match/iter/spaces/irregular | 56.48 µs | 55.81 µs | 0.994 | 0.981 to 1.013 | small |
| compile/fast/boundaries | 31.80 µs | 31.61 µs | 0.994 | 0.976 to 1.001 | small |
| match/iter/prefilter/space-word | 1.74 ms | 1.73 ms | 0.993 | 0.987 to 0.999 | small |
| match/groups/date/empty | 6.50 ns | 6.46 ns | 0.993 | 0.980 to 1.006 | small |
| match/backward/date/hit | 95.88 ns | 94.65 ns | 0.992 | 0.984 to 1.001 | small |
| compile/full/empty-ways/1000 | 3.06 ms | 3.04 ms | 0.992 | 0.978 to 1.005 | small |
| compile/full/class | 20.61 µs | 20.51 µs | 0.991 | 0.978 to 1.004 | small |
| compile/full/ignore-case | 13.80 µs | 13.68 µs | 0.991 | 0.978 to 1.005 | small |
| match/backward/date/miss | 52.25 ns | 51.73 ns | 0.991 | 0.986 to 1.004 | small |
| parse/light/named | 373.18 ns | 369.33 ns | 0.990 | 0.980 to 0.998 | small |
| compile/full/anchored | 21.28 µs | 20.97 µs | 0.989 | 0.973 to 0.997 | small |
| match/groups/usual/log | 154.83 ns | 154.96 ns | 0.988 | 0.977 to 1.021 | small |
| compile/full/grapheme | 6.79 µs | 6.66 µs | 0.988 | 0.966 to 0.999 | small |
| compile/full/alternation | 17.45 µs | 17.28 µs | 0.988 | 0.979 to 0.994 | small |
| compile/full/lookahead | 5.77 µs | 5.70 µs | 0.986 | 0.972 to 1.001 | small |
| compile/full/unicode | 14.06 µs | 13.81 µs | 0.985 | 0.977 to 1.002 | small |
| match/first/date/4097 | 22.45 µs | 21.95 µs | 0.985 | 0.967 to 1.001 | small |
| compile/full/nullable-loop | 15.20 µs | 14.96 µs | 0.981 | 0.962 to 0.995 | small |
| compile/full/literal | 5.96 µs | 5.84 µs | 0.980 | 0.974 to 0.999 | small |

### Naraku heap per operation

Peak is the increase in live bytes above setup during the first operation. Allocations include reallocations.

| Case | Base peak | Head peak | Peak ratio | Base allocations | Head allocations |
|---|---:|---:|---:|---:|---:|
| compile/fallback/counted | 20448 B | 20448 B | 1.000 | 10 | 10 |
| compile/fallback/late-assertion | 340086 B | 340086 B | 1.000 | 29 | 29 |
| compile/fallback/lookahead | 10715 B | 10715 B | 1.000 | 9 | 9 |
| compile/fallback/nullable-loop | 19980 B | 19980 B | 1.000 | 14 | 14 |
| compile/fallback/unicode | 19530 B | 19530 B | 1.000 | 11 | 11 |
| compile/fast/alternation | 1390 B | 1390 B | 1.000 | 3 | 3 |
| compile/fast/anchored | 3352 B | 3352 B | 1.000 | 3 | 3 |
| compile/fast/backreference | 18761 B | 18761 B | 1.000 | 6 | 6 |
| compile/fast/boundaries | 142965 B | 142965 B | 1.000 | 9 | 9 |
| compile/fast/capture | 2744 B | 2744 B | 1.000 | 3 | 3 |
| compile/fast/class | 1856 B | 1856 B | 1.000 | 3 | 3 |
| compile/fast/counted | 18161 B | 18161 B | 1.000 | 6 | 6 |
| compile/fast/grapheme | 9708 B | 9708 B | 1.000 | 5 | 5 |
| compile/fast/ignore-case | 9743 B | 9743 B | 1.000 | 5 | 5 |
| compile/fast/literal | 976 B | 976 B | 1.000 | 3 | 3 |
| compile/fast/lookahead | 9473 B | 9473 B | 1.000 | 5 | 5 |
| compile/fast/nullable-loop | 18404 B | 18404 B | 1.000 | 7 | 7 |
| compile/fast/optional-chain/1000 | 651048 B | 651048 B | 1.000 | 3 | 3 |
| compile/fast/optional-chain/16000 | 10401048 B | 10401048 B | 1.000 | 3 | 3 |
| compile/fast/optional-chain/4000 | 2601048 B | 2601048 B | 1.000 | 3 | 3 |
| compile/fast/shared-ends | 24016 B | 24016 B | 1.000 | 3 | 3 |
| compile/fast/unicode | 18514 B | 18514 B | 1.000 | 7 | 7 |
| compile/full/alternation | 26129 B | 26129 B | 1.000 | 9 | 9 |
| compile/full/anchored | 30381 B | 30381 B | 1.000 | 11 | 11 |
| compile/full/backreference | 33560 B | 33560 B | 1.000 | 9 | 9 |
| compile/full/boundaries | 429504 B | 429504 B | 1.000 | 27 | 27 |
| compile/full/capture | 25888 B | 25888 B | 1.000 | 11 | 11 |
| compile/full/class | 33639 B | 33639 B | 1.000 | 9 | 9 |
| compile/full/counted | 22077 B | 22077 B | 1.000 | 9 | 9 |
| compile/full/empty-ways/1000 | 3241922 B | 3241922 B | 1.000 | 55 | 55 |
| compile/full/empty-ways/2000 | 5985280 B | 5985280 B | 1.000 | 57 | 57 |
| compile/full/empty-ways/4000 | 10131264 B | 10131264 B | 1.000 | 64 | 64 |
| compile/full/grapheme | 11705 B | 11705 B | 1.000 | 6 | 6 |
| compile/full/ignore-case | 26064 B | 26064 B | 1.000 | 10 | 10 |
| compile/full/literal | 11978 B | 11978 B | 1.000 | 6 | 6 |
| compile/full/lookahead | 11679 B | 11679 B | 1.000 | 6 | 6 |
| compile/full/nullable-loop | 21004 B | 21004 B | 1.000 | 8 | 8 |
| compile/full/shared-ends | 2531040 B | 2531040 B | 1.000 | 43 | 43 |
| compile/full/unicode | 26034 B | 26034 B | 1.000 | 11 | 11 |
| compile/single-walk/alternation | 2782 B | 2782 B | 1.000 | 5 | 5 |
| compile/single-walk/anchored | 5868 B | 5868 B | 1.000 | 5 | 5 |
| compile/single-walk/capture | 4795 B | 4795 B | 1.000 | 7 | 7 |
| compile/single-walk/class | 3517 B | 3517 B | 1.000 | 5 | 5 |
| compile/single-walk/literal | 1782 B | 1782 B | 1.000 | 5 | 5 |
| compile/single-walk/optional | 3108 B | 3108 B | 1.000 | 5 | 5 |
| match/backward/date/hit | 0 B | 0 B | — | 0 | 0 |
| match/backward/date/miss | 0 B | 0 B | — | 0 | 0 |
| match/backward/digits | 0 B | 0 B | — | 0 | 0 |
| match/backward/extension | 0 B | 0 B | — | 0 | 0 |
| match/backward/long/literal | 0 B | 0 B | — | 0 | 0 |
| match/backward/long/miss | 0 B | 0 B | — | 0 | 0 |
| match/backward/long/tries | 0 B | 0 B | — | 0 | 0 |
| match/backward/separator | 0 B | 0 B | — | 0 | 0 |
| match/backward/unicode | 0 B | 0 B | — | 0 | 0 |
| match/exists/date/bytes-15 | 0 B | 0 B | — | 0 | 0 |
| match/exists/date/bytes-16 | 0 B | 0 B | — | 0 | 0 |
| match/exists/date/bytes-17 | 0 B | 0 B | — | 0 | 0 |
| match/exists/date/bytes-32 | 0 B | 0 B | — | 0 | 0 |
| match/exists/date/bytes-33 | 0 B | 0 B | — | 0 | 0 |
| match/exists/date/hit | 0 B | 0 B | — | 0 | 0 |
| match/exists/date/long-miss | 23981 B | 23981 B | 1.000 | 11 | 11 |
| match/exists/date/miss | 0 B | 0 B | — | 0 | 0 |
| match/exists/loop/early | 0 B | 0 B | — | 0 | 0 |
| match/exists/loop/miss | 22031 B | 22031 B | 1.000 | 12 | 12 |
| match/exists/prefilter/100 | 0 B | 0 B | — | 0 | 0 |
| match/exists/prefilter/1000 | 0 B | 0 B | — | 0 | 0 |
| match/exists/prefilter/5000 | 34874 B | 34874 B | 1.000 | 19 | 19 |
| match/exists/prefilter/control | 0 B | 0 B | — | 0 | 0 |
| match/exists/prefilter/miss | 34874 B | 34874 B | 1.000 | 13 | 13 |
| match/exists/usual/blank | 0 B | 0 B | — | 0 | 0 |
| match/exists/usual/capital | 0 B | 0 B | — | 0 | 0 |
| match/exists/usual/comment | 0 B | 0 B | — | 0 | 0 |
| match/exists/usual/html | 0 B | 0 B | — | 0 | 0 |
| match/exists/usual/identifier | 0 B | 0 B | — | 0 | 0 |
| match/exists/usual/platform | 0 B | 0 B | — | 0 | 0 |
| match/exists/usual/present | 0 B | 0 B | — | 0 | 0 |
| match/exists/usual/word | 0 B | 0 B | — | 0 | 0 |
| match/exists/year | 0 B | 0 B | — | 0 | 0 |
| match/first/backreference/named | 20689 B | 20689 B | 1.000 | 16 | 16 |
| match/first/date/4096 | 20448 B | 20448 B | 1.000 | 10 | 10 |
| match/first/date/4097 | 27661 B | 27661 B | 1.000 | 27 | 27 |
| match/first/single-walk | 4795 B | 4795 B | 1.000 | 7 | 7 |
| match/groups/at-zero | 0 B | 0 B | — | 0 | 0 |
| match/groups/backreference/hit | 0 B | 0 B | — | 0 | 0 |
| match/groups/backreference/long | 13023 B | 13023 B | 1.000 | 9 | 9 |
| match/groups/backreference/minimal | 0 B | 0 B | — | 0 | 0 |
| match/groups/backreference/miss | 35036 B | 35036 B | 1.000 | 19 | 19 |
| match/groups/capture | 0 B | 0 B | — | 0 | 0 |
| match/groups/date/empty | 0 B | 0 B | — | 0 | 0 |
| match/groups/date/hit | 0 B | 0 B | — | 0 | 0 |
| match/groups/date/miss | 0 B | 0 B | — | 0 | 0 |
| match/groups/failed-first | 0 B | 0 B | — | 0 | 0 |
| match/groups/grapheme | 1944 B | 1944 B | 1.000 | 3 | 3 |
| match/groups/memo/hits | 1804249 B | 1804249 B | 1.000 | 51 | 51 |
| match/groups/memo/late-hits | 5033045 B | 5033045 B | 1.000 | 60 | 60 |
| match/groups/memo/no-hits | 5179371 B | 5179371 B | 1.000 | 59 | 59 |
| match/groups/non-one-pass | 35451 B | 35451 B | 1.000 | 21 | 21 |
| match/groups/scanner/field | 0 B | 0 B | — | 0 | 0 |
| match/groups/scanner/newline | 0 B | 0 B | — | 0 | 0 |
| match/groups/scanner/number | 0 B | 0 B | — | 0 | 0 |
| match/groups/scanner/quoted/1 | 0 B | 0 B | — | 0 | 0 |
| match/groups/scanner/quoted/100 | 0 B | 0 B | — | 0 | 0 |
| match/groups/scanner/quoted/16 | 0 B | 0 B | — | 0 | 0 |
| match/groups/scanner/quoted/2 | 0 B | 0 B | — | 0 | 0 |
| match/groups/scanner/quoted/32 | 0 B | 0 B | — | 0 | 0 |
| match/groups/scanner/quoted/4 | 0 B | 0 B | — | 0 | 0 |
| match/groups/scanner/quoted/8 | 0 B | 0 B | — | 0 | 0 |
| match/groups/scanner/spaces | 0 B | 0 B | — | 0 | 0 |
| match/groups/usual/charset | 0 B | 0 B | — | 0 | 0 |
| match/groups/usual/definition | 0 B | 0 B | — | 0 | 0 |
| match/groups/usual/log | 0 B | 0 B | — | 0 | 0 |
| match/groups/usual/zone | 0 B | 0 B | — | 0 | 0 |
| match/iter/prefilter/digit-space/hit/1024 | 34874 B | 34874 B | 1.000 | 19 | 19 |
| match/iter/prefilter/digit-space/hit/32 | 34874 B | 34874 B | 1.000 | 19 | 19 |
| match/iter/prefilter/digit-space/miss/1024 | 34874 B | 34874 B | 1.000 | 13 | 13 |
| match/iter/prefilter/digit-space/miss/32 | 34874 B | 34874 B | 1.000 | 13 | 13 |
| match/iter/prefilter/separator-digit | 34990 B | 34990 B | 1.000 | 19 | 19 |
| match/iter/prefilter/space-capital | 26630 B | 26630 B | 1.000 | 18 | 18 |
| match/iter/prefilter/space-digit | 34874 B | 34874 B | 1.000 | 19 | 19 |
| match/iter/prefilter/space-word | 52413 B | 52413 B | 1.000 | 26 | 26 |
| match/iter/read-ahead/40000 | 34881 B | 34881 B | 1.000 | 646 | 646 |
| match/iter/read-ahead/5000 | 34881 B | 34881 B | 1.000 | 99 | 99 |
| match/iter/run/100 | 21935 B | 21935 B | 1.000 | 22 | 22 |
| match/iter/run/15 | 21935 B | 21935 B | 1.000 | 16 | 16 |
| match/iter/run/16 | 21935 B | 21935 B | 1.000 | 16 | 16 |
| match/iter/run/17 | 21935 B | 21935 B | 1.000 | 16 | 16 |
| match/iter/run/24 | 21935 B | 21935 B | 1.000 | 16 | 16 |
| match/iter/run/4 | 0 B | 0 B | — | 0 | 0 |
| match/iter/spaces | 0 B | 0 B | — | 0 | 0 |
| match/iter/spaces/irregular | 0 B | 0 B | — | 0 | 0 |
| match/iter/usual/newlines | 0 B | 0 B | — | 0 | 0 |
| match/iter/usual/separator | 0 B | 0 B | — | 0 | 0 |
| match/iter/words/ascii | 0 B | 0 B | — | 0 | 0 |
| match/iter/words/irregular | 0 B | 0 B | — | 0 | 0 |
| match/iter/words/japanese | 293248 B | 293248 B | 1.000 | 49 | 49 |
| match/iter/words/russian | 293248 B | 293248 B | 1.000 | 48 | 48 |
| match/whole/alternation | 22315 B | 22315 B | 1.000 | 16 | 16 |
| match/whole/date/hit | 0 B | 0 B | — | 0 | 0 |
| match/whole/date/miss | 0 B | 0 B | — | 0 | 0 |
| match/whole/ignore-case | 26640 B | 26640 B | 1.000 | 18 | 18 |
| match/whole/literal/end | 0 B | 0 B | — | 0 | 0 |
| match/whole/literal/miss | 0 B | 0 B | — | 0 | 0 |
| match/whole/literal/start | 0 B | 0 B | — | 0 | 0 |
| match/whole/unicode | 26674 B | 26674 B | 1.000 | 36 | 36 |
| parse/fragments/warnings/10000 | 20032 B | 20032 B | 1.000 | 1 | 1 |
| parse/fragments/warnings/40000 | 80032 B | 80032 B | 1.000 | 1 | 1 |
| parse/light/literal | 0 B | 0 B | — | 0 | 0 |
| parse/light/long-literal | 0 B | 0 B | — | 0 | 0 |
| parse/light/named | 1056 B | 1056 B | 1.000 | 1 | 1 |
| parse/tree/literal | 432 B | 432 B | 1.000 | 1 | 1 |
| parse/tree/long-literal | 864 B | 864 B | 1.000 | 1 | 1 |
| parse/tree/named | 2936 B | 2936 B | 1.000 | 3 | 3 |
