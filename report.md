[febe33f44 → ec39aee28](https://github.com/makenowjust/naraku/compare/febe33f445e9d7b321e131b58f20b09a8ae24508...ec39aee2836e23f3e1f581e7ca44fb10b1058fa8)

## Naraku benchmarks

Time ratio = head / base. Base = 1.000. Lower is faster. Times are medians per operation.
Cases use the median paired ratio. Groups use the geometric mean of their case ratios.

| Group (cases) | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|
| compile/fallback (5) | 1.005 | 0 | 0 |
| compile/fast (17) | 1.002 | 0 | 0 |
| compile/full (17) | 1.001 | 0 | 0 |
| compile/single-walk (6) | 0.995 | 0 | 0 |
| match/backward (1) | 1.000 | 0 | 0 |
| match/exists (24) | 0.999 | 0 | 0 |
| match/first (4) | 0.993 | 0 | 0 |
| match/groups (30) | 1.000 | 0 | 0 |
| match/iter (24) | 1.000 | 0 | 0 |
| match/whole (8) | 0.999 | 0 | 0 |
| parse/fragments (2) | 1.001 | 0 | 0 |
| parse/light (3) | 0.998 | 0 | 0 |
| parse/tree (3) | 1.001 | 0 | 0 |

| Case | Base | Head | Time ratio | Ratio interval | Result |
|---|---:|---:|---:|---:|---|
| match/groups/scanner/quoted/2 | 21.14 ns | 21.57 ns | 1.019 | 1.002 to 1.032 | small |
| compile/full/nullable-loop | 10.87 µs | 11.01 µs | 1.016 | 0.997 to 1.030 | small |
| compile/fast/alternation | 570.66 ns | 581.30 ns | 1.015 | 1.007 to 1.025 | small |
| compile/fast/shared-ends | 36.36 µs | 36.78 µs | 1.013 | 0.995 to 1.023 | small |
| compile/full/literal | 4.66 µs | 4.72 µs | 1.013 | 0.988 to 1.017 | small |
| compile/fallback/lookahead | 2.25 µs | 2.27 µs | 1.012 | 0.998 to 1.022 | small |
| compile/fallback/late-assertion | 98.71 µs | 99.97 µs | 1.010 | 1.002 to 1.020 | small |
| match/groups/scanner/spaces | 22.63 ns | 22.79 ns | 1.009 | 0.983 to 1.033 | small |
| match/iter/usual/newlines | 21.83 ns | 21.93 ns | 1.008 | 0.996 to 1.012 | small |
| match/exists/usual/html | 13.24 ns | 13.35 ns | 1.008 | 0.989 to 1.016 | small |
| match/groups/usual/zone | 105.00 ns | 106.26 ns | 1.007 | 0.994 to 1.020 | small |
| match/groups/backreference/miss | 1.04 µs | 1.05 µs | 1.007 | 1.002 to 1.014 | small |
| compile/fast/literal | 282.38 ns | 283.77 ns | 1.007 | 0.999 to 1.023 | small |
| compile/full/unicode | 10.17 µs | 10.20 µs | 1.006 | 0.992 to 1.010 | small |
| compile/fast/grapheme | 1.73 µs | 1.74 µs | 1.006 | 1.000 to 1.010 | small |
| compile/fast/lookahead | 1.60 µs | 1.61 µs | 1.006 | 0.995 to 1.016 | small |
| match/iter/words/irregular | 37.72 µs | 37.84 µs | 1.006 | 0.997 to 1.025 | small |
| match/exists/loop/miss | 10.90 µs | 11.00 µs | 1.005 | 1.000 to 1.010 | small |
| compile/full/lookahead | 4.62 µs | 4.66 µs | 1.005 | 0.990 to 1.011 | small |
| match/iter/prefilter/digit-space/hit/32 | 550.97 µs | 552.19 µs | 1.005 | 0.995 to 1.010 | small |
| compile/single-walk/capture | 2.63 µs | 2.65 µs | 1.005 | 1.000 to 1.017 | small |
| compile/fallback/nullable-loop | 3.86 µs | 3.88 µs | 1.004 | 0.994 to 1.018 | small |
| parse/tree/named | 601.12 ns | 603.41 ns | 1.003 | 0.999 to 1.009 | small |
| match/groups/scanner/field | 24.43 ns | 24.46 ns | 1.003 | 0.994 to 1.007 | small |
| match/iter/usual/separator | 166.30 ns | 166.54 ns | 1.003 | 0.995 to 1.007 | small |
| compile/fast/optional-chain/16000 | 6.79 ms | 6.81 ms | 1.003 | 0.993 to 1.008 | small |
| compile/fallback/unicode | 3.84 µs | 3.86 µs | 1.003 | 0.995 to 1.011 | small |
| parse/fragments/warnings/10000 | 240.83 µs | 241.63 µs | 1.003 | 0.998 to 1.005 | small |
| match/iter/prefilter/digit-space/hit/1024 | 26.15 µs | 26.24 µs | 1.003 | 0.999 to 1.005 | small |
| match/iter/run/24 | 46.50 µs | 46.60 µs | 1.003 | 0.995 to 1.007 | small |
| compile/single-walk/alternation | 970.56 ns | 974.00 ns | 1.003 | 0.985 to 1.024 | small |
| compile/fast/optional-chain/4000 | 1.69 ms | 1.69 ms | 1.003 | 0.992 to 1.011 | small |
| compile/full/ignore-case | 11.80 µs | 11.81 µs | 1.003 | 0.996 to 1.011 | small |
| match/groups/usual/charset | 4.84 ns | 4.86 ns | 1.002 | 0.994 to 1.016 | small |
| compile/full/class | 14.82 µs | 14.88 µs | 1.002 | 0.989 to 1.016 | small |
| compile/fast/boundaries | 251.06 µs | 251.52 µs | 1.002 | 0.998 to 1.006 | small |
| match/exists/date/hit | 61.50 ns | 61.51 ns | 1.002 | 0.998 to 1.011 | small |
| match/groups/scanner/quoted/32 | 37.64 ns | 37.66 ns | 1.002 | 0.995 to 1.010 | small |
| match/iter/spaces/irregular | 36.74 µs | 36.79 µs | 1.002 | 0.996 to 1.007 | small |
| match/exists/date/bytes-33 | 93.13 ns | 93.50 ns | 1.002 | 1.000 to 1.008 | small |
| match/iter/run/100 | 175.05 µs | 175.68 µs | 1.002 | 0.995 to 1.008 | small |
| compile/full/anchored | 15.73 µs | 15.82 µs | 1.002 | 0.992 to 1.025 | small |
| match/groups/backreference/hit | 84.07 ns | 84.13 ns | 1.002 | 0.996 to 1.009 | small |
| compile/fast/nullable-loop | 3.08 µs | 3.10 µs | 1.002 | 0.981 to 1.011 | small |
| match/iter/run/16 | 39.36 µs | 39.29 µs | 1.002 | 0.994 to 1.006 | small |
| compile/full/empty-ways/2000 | 4.83 ms | 4.82 ms | 1.002 | 0.989 to 1.008 | small |
| compile/fast/counted | 3.49 µs | 3.48 µs | 1.002 | 0.991 to 1.017 | small |
| match/iter/run/17 | 40.56 µs | 40.66 µs | 1.001 | 0.991 to 1.007 | small |
| match/groups/usual/log | 146.18 ns | 146.60 ns | 1.001 | 0.991 to 1.005 | small |
| match/groups/scanner/number | 16.14 ns | 16.15 ns | 1.001 | 0.994 to 1.009 | small |
| match/whole/unicode | 23.87 µs | 23.89 µs | 1.001 | 0.999 to 1.002 | small |
| match/groups/scanner/quoted/8 | 23.84 ns | 23.91 ns | 1.001 | 0.987 to 1.015 | small |
| match/groups/date/miss | 31.86 ns | 31.92 ns | 1.001 | 0.995 to 1.009 | small |
| match/groups/date/hit | 69.84 ns | 69.74 ns | 1.001 | 0.994 to 1.028 | small |
| compile/fast/optional-chain/1000 | 434.60 µs | 435.86 µs | 1.001 | 0.993 to 1.007 | small |
| match/groups/capture | 47.71 ns | 47.71 ns | 1.001 | 0.992 to 1.009 | small |
| match/exists/usual/capital | 23.13 ns | 23.15 ns | 1.001 | 0.993 to 1.006 | small |
| match/backward/digits | 19.84 ns | 19.79 ns | 1.000 | 0.991 to 1.051 | small |
| match/exists/date/bytes-15 | 49.31 ns | 49.35 ns | 1.000 | 0.991 to 1.009 | small |
| parse/tree/literal | 130.70 ns | 130.41 ns | 1.000 | 0.977 to 1.025 | small |
| match/whole/alternation | 1.42 µs | 1.42 µs | 1.000 | 0.994 to 1.004 | small |
| compile/full/capture | 14.50 µs | 14.47 µs | 1.000 | 0.994 to 1.010 | small |
| match/iter/run/4 | 26.54 µs | 26.54 µs | 1.000 | 0.985 to 1.009 | small |
| parse/light/named | 315.43 ns | 315.40 ns | 1.000 | 0.994 to 1.007 | small |
| match/exists/date/bytes-17 | 60.52 ns | 60.49 ns | 1.000 | 0.995 to 1.002 | small |
| match/iter/run/15 | 38.52 µs | 38.59 µs | 1.000 | 0.995 to 1.007 | small |
| match/iter/prefilter/digit-space/miss/32 | 9.23 µs | 9.23 µs | 1.000 | 0.993 to 1.001 | small |
| compile/full/alternation | 13.91 µs | 13.93 µs | 1.000 | 0.986 to 1.015 | small |
| match/iter/prefilter/digit-space/miss/1024 | 9.24 µs | 9.24 µs | 1.000 | 0.999 to 1.010 | small |
| match/iter/prefilter/separator-digit | 572.52 µs | 572.67 µs | 1.000 | 0.996 to 1.006 | small |
| match/whole/literal/miss | 140.13 ns | 140.24 ns | 1.000 | 0.998 to 1.004 | small |
| match/exists/prefilter/control | 851.00 ns | 850.02 ns | 1.000 | 0.994 to 1.008 | small |
| match/groups/grapheme | 1.47 µs | 1.47 µs | 1.000 | 0.993 to 1.011 | small |
| match/groups/memo/no-hits | 13.67 ms | 13.67 ms | 1.000 | 0.995 to 1.003 | small |
| match/groups/failed-first | 129.14 ns | 129.05 ns | 1.000 | 0.993 to 1.014 | small |
| parse/fragments/warnings/40000 | 967.82 µs | 967.53 µs | 1.000 | 0.991 to 1.005 | small |
| compile/single-walk/optional | 1.02 µs | 1.02 µs | 1.000 | 0.992 to 1.008 | small |
| compile/full/boundaries | 494.46 µs | 494.02 µs | 1.000 | 0.997 to 1.008 | small |
| match/iter/words/russian | 379.45 µs | 380.41 µs | 1.000 | 0.997 to 1.007 | small |
| parse/tree/long-literal | 1.87 µs | 1.87 µs | 0.999 | 0.968 to 1.017 | small |
| match/exists/usual/identifier | 36.05 ns | 36.06 ns | 0.999 | 0.997 to 1.009 | small |
| match/exists/usual/comment | 18.04 ns | 18.03 ns | 0.999 | 0.995 to 1.004 | small |
| match/exists/prefilter/1000 | 100.72 ns | 100.63 ns | 0.999 | 0.992 to 1.006 | small |
| match/iter/prefilter/space-word | 1.45 ms | 1.45 ms | 0.999 | 0.990 to 1.010 | small |
| match/groups/at-zero | 22.11 ns | 22.13 ns | 0.999 | 0.991 to 1.006 | small |
| match/exists/usual/platform | 33.91 ns | 33.88 ns | 0.999 | 0.997 to 1.002 | small |
| match/iter/prefilter/space-digit | 572.37 µs | 572.17 µs | 0.999 | 0.988 to 1.009 | small |
| compile/fast/anchored | 1.34 µs | 1.33 µs | 0.999 | 0.986 to 1.010 | small |
| compile/fast/ignore-case | 2.67 µs | 2.69 µs | 0.999 | 0.983 to 1.016 | small |
| match/whole/ignore-case | 464.23 ns | 464.20 ns | 0.999 | 0.997 to 1.011 | small |
| match/first/backreference/named | 5.79 µs | 5.78 µs | 0.999 | 0.990 to 1.016 | small |
| match/iter/spaces | 123.01 µs | 123.30 µs | 0.999 | 0.995 to 1.005 | small |
| match/exists/date/bytes-32 | 89.02 ns | 89.00 ns | 0.999 | 0.994 to 1.003 | small |
| match/groups/memo/late-hits | 10.35 ms | 10.34 ms | 0.999 | 0.995 to 1.004 | small |
| match/iter/prefilter/space-capital | 342.26 µs | 342.21 µs | 0.999 | 0.994 to 1.010 | small |
| match/exists/date/miss | 31.15 ns | 31.05 ns | 0.999 | 0.984 to 1.007 | small |
| match/whole/date/hit | 66.75 ns | 66.60 ns | 0.999 | 0.972 to 1.009 | small |
| match/groups/scanner/quoted/1 | 26.17 ns | 26.17 ns | 0.999 | 0.994 to 1.011 | small |
| compile/fast/capture | 1.93 µs | 1.92 µs | 0.999 | 0.987 to 1.007 | small |
| match/exists/loop/early | 12.91 ns | 12.88 ns | 0.999 | 0.993 to 1.002 | small |
| match/whole/date/miss | 28.60 ns | 28.60 ns | 0.998 | 0.990 to 1.005 | small |
| match/whole/literal/end | 144.40 ns | 144.19 ns | 0.998 | 0.996 to 0.999 | small |
| match/groups/usual/definition | 100.23 ns | 100.06 ns | 0.998 | 0.994 to 1.004 | small |
| match/groups/backreference/minimal | 75.04 ns | 74.99 ns | 0.998 | 0.991 to 1.027 | small |
| match/first/date/4096 | 4.47 µs | 4.47 µs | 0.998 | 0.993 to 1.001 | small |
| match/exists/date/long-miss | 24.25 µs | 24.26 µs | 0.998 | 0.996 to 1.008 | small |
| match/groups/non-one-pass | 143.72 ns | 143.80 ns | 0.998 | 0.996 to 1.009 | small |
| match/groups/scanner/quoted/4 | 22.13 ns | 22.06 ns | 0.998 | 0.990 to 1.008 | small |
| match/iter/read-ahead/5000 | 762.19 µs | 761.44 µs | 0.998 | 0.989 to 1.017 | small |
| compile/full/empty-ways/4000 | 10.53 ms | 10.51 ms | 0.998 | 0.990 to 1.005 | small |
| match/groups/backreference/long | 230.61 ns | 230.48 ns | 0.998 | 0.994 to 1.002 | small |
| parse/light/literal | 59.59 ns | 59.39 ns | 0.997 | 0.994 to 1.000 | small |
| match/groups/scanner/quoted/16 | 30.24 ns | 30.23 ns | 0.997 | 0.989 to 1.009 | small |
| compile/fast/unicode | 3.18 µs | 3.15 µs | 0.997 | 0.979 to 1.003 | small |
| compile/full/counted | 12.47 µs | 12.36 µs | 0.997 | 0.989 to 1.001 | small |
| match/exists/usual/blank | 40.66 ns | 40.52 ns | 0.997 | 0.989 to 1.013 | small |
| compile/single-walk/class | 1.70 µs | 1.69 µs | 0.997 | 0.982 to 1.030 | small |
| match/exists/prefilter/5000 | 236.66 ns | 235.64 ns | 0.996 | 0.991 to 1.013 | small |
| compile/single-walk/anchored | 2.11 µs | 2.10 µs | 0.996 | 0.979 to 1.005 | small |
| match/exists/prefilter/miss | 1.01 µs | 1.01 µs | 0.996 | 0.991 to 1.002 | small |
| match/whole/literal/start | 24.55 ns | 24.48 ns | 0.996 | 0.985 to 1.009 | small |
| match/exists/year | 51.49 ns | 51.14 ns | 0.996 | 0.969 to 1.005 | small |
| match/exists/usual/present | 27.14 ns | 27.12 ns | 0.996 | 0.991 to 1.005 | small |
| parse/light/long-literal | 1.75 µs | 1.74 µs | 0.996 | 0.987 to 1.001 | small |
| compile/full/shared-ends | 1.13 ms | 1.13 ms | 0.996 | 0.988 to 1.003 | small |
| match/groups/date/empty | 4.86 ns | 4.86 ns | 0.995 | 0.991 to 1.015 | small |
| compile/fallback/counted | 4.37 µs | 4.35 µs | 0.995 | 0.992 to 1.018 | small |
| match/exists/date/bytes-16 | 55.60 ns | 55.26 ns | 0.995 | 0.973 to 1.007 | small |
| compile/full/backreference | 15.56 µs | 15.58 µs | 0.995 | 0.986 to 1.009 | small |
| match/exists/prefilter/100 | 70.51 ns | 70.28 ns | 0.995 | 0.983 to 1.011 | small |
| match/iter/words/japanese | 403.74 µs | 403.28 µs | 0.995 | 0.987 to 1.007 | small |
| match/groups/memo/hits | 1.72 ms | 1.71 ms | 0.994 | 0.989 to 1.001 | small |
| match/exists/usual/word | 39.20 ns | 38.95 ns | 0.994 | 0.950 to 1.007 | small |
| compile/full/empty-ways/1000 | 2.48 ms | 2.46 ms | 0.994 | 0.981 to 1.021 | small |
| match/iter/read-ahead/40000 | 6.11 ms | 6.08 ms | 0.993 | 0.986 to 1.007 | small |
| match/groups/scanner/quoted/100 | 39.81 ns | 39.32 ns | 0.992 | 0.954 to 1.006 | small |
| match/groups/scanner/newline | 16.22 ns | 16.17 ns | 0.992 | 0.977 to 1.005 | small |
| compile/fast/backreference | 4.57 µs | 4.54 µs | 0.991 | 0.971 to 1.004 | small |
| match/first/single-walk | 2.80 µs | 2.78 µs | 0.991 | 0.980 to 1.000 | small |
| compile/fast/class | 1.12 µs | 1.11 µs | 0.990 | 0.985 to 0.994 | small |
| compile/full/grapheme | 5.29 µs | 5.27 µs | 0.989 | 0.974 to 1.020 | small |
| match/iter/words/ascii | 130.54 µs | 128.89 µs | 0.988 | 0.893 to 1.003 | small |
| match/first/date/4097 | 18.87 µs | 18.61 µs | 0.985 | 0.972 to 1.003 | small |
| compile/single-walk/literal | 517.15 ns | 501.52 ns | 0.969 | 0.942 to 0.977 | small |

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
| parse/fragments/warnings/10000 | 20032 B | 20032 B | 1.000 | 1 | 1 |
| parse/fragments/warnings/40000 | 80032 B | 80032 B | 1.000 | 1 | 1 |
| parse/light/literal | 0 B | 0 B | — | 0 | 0 |
| parse/light/long-literal | 0 B | 0 B | — | 0 | 0 |
| parse/light/named | 1056 B | 1056 B | 1.000 | 1 | 1 |
| parse/tree/literal | 432 B | 432 B | 1.000 | 1 | 1 |
| parse/tree/long-literal | 864 B | 864 B | 1.000 | 1 | 1 |
| parse/tree/named | 2936 B | 2936 B | 1.000 | 3 | 3 |
