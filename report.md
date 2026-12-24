[d5043c4a3 → df638df5d](https://github.com/makenowjust/naraku/compare/d5043c4a34faf6b1d06eeb4e5aeb9452dedc0280...df638df5d0b348b8c4ffb6bfa093704317f7473f)

## Naraku benchmarks

Time ratio = head / base. Base = 1.000. Lower is faster. Times are medians per operation.
Cases use the median paired ratio. Groups use the geometric mean of their case ratios.

| Group (cases) | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|
| compile/fallback (5) | 1.005 | 0 | 0 |
| compile/fast (17) | 1.001 | 0 | 0 |
| compile/full (17) | 1.008 | 0 | 0 |
| compile/single-walk (6) | 1.005 | 0 | 0 |
| match/backward (1) | 0.999 | 0 | 0 |
| match/exists (24) | 0.999 | 0 | 0 |
| match/first (4) | 1.000 | 0 | 0 |
| match/groups (30) | 1.000 | 0 | 0 |
| match/iter (24) | 1.001 | 0 | 0 |
| match/whole (8) | 0.999 | 0 | 0 |
| parse/fragments (2) | 0.997 | 0 | 0 |
| parse/light (3) | 1.013 | 0 | 0 |
| parse/tree (3) | 1.011 | 0 | 0 |

| Case | Base | Head | Time ratio | Ratio interval | Result |
|---|---:|---:|---:|---:|---|
| parse/light/long-literal | 782.37 ns | 925.40 ns | 1.034 | 0.990 to 1.278 | small |
| compile/full/unicode | 7.80 µs | 7.99 µs | 1.033 | 1.005 to 1.038 | small |
| parse/tree/long-literal | 932.34 ns | 926.11 ns | 1.031 | 0.920 to 1.077 | small |
| compile/full/literal | 3.67 µs | 3.80 µs | 1.031 | 1.023 to 1.050 | small |
| compile/full/alternation | 10.26 µs | 10.49 µs | 1.020 | 1.001 to 1.034 | small |
| compile/single-walk/anchored | 1.63 µs | 1.66 µs | 1.017 | 1.011 to 1.026 | small |
| compile/full/class | 11.28 µs | 11.46 µs | 1.017 | 1.006 to 1.030 | small |
| compile/fast/lookahead | 1.21 µs | 1.24 µs | 1.017 | 1.012 to 1.030 | small |
| match/iter/words/russian | 266.68 µs | 269.71 µs | 1.016 | 0.996 to 1.024 | small |
| match/groups/date/empty | 3.43 ns | 3.48 ns | 1.015 | 0.991 to 1.036 | small |
| compile/fallback/counted | 3.50 µs | 3.54 µs | 1.015 | 0.999 to 1.020 | small |
| match/iter/run/4 | 17.68 µs | 17.95 µs | 1.015 | 0.991 to 1.021 | small |
| compile/full/counted | 8.70 µs | 8.84 µs | 1.015 | 1.003 to 1.027 | small |
| compile/full/capture | 10.64 µs | 10.73 µs | 1.014 | 1.002 to 1.021 | small |
| compile/fast/counted | 2.69 µs | 2.72 µs | 1.014 | 1.004 to 1.019 | small |
| match/groups/usual/charset | 3.44 ns | 3.48 ns | 1.013 | 0.988 to 1.035 | small |
| compile/full/ignore-case | 8.65 µs | 8.78 µs | 1.012 | 1.009 to 1.042 | small |
| compile/full/backreference | 11.81 µs | 11.85 µs | 1.010 | 0.996 to 1.024 | small |
| compile/single-walk/capture | 2.04 µs | 2.06 µs | 1.010 | 1.004 to 1.021 | small |
| match/groups/capture | 34.12 ns | 34.43 ns | 1.010 | 1.000 to 1.012 | small |
| compile/fast/capture | 1.45 µs | 1.46 µs | 1.009 | 1.002 to 1.017 | small |
| compile/fallback/lookahead | 1.78 µs | 1.80 µs | 1.009 | 1.003 to 1.026 | small |
| parse/tree/named | 426.10 ns | 427.97 ns | 1.009 | 0.994 to 1.016 | small |
| match/whole/date/miss | 18.58 ns | 18.76 ns | 1.009 | 0.999 to 1.029 | small |
| parse/light/literal | 40.23 ns | 40.77 ns | 1.008 | 1.002 to 1.022 | small |
| match/exists/usual/platform | 25.28 ns | 25.60 ns | 1.008 | 0.998 to 1.055 | small |
| match/groups/scanner/quoted/1 | 17.60 ns | 17.68 ns | 1.008 | 0.995 to 1.012 | small |
| match/groups/backreference/long | 169.47 ns | 170.01 ns | 1.008 | 0.994 to 1.013 | small |
| match/exists/usual/word | 26.33 ns | 26.64 ns | 1.007 | 0.998 to 1.021 | small |
| match/iter/prefilter/separator-digit | 395.35 µs | 396.87 µs | 1.007 | 0.974 to 1.048 | small |
| match/iter/words/japanese | 284.20 µs | 285.65 µs | 1.007 | 0.994 to 1.021 | small |
| match/iter/read-ahead/40000 | 4.42 ms | 4.45 ms | 1.007 | 0.992 to 1.034 | small |
| match/groups/backreference/miss | 773.28 ns | 778.39 ns | 1.006 | 0.999 to 1.010 | small |
| compile/fast/anchored | 1.00 µs | 1.01 µs | 1.006 | 0.977 to 1.032 | small |
| match/groups/memo/no-hits | 10.96 ms | 10.98 ms | 1.006 | 0.996 to 1.032 | small |
| compile/fast/literal | 209.47 ns | 208.89 ns | 1.006 | 0.985 to 1.051 | small |
| match/iter/run/17 | 29.82 µs | 30.12 µs | 1.006 | 1.000 to 1.021 | small |
| compile/single-walk/class | 1.31 µs | 1.32 µs | 1.005 | 1.002 to 1.027 | small |
| match/exists/date/hit | 44.09 ns | 44.48 ns | 1.005 | 0.982 to 1.023 | small |
| match/exists/date/bytes-33 | 69.31 ns | 69.73 ns | 1.005 | 0.998 to 1.016 | small |
| compile/fallback/nullable-loop | 3.14 µs | 3.15 µs | 1.005 | 0.991 to 1.011 | small |
| compile/full/lookahead | 3.59 µs | 3.61 µs | 1.005 | 0.994 to 1.017 | small |
| match/exists/loop/miss | 7.73 µs | 7.79 µs | 1.005 | 0.993 to 1.016 | small |
| compile/fast/nullable-loop | 2.48 µs | 2.49 µs | 1.004 | 0.993 to 1.018 | small |
| match/groups/scanner/spaces | 15.34 ns | 15.31 ns | 1.004 | 0.973 to 1.019 | small |
| match/iter/spaces/irregular | 27.30 µs | 27.42 µs | 1.004 | 1.000 to 1.025 | small |
| match/whole/literal/start | 17.15 ns | 17.18 ns | 1.004 | 0.995 to 1.008 | small |
| match/groups/usual/definition | 75.91 ns | 75.98 ns | 1.004 | 0.983 to 1.038 | small |
| match/first/date/4096 | 3.55 µs | 3.58 µs | 1.003 | 0.996 to 1.015 | small |
| compile/full/boundaries | 396.94 µs | 398.52 µs | 1.003 | 1.002 to 1.006 | small |
| parse/fragments/warnings/10000 | 348.05 µs | 348.27 µs | 1.003 | 0.967 to 1.011 | small |
| match/iter/spaces | 92.49 µs | 92.62 µs | 1.003 | 0.926 to 1.049 | small |
| match/iter/run/16 | 28.80 µs | 28.78 µs | 1.002 | 0.975 to 1.004 | small |
| compile/full/nullable-loop | 8.20 µs | 8.21 µs | 1.002 | 0.988 to 1.006 | small |
| compile/full/empty-ways/4000 | 8.80 ms | 8.84 ms | 1.002 | 0.988 to 1.015 | small |
| match/groups/scanner/quoted/2 | 15.11 ns | 15.09 ns | 1.002 | 0.988 to 1.022 | small |
| match/exists/prefilter/5000 | 195.14 ns | 195.41 ns | 1.002 | 0.985 to 1.010 | small |
| match/first/date/4097 | 13.50 µs | 13.54 µs | 1.002 | 0.999 to 1.009 | small |
| compile/fallback/unicode | 3.19 µs | 3.21 µs | 1.002 | 0.993 to 1.032 | small |
| match/exists/usual/comment | 12.15 ns | 12.11 ns | 1.002 | 0.971 to 1.006 | small |
| match/groups/scanner/quoted/8 | 17.55 ns | 17.60 ns | 1.002 | 0.994 to 1.015 | small |
| match/exists/prefilter/miss | 805.49 ns | 806.51 ns | 1.001 | 0.997 to 1.004 | small |
| match/iter/run/24 | 35.07 µs | 35.20 µs | 1.001 | 0.996 to 1.007 | small |
| compile/fast/shared-ends | 33.48 µs | 33.52 µs | 1.001 | 0.966 to 1.049 | small |
| match/iter/prefilter/space-digit | 394.65 µs | 394.80 µs | 1.001 | 0.982 to 1.014 | small |
| match/exists/usual/present | 17.62 ns | 17.71 ns | 1.001 | 0.972 to 1.018 | small |
| compile/full/empty-ways/1000 | 1.84 ms | 1.84 ms | 1.001 | 0.994 to 1.015 | small |
| match/whole/date/hit | 43.56 ns | 43.52 ns | 1.001 | 0.976 to 1.029 | small |
| compile/fast/ignore-case | 2.19 µs | 2.18 µs | 1.001 | 0.992 to 1.010 | small |
| compile/single-walk/literal | 380.58 ns | 377.31 ns | 1.001 | 0.973 to 1.009 | small |
| match/groups/usual/log | 98.55 ns | 98.73 ns | 1.001 | 0.995 to 1.007 | small |
| compile/fast/optional-chain/1000 | 361.81 µs | 362.58 µs | 1.001 | 0.996 to 1.007 | small |
| match/exists/usual/html | 9.44 ns | 9.40 ns | 1.001 | 0.989 to 1.006 | small |
| match/exists/date/bytes-17 | 43.59 ns | 43.45 ns | 1.001 | 0.933 to 1.009 | small |
| match/iter/words/ascii | 95.75 µs | 95.28 µs | 1.000 | 0.990 to 1.030 | small |
| match/iter/prefilter/space-word | 1.05 ms | 1.05 ms | 1.000 | 0.995 to 1.009 | small |
| compile/fast/class | 829.10 ns | 829.90 ns | 1.000 | 0.994 to 1.012 | small |
| match/iter/prefilter/space-capital | 242.79 µs | 242.88 µs | 1.000 | 0.991 to 1.022 | small |
| match/first/single-walk | 2.14 µs | 2.14 µs | 1.000 | 0.997 to 1.001 | small |
| compile/single-walk/optional | 891.86 ns | 896.79 ns | 1.000 | 0.983 to 1.023 | small |
| match/exists/usual/identifier | 24.96 ns | 25.02 ns | 1.000 | 0.985 to 1.006 | small |
| match/iter/prefilter/digit-space/hit/32 | 386.86 µs | 386.95 µs | 1.000 | 0.990 to 1.008 | small |
| match/groups/scanner/field | 18.01 ns | 18.04 ns | 1.000 | 0.998 to 1.007 | small |
| match/whole/unicode | 20.53 µs | 20.52 µs | 1.000 | 0.998 to 1.002 | small |
| match/iter/run/100 | 138.72 µs | 138.73 µs | 0.999 | 0.990 to 1.004 | small |
| match/whole/alternation | 960.82 ns | 961.29 ns | 0.999 | 0.967 to 1.052 | small |
| match/groups/scanner/newline | 10.86 ns | 10.82 ns | 0.999 | 0.992 to 1.006 | small |
| match/iter/read-ahead/5000 | 548.03 µs | 550.04 µs | 0.999 | 0.993 to 1.019 | small |
| match/backward/digits | 14.08 ns | 14.04 ns | 0.999 | 0.991 to 1.006 | small |
| match/iter/prefilter/digit-space/miss/32 | 7.08 µs | 7.07 µs | 0.999 | 0.998 to 1.001 | small |
| match/exists/usual/capital | 15.23 ns | 15.21 ns | 0.999 | 0.993 to 1.002 | small |
| compile/full/empty-ways/2000 | 3.72 ms | 3.72 ms | 0.999 | 0.991 to 1.006 | small |
| match/groups/backreference/hit | 61.27 ns | 61.28 ns | 0.999 | 0.994 to 1.005 | small |
| compile/full/anchored | 11.65 µs | 11.61 µs | 0.998 | 0.974 to 1.014 | small |
| parse/light/named | 194.13 ns | 193.90 ns | 0.998 | 0.994 to 1.019 | small |
| compile/fast/optional-chain/4000 | 1.41 ms | 1.42 ms | 0.998 | 0.993 to 1.009 | small |
| compile/fast/alternation | 468.62 ns | 465.89 ns | 0.998 | 0.978 to 1.026 | small |
| match/iter/prefilter/digit-space/miss/1024 | 7.08 µs | 7.08 µs | 0.998 | 0.994 to 1.007 | small |
| match/groups/scanner/quoted/16 | 21.35 ns | 21.40 ns | 0.998 | 0.975 to 1.007 | small |
| match/groups/memo/hits | 1.31 ms | 1.31 ms | 0.998 | 0.991 to 1.006 | small |
| match/exists/prefilter/control | 711.64 ns | 710.44 ns | 0.998 | 0.995 to 1.004 | small |
| match/iter/words/irregular | 28.97 µs | 28.82 µs | 0.998 | 0.991 to 1.026 | small |
| match/exists/date/long-miss | 19.79 µs | 19.76 µs | 0.997 | 0.985 to 1.003 | small |
| match/groups/grapheme | 1.06 µs | 1.06 µs | 0.997 | 0.979 to 1.001 | small |
| match/exists/prefilter/100 | 48.31 ns | 48.05 ns | 0.997 | 0.980 to 1.007 | small |
| match/exists/date/bytes-15 | 33.89 ns | 33.92 ns | 0.997 | 0.986 to 1.091 | small |
| match/groups/backreference/minimal | 49.67 ns | 49.52 ns | 0.997 | 0.988 to 1.006 | small |
| compile/fallback/late-assertion | 71.81 µs | 71.55 µs | 0.997 | 0.994 to 0.999 | small |
| match/whole/ignore-case | 400.93 ns | 399.96 ns | 0.997 | 0.991 to 1.001 | small |
| compile/fast/optional-chain/16000 | 5.97 ms | 5.93 ms | 0.997 | 0.983 to 1.006 | small |
| compile/fast/boundaries | 207.17 µs | 206.39 µs | 0.996 | 0.993 to 1.000 | small |
| match/exists/usual/blank | 27.02 ns | 27.13 ns | 0.996 | 0.991 to 1.015 | small |
| match/groups/date/miss | 23.24 ns | 23.12 ns | 0.996 | 0.971 to 1.005 | small |
| match/exists/loop/early | 8.80 ns | 8.79 ns | 0.996 | 0.971 to 1.012 | small |
| compile/single-walk/alternation | 812.18 ns | 809.60 ns | 0.996 | 0.988 to 1.002 | small |
| match/groups/scanner/quoted/4 | 15.71 ns | 15.51 ns | 0.996 | 0.975 to 1.009 | small |
| match/first/backreference/named | 4.59 µs | 4.57 µs | 0.996 | 0.986 to 1.012 | small |
| match/iter/prefilter/digit-space/hit/1024 | 18.97 µs | 18.84 µs | 0.995 | 0.981 to 1.006 | small |
| match/exists/date/miss | 21.46 ns | 21.31 ns | 0.995 | 0.947 to 1.009 | small |
| match/whole/literal/end | 92.85 ns | 92.48 ns | 0.995 | 0.970 to 1.021 | small |
| match/groups/usual/zone | 67.69 ns | 67.56 ns | 0.995 | 0.951 to 1.006 | small |
| match/groups/failed-first | 90.76 ns | 90.16 ns | 0.995 | 0.988 to 1.007 | small |
| match/exists/year | 36.31 ns | 36.12 ns | 0.995 | 0.980 to 1.003 | small |
| match/iter/run/15 | 28.31 µs | 28.40 µs | 0.995 | 0.983 to 1.021 | small |
| match/groups/scanner/quoted/100 | 27.92 ns | 27.77 ns | 0.994 | 0.990 to 1.002 | small |
| compile/fast/backreference | 3.66 µs | 3.64 µs | 0.994 | 0.990 to 1.001 | small |
| match/groups/scanner/quoted/32 | 26.92 ns | 26.84 ns | 0.994 | 0.988 to 1.005 | small |
| match/groups/memo/late-hits | 8.62 ms | 8.60 ms | 0.993 | 0.978 to 1.012 | small |
| match/exists/prefilter/1000 | 71.87 ns | 71.46 ns | 0.993 | 0.987 to 1.004 | small |
| match/groups/non-one-pass | 105.19 ns | 105.12 ns | 0.993 | 0.971 to 1.015 | small |
| parse/tree/literal | 83.68 ns | 83.67 ns | 0.993 | 0.981 to 1.015 | small |
| match/groups/scanner/number | 10.85 ns | 10.86 ns | 0.993 | 0.990 to 1.012 | small |
| match/iter/usual/newlines | 14.79 ns | 14.72 ns | 0.992 | 0.975 to 1.002 | small |
| parse/fragments/warnings/40000 | 1.50 ms | 1.50 ms | 0.992 | 0.960 to 1.010 | small |
| match/groups/at-zero | 15.45 ns | 15.35 ns | 0.992 | 0.989 to 1.001 | small |
| match/exists/date/bytes-32 | 65.99 ns | 65.68 ns | 0.991 | 0.979 to 1.010 | small |
| compile/full/shared-ends | 881.49 µs | 874.47 µs | 0.990 | 0.988 to 0.996 | small |
| match/iter/usual/separator | 118.33 ns | 117.16 ns | 0.989 | 0.973 to 1.016 | small |
| match/whole/literal/miss | 90.67 ns | 89.03 ns | 0.986 | 0.960 to 1.034 | small |
| compile/fast/grapheme | 1.43 µs | 1.42 µs | 0.986 | 0.958 to 1.022 | small |
| compile/full/grapheme | 4.11 µs | 4.07 µs | 0.985 | 0.979 to 1.000 | small |
| compile/fast/unicode | 2.60 µs | 2.57 µs | 0.984 | 0.972 to 1.008 | small |
| match/exists/date/bytes-16 | 39.83 ns | 38.77 ns | 0.983 | 0.930 to 1.006 | small |
| match/groups/date/hit | 48.42 ns | 47.87 ns | 0.981 | 0.971 to 1.010 | small |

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
