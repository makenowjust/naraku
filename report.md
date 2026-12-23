[65d76ef74 → bb4cea6bb](https://github.com/makenowjust/naraku/compare/65d76ef747f80774d89a8c7f37ac23c41908f5ac...bb4cea6bb5c490bf3d6fd84adc351733c869b315)

## Naraku benchmarks

Time ratio = head / base. Base = 1.000. Lower is faster. Times are medians per operation.
Cases use the median paired ratio. Groups use the geometric mean of their case ratios.

| Group (cases) | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|
| compile/fallback (5) | 0.978 | 0 | 0 |
| compile/fast (17) | 0.968 | 0 | 0 |
| compile/full (17) | 0.995 | 0 | 0 |
| compile/single-walk (6) | 0.958 | 0 | 0 |
| match/backward (1) | 0.998 | 0 | 0 |
| match/exists (24) | 1.002 | 0 | 0 |
| match/first (4) | 0.959 | 0 | 0 |
| match/groups (30) | 1.007 | 0 | 0 |
| match/iter (24) | 1.012 | 0 | 0 |
| match/whole (8) | 1.030 | 1 | 0 |
| parse/fragments (2) | 0.997 | 0 | 0 |
| parse/light (3) | 1.002 | 0 | 0 |
| parse/tree (3) | 1.001 | 0 | 0 |

| Case | Base | Head | Time ratio | Ratio interval | Result |
|---|---:|---:|---:|---:|---|
| match/whole/date/miss | 34.28 ns | 42.40 ns | 1.236 | 1.227 to 1.264 | regression |
| match/iter/read-ahead/40000 | 8.00 ms | 8.55 ms | 1.068 | 1.047 to 1.076 | slower |
| match/iter/read-ahead/5000 | 996.74 µs | 1057.86 µs | 1.060 | 1.048 to 1.066 | slower |
| match/groups/backreference/hit | 115.16 ns | 121.75 ns | 1.058 | 1.050 to 1.071 | slower |
| match/iter/prefilter/separator-digit | 726.69 µs | 768.78 µs | 1.057 | 1.053 to 1.063 | slower |
| match/iter/prefilter/space-digit | 728.69 µs | 767.76 µs | 1.053 | 1.035 to 1.059 | slower |
| match/iter/prefilter/digit-space/hit/32 | 715.43 µs | 752.21 µs | 1.051 | 1.048 to 1.059 | slower |
| match/groups/date/miss | 41.72 ns | 44.18 ns | 1.050 | 1.021 to 1.076 | slower |
| match/groups/usual/log | 209.73 ns | 219.79 ns | 1.045 | 1.029 to 1.058 | small |
| match/exists/date/miss | 40.01 ns | 41.27 ns | 1.032 | 1.012 to 1.059 | small |
| match/groups/non-one-pass | 188.75 ns | 194.26 ns | 1.029 | 1.020 to 1.044 | small |
| match/groups/date/hit | 94.12 ns | 96.55 ns | 1.026 | 1.022 to 1.027 | small |
| match/iter/prefilter/digit-space/hit/1024 | 33.28 µs | 34.12 µs | 1.025 | 1.018 to 1.036 | small |
| match/whole/literal/end | 147.60 ns | 150.67 ns | 1.022 | 1.013 to 1.026 | small |
| match/iter/run/100 | 220.94 µs | 225.76 µs | 1.021 | 1.017 to 1.027 | small |
| match/groups/usual/charset | 6.50 ns | 6.55 ns | 1.018 | 0.992 to 1.027 | small |
| match/whole/literal/miss | 140.02 ns | 141.76 ns | 1.016 | 1.007 to 1.023 | small |
| compile/single-walk/anchored | 2.53 µs | 2.56 µs | 1.013 | 0.985 to 1.027 | small |
| match/exists/prefilter/100 | 92.68 ns | 93.92 ns | 1.013 | 1.004 to 1.015 | small |
| match/groups/backreference/minimal | 97.69 ns | 99.02 ns | 1.013 | 1.007 to 1.023 | small |
| compile/fast/literal | 399.32 ns | 403.81 ns | 1.011 | 0.998 to 1.017 | small |
| match/groups/backreference/long | 310.14 ns | 312.87 ns | 1.011 | 1.005 to 1.014 | small |
| match/groups/grapheme | 1.89 µs | 1.91 µs | 1.010 | 1.003 to 1.016 | small |
| compile/full/empty-ways/4000 | 13.10 ms | 13.29 ms | 1.010 | 1.001 to 1.029 | small |
| compile/full/grapheme | 7.06 µs | 7.09 µs | 1.010 | 0.995 to 1.019 | small |
| match/exists/prefilter/5000 | 303.96 ns | 306.52 ns | 1.008 | 1.002 to 1.012 | small |
| match/exists/prefilter/1000 | 130.12 ns | 131.13 ns | 1.008 | 1.001 to 1.019 | small |
| match/groups/scanner/spaces | 28.78 ns | 28.92 ns | 1.007 | 0.986 to 1.032 | small |
| parse/light/literal | 76.04 ns | 75.88 ns | 1.006 | 0.993 to 1.063 | small |
| match/groups/scanner/quoted/1 | 33.13 ns | 33.27 ns | 1.006 | 0.993 to 1.033 | small |
| parse/tree/literal | 135.42 ns | 136.16 ns | 1.005 | 0.994 to 1.021 | small |
| match/iter/usual/separator | 218.39 ns | 218.89 ns | 1.005 | 0.999 to 1.010 | small |
| match/iter/run/15 | 50.29 µs | 50.12 µs | 1.005 | 0.978 to 1.012 | small |
| match/whole/ignore-case | 552.56 ns | 554.19 ns | 1.004 | 0.997 to 1.006 | small |
| match/iter/words/japanese | 502.41 µs | 503.20 µs | 1.003 | 0.995 to 1.010 | small |
| compile/full/empty-ways/2000 | 6.13 ms | 6.15 ms | 1.003 | 0.992 to 1.026 | small |
| match/groups/scanner/quoted/2 | 28.58 ns | 28.71 ns | 1.003 | 0.994 to 1.019 | small |
| parse/tree/long-literal | 2.15 µs | 2.15 µs | 1.003 | 0.999 to 1.007 | small |
| parse/light/named | 404.28 ns | 403.70 ns | 1.002 | 0.994 to 1.006 | small |
| match/groups/backreference/miss | 1.41 µs | 1.41 µs | 1.002 | 0.993 to 1.012 | small |
| match/exists/usual/identifier | 45.88 ns | 46.02 ns | 1.002 | 0.999 to 1.009 | small |
| compile/full/literal | 6.41 µs | 6.42 µs | 1.002 | 0.974 to 1.015 | small |
| match/iter/spaces/irregular | 56.29 µs | 56.33 µs | 1.002 | 0.992 to 1.009 | small |
| match/groups/scanner/quoted/100 | 49.93 ns | 49.98 ns | 1.002 | 0.996 to 1.005 | small |
| match/exists/date/bytes-15 | 58.71 ns | 58.70 ns | 1.002 | 0.994 to 1.007 | small |
| match/groups/usual/definition | 123.00 ns | 122.81 ns | 1.002 | 0.994 to 1.016 | small |
| match/iter/prefilter/digit-space/miss/32 | 10.83 µs | 10.82 µs | 1.001 | 0.997 to 1.004 | small |
| match/exists/usual/blank | 49.61 ns | 49.66 ns | 1.001 | 0.997 to 1.010 | small |
| compile/fast/optional-chain/16000 | 7.96 ms | 7.95 ms | 1.001 | 0.994 to 1.016 | small |
| match/exists/date/bytes-17 | 71.49 ns | 71.52 ns | 1.001 | 0.993 to 1.019 | small |
| compile/full/boundaries | 600.84 µs | 601.15 µs | 1.001 | 0.990 to 1.007 | small |
| match/iter/words/ascii | 153.70 µs | 153.52 µs | 1.001 | 0.995 to 1.007 | small |
| match/exists/date/bytes-16 | 65.43 ns | 65.43 ns | 1.001 | 0.995 to 1.010 | small |
| match/whole/unicode | 27.58 µs | 27.55 µs | 1.001 | 0.996 to 1.002 | small |
| match/groups/scanner/quoted/16 | 39.77 ns | 39.76 ns | 1.001 | 0.994 to 1.008 | small |
| match/iter/words/russian | 469.56 µs | 469.26 µs | 1.000 | 0.994 to 1.003 | small |
| match/iter/usual/newlines | 27.45 ns | 27.46 ns | 1.000 | 0.990 to 1.002 | small |
| match/exists/year | 61.53 ns | 61.40 ns | 1.000 | 0.988 to 1.016 | small |
| compile/fast/optional-chain/4000 | 1.94 ms | 1.94 ms | 1.000 | 0.993 to 1.012 | small |
| match/iter/run/24 | 60.26 µs | 60.35 µs | 1.000 | 0.996 to 1.004 | small |
| compile/fallback/late-assertion | 121.03 µs | 121.13 µs | 1.000 | 0.990 to 1.009 | small |
| match/groups/memo/no-hits | 17.88 ms | 17.96 ms | 1.000 | 0.997 to 1.008 | small |
| match/groups/scanner/quoted/32 | 49.26 ns | 49.21 ns | 1.000 | 0.997 to 1.007 | small |
| match/exists/usual/word | 48.45 ns | 48.34 ns | 1.000 | 0.991 to 1.008 | small |
| match/exists/date/bytes-33 | 120.44 ns | 120.36 ns | 1.000 | 0.995 to 1.003 | small |
| compile/fast/boundaries | 306.06 µs | 304.48 µs | 1.000 | 0.990 to 1.003 | small |
| match/exists/usual/comment | 22.75 ns | 22.76 ns | 1.000 | 0.996 to 1.001 | small |
| compile/full/shared-ends | 1.40 ms | 1.40 ms | 1.000 | 0.992 to 1.006 | small |
| match/exists/usual/capital | 28.66 ns | 28.68 ns | 1.000 | 0.997 to 1.002 | small |
| match/exists/date/bytes-32 | 115.36 ns | 115.36 ns | 0.999 | 0.994 to 1.006 | small |
| match/groups/scanner/field | 32.17 ns | 32.15 ns | 0.999 | 0.994 to 1.010 | small |
| match/exists/loop/miss | 17.56 µs | 17.49 µs | 0.999 | 0.975 to 1.010 | small |
| match/groups/at-zero | 27.20 ns | 27.19 ns | 0.999 | 0.994 to 1.007 | small |
| match/exists/usual/present | 33.75 ns | 33.66 ns | 0.999 | 0.989 to 1.001 | small |
| match/exists/loop/early | 15.28 ns | 15.26 ns | 0.999 | 0.992 to 1.002 | small |
| match/iter/prefilter/digit-space/miss/1024 | 10.85 µs | 10.84 µs | 0.999 | 0.992 to 1.006 | small |
| parse/fragments/warnings/10000 | 597.42 µs | 596.83 µs | 0.999 | 0.994 to 1.009 | small |
| match/exists/prefilter/control | 1.01 µs | 1.01 µs | 0.999 | 0.996 to 1.000 | small |
| match/groups/memo/hits | 2.17 ms | 2.17 ms | 0.998 | 0.992 to 1.005 | small |
| match/backward/digits | 25.94 ns | 25.90 ns | 0.998 | 0.992 to 1.002 | small |
| match/groups/scanner/quoted/4 | 28.21 ns | 28.19 ns | 0.998 | 0.993 to 1.004 | small |
| match/groups/memo/late-hits | 13.32 ms | 13.33 ms | 0.998 | 0.992 to 1.005 | small |
| match/whole/alternation | 1.72 µs | 1.72 µs | 0.998 | 0.994 to 1.002 | small |
| match/exists/usual/html | 16.32 ns | 16.28 ns | 0.998 | 0.993 to 1.006 | small |
| match/exists/date/hit | 84.66 ns | 84.60 ns | 0.998 | 0.985 to 1.013 | small |
| match/exists/usual/platform | 43.85 ns | 43.75 ns | 0.998 | 0.996 to 1.000 | small |
| parse/light/long-literal | 2.01 µs | 2.00 µs | 0.997 | 0.996 to 1.001 | small |
| compile/fast/optional-chain/1000 | 501.68 µs | 500.70 µs | 0.997 | 0.991 to 1.003 | small |
| match/groups/scanner/quoted/8 | 31.22 ns | 31.16 ns | 0.997 | 0.993 to 1.005 | small |
| match/exists/date/long-miss | 28.01 µs | 27.93 µs | 0.996 | 0.994 to 1.005 | small |
| match/groups/scanner/newline | 18.83 ns | 18.78 ns | 0.996 | 0.988 to 1.002 | small |
| match/exists/prefilter/miss | 1.23 µs | 1.22 µs | 0.996 | 0.990 to 1.001 | small |
| compile/full/nullable-loop | 15.20 µs | 15.18 µs | 0.996 | 0.987 to 1.007 | small |
| compile/fast/shared-ends | 42.30 µs | 42.16 µs | 0.996 | 0.986 to 1.004 | small |
| parse/fragments/warnings/40000 | 2.39 ms | 2.38 ms | 0.996 | 0.991 to 1.001 | small |
| match/groups/scanner/number | 18.85 ns | 18.78 ns | 0.996 | 0.978 to 1.002 | small |
| match/whole/literal/start | 31.48 ns | 31.37 ns | 0.996 | 0.992 to 1.002 | small |
| compile/fast/grapheme | 2.17 µs | 2.16 µs | 0.996 | 0.981 to 1.000 | small |
| match/iter/run/17 | 53.77 µs | 53.79 µs | 0.995 | 0.984 to 1.010 | small |
| match/iter/run/16 | 51.63 µs | 51.29 µs | 0.995 | 0.983 to 1.010 | small |
| parse/tree/named | 810.71 ns | 808.41 ns | 0.995 | 0.989 to 1.006 | small |
| compile/full/alternation | 18.63 µs | 18.66 µs | 0.994 | 0.977 to 1.005 | small |
| match/iter/prefilter/space-capital | 434.63 µs | 430.82 µs | 0.994 | 0.981 to 0.999 | small |
| compile/full/unicode | 14.58 µs | 14.39 µs | 0.993 | 0.977 to 1.005 | small |
| compile/fast/ignore-case | 3.48 µs | 3.48 µs | 0.993 | 0.976 to 1.009 | small |
| match/iter/spaces | 148.80 µs | 147.96 µs | 0.993 | 0.973 to 1.005 | small |
| match/iter/words/irregular | 52.89 µs | 52.44 µs | 0.992 | 0.982 to 1.001 | small |
| match/groups/capture | 67.70 ns | 67.15 ns | 0.992 | 0.956 to 1.036 | small |
| compile/full/empty-ways/1000 | 3.08 ms | 3.06 ms | 0.992 | 0.967 to 1.000 | small |
| match/whole/date/hit | 81.66 ns | 80.85 ns | 0.992 | 0.969 to 1.000 | small |
| compile/single-walk/optional | 1.32 µs | 1.31 µs | 0.991 | 0.947 to 1.000 | small |
| compile/full/anchored | 21.66 µs | 21.53 µs | 0.991 | 0.982 to 1.000 | small |
| match/groups/usual/zone | 131.17 ns | 130.08 ns | 0.990 | 0.986 to 1.007 | small |
| compile/full/counted | 16.13 µs | 16.03 µs | 0.990 | 0.985 to 1.010 | small |
| compile/full/ignore-case | 15.68 µs | 15.58 µs | 0.990 | 0.986 to 1.014 | small |
| compile/single-walk/literal | 708.41 ns | 702.41 ns | 0.989 | 0.977 to 1.006 | small |
| match/iter/run/4 | 32.55 µs | 32.11 µs | 0.989 | 0.977 to 1.008 | small |
| compile/full/backreference | 21.02 µs | 20.83 µs | 0.987 | 0.975 to 1.000 | small |
| match/groups/date/empty | 6.50 ns | 6.49 ns | 0.986 | 0.982 to 1.010 | small |
| compile/fallback/nullable-loop | 5.08 µs | 5.00 µs | 0.985 | 0.971 to 0.991 | small |
| compile/full/lookahead | 6.20 µs | 6.12 µs | 0.985 | 0.969 to 1.000 | small |
| compile/fast/nullable-loop | 3.94 µs | 3.91 µs | 0.985 | 0.963 to 0.994 | small |
| match/iter/prefilter/space-word | 1.86 ms | 1.82 ms | 0.984 | 0.980 to 0.987 | small |
| compile/full/capture | 20.05 µs | 19.81 µs | 0.984 | 0.974 to 0.996 | small |
| compile/fallback/lookahead | 2.93 µs | 2.88 µs | 0.983 | 0.978 to 0.992 | small |
| compile/full/class | 21.17 µs | 20.88 µs | 0.982 | 0.972 to 1.006 | small |
| compile/fast/anchored | 1.59 µs | 1.56 µs | 0.980 | 0.969 to 0.990 | small |
| match/groups/failed-first | 193.02 ns | 189.63 ns | 0.979 | 0.968 to 0.993 | small |
| match/first/date/4097 | 26.26 µs | 25.61 µs | 0.975 | 0.962 to 0.981 | small |
| compile/fast/lookahead | 2.05 µs | 2.00 µs | 0.974 | 0.966 to 0.988 | small |
| compile/fallback/counted | 5.74 µs | 5.58 µs | 0.973 | 0.966 to 0.984 | small |
| match/first/date/4096 | 5.89 µs | 5.71 µs | 0.970 | 0.955 to 0.982 | small |
| compile/fast/counted | 4.47 µs | 4.36 µs | 0.968 | 0.963 to 0.986 | small |
| compile/single-walk/alternation | 1.30 µs | 1.24 µs | 0.955 | 0.949 to 0.970 | small |
| compile/fast/backreference | 6.04 µs | 5.77 µs | 0.954 | 0.948 to 0.959 | small |
| match/first/backreference/named | 7.86 µs | 7.47 µs | 0.952 | 0.940 to 0.958 | small |
| compile/fallback/unicode | 5.31 µs | 5.02 µs | 0.947 | 0.938 to 0.959 | faster |
| match/first/single-walk | 3.52 µs | 3.31 µs | 0.941 | 0.935 to 0.943 | faster |
| compile/single-walk/capture | 3.37 µs | 3.17 µs | 0.936 | 0.927 to 0.949 | faster |
| compile/fast/unicode | 4.26 µs | 3.99 µs | 0.935 | 0.928 to 0.957 | faster |
| compile/fast/alternation | 816.48 ns | 763.61 ns | 0.935 | 0.926 to 0.938 | faster |
| compile/fast/capture | 2.51 µs | 2.30 µs | 0.913 | 0.904 to 0.917 | faster |
| compile/single-walk/class | 2.41 µs | 2.11 µs | 0.872 | 0.857 to 0.881 | faster |
| compile/fast/class | 1.70 µs | 1.41 µs | 0.835 | 0.812 to 0.851 | faster |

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
