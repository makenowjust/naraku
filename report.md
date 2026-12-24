[bb4cea6bb → d5043c4a3](https://github.com/makenowjust/naraku/compare/bb4cea6bb5c490bf3d6fd84adc351733c869b315...d5043c4a34faf6b1d06eeb4e5aeb9452dedc0280)

## Naraku benchmarks

Time ratio = head / base. Base = 1.000. Lower is faster. Times are medians per operation.
Cases use the median paired ratio. Groups use the geometric mean of their case ratios.

| Group (cases) | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|
| compile/fallback (5) | 1.002 | 0 | 0 |
| compile/fast (17) | 1.002 | 0 | 0 |
| compile/full (17) | 1.000 | 0 | 0 |
| compile/single-walk (6) | 0.999 | 0 | 0 |
| match/backward (1) | 0.999 | 0 | 0 |
| match/exists (24) | 1.001 | 0 | 0 |
| match/first (4) | 1.000 | 0 | 0 |
| match/groups (30) | 0.999 | 0 | 0 |
| match/iter (24) | 0.999 | 0 | 0 |
| match/whole (8) | 1.000 | 0 | 0 |
| parse/fragments (2) | 0.999 | 0 | 0 |
| parse/light (3) | 0.997 | 0 | 0 |
| parse/tree (3) | 0.996 | 0 | 0 |

| Case | Base | Head | Time ratio | Ratio interval | Result |
|---|---:|---:|---:|---:|---|
| match/exists/date/bytes-17 | 67.99 ns | 66.19 ns | 1.035 | 0.956 to 1.216 | small |
| compile/fast/lookahead | 1.27 µs | 1.31 µs | 1.026 | 0.986 to 1.127 | small |
| compile/fast/backreference | 4.24 µs | 4.30 µs | 1.014 | 0.997 to 1.047 | small |
| compile/fast/unicode | 2.89 µs | 2.91 µs | 1.011 | 0.996 to 1.026 | small |
| match/groups/scanner/field | 24.34 ns | 24.43 ns | 1.011 | 0.990 to 1.017 | small |
| match/exists/usual/html | 10.86 ns | 10.97 ns | 1.010 | 0.984 to 1.025 | small |
| match/whole/date/miss | 25.84 ns | 25.96 ns | 1.007 | 0.997 to 1.011 | small |
| compile/full/alternation | 13.41 µs | 13.58 µs | 1.007 | 0.998 to 1.033 | small |
| match/iter/words/irregular | 42.30 µs | 42.40 µs | 1.006 | 0.985 to 1.017 | small |
| compile/fast/counted | 3.00 µs | 3.01 µs | 1.006 | 1.004 to 1.022 | small |
| match/groups/capture | 48.12 ns | 48.46 ns | 1.005 | 0.990 to 1.012 | small |
| compile/full/class | 14.78 µs | 14.86 µs | 1.005 | 0.992 to 1.018 | small |
| match/iter/usual/separator | 143.67 ns | 143.91 ns | 1.005 | 0.995 to 1.012 | small |
| match/groups/scanner/quoted/4 | 19.52 ns | 19.58 ns | 1.005 | 1.002 to 1.010 | small |
| compile/single-walk/optional | 879.14 ns | 880.79 ns | 1.003 | 0.991 to 1.008 | small |
| match/groups/grapheme | 1.36 µs | 1.37 µs | 1.003 | 0.998 to 1.017 | small |
| compile/fast/grapheme | 1.51 µs | 1.51 µs | 1.003 | 0.995 to 1.008 | small |
| compile/full/counted | 12.50 µs | 12.53 µs | 1.003 | 0.994 to 1.008 | small |
| compile/fallback/unicode | 3.57 µs | 3.56 µs | 1.003 | 0.983 to 1.036 | small |
| compile/fallback/nullable-loop | 3.59 µs | 3.59 µs | 1.003 | 0.992 to 1.007 | small |
| compile/fallback/counted | 3.92 µs | 3.93 µs | 1.003 | 0.995 to 1.011 | small |
| match/iter/prefilter/space-digit | 487.61 µs | 487.61 µs | 1.002 | 0.997 to 1.032 | small |
| match/groups/memo/late-hits | 10.10 ms | 10.11 ms | 1.002 | 0.995 to 1.011 | small |
| match/groups/failed-first | 120.34 ns | 120.33 ns | 1.002 | 0.978 to 1.015 | small |
| compile/full/empty-ways/1000 | 2.17 ms | 2.18 ms | 1.002 | 0.994 to 1.007 | small |
| match/groups/scanner/number | 12.37 ns | 12.38 ns | 1.002 | 0.985 to 1.042 | small |
| match/groups/scanner/quoted/100 | 35.69 ns | 35.79 ns | 1.002 | 0.974 to 1.006 | small |
| match/groups/date/empty | 3.63 ns | 3.62 ns | 1.002 | 0.986 to 1.021 | small |
| match/iter/spaces/irregular | 44.72 µs | 44.95 µs | 1.002 | 0.988 to 1.009 | small |
| compile/full/boundaries | 481.24 µs | 481.29 µs | 1.002 | 0.998 to 1.005 | small |
| match/iter/run/4 | 22.38 µs | 22.37 µs | 1.002 | 0.993 to 1.004 | small |
| compile/fallback/late-assertion | 87.50 µs | 87.65 µs | 1.002 | 0.994 to 1.004 | small |
| match/exists/year | 39.99 ns | 40.09 ns | 1.002 | 0.999 to 1.011 | small |
| match/whole/literal/end | 147.85 ns | 147.97 ns | 1.002 | 0.996 to 1.049 | small |
| match/exists/date/bytes-16 | 42.00 ns | 42.02 ns | 1.002 | 0.997 to 1.004 | small |
| compile/full/lookahead | 4.34 µs | 4.33 µs | 1.002 | 0.983 to 1.013 | small |
| match/iter/words/japanese | 361.28 µs | 361.83 µs | 1.002 | 0.997 to 1.005 | small |
| compile/fast/optional-chain/4000 | 1.27 ms | 1.27 ms | 1.001 | 0.990 to 1.020 | small |
| compile/full/capture | 14.10 µs | 14.07 µs | 1.001 | 0.990 to 1.010 | small |
| match/iter/prefilter/digit-space/hit/1024 | 27.46 µs | 27.49 µs | 1.001 | 0.999 to 1.003 | small |
| match/groups/at-zero | 21.52 ns | 21.51 ns | 1.001 | 0.994 to 1.004 | small |
| compile/fast/capture | 1.81 µs | 1.82 µs | 1.001 | 0.991 to 1.008 | small |
| match/first/backreference/named | 5.41 µs | 5.41 µs | 1.001 | 0.989 to 1.014 | small |
| match/exists/date/bytes-15 | 36.43 ns | 36.51 ns | 1.001 | 0.998 to 1.005 | small |
| match/whole/literal/miss | 144.57 ns | 144.04 ns | 1.001 | 0.992 to 1.057 | small |
| match/groups/memo/no-hits | 13.67 ms | 13.64 ms | 1.001 | 0.990 to 1.006 | small |
| match/exists/date/miss | 27.65 ns | 27.66 ns | 1.001 | 0.998 to 1.009 | small |
| match/groups/date/miss | 27.88 ns | 27.95 ns | 1.001 | 0.998 to 1.006 | small |
| match/exists/usual/platform | 34.86 ns | 34.97 ns | 1.001 | 0.998 to 1.007 | small |
| match/iter/run/16 | 34.77 µs | 34.86 µs | 1.001 | 0.994 to 1.006 | small |
| match/exists/date/bytes-32 | 110.25 ns | 110.27 ns | 1.001 | 0.999 to 1.004 | small |
| compile/fast/optional-chain/1000 | 298.88 µs | 300.41 µs | 1.001 | 0.987 to 1.013 | small |
| match/whole/ignore-case | 627.64 ns | 628.40 ns | 1.001 | 0.997 to 1.003 | small |
| match/exists/usual/identifier | 31.33 ns | 31.42 ns | 1.001 | 0.997 to 1.010 | small |
| match/iter/prefilter/space-word | 1.29 ms | 1.29 ms | 1.001 | 0.997 to 1.013 | small |
| compile/full/nullable-loop | 10.42 µs | 10.42 µs | 1.001 | 0.998 to 1.010 | small |
| compile/fast/boundaries | 250.69 µs | 250.97 µs | 1.001 | 0.997 to 1.002 | small |
| match/exists/date/long-miss | 31.62 µs | 31.61 µs | 1.001 | 0.997 to 1.001 | small |
| compile/fast/anchored | 1.09 µs | 1.09 µs | 1.000 | 0.994 to 1.020 | small |
| match/exists/prefilter/control | 1.12 µs | 1.12 µs | 1.000 | 0.995 to 1.001 | small |
| match/groups/backreference/long | 260.98 ns | 261.13 ns | 1.000 | 0.998 to 1.003 | small |
| match/groups/scanner/quoted/8 | 23.56 ns | 23.50 ns | 1.000 | 0.991 to 1.006 | small |
| compile/fast/alternation | 498.25 ns | 499.89 ns | 1.000 | 0.975 to 1.016 | small |
| match/exists/usual/capital | 22.66 ns | 22.65 ns | 1.000 | 0.996 to 1.003 | small |
| compile/single-walk/literal | 428.99 ns | 429.42 ns | 1.000 | 0.998 to 1.003 | small |
| match/iter/words/russian | 334.73 µs | 335.05 µs | 1.000 | 0.995 to 1.008 | small |
| match/exists/usual/blank | 33.55 ns | 33.52 ns | 1.000 | 0.987 to 1.010 | small |
| compile/fallback/lookahead | 1.86 µs | 1.86 µs | 1.000 | 0.992 to 1.018 | small |
| match/exists/loop/miss | 9.53 µs | 9.53 µs | 1.000 | 0.995 to 1.002 | small |
| match/whole/unicode | 24.48 µs | 24.48 µs | 1.000 | 0.999 to 1.001 | small |
| match/first/single-walk | 2.47 µs | 2.47 µs | 1.000 | 0.997 to 1.004 | small |
| match/iter/read-ahead/40000 | 5.34 ms | 5.32 ms | 1.000 | 0.989 to 1.003 | small |
| match/iter/run/15 | 33.60 µs | 33.63 µs | 1.000 | 0.997 to 1.005 | small |
| match/first/date/4096 | 4.02 µs | 4.02 µs | 1.000 | 0.994 to 1.005 | small |
| compile/fast/literal | 248.24 ns | 248.38 ns | 1.000 | 0.982 to 1.004 | small |
| match/exists/prefilter/1000 | 103.79 ns | 103.62 ns | 1.000 | 0.996 to 1.001 | small |
| compile/full/backreference | 15.28 µs | 15.31 µs | 1.000 | 0.994 to 1.012 | small |
| compile/single-walk/alternation | 836.42 ns | 837.21 ns | 1.000 | 0.993 to 1.016 | small |
| parse/light/named | 280.19 ns | 279.90 ns | 1.000 | 0.993 to 1.003 | small |
| parse/tree/long-literal | 1.46 µs | 1.46 µs | 1.000 | 0.992 to 1.004 | small |
| match/groups/usual/definition | 95.28 ns | 95.11 ns | 1.000 | 0.996 to 1.004 | small |
| match/exists/prefilter/miss | 1.38 µs | 1.38 µs | 1.000 | 0.996 to 1.001 | small |
| parse/fragments/warnings/40000 | 1.66 ms | 1.66 ms | 1.000 | 0.997 to 1.002 | small |
| match/iter/prefilter/digit-space/miss/32 | 12.28 µs | 12.25 µs | 1.000 | 0.994 to 1.008 | small |
| match/iter/run/100 | 185.44 µs | 185.33 µs | 1.000 | 0.997 to 1.006 | small |
| match/exists/date/bytes-33 | 114.43 ns | 114.46 ns | 0.999 | 0.996 to 1.007 | small |
| match/iter/spaces | 120.06 µs | 119.33 µs | 0.999 | 0.980 to 1.023 | small |
| compile/single-walk/capture | 2.37 µs | 2.37 µs | 0.999 | 0.988 to 1.004 | small |
| match/first/date/4097 | 18.21 µs | 18.21 µs | 0.999 | 0.993 to 1.005 | small |
| parse/light/long-literal | 1.36 µs | 1.36 µs | 0.999 | 0.998 to 1.000 | small |
| match/groups/backreference/hit | 72.56 ns | 72.33 ns | 0.999 | 0.992 to 1.003 | small |
| match/groups/memo/hits | 1.35 ms | 1.35 ms | 0.999 | 0.993 to 1.007 | small |
| compile/full/unicode | 10.19 µs | 10.20 µs | 0.999 | 0.987 to 1.005 | small |
| match/groups/backreference/miss | 977.66 ns | 977.07 ns | 0.999 | 0.996 to 1.001 | small |
| compile/single-walk/class | 1.46 µs | 1.45 µs | 0.999 | 0.993 to 1.001 | small |
| match/backward/digits | 17.22 ns | 17.21 ns | 0.999 | 0.991 to 1.007 | small |
| match/groups/backreference/minimal | 58.70 ns | 58.67 ns | 0.999 | 0.995 to 1.007 | small |
| parse/fragments/warnings/10000 | 403.73 µs | 403.28 µs | 0.999 | 0.994 to 1.010 | small |
| match/groups/scanner/quoted/2 | 19.08 ns | 19.07 ns | 0.999 | 0.982 to 1.010 | small |
| match/iter/run/24 | 43.87 µs | 43.82 µs | 0.999 | 0.994 to 1.006 | small |
| compile/full/empty-ways/2000 | 4.52 ms | 4.51 ms | 0.998 | 0.980 to 1.018 | small |
| match/groups/usual/charset | 3.66 ns | 3.68 ns | 0.998 | 0.952 to 1.031 | small |
| match/whole/date/hit | 53.54 ns | 53.44 ns | 0.998 | 0.993 to 1.006 | small |
| match/groups/usual/log | 137.47 ns | 137.27 ns | 0.998 | 0.995 to 1.010 | small |
| match/exists/prefilter/5000 | 290.88 ns | 290.72 ns | 0.998 | 0.991 to 1.000 | small |
| match/exists/usual/word | 32.13 ns | 32.13 ns | 0.998 | 0.983 to 1.008 | small |
| match/iter/prefilter/separator-digit | 487.49 µs | 486.60 µs | 0.998 | 0.996 to 1.001 | small |
| match/iter/prefilter/space-capital | 303.99 µs | 303.43 µs | 0.998 | 0.991 to 1.003 | small |
| parse/tree/named | 569.22 ns | 568.55 ns | 0.998 | 0.949 to 1.003 | small |
| match/exists/date/hit | 61.43 ns | 61.19 ns | 0.998 | 0.967 to 1.017 | small |
| compile/fast/optional-chain/16000 | 5.23 ms | 5.22 ms | 0.998 | 0.987 to 1.006 | small |
| match/groups/usual/zone | 85.60 ns | 85.45 ns | 0.998 | 0.989 to 1.002 | small |
| match/exists/loop/early | 10.03 ns | 10.01 ns | 0.998 | 0.992 to 1.002 | small |
| match/iter/read-ahead/5000 | 663.39 µs | 661.08 µs | 0.997 | 0.992 to 1.005 | small |
| match/whole/literal/start | 20.96 ns | 20.94 ns | 0.997 | 0.995 to 0.998 | small |
| compile/full/shared-ends | 926.61 µs | 927.46 µs | 0.997 | 0.980 to 1.013 | small |
| match/groups/non-one-pass | 134.76 ns | 134.50 ns | 0.997 | 0.987 to 1.002 | small |
| compile/full/anchored | 15.31 µs | 15.22 µs | 0.997 | 0.992 to 1.009 | small |
| match/exists/prefilter/100 | 61.52 ns | 61.29 ns | 0.997 | 0.990 to 1.001 | small |
| match/iter/run/17 | 35.99 µs | 35.92 µs | 0.997 | 0.990 to 1.005 | small |
| match/iter/prefilter/digit-space/miss/1024 | 12.26 µs | 12.27 µs | 0.996 | 0.987 to 1.002 | small |
| compile/full/grapheme | 5.24 µs | 5.24 µs | 0.996 | 0.986 to 1.012 | small |
| match/iter/words/ascii | 121.83 µs | 121.14 µs | 0.995 | 0.972 to 1.018 | small |
| compile/full/literal | 4.51 µs | 4.47 µs | 0.995 | 0.971 to 0.999 | small |
| match/exists/usual/comment | 17.41 ns | 17.36 ns | 0.995 | 0.976 to 1.006 | small |
| compile/fast/shared-ends | 33.85 µs | 33.61 µs | 0.995 | 0.988 to 1.017 | small |
| match/exists/usual/present | 23.43 ns | 23.38 ns | 0.995 | 0.990 to 1.004 | small |
| compile/fast/nullable-loop | 2.84 µs | 2.84 µs | 0.995 | 0.990 to 1.015 | small |
| compile/single-walk/anchored | 1.72 µs | 1.72 µs | 0.994 | 0.985 to 1.000 | small |
| match/groups/scanner/quoted/32 | 36.08 ns | 35.15 ns | 0.994 | 0.924 to 1.018 | small |
| match/groups/scanner/newline | 12.34 ns | 12.32 ns | 0.994 | 0.987 to 1.004 | small |
| match/iter/prefilter/digit-space/hit/32 | 487.18 µs | 478.12 µs | 0.994 | 0.935 to 0.999 | small |
| compile/fast/ignore-case | 2.45 µs | 2.44 µs | 0.994 | 0.990 to 1.003 | small |
| parse/light/literal | 51.11 ns | 49.50 ns | 0.993 | 0.935 to 1.059 | small |
| compile/full/ignore-case | 12.22 µs | 12.12 µs | 0.993 | 0.934 to 1.000 | small |
| match/groups/scanner/spaces | 19.29 ns | 19.23 ns | 0.993 | 0.972 to 1.002 | small |
| compile/full/empty-ways/4000 | 9.95 ms | 9.95 ms | 0.993 | 0.983 to 1.012 | small |
| parse/tree/literal | 96.57 ns | 95.53 ns | 0.992 | 0.919 to 0.999 | small |
| match/iter/usual/newlines | 18.28 ns | 18.11 ns | 0.992 | 0.982 to 1.005 | small |
| match/whole/alternation | 1.59 µs | 1.57 µs | 0.992 | 0.979 to 0.998 | small |
| compile/fast/class | 1.02 µs | 1.01 µs | 0.991 | 0.906 to 1.004 | small |
| match/groups/date/hit | 64.45 ns | 63.46 ns | 0.988 | 0.971 to 1.005 | small |
| match/groups/scanner/quoted/1 | 22.15 ns | 21.95 ns | 0.987 | 0.980 to 1.011 | small |
| match/groups/scanner/quoted/16 | 28.75 ns | 28.43 ns | 0.986 | 0.970 to 1.035 | small |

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
