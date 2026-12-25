[73297398f → febe33f44](https://github.com/makenowjust/naraku/compare/73297398f958bb7f456f35f7b092fceb2f24c9dc...febe33f445e9d7b321e131b58f20b09a8ae24508)

## Naraku benchmarks

Time ratio = head / base. Base = 1.000. Lower is faster. Times are medians per operation.
Cases use the median paired ratio. Groups use the geometric mean of their case ratios.

| Group (cases) | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|
| compile/fallback (5) | 1.007 | 0 | 0 |
| compile/fast (17) | 1.001 | 0 | 0 |
| compile/full (17) | 0.997 | 0 | 0 |
| compile/single-walk (6) | 0.998 | 0 | 0 |
| match/backward (1) | 1.007 | 0 | 0 |
| match/exists (24) | 0.999 | 0 | 0 |
| match/first (4) | 0.998 | 0 | 0 |
| match/groups (30) | 0.998 | 0 | 0 |
| match/iter (24) | 0.960 | 0 | 0 |
| match/whole (8) | 1.000 | 0 | 0 |
| parse/fragments (2) | 1.014 | 0 | 0 |
| parse/light (3) | 1.040 | 1 | 0 |
| parse/tree (3) | 1.009 | 0 | 0 |

| Case | Base | Head | Time ratio | Ratio interval | Result |
|---|---:|---:|---:|---:|---|
| parse/light/named | 199.64 ns | 225.35 ns | 1.130 | 1.120 to 1.140 | regression |
| parse/tree/named | 431.39 ns | 451.69 ns | 1.048 | 1.034 to 1.069 | small |
| compile/fast/lookahead | 1.21 µs | 1.23 µs | 1.024 | 1.009 to 1.040 | small |
| compile/single-walk/optional | 892.26 ns | 904.53 ns | 1.023 | 1.004 to 1.042 | small |
| compile/fallback/late-assertion | 72.80 µs | 74.55 µs | 1.022 | 1.010 to 1.031 | small |
| match/iter/run/16 | 30.58 µs | 30.65 µs | 1.020 | 0.994 to 1.035 | small |
| compile/single-walk/literal | 405.26 ns | 415.36 ns | 1.019 | 0.972 to 1.048 | small |
| compile/full/empty-ways/4000 | 8.20 ms | 8.32 ms | 1.018 | 0.999 to 1.028 | small |
| match/groups/backreference/miss | 766.45 ns | 778.51 ns | 1.018 | 1.013 to 1.029 | small |
| parse/fragments/warnings/40000 | 597.88 µs | 607.18 µs | 1.017 | 0.992 to 1.045 | small |
| match/first/single-walk | 2.10 µs | 2.13 µs | 1.016 | 0.989 to 1.040 | small |
| compile/fast/alternation | 464.67 ns | 469.04 ns | 1.015 | 0.988 to 1.043 | small |
| match/groups/scanner/newline | 11.22 ns | 11.26 ns | 1.014 | 0.993 to 1.028 | small |
| match/groups/at-zero | 15.15 ns | 15.34 ns | 1.014 | 0.996 to 1.039 | small |
| match/groups/memo/no-hits | 10.39 ms | 10.56 ms | 1.014 | 0.987 to 1.037 | small |
| match/iter/read-ahead/5000 | 560.59 µs | 565.11 µs | 1.012 | 0.997 to 1.023 | small |
| parse/fragments/warnings/10000 | 149.64 µs | 151.34 µs | 1.011 | 0.987 to 1.037 | small |
| match/groups/usual/log | 102.24 ns | 103.04 ns | 1.011 | 1.004 to 1.035 | small |
| compile/fast/counted | 2.68 µs | 2.72 µs | 1.011 | 0.999 to 1.024 | small |
| match/iter/usual/newlines | 14.98 ns | 15.17 ns | 1.011 | 0.998 to 1.025 | small |
| match/exists/date/bytes-17 | 44.74 ns | 45.57 ns | 1.010 | 0.975 to 1.050 | small |
| match/whole/date/hit | 43.42 ns | 44.08 ns | 1.010 | 1.002 to 1.037 | small |
| compile/fallback/counted | 3.49 µs | 3.50 µs | 1.010 | 1.003 to 1.023 | small |
| match/exists/prefilter/5000 | 191.70 ns | 194.24 ns | 1.009 | 1.000 to 1.035 | small |
| match/exists/usual/comment | 12.11 ns | 12.33 ns | 1.009 | 0.999 to 1.029 | small |
| compile/full/class | 11.04 µs | 11.13 µs | 1.009 | 0.998 to 1.019 | small |
| match/exists/date/miss | 20.94 ns | 20.99 ns | 1.009 | 0.950 to 1.023 | small |
| match/groups/date/hit | 48.48 ns | 49.01 ns | 1.009 | 0.998 to 1.032 | small |
| match/whole/literal/start | 16.73 ns | 16.80 ns | 1.008 | 0.980 to 1.034 | small |
| match/exists/usual/word | 26.65 ns | 26.87 ns | 1.008 | 0.946 to 1.037 | small |
| match/iter/words/russian | 270.06 µs | 271.19 µs | 1.008 | 0.991 to 1.025 | small |
| match/iter/run/17 | 31.39 µs | 31.37 µs | 1.007 | 0.968 to 1.026 | small |
| match/backward/digits | 13.98 ns | 14.18 ns | 1.007 | 0.992 to 1.029 | small |
| compile/fallback/unicode | 3.20 µs | 3.21 µs | 1.007 | 0.982 to 1.016 | small |
| match/whole/literal/miss | 89.56 ns | 90.23 ns | 1.007 | 0.993 to 1.026 | small |
| compile/fast/anchored | 989.73 ns | 1004.28 ns | 1.006 | 0.991 to 1.040 | small |
| compile/fallback/lookahead | 1.77 µs | 1.78 µs | 1.006 | 0.996 to 1.033 | small |
| compile/full/empty-ways/1000 | 1.80 ms | 1.81 ms | 1.006 | 0.993 to 1.023 | small |
| match/groups/scanner/quoted/100 | 28.27 ns | 28.28 ns | 1.005 | 0.976 to 1.014 | small |
| compile/fast/optional-chain/4000 | 1.38 ms | 1.39 ms | 1.005 | 0.995 to 1.007 | small |
| match/whole/ignore-case | 405.88 ns | 407.30 ns | 1.004 | 0.982 to 1.011 | small |
| match/iter/run/100 | 143.37 µs | 144.63 µs | 1.004 | 0.994 to 1.012 | small |
| match/groups/scanner/quoted/8 | 17.73 ns | 17.80 ns | 1.004 | 0.985 to 1.018 | small |
| match/iter/spaces/irregular | 28.20 µs | 28.41 µs | 1.004 | 0.984 to 1.013 | small |
| match/iter/prefilter/digit-space/miss/1024 | 7.14 µs | 7.16 µs | 1.004 | 0.993 to 1.009 | small |
| compile/fast/optional-chain/16000 | 5.55 ms | 5.57 ms | 1.003 | 0.987 to 1.011 | small |
| match/exists/loop/miss | 7.46 µs | 7.43 µs | 1.003 | 0.985 to 1.014 | small |
| match/exists/year | 36.79 ns | 36.86 ns | 1.003 | 0.992 to 1.031 | small |
| compile/fast/boundaries | 201.77 µs | 202.74 µs | 1.003 | 0.994 to 1.013 | small |
| match/iter/usual/separator | 120.42 ns | 120.15 ns | 1.003 | 0.957 to 1.021 | small |
| match/whole/literal/end | 89.92 ns | 91.23 ns | 1.002 | 0.990 to 1.048 | small |
| match/exists/loop/early | 8.68 ns | 8.60 ns | 1.002 | 0.964 to 1.026 | small |
| match/whole/alternation | 956.31 ns | 953.22 ns | 1.002 | 0.973 to 1.024 | small |
| compile/full/anchored | 11.53 µs | 11.58 µs | 1.002 | 0.986 to 1.012 | small |
| match/whole/unicode | 20.87 µs | 20.80 µs | 1.002 | 0.987 to 1.007 | small |
| match/exists/date/bytes-16 | 39.55 ns | 39.46 ns | 1.002 | 0.991 to 1.023 | small |
| compile/full/grapheme | 4.02 µs | 4.04 µs | 1.002 | 0.993 to 1.007 | small |
| match/groups/capture | 33.89 ns | 34.08 ns | 1.002 | 0.991 to 1.025 | small |
| compile/fast/grapheme | 1.42 µs | 1.43 µs | 1.001 | 0.989 to 1.016 | small |
| match/groups/memo/hits | 1.29 ms | 1.28 ms | 1.001 | 0.987 to 1.006 | small |
| match/groups/backreference/long | 169.05 ns | 169.48 ns | 1.001 | 0.990 to 1.021 | small |
| compile/fast/unicode | 2.55 µs | 2.56 µs | 1.000 | 0.992 to 1.008 | small |
| parse/tree/long-literal | 934.33 ns | 938.30 ns | 1.000 | 0.997 to 1.016 | small |
| match/first/date/4096 | 3.54 µs | 3.53 µs | 1.000 | 0.989 to 1.013 | small |
| match/iter/run/24 | 36.71 µs | 36.82 µs | 1.000 | 0.971 to 1.026 | small |
| match/groups/non-one-pass | 104.13 ns | 104.42 ns | 0.999 | 0.988 to 1.045 | small |
| match/exists/usual/capital | 15.41 ns | 15.37 ns | 0.999 | 0.987 to 1.024 | small |
| match/groups/scanner/quoted/1 | 17.96 ns | 18.08 ns | 0.999 | 0.962 to 1.020 | small |
| compile/full/nullable-loop | 8.06 µs | 8.09 µs | 0.999 | 0.992 to 1.013 | small |
| match/exists/date/bytes-32 | 65.58 ns | 65.92 ns | 0.999 | 0.994 to 1.006 | small |
| match/exists/date/hit | 43.46 ns | 43.46 ns | 0.999 | 0.979 to 1.010 | small |
| compile/fast/nullable-loop | 2.48 µs | 2.49 µs | 0.999 | 0.979 to 1.014 | small |
| match/exists/date/long-miss | 19.68 µs | 19.62 µs | 0.998 | 0.980 to 1.007 | small |
| match/iter/words/japanese | 296.38 µs | 294.63 µs | 0.998 | 0.948 to 1.026 | small |
| match/iter/spaces | 92.18 µs | 92.77 µs | 0.998 | 0.986 to 1.080 | small |
| match/exists/usual/html | 9.65 ns | 9.62 ns | 0.998 | 0.984 to 0.999 | small |
| match/exists/prefilter/control | 714.82 ns | 709.04 ns | 0.998 | 0.989 to 1.008 | small |
| match/exists/prefilter/100 | 48.00 ns | 48.01 ns | 0.998 | 0.982 to 1.033 | small |
| parse/light/literal | 40.04 ns | 39.99 ns | 0.998 | 0.982 to 1.016 | small |
| match/exists/usual/identifier | 25.05 ns | 24.99 ns | 0.998 | 0.982 to 1.015 | small |
| match/iter/prefilter/space-capital | 246.13 µs | 245.58 µs | 0.997 | 0.980 to 1.014 | small |
| compile/fast/shared-ends | 34.83 µs | 34.82 µs | 0.997 | 0.936 to 1.060 | small |
| compile/single-walk/capture | 2.03 µs | 2.02 µs | 0.997 | 0.988 to 1.003 | small |
| match/groups/date/empty | 3.43 ns | 3.43 ns | 0.997 | 0.975 to 1.034 | small |
| compile/fast/class | 821.49 ns | 817.39 ns | 0.997 | 0.990 to 1.008 | small |
| match/exists/date/bytes-33 | 69.34 ns | 68.31 ns | 0.997 | 0.984 to 1.006 | small |
| compile/full/empty-ways/2000 | 3.68 ms | 3.66 ms | 0.997 | 0.984 to 1.011 | small |
| match/iter/prefilter/digit-space/miss/32 | 7.22 µs | 7.22 µs | 0.997 | 0.993 to 1.009 | small |
| parse/light/long-literal | 838.85 ns | 838.28 ns | 0.997 | 0.992 to 1.009 | small |
| match/groups/usual/definition | 79.31 ns | 79.57 ns | 0.996 | 0.981 to 1.022 | small |
| compile/full/shared-ends | 870.19 µs | 865.33 µs | 0.996 | 0.984 to 1.017 | small |
| match/iter/words/ascii | 97.78 µs | 97.74 µs | 0.996 | 0.982 to 1.008 | small |
| match/groups/scanner/quoted/4 | 15.80 ns | 15.59 ns | 0.996 | 0.986 to 1.010 | small |
| compile/single-walk/class | 1.29 µs | 1.29 µs | 0.995 | 0.990 to 1.005 | small |
| match/groups/scanner/field | 18.35 ns | 18.30 ns | 0.995 | 0.971 to 1.016 | small |
| match/first/date/4097 | 13.48 µs | 13.36 µs | 0.995 | 0.982 to 1.010 | small |
| compile/full/capture | 10.56 µs | 10.54 µs | 0.995 | 0.984 to 1.011 | small |
| match/groups/usual/charset | 3.60 ns | 3.58 ns | 0.995 | 0.964 to 1.011 | small |
| match/exists/usual/present | 17.74 ns | 17.59 ns | 0.994 | 0.981 to 1.012 | small |
| match/groups/date/miss | 23.30 ns | 23.03 ns | 0.994 | 0.961 to 1.024 | small |
| match/exists/usual/blank | 27.26 ns | 26.95 ns | 0.994 | 0.985 to 1.012 | small |
| compile/fallback/nullable-loop | 3.25 µs | 3.21 µs | 0.994 | 0.976 to 1.005 | small |
| match/exists/prefilter/miss | 806.12 ns | 800.87 ns | 0.993 | 0.985 to 1.011 | small |
| compile/full/counted | 8.85 µs | 8.77 µs | 0.993 | 0.982 to 1.007 | small |
| compile/fast/optional-chain/1000 | 356.14 µs | 352.39 µs | 0.993 | 0.980 to 1.008 | small |
| match/groups/scanner/quoted/2 | 15.50 ns | 15.32 ns | 0.993 | 0.937 to 1.051 | small |
| match/groups/scanner/number | 11.19 ns | 11.12 ns | 0.993 | 0.968 to 1.010 | small |
| compile/full/backreference | 11.74 µs | 11.70 µs | 0.992 | 0.976 to 1.014 | small |
| compile/full/alternation | 10.50 µs | 10.45 µs | 0.992 | 0.976 to 1.007 | small |
| compile/fast/backreference | 3.72 µs | 3.67 µs | 0.992 | 0.962 to 1.009 | small |
| match/groups/scanner/quoted/32 | 27.25 ns | 27.42 ns | 0.992 | 0.982 to 1.026 | small |
| match/groups/scanner/quoted/16 | 22.16 ns | 21.88 ns | 0.991 | 0.972 to 1.034 | small |
| compile/full/boundaries | 390.08 µs | 387.53 µs | 0.991 | 0.975 to 0.999 | small |
| compile/full/lookahead | 3.61 µs | 3.56 µs | 0.991 | 0.976 to 1.010 | small |
| match/exists/prefilter/1000 | 70.49 ns | 70.01 ns | 0.991 | 0.979 to 1.030 | small |
| match/groups/scanner/spaces | 15.69 ns | 15.66 ns | 0.991 | 0.975 to 1.006 | small |
| compile/fast/capture | 1.47 µs | 1.46 µs | 0.991 | 0.977 to 1.010 | small |
| match/groups/backreference/minimal | 49.24 ns | 49.02 ns | 0.991 | 0.975 to 1.007 | small |
| match/iter/read-ahead/40000 | 4.52 ms | 4.46 ms | 0.991 | 0.980 to 1.005 | small |
| match/groups/memo/late-hits | 8.07 ms | 7.93 ms | 0.990 | 0.978 to 0.997 | small |
| compile/full/unicode | 7.83 µs | 7.81 µs | 0.990 | 0.974 to 1.024 | small |
| compile/fast/ignore-case | 2.18 µs | 2.16 µs | 0.990 | 0.978 to 1.002 | small |
| match/groups/backreference/hit | 56.86 ns | 56.33 ns | 0.989 | 0.975 to 1.001 | small |
| compile/single-walk/anchored | 1.63 µs | 1.61 µs | 0.989 | 0.977 to 1.000 | small |
| match/iter/run/15 | 29.68 µs | 29.30 µs | 0.989 | 0.970 to 1.010 | small |
| match/exists/date/bytes-15 | 34.81 ns | 34.40 ns | 0.989 | 0.894 to 1.004 | small |
| match/groups/usual/zone | 71.15 ns | 70.15 ns | 0.987 | 0.962 to 0.998 | small |
| compile/full/ignore-case | 8.58 µs | 8.47 µs | 0.986 | 0.980 to 0.999 | small |
| match/groups/failed-first | 91.23 ns | 90.58 ns | 0.985 | 0.978 to 1.019 | small |
| match/exists/usual/platform | 26.75 ns | 26.29 ns | 0.985 | 0.971 to 1.017 | small |
| compile/full/literal | 3.80 µs | 3.75 µs | 0.984 | 0.964 to 0.992 | small |
| match/groups/grapheme | 1.07 µs | 1.05 µs | 0.984 | 0.972 to 0.997 | small |
| match/iter/words/irregular | 30.14 µs | 29.80 µs | 0.983 | 0.965 to 1.006 | small |
| compile/fast/literal | 214.10 ns | 208.33 ns | 0.983 | 0.922 to 1.024 | small |
| match/first/backreference/named | 4.67 µs | 4.61 µs | 0.983 | 0.976 to 1.003 | small |
| parse/tree/literal | 83.28 ns | 82.14 ns | 0.979 | 0.966 to 1.002 | small |
| match/iter/run/4 | 18.72 µs | 18.36 µs | 0.974 | 0.956 to 0.980 | small |
| compile/single-walk/alternation | 820.94 ns | 793.49 ns | 0.967 | 0.945 to 0.983 | small |
| match/whole/date/miss | 19.27 ns | 18.75 ns | 0.963 | 0.920 to 1.025 | small |
| match/iter/prefilter/digit-space/hit/1024 | 21.18 µs | 19.08 µs | 0.898 | 0.881 to 0.921 | faster |
| match/iter/prefilter/space-word | 1.28 ms | 1.07 ms | 0.832 | 0.823 to 0.841 | faster |
| match/iter/prefilter/space-digit | 496.57 µs | 399.21 µs | 0.800 | 0.782 to 0.826 | faster |
| match/iter/prefilter/separator-digit | 509.99 µs | 403.96 µs | 0.794 | 0.783 to 0.833 | faster |
| match/iter/prefilter/digit-space/hit/32 | 495.38 µs | 390.52 µs | 0.792 | 0.780 to 0.799 | faster |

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
