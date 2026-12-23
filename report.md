[b758a91e6 → 65d76ef74](https://github.com/makenowjust/naraku/compare/b758a91e6de8d42b057c3cec3b3a4cf5d236e919...65d76ef747f80774d89a8c7f37ac23c41908f5ac)

## Naraku benchmarks

Time ratio = head / base. Base = 1.000. Lower is faster. Times are medians per operation.
Cases use the median paired ratio. Groups use the geometric mean of their case ratios.

| Group (cases) | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|
| compile/fallback (5) | 0.996 | 0 | 0 |
| compile/fast (17) | 1.001 | 0 | 0 |
| compile/full (17) | 1.002 | 0 | 0 |
| compile/single-walk (6) | 0.997 | 0 | 0 |
| match/backward (1) | 1.000 | 0 | 0 |
| match/exists (24) | 0.997 | 0 | 0 |
| match/first (4) | 1.002 | 0 | 0 |
| match/groups (30) | 1.000 | 0 | 0 |
| match/iter (24) | 1.002 | 0 | 0 |
| match/whole (8) | 1.001 | 0 | 0 |
| parse/fragments (2) | 1.008 | 0 | 0 |
| parse/light (3) | 1.001 | 0 | 0 |
| parse/tree (3) | 1.002 | 0 | 0 |

| Case | Base | Head | Time ratio | Ratio interval | Result |
|---|---:|---:|---:|---:|---|
| match/iter/usual/newlines | 20.45 ns | 21.13 ns | 1.035 | 0.983 to 1.076 | small |
| parse/light/named | 325.55 ns | 325.66 ns | 1.023 | 0.962 to 1.074 | small |
| compile/full/lookahead | 4.49 µs | 4.51 µs | 1.017 | 0.980 to 1.074 | small |
| parse/tree/named | 611.04 ns | 620.03 ns | 1.012 | 1.003 to 1.076 | small |
| match/groups/scanner/quoted/100 | 40.29 ns | 40.49 ns | 1.011 | 0.997 to 1.084 | small |
| match/exists/date/hit | 63.62 ns | 63.62 ns | 1.011 | 0.984 to 1.046 | small |
| match/exists/usual/capital | 24.39 ns | 25.27 ns | 1.011 | 0.980 to 1.034 | small |
| compile/fast/class | 1.32 µs | 1.33 µs | 1.011 | 1.001 to 1.023 | small |
| parse/fragments/warnings/40000 | 2.00 ms | 2.03 ms | 1.010 | 0.993 to 1.023 | small |
| match/whole/alternation | 1.71 µs | 1.73 µs | 1.010 | 1.002 to 1.035 | small |
| match/groups/scanner/quoted/4 | 20.01 ns | 20.08 ns | 1.010 | 0.996 to 1.016 | small |
| compile/fallback/lookahead | 2.01 µs | 2.01 µs | 1.009 | 0.949 to 1.018 | small |
| compile/fast/optional-chain/16000 | 5.50 ms | 5.48 ms | 1.009 | 0.976 to 1.024 | small |
| match/first/backreference/named | 5.72 µs | 5.77 µs | 1.008 | 0.998 to 1.023 | small |
| match/groups/date/miss | 32.61 ns | 32.92 ns | 1.008 | 0.958 to 1.055 | small |
| match/groups/backreference/hit | 73.10 ns | 73.47 ns | 1.008 | 0.980 to 1.019 | small |
| match/groups/scanner/number | 11.87 ns | 11.96 ns | 1.007 | 0.999 to 1.017 | small |
| match/exists/prefilter/100 | 72.96 ns | 72.49 ns | 1.007 | 0.970 to 1.036 | small |
| match/iter/words/irregular | 42.59 µs | 42.87 µs | 1.007 | 0.986 to 1.021 | small |
| match/iter/spaces/irregular | 45.36 µs | 45.56 µs | 1.007 | 0.999 to 1.014 | small |
| match/exists/usual/word | 32.37 ns | 32.49 ns | 1.006 | 0.997 to 1.016 | small |
| match/whole/date/miss | 29.11 ns | 29.43 ns | 1.006 | 0.982 to 1.032 | small |
| match/iter/prefilter/digit-space/hit/32 | 486.54 µs | 489.46 µs | 1.006 | 0.997 to 1.016 | small |
| parse/fragments/warnings/10000 | 436.00 µs | 436.30 µs | 1.005 | 0.958 to 1.008 | small |
| match/groups/capture | 50.78 ns | 50.90 ns | 1.005 | 0.983 to 1.029 | small |
| match/whole/literal/start | 21.19 ns | 21.16 ns | 1.005 | 0.985 to 1.013 | small |
| match/groups/usual/definition | 94.70 ns | 95.25 ns | 1.005 | 0.998 to 1.040 | small |
| match/iter/prefilter/space-capital | 333.47 µs | 335.50 µs | 1.004 | 0.976 to 1.051 | small |
| match/groups/scanner/quoted/16 | 30.95 ns | 31.08 ns | 1.004 | 0.988 to 1.014 | small |
| match/exists/usual/html | 10.90 ns | 10.94 ns | 1.004 | 0.960 to 1.023 | small |
| compile/full/anchored | 15.45 µs | 15.56 µs | 1.004 | 0.986 to 1.043 | small |
| compile/fast/shared-ends | 34.23 µs | 34.31 µs | 1.004 | 0.991 to 1.028 | small |
| compile/full/empty-ways/4000 | 9.84 ms | 9.88 ms | 1.004 | 0.975 to 1.012 | small |
| compile/full/class | 14.78 µs | 14.80 µs | 1.004 | 0.997 to 1.015 | small |
| compile/fast/capture | 1.99 µs | 1.99 µs | 1.004 | 0.993 to 1.010 | small |
| compile/full/capture | 14.12 µs | 14.13 µs | 1.004 | 0.985 to 1.013 | small |
| compile/full/nullable-loop | 10.49 µs | 10.56 µs | 1.003 | 0.992 to 1.012 | small |
| compile/fast/lookahead | 1.37 µs | 1.37 µs | 1.003 | 0.997 to 1.011 | small |
| match/iter/run/15 | 34.34 µs | 34.45 µs | 1.003 | 0.992 to 1.013 | small |
| compile/full/ignore-case | 12.35 µs | 12.40 µs | 1.003 | 0.980 to 1.018 | small |
| compile/fast/nullable-loop | 3.05 µs | 3.07 µs | 1.003 | 0.901 to 1.016 | small |
| compile/fast/unicode | 3.46 µs | 3.47 µs | 1.003 | 0.970 to 1.049 | small |
| match/iter/usual/separator | 164.05 ns | 165.41 ns | 1.003 | 0.993 to 1.028 | small |
| match/first/date/4097 | 19.71 µs | 19.96 µs | 1.003 | 0.966 to 1.022 | small |
| compile/full/empty-ways/1000 | 2.25 ms | 2.26 ms | 1.003 | 0.987 to 1.019 | small |
| compile/full/literal | 4.51 µs | 4.57 µs | 1.003 | 0.987 to 1.017 | small |
| match/iter/prefilter/digit-space/miss/32 | 11.80 µs | 11.82 µs | 1.003 | 0.996 to 1.008 | small |
| compile/fast/anchored | 1.14 µs | 1.14 µs | 1.003 | 0.999 to 1.019 | small |
| match/exists/date/bytes-17 | 47.99 ns | 48.06 ns | 1.002 | 0.997 to 1.018 | small |
| match/iter/run/100 | 165.68 µs | 166.24 µs | 1.002 | 0.999 to 1.012 | small |
| match/groups/failed-first | 136.13 ns | 136.75 ns | 1.002 | 0.997 to 1.012 | small |
| compile/single-walk/optional | 1.04 µs | 1.04 µs | 1.002 | 0.978 to 1.008 | small |
| match/iter/prefilter/digit-space/hit/1024 | 26.06 µs | 26.08 µs | 1.002 | 0.997 to 1.014 | small |
| match/groups/usual/charset | 3.37 ns | 3.38 ns | 1.002 | 0.986 to 1.012 | small |
| compile/full/backreference | 15.20 µs | 15.24 µs | 1.001 | 0.997 to 1.007 | small |
| compile/single-walk/class | 1.89 µs | 1.89 µs | 1.001 | 0.988 to 1.012 | small |
| compile/fast/literal | 266.14 ns | 267.17 ns | 1.001 | 0.994 to 1.017 | small |
| match/whole/literal/miss | 145.41 ns | 145.74 ns | 1.001 | 0.997 to 1.019 | small |
| match/whole/ignore-case | 631.56 ns | 631.57 ns | 1.001 | 0.998 to 1.006 | small |
| match/groups/backreference/miss | 993.76 ns | 994.95 ns | 1.001 | 0.996 to 1.006 | small |
| match/exists/prefilter/1000 | 101.59 ns | 102.22 ns | 1.001 | 0.983 to 1.019 | small |
| compile/full/grapheme | 5.22 µs | 5.22 µs | 1.001 | 0.993 to 1.003 | small |
| match/iter/words/russian | 332.32 µs | 332.45 µs | 1.001 | 0.993 to 1.008 | small |
| compile/full/boundaries | 494.57 µs | 494.98 µs | 1.001 | 1.000 to 1.004 | small |
| match/groups/scanner/spaces | 20.24 ns | 20.14 ns | 1.001 | 0.985 to 1.037 | small |
| match/exists/prefilter/5000 | 279.79 ns | 286.20 ns | 1.001 | 0.971 to 1.035 | small |
| match/first/date/4096 | 4.29 µs | 4.32 µs | 1.001 | 0.971 to 1.030 | small |
| compile/single-walk/literal | 511.63 ns | 512.23 ns | 1.001 | 0.994 to 1.005 | small |
| match/iter/spaces | 119.62 µs | 119.45 µs | 1.001 | 0.995 to 1.015 | small |
| compile/fast/optional-chain/1000 | 309.45 µs | 308.53 µs | 1.001 | 0.975 to 1.017 | small |
| match/iter/run/4 | 22.79 µs | 22.82 µs | 1.000 | 0.993 to 1.017 | small |
| match/groups/scanner/quoted/2 | 19.36 ns | 19.28 ns | 1.000 | 0.986 to 1.009 | small |
| match/iter/prefilter/space-digit | 496.61 µs | 497.91 µs | 1.000 | 0.980 to 1.006 | small |
| compile/full/counted | 13.70 µs | 13.69 µs | 1.000 | 0.977 to 1.036 | small |
| match/iter/run/24 | 44.56 µs | 44.68 µs | 1.000 | 0.982 to 1.011 | small |
| compile/fallback/late-assertion | 92.50 µs | 92.25 µs | 1.000 | 0.980 to 1.011 | small |
| match/groups/at-zero | 20.63 ns | 20.64 ns | 1.000 | 0.991 to 1.004 | small |
| match/whole/unicode | 24.46 µs | 24.47 µs | 1.000 | 0.996 to 1.002 | small |
| match/iter/prefilter/space-word | 1.34 ms | 1.34 ms | 1.000 | 0.989 to 1.003 | small |
| parse/light/long-literal | 1.36 µs | 1.37 µs | 1.000 | 0.994 to 1.026 | small |
| match/exists/date/long-miss | 31.54 µs | 31.52 µs | 1.000 | 0.996 to 1.001 | small |
| match/groups/usual/zone | 83.22 ns | 83.16 ns | 1.000 | 0.995 to 1.006 | small |
| parse/tree/long-literal | 1.46 µs | 1.47 µs | 1.000 | 0.988 to 1.027 | small |
| match/groups/grapheme | 1.36 µs | 1.36 µs | 1.000 | 0.990 to 1.008 | small |
| match/backward/digits | 17.25 ns | 17.21 ns | 1.000 | 0.986 to 1.007 | small |
| compile/full/empty-ways/2000 | 4.44 ms | 4.44 ms | 1.000 | 0.986 to 1.008 | small |
| match/groups/memo/late-hits | 10.07 ms | 10.08 ms | 1.000 | 0.994 to 1.005 | small |
| match/exists/loop/miss | 10.00 µs | 10.00 µs | 1.000 | 0.990 to 1.006 | small |
| match/exists/date/bytes-16 | 42.07 ns | 42.02 ns | 0.999 | 0.992 to 1.002 | small |
| match/exists/loop/early | 9.98 ns | 9.96 ns | 0.999 | 0.993 to 1.002 | small |
| compile/fast/grapheme | 1.62 µs | 1.62 µs | 0.999 | 0.991 to 1.006 | small |
| match/whole/literal/end | 143.13 ns | 143.18 ns | 0.999 | 0.986 to 1.004 | small |
| match/groups/backreference/long | 248.28 ns | 248.30 ns | 0.999 | 0.996 to 1.003 | small |
| match/iter/words/ascii | 118.88 µs | 118.61 µs | 0.999 | 0.983 to 1.007 | small |
| match/groups/memo/hits | 1.39 ms | 1.39 ms | 0.999 | 0.991 to 1.001 | small |
| compile/single-walk/capture | 2.66 µs | 2.68 µs | 0.999 | 0.974 to 1.015 | small |
| match/iter/run/17 | 36.55 µs | 36.60 µs | 0.999 | 0.995 to 1.010 | small |
| match/groups/non-one-pass | 137.38 ns | 137.12 ns | 0.999 | 0.986 to 1.005 | small |
| compile/full/shared-ends | 932.95 µs | 931.58 µs | 0.999 | 0.973 to 1.014 | small |
| match/exists/prefilter/control | 1.12 µs | 1.12 µs | 0.998 | 0.991 to 1.001 | small |
| match/exists/usual/identifier | 30.57 ns | 30.52 ns | 0.998 | 0.992 to 1.004 | small |
| match/exists/year | 41.22 ns | 41.11 ns | 0.998 | 0.994 to 1.008 | small |
| match/iter/run/16 | 35.19 µs | 35.10 µs | 0.998 | 0.990 to 1.014 | small |
| compile/fast/boundaries | 252.58 µs | 251.95 µs | 0.998 | 0.993 to 1.003 | small |
| match/groups/scanner/quoted/8 | 24.46 ns | 24.39 ns | 0.998 | 0.975 to 1.023 | small |
| compile/fast/alternation | 585.14 ns | 584.56 ns | 0.998 | 0.984 to 1.009 | small |
| compile/fast/ignore-case | 2.64 µs | 2.65 µs | 0.998 | 0.991 to 1.008 | small |
| match/iter/read-ahead/5000 | 663.31 µs | 662.76 µs | 0.997 | 0.993 to 1.007 | small |
| match/groups/date/hit | 65.54 ns | 65.10 ns | 0.997 | 0.975 to 1.011 | small |
| match/exists/date/bytes-33 | 86.19 ns | 85.89 ns | 0.997 | 0.984 to 1.005 | small |
| match/groups/date/empty | 3.41 ns | 3.38 ns | 0.997 | 0.975 to 1.007 | small |
| match/exists/usual/blank | 36.93 ns | 36.68 ns | 0.996 | 0.973 to 1.020 | small |
| match/iter/words/japanese | 358.58 µs | 357.97 µs | 0.996 | 0.989 to 1.004 | small |
| match/groups/scanner/quoted/1 | 22.88 ns | 22.96 ns | 0.996 | 0.982 to 1.033 | small |
| match/groups/backreference/minimal | 59.35 ns | 59.20 ns | 0.996 | 0.989 to 1.006 | small |
| match/exists/usual/comment | 19.58 ns | 19.41 ns | 0.996 | 0.973 to 1.011 | small |
| match/first/single-walk | 2.73 µs | 2.72 µs | 0.996 | 0.987 to 1.007 | small |
| compile/fallback/nullable-loop | 3.88 µs | 3.85 µs | 0.995 | 0.956 to 1.016 | small |
| compile/full/unicode | 10.53 µs | 10.46 µs | 0.995 | 0.987 to 1.002 | small |
| compile/single-walk/anchored | 1.96 µs | 1.94 µs | 0.995 | 0.959 to 1.016 | small |
| match/iter/read-ahead/40000 | 5.35 ms | 5.33 ms | 0.995 | 0.986 to 1.002 | small |
| match/iter/prefilter/separator-digit | 500.67 µs | 497.85 µs | 0.995 | 0.985 to 1.002 | small |
| parse/tree/literal | 99.18 ns | 100.42 ns | 0.995 | 0.951 to 1.056 | small |
| compile/full/alternation | 13.42 µs | 13.37 µs | 0.995 | 0.988 to 1.003 | small |
| compile/fast/backreference | 4.56 µs | 4.54 µs | 0.995 | 0.977 to 1.014 | small |
| match/exists/prefilter/miss | 1.33 µs | 1.32 µs | 0.994 | 0.930 to 1.000 | small |
| compile/fast/optional-chain/4000 | 1.29 ms | 1.29 ms | 0.994 | 0.992 to 1.002 | small |
| match/iter/prefilter/digit-space/miss/1024 | 11.85 µs | 11.76 µs | 0.993 | 0.979 to 0.995 | small |
| match/groups/scanner/newline | 11.93 ns | 11.91 ns | 0.993 | 0.976 to 1.019 | small |
| match/groups/memo/no-hits | 13.71 ms | 13.56 ms | 0.993 | 0.977 to 0.997 | small |
| match/exists/usual/present | 24.82 ns | 24.67 ns | 0.992 | 0.977 to 1.021 | small |
| match/groups/usual/log | 152.13 ns | 152.01 ns | 0.992 | 0.965 to 1.019 | small |
| compile/fast/counted | 3.30 µs | 3.29 µs | 0.991 | 0.977 to 1.005 | small |
| match/exists/date/bytes-32 | 81.86 ns | 81.27 ns | 0.991 | 0.982 to 1.007 | small |
| match/groups/scanner/field | 25.07 ns | 24.88 ns | 0.991 | 0.975 to 1.005 | small |
| compile/fallback/counted | 4.58 µs | 4.56 µs | 0.989 | 0.966 to 1.015 | small |
| match/exists/date/bytes-15 | 38.50 ns | 38.21 ns | 0.989 | 0.964 to 1.003 | small |
| match/whole/date/hit | 56.38 ns | 55.83 ns | 0.987 | 0.967 to 1.020 | small |
| compile/fallback/unicode | 3.98 µs | 3.97 µs | 0.987 | 0.965 to 1.025 | small |
| compile/single-walk/alternation | 1.01 µs | 1.03 µs | 0.986 | 0.963 to 1.014 | small |
| match/groups/scanner/quoted/32 | 39.21 ns | 38.76 ns | 0.984 | 0.967 to 0.997 | small |
| match/exists/date/miss | 32.13 ns | 31.55 ns | 0.984 | 0.959 to 1.030 | small |
| parse/light/literal | 51.19 ns | 48.44 ns | 0.981 | 0.864 to 1.012 | small |
| match/exists/usual/platform | 37.68 ns | 35.83 ns | 0.962 | 0.903 to 1.006 | small |

### Naraku heap per operation

Peak is the increase in live bytes above setup during the first operation. Allocations include reallocations.

| Case | Base peak | Head peak | Peak ratio | Base allocations | Head allocations |
|---|---:|---:|---:|---:|---:|
| compile/fallback/counted | 20448 B | 20448 B | 1.000 | 10 | 10 |
| compile/fallback/late-assertion | 340086 B | 340086 B | 1.000 | 30 | 30 |
| compile/fallback/lookahead | 10715 B | 10715 B | 1.000 | 9 | 9 |
| compile/fallback/nullable-loop | 19980 B | 19980 B | 1.000 | 15 | 15 |
| compile/fallback/unicode | 19530 B | 19530 B | 1.000 | 11 | 11 |
| compile/fast/alternation | 1390 B | 1390 B | 1.000 | 3 | 3 |
| compile/fast/anchored | 3368 B | 3368 B | 1.000 | 3 | 3 |
| compile/fast/backreference | 18761 B | 18761 B | 1.000 | 6 | 6 |
| compile/fast/boundaries | 276117 B | 276117 B | 1.000 | 12 | 12 |
| compile/fast/capture | 2744 B | 2744 B | 1.000 | 3 | 3 |
| compile/fast/class | 1856 B | 1856 B | 1.000 | 3 | 3 |
| compile/fast/counted | 18161 B | 18161 B | 1.000 | 6 | 6 |
| compile/fast/grapheme | 9708 B | 9708 B | 1.000 | 5 | 5 |
| compile/fast/ignore-case | 9743 B | 9743 B | 1.000 | 5 | 5 |
| compile/fast/literal | 976 B | 976 B | 1.000 | 3 | 3 |
| compile/fast/lookahead | 9473 B | 9473 B | 1.000 | 5 | 5 |
| compile/fast/nullable-loop | 18404 B | 18404 B | 1.000 | 8 | 8 |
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
| compile/full/empty-ways/4000 | 10131264 B | 10131264 B | 1.000 | 65 | 65 |
| compile/full/grapheme | 11705 B | 11705 B | 1.000 | 6 | 6 |
| compile/full/ignore-case | 26064 B | 26064 B | 1.000 | 10 | 10 |
| compile/full/literal | 11978 B | 11978 B | 1.000 | 6 | 6 |
| compile/full/lookahead | 11679 B | 11679 B | 1.000 | 6 | 6 |
| compile/full/nullable-loop | 21004 B | 21004 B | 1.000 | 8 | 8 |
| compile/full/shared-ends | 2531040 B | 2531040 B | 1.000 | 48 | 48 |
| compile/full/unicode | 26034 B | 26034 B | 1.000 | 11 | 11 |
| compile/single-walk/alternation | 2782 B | 2782 B | 1.000 | 5 | 5 |
| compile/single-walk/anchored | 5884 B | 5884 B | 1.000 | 5 | 5 |
| compile/single-walk/capture | 4795 B | 4795 B | 1.000 | 7 | 7 |
| compile/single-walk/class | 3517 B | 3517 B | 1.000 | 5 | 5 |
| compile/single-walk/literal | 1782 B | 1782 B | 1.000 | 5 | 5 |
| compile/single-walk/optional | 3108 B | 3108 B | 1.000 | 5 | 5 |
| match/backward/digits | 0 B | 0 B | — | 0 | 0 |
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
| parse/fragments/warnings/10000 | 1287936 B | 1287936 B | 1.000 | 12 | 12 |
| parse/fragments/warnings/40000 | 4629440 B | 4629440 B | 1.000 | 14 | 14 |
| parse/light/literal | 0 B | 0 B | — | 0 | 0 |
| parse/light/long-literal | 0 B | 0 B | — | 0 | 0 |
| parse/light/named | 1056 B | 1056 B | 1.000 | 1 | 1 |
| parse/tree/literal | 432 B | 432 B | 1.000 | 1 | 1 |
| parse/tree/long-literal | 864 B | 864 B | 1.000 | 1 | 1 |
| parse/tree/named | 2936 B | 2936 B | 1.000 | 3 | 3 |
