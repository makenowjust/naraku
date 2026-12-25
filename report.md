[df638df5d → 73297398f](https://github.com/makenowjust/naraku/compare/df638df5d0b348b8c4ffb6bfa093704317f7473f...73297398f958bb7f456f35f7b092fceb2f24c9dc)

## Naraku benchmarks

Time ratio = head / base. Base = 1.000. Lower is faster. Times are medians per operation.
Cases use the median paired ratio. Groups use the geometric mean of their case ratios.

| Group (cases) | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|
| compile/fallback (5) | 1.008 | 0 | 0 |
| compile/fast (17) | 1.000 | 0 | 0 |
| compile/full (17) | 1.002 | 0 | 0 |
| compile/single-walk (6) | 1.005 | 0 | 0 |
| match/backward (1) | 0.999 | 0 | 0 |
| match/exists (24) | 0.999 | 0 | 0 |
| match/first (4) | 1.006 | 0 | 0 |
| match/groups (30) | 1.005 | 0 | 0 |
| match/iter (24) | 0.997 | 0 | 0 |
| match/whole (8) | 0.999 | 0 | 0 |
| parse/fragments (2) | 0.536 | 0 | 0 |
| parse/light (3) | 1.016 | 0 | 0 |
| parse/tree (3) | 1.026 | 0 | 0 |

| Case | Base | Head | Time ratio | Ratio interval | Result |
|---|---:|---:|---:|---:|---|
| match/groups/scanner/quoted/100 | 50.02 ns | 53.39 ns | 1.069 | 1.057 to 1.072 | slower |
| match/groups/scanner/quoted/32 | 49.33 ns | 52.54 ns | 1.065 | 1.056 to 1.077 | slower |
| parse/light/named | 401.48 ns | 425.96 ns | 1.061 | 1.050 to 1.069 | slower |
| parse/tree/named | 809.16 ns | 863.56 ns | 1.052 | 1.016 to 1.085 | slower |
| match/groups/capture | 67.02 ns | 69.38 ns | 1.032 | 1.022 to 1.050 | small |
| parse/tree/literal | 135.53 ns | 139.87 ns | 1.027 | 1.018 to 1.032 | small |
| match/groups/usual/zone | 131.71 ns | 135.59 ns | 1.025 | 1.010 to 1.035 | small |
| compile/fallback/counted | 5.57 µs | 5.68 µs | 1.023 | 1.003 to 1.029 | small |
| compile/single-walk/optional | 1.31 µs | 1.34 µs | 1.022 | 1.012 to 1.039 | small |
| compile/fallback/nullable-loop | 4.98 µs | 5.08 µs | 1.021 | 1.012 to 1.025 | small |
| match/groups/failed-first | 189.71 ns | 192.01 ns | 1.018 | 1.005 to 1.027 | small |
| compile/single-walk/alternation | 1.24 µs | 1.25 µs | 1.017 | 0.979 to 1.036 | small |
| match/exists/date/miss | 41.22 ns | 41.91 ns | 1.015 | 0.995 to 1.043 | small |
| match/groups/scanner/quoted/2 | 28.62 ns | 29.08 ns | 1.011 | 0.991 to 1.040 | small |
| compile/full/ignore-case | 15.60 µs | 15.78 µs | 1.011 | 0.996 to 1.023 | small |
| match/first/date/4096 | 5.74 µs | 5.77 µs | 1.010 | 1.000 to 1.021 | small |
| match/iter/run/4 | 32.38 µs | 32.46 µs | 1.010 | 0.976 to 1.045 | small |
| compile/fast/grapheme | 2.15 µs | 2.17 µs | 1.010 | 0.991 to 1.027 | small |
| match/first/backreference/named | 7.50 µs | 7.59 µs | 1.009 | 0.997 to 1.025 | small |
| match/iter/words/ascii | 153.46 µs | 154.66 µs | 1.008 | 1.000 to 1.038 | small |
| compile/full/empty-ways/1000 | 3.08 ms | 3.10 ms | 1.007 | 1.005 to 1.013 | small |
| compile/full/empty-ways/4000 | 13.15 ms | 13.26 ms | 1.007 | 1.001 to 1.013 | small |
| compile/full/empty-ways/2000 | 6.15 ms | 6.20 ms | 1.007 | 1.003 to 1.025 | small |
| compile/fast/optional-chain/4000 | 1.94 ms | 1.95 ms | 1.007 | 0.982 to 1.017 | small |
| compile/full/nullable-loop | 15.11 µs | 15.28 µs | 1.007 | 0.986 to 1.022 | small |
| match/iter/prefilter/separator-digit | 768.72 µs | 771.10 µs | 1.007 | 0.997 to 1.010 | small |
| compile/full/backreference | 20.78 µs | 20.80 µs | 1.007 | 0.988 to 1.010 | small |
| match/iter/run/17 | 53.62 µs | 53.83 µs | 1.007 | 0.989 to 1.014 | small |
| compile/fast/optional-chain/16000 | 7.79 ms | 7.89 ms | 1.007 | 0.994 to 1.014 | small |
| match/groups/backreference/minimal | 98.92 ns | 99.30 ns | 1.006 | 0.996 to 1.013 | small |
| compile/single-walk/capture | 3.13 µs | 3.15 µs | 1.006 | 0.997 to 1.026 | small |
| compile/fast/optional-chain/1000 | 499.58 µs | 502.33 µs | 1.006 | 0.998 to 1.011 | small |
| match/whole/literal/end | 148.07 ns | 148.50 ns | 1.006 | 0.973 to 1.094 | small |
| match/groups/date/empty | 6.50 ns | 6.53 ns | 1.006 | 0.984 to 1.017 | small |
| match/first/date/4097 | 25.79 µs | 25.95 µs | 1.005 | 0.987 to 1.025 | small |
| match/groups/scanner/number | 18.73 ns | 18.82 ns | 1.005 | 0.998 to 1.042 | small |
| match/groups/scanner/quoted/4 | 28.08 ns | 28.19 ns | 1.005 | 0.996 to 1.029 | small |
| compile/fast/class | 1.36 µs | 1.36 µs | 1.005 | 0.984 to 1.013 | small |
| compile/full/grapheme | 7.00 µs | 7.01 µs | 1.004 | 0.994 to 1.007 | small |
| compile/single-walk/class | 2.04 µs | 2.05 µs | 1.004 | 0.994 to 1.019 | small |
| match/groups/date/miss | 43.66 ns | 43.49 ns | 1.004 | 0.943 to 1.041 | small |
| compile/full/capture | 19.78 µs | 19.86 µs | 1.004 | 0.989 to 1.016 | small |
| match/whole/unicode | 27.50 µs | 27.55 µs | 1.004 | 1.001 to 1.007 | small |
| compile/full/class | 20.92 µs | 21.04 µs | 1.004 | 0.978 to 1.024 | small |
| match/exists/date/bytes-16 | 65.19 ns | 65.30 ns | 1.003 | 0.996 to 1.012 | small |
| match/whole/date/hit | 81.10 ns | 81.24 ns | 1.003 | 0.994 to 1.011 | small |
| match/iter/spaces | 147.86 µs | 148.38 µs | 1.003 | 0.990 to 1.013 | small |
| compile/fast/ignore-case | 3.46 µs | 3.46 µs | 1.003 | 0.994 to 1.020 | small |
| match/exists/prefilter/5000 | 305.45 ns | 306.81 ns | 1.003 | 0.999 to 1.019 | small |
| match/groups/date/hit | 98.71 ns | 98.86 ns | 1.002 | 0.998 to 1.018 | small |
| match/iter/prefilter/digit-space/hit/32 | 752.28 µs | 753.52 µs | 1.002 | 0.999 to 1.003 | small |
| compile/fast/backreference | 5.78 µs | 5.79 µs | 1.002 | 0.990 to 1.009 | small |
| compile/fallback/late-assertion | 121.03 µs | 121.04 µs | 1.002 | 0.997 to 1.012 | small |
| match/iter/prefilter/digit-space/miss/32 | 10.81 µs | 10.83 µs | 1.002 | 0.993 to 1.007 | small |
| compile/fast/shared-ends | 42.33 µs | 42.37 µs | 1.002 | 0.995 to 1.005 | small |
| match/iter/prefilter/space-digit | 769.78 µs | 771.01 µs | 1.002 | 0.990 to 1.011 | small |
| compile/fast/lookahead | 2.01 µs | 2.01 µs | 1.002 | 0.988 to 1.010 | small |
| match/exists/loop/early | 15.25 ns | 15.27 ns | 1.001 | 0.999 to 1.007 | small |
| match/groups/grapheme | 1.91 µs | 1.96 µs | 1.001 | 0.992 to 1.110 | small |
| match/groups/scanner/newline | 18.74 ns | 18.73 ns | 1.001 | 0.995 to 1.006 | small |
| compile/full/anchored | 21.68 µs | 21.67 µs | 1.001 | 0.978 to 1.012 | small |
| match/groups/memo/hits | 2.19 ms | 2.17 ms | 1.001 | 0.986 to 1.325 | small |
| match/exists/date/hit | 84.46 ns | 84.57 ns | 1.001 | 0.995 to 1.016 | small |
| compile/full/boundaries | 599.53 µs | 600.97 µs | 1.001 | 0.996 to 1.005 | small |
| parse/tree/long-literal | 2.15 µs | 2.15 µs | 1.000 | 0.988 to 1.002 | small |
| match/exists/date/bytes-33 | 120.39 ns | 120.67 ns | 1.000 | 0.995 to 1.008 | small |
| match/iter/run/16 | 51.38 µs | 51.54 µs | 1.000 | 0.993 to 1.009 | small |
| match/iter/usual/newlines | 27.41 ns | 27.43 ns | 1.000 | 0.995 to 1.002 | small |
| compile/fast/counted | 4.33 µs | 4.35 µs | 1.000 | 0.990 to 1.023 | small |
| match/exists/loop/miss | 13.55 µs | 13.53 µs | 1.000 | 0.993 to 1.011 | small |
| match/iter/prefilter/space-capital | 430.47 µs | 430.89 µs | 1.000 | 0.995 to 1.007 | small |
| match/groups/scanner/quoted/8 | 31.15 ns | 31.18 ns | 1.000 | 0.995 to 1.004 | small |
| compile/fast/nullable-loop | 3.88 µs | 3.90 µs | 1.000 | 0.987 to 1.010 | small |
| match/exists/usual/present | 33.67 ns | 33.67 ns | 1.000 | 0.998 to 1.005 | small |
| match/exists/usual/platform | 43.77 ns | 43.82 ns | 1.000 | 0.996 to 1.005 | small |
| match/groups/usual/definition | 122.69 ns | 122.65 ns | 1.000 | 0.997 to 1.004 | small |
| match/exists/date/bytes-17 | 71.49 ns | 71.57 ns | 1.000 | 0.996 to 1.010 | small |
| match/iter/words/japanese | 502.65 µs | 502.32 µs | 1.000 | 0.995 to 1.004 | small |
| match/exists/usual/identifier | 45.95 ns | 45.94 ns | 1.000 | 0.998 to 1.001 | small |
| match/whole/literal/start | 31.42 ns | 31.40 ns | 1.000 | 0.998 to 1.003 | small |
| match/whole/ignore-case | 553.00 ns | 553.16 ns | 1.000 | 0.987 to 1.004 | small |
| match/iter/run/15 | 49.96 µs | 49.99 µs | 1.000 | 0.975 to 1.011 | small |
| match/exists/date/long-miss | 27.80 µs | 27.84 µs | 1.000 | 0.995 to 1.003 | small |
| match/groups/usual/log | 217.46 ns | 217.67 ns | 1.000 | 0.983 to 1.031 | small |
| compile/full/shared-ends | 1.39 ms | 1.39 ms | 0.999 | 0.996 to 1.006 | small |
| compile/full/lookahead | 6.12 µs | 6.12 µs | 0.999 | 0.987 to 1.026 | small |
| match/exists/date/bytes-32 | 115.44 ns | 115.49 ns | 0.999 | 0.995 to 1.005 | small |
| match/iter/prefilter/digit-space/hit/1024 | 34.13 µs | 34.04 µs | 0.999 | 0.993 to 1.001 | small |
| match/exists/prefilter/control | 1.01 µs | 1.01 µs | 0.999 | 0.997 to 1.003 | small |
| match/exists/prefilter/1000 | 132.42 ns | 132.69 ns | 0.999 | 0.984 to 1.008 | small |
| match/groups/scanner/quoted/16 | 39.82 ns | 39.77 ns | 0.999 | 0.992 to 1.002 | small |
| compile/fast/anchored | 1.56 µs | 1.56 µs | 0.999 | 0.974 to 1.028 | small |
| match/exists/prefilter/miss | 1.23 µs | 1.23 µs | 0.999 | 0.995 to 1.003 | small |
| match/whole/alternation | 1.72 µs | 1.72 µs | 0.999 | 0.997 to 1.001 | small |
| match/backward/digits | 25.87 ns | 25.83 ns | 0.999 | 0.997 to 1.004 | small |
| match/groups/at-zero | 27.20 ns | 27.18 ns | 0.999 | 0.993 to 1.004 | small |
| compile/full/unicode | 14.37 µs | 14.32 µs | 0.999 | 0.976 to 1.021 | small |
| match/exists/usual/capital | 28.67 ns | 28.63 ns | 0.999 | 0.989 to 1.000 | small |
| match/iter/words/irregular | 52.62 µs | 52.65 µs | 0.999 | 0.988 to 1.011 | small |
| match/iter/run/24 | 60.13 µs | 60.11 µs | 0.998 | 0.984 to 1.003 | small |
| match/iter/prefilter/digit-space/miss/1024 | 10.80 µs | 10.80 µs | 0.998 | 0.991 to 1.005 | small |
| match/exists/date/bytes-15 | 58.67 ns | 58.58 ns | 0.998 | 0.977 to 1.005 | small |
| compile/fallback/lookahead | 2.88 µs | 2.89 µs | 0.998 | 0.958 to 1.014 | small |
| match/groups/scanner/field | 32.20 ns | 32.05 ns | 0.998 | 0.993 to 1.000 | small |
| match/first/single-walk | 3.31 µs | 3.30 µs | 0.998 | 0.990 to 1.010 | small |
| match/iter/prefilter/space-word | 1.82 ms | 1.82 ms | 0.997 | 0.985 to 1.005 | small |
| match/exists/prefilter/100 | 95.10 ns | 94.57 ns | 0.997 | 0.963 to 1.005 | small |
| compile/fast/boundaries | 305.16 µs | 304.94 µs | 0.997 | 0.991 to 1.004 | small |
| match/groups/memo/late-hits | 13.40 ms | 13.35 ms | 0.997 | 0.988 to 1.003 | small |
| match/whole/date/miss | 42.40 ns | 42.24 ns | 0.997 | 0.993 to 1.004 | small |
| match/groups/scanner/quoted/1 | 33.13 ns | 33.05 ns | 0.997 | 0.994 to 1.005 | small |
| match/exists/usual/word | 48.47 ns | 48.36 ns | 0.997 | 0.971 to 1.003 | small |
| compile/full/counted | 16.18 µs | 16.13 µs | 0.996 | 0.991 to 1.006 | small |
| parse/light/long-literal | 2.00 µs | 2.00 µs | 0.996 | 0.978 to 1.006 | small |
| match/exists/usual/html | 16.33 ns | 16.25 ns | 0.996 | 0.992 to 1.000 | small |
| match/exists/usual/comment | 22.87 ns | 22.77 ns | 0.996 | 0.993 to 1.003 | small |
| match/groups/non-one-pass | 194.71 ns | 193.50 ns | 0.995 | 0.986 to 1.007 | small |
| compile/fallback/unicode | 4.99 µs | 4.96 µs | 0.995 | 0.987 to 1.005 | small |
| compile/fast/unicode | 3.97 µs | 3.95 µs | 0.995 | 0.989 to 1.004 | small |
| compile/fast/capture | 2.30 µs | 2.27 µs | 0.995 | 0.979 to 1.013 | small |
| match/exists/usual/blank | 49.94 ns | 49.67 ns | 0.994 | 0.983 to 1.005 | small |
| compile/fast/alternation | 759.59 ns | 751.50 ns | 0.993 | 0.980 to 1.032 | small |
| match/iter/words/russian | 472.62 µs | 468.29 µs | 0.993 | 0.986 to 1.023 | small |
| match/groups/memo/no-hits | 17.96 ms | 17.92 ms | 0.993 | 0.979 to 1.002 | small |
| compile/full/literal | 6.38 µs | 6.39 µs | 0.992 | 0.983 to 1.016 | small |
| parse/light/literal | 75.56 ns | 74.90 ns | 0.992 | 0.981 to 1.019 | small |
| compile/single-walk/anchored | 2.53 µs | 2.49 µs | 0.992 | 0.975 to 1.018 | small |
| match/groups/usual/charset | 6.56 ns | 6.47 ns | 0.992 | 0.978 to 1.001 | small |
| match/groups/scanner/spaces | 28.90 ns | 28.78 ns | 0.991 | 0.970 to 1.004 | small |
| compile/full/alternation | 18.69 µs | 18.66 µs | 0.991 | 0.980 to 1.032 | small |
| match/groups/backreference/miss | 1.42 µs | 1.41 µs | 0.990 | 0.970 to 1.003 | small |
| match/groups/backreference/long | 311.63 ns | 309.62 ns | 0.990 | 0.987 to 0.999 | small |
| match/iter/usual/separator | 218.61 ns | 216.04 ns | 0.988 | 0.985 to 1.001 | small |
| compile/single-walk/literal | 708.24 ns | 702.45 ns | 0.988 | 0.983 to 1.012 | small |
| match/exists/year | 61.77 ns | 61.27 ns | 0.987 | 0.973 to 1.005 | small |
| match/iter/spaces/irregular | 56.76 µs | 55.71 µs | 0.985 | 0.976 to 1.000 | small |
| match/whole/literal/miss | 140.41 ns | 138.12 ns | 0.982 | 0.973 to 0.988 | small |
| match/iter/run/100 | 224.85 µs | 220.08 µs | 0.979 | 0.976 to 0.980 | small |
| compile/fast/literal | 402.65 ns | 391.15 ns | 0.972 | 0.950 to 0.992 | small |
| match/iter/read-ahead/40000 | 8.52 ms | 8.28 ms | 0.971 | 0.967 to 0.975 | small |
| match/iter/read-ahead/5000 | 1.06 ms | 1.03 ms | 0.971 | 0.966 to 0.976 | small |
| match/groups/backreference/hit | 122.42 ns | 117.41 ns | 0.958 | 0.949 to 0.976 | small |
| parse/fragments/warnings/40000 | 2.37 ms | 1.27 ms | 0.537 | 0.534 to 0.538 | faster |
| parse/fragments/warnings/10000 | 589.27 µs | 315.71 µs | 0.536 | 0.534 to 0.540 | faster |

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
| parse/light/literal | 0 B | 0 B | — | 0 | 0 |
| parse/light/long-literal | 0 B | 0 B | — | 0 | 0 |
| parse/light/named | 1056 B | 1056 B | 1.000 | 1 | 1 |
| parse/tree/literal | 432 B | 432 B | 1.000 | 1 | 1 |
| parse/tree/long-literal | 864 B | 864 B | 1.000 | 1 | 1 |
| parse/tree/named | 2936 B | 2936 B | 1.000 | 3 | 3 |
| parse/fragments/warnings/10000 | 1287936 B | 20032 B | 0.016 | 12 | 1 |
| parse/fragments/warnings/40000 | 4629440 B | 80032 B | 0.017 | 14 | 1 |
