[f65306ccf → a6df02f8f](https://github.com/makenowjust/naraku/compare/f65306ccf1eae0d1ec05ca2d96e2595b397f8837...a6df02f8f8c0e8a6f65899caae5fbe202b6c6151)

## Naraku benchmarks

Time ratio = head / base. Base = 1.000. Lower is faster. Times are medians per operation.
Cases use the median paired ratio. Groups use the geometric mean of their case ratios.

| Group (cases) | Time ratio | Time regressions | Peak increases |
|---|---:|---:|---:|
| compile/fallback (5) | 0.952 | 0 | 0 |
| compile/fast (17) | 0.803 | 0 | 0 |
| compile/full (17) | 0.954 | 0 | 0 |
| compile/single-walk (6) | 0.927 | 0 | 0 |
| match/backward (1) | 1.009 | 0 | 0 |
| match/exists (24) | 0.821 | 0 | 0 |
| match/first (4) | 0.918 | 0 | 0 |
| match/groups (30) | 0.896 | 0 | 0 |
| match/iter (24) | 0.881 | 0 | 0 |
| match/whole (8) | 0.967 | 0 | 0 |
| parse/fragments (2) | 0.788 | 0 | 0 |
| parse/light (3) | 0.942 | 0 | 0 |
| parse/tree (3) | 0.936 | 0 | 0 |

| Case | Base | Head | Time ratio | Ratio interval | Result |
|---|---:|---:|---:|---:|---|
| match/groups/backreference/hit | 104.50 ns | 110.48 ns | 1.060 | 1.050 to 1.063 | slower |
| match/exists/usual/capital | 25.68 ns | 26.69 ns | 1.043 | 1.030 to 1.046 | small |
| match/exists/prefilter/100 | 82.45 ns | 83.95 ns | 1.022 | 1.003 to 1.028 | small |
| match/groups/date/empty | 4.90 ns | 5.01 ns | 1.022 | 1.006 to 1.040 | small |
| match/groups/usual/charset | 4.98 ns | 5.01 ns | 1.011 | 0.993 to 1.018 | small |
| match/groups/usual/zone | 111.47 ns | 112.54 ns | 1.010 | 0.999 to 1.015 | small |
| match/exists/usual/word | 44.46 ns | 43.52 ns | 1.009 | 0.977 to 1.023 | small |
| match/backward/digits | 21.79 ns | 22.46 ns | 1.009 | 0.949 to 1.054 | small |
| match/exists/loop/miss | 10.75 µs | 10.90 µs | 1.006 | 0.997 to 1.032 | small |
| match/groups/backreference/long | 346.38 ns | 347.71 ns | 1.003 | 0.999 to 1.008 | small |
| match/whole/ignore-case | 671.60 ns | 673.61 ns | 1.002 | 0.999 to 1.005 | small |
| match/groups/usual/definition | 117.88 ns | 117.48 ns | 1.001 | 0.985 to 1.008 | small |
| match/whole/unicode | 26.68 µs | 26.72 µs | 1.001 | 1.000 to 1.003 | small |
| match/exists/prefilter/control | 1.20 µs | 1.20 µs | 1.000 | 0.998 to 1.001 | small |
| match/groups/at-zero | 29.41 ns | 29.43 ns | 0.999 | 0.996 to 1.002 | small |
| match/exists/date/long-miss | 40.35 µs | 40.35 µs | 0.999 | 0.995 to 1.008 | small |
| match/iter/words/russian | 437.43 µs | 437.38 µs | 0.998 | 0.988 to 1.035 | small |
| match/exists/usual/identifier | 40.01 ns | 40.02 ns | 0.996 | 0.971 to 1.006 | small |
| compile/full/boundaries | 546.23 µs | 543.80 µs | 0.996 | 0.991 to 1.003 | small |
| match/whole/literal/miss | 169.12 ns | 168.35 ns | 0.995 | 0.990 to 1.000 | small |
| parse/light/long-literal | 1.42 µs | 1.41 µs | 0.995 | 0.990 to 0.999 | small |
| match/whole/literal/end | 167.13 ns | 166.14 ns | 0.995 | 0.985 to 1.001 | small |
| match/groups/grapheme | 1.87 µs | 1.85 µs | 0.994 | 0.991 to 0.996 | small |
| match/iter/words/ascii | 141.35 µs | 139.83 µs | 0.993 | 0.980 to 1.007 | small |
| compile/full/shared-ends | 1.12 ms | 1.11 ms | 0.992 | 0.983 to 0.994 | small |
| match/iter/words/japanese | 466.10 µs | 462.73 µs | 0.992 | 0.983 to 0.999 | small |
| compile/full/capture | 17.54 µs | 17.42 µs | 0.990 | 0.986 to 1.000 | small |
| compile/full/backreference | 18.48 µs | 18.38 µs | 0.989 | 0.974 to 1.001 | small |
| parse/tree/long-literal | 1.56 µs | 1.54 µs | 0.989 | 0.980 to 0.992 | small |
| compile/full/empty-ways/1000 | 2.62 ms | 2.58 ms | 0.989 | 0.979 to 0.995 | small |
| match/iter/spaces | 138.42 µs | 136.40 µs | 0.988 | 0.979 to 0.994 | small |
| match/groups/memo/late-hits | 12.47 ms | 12.31 ms | 0.986 | 0.967 to 1.000 | small |
| compile/full/nullable-loop | 13.52 µs | 13.28 µs | 0.982 | 0.978 to 0.988 | small |
| match/iter/words/irregular | 50.17 µs | 49.73 µs | 0.982 | 0.971 to 1.020 | small |
| compile/full/empty-ways/2000 | 5.60 ms | 5.51 ms | 0.982 | 0.970 to 0.994 | small |
| compile/full/class | 18.56 µs | 18.21 µs | 0.981 | 0.972 to 1.002 | small |
| match/whole/date/hit | 73.76 ns | 72.08 ns | 0.979 | 0.973 to 0.987 | small |
| match/iter/spaces/irregular | 54.22 µs | 52.74 µs | 0.978 | 0.930 to 1.016 | small |
| compile/fallback/unicode | 4.57 µs | 4.46 µs | 0.978 | 0.966 to 0.989 | small |
| match/iter/run/100 | 202.61 µs | 197.96 µs | 0.977 | 0.966 to 0.996 | small |
| compile/fast/lookahead | 1.75 µs | 1.72 µs | 0.977 | 0.953 to 1.000 | small |
| match/iter/run/15 | 46.04 µs | 44.75 µs | 0.972 | 0.937 to 0.977 | small |
| match/exists/year | 57.62 ns | 56.03 ns | 0.971 | 0.962 to 0.983 | small |
| compile/full/anchored | 19.51 µs | 18.99 µs | 0.969 | 0.961 to 0.986 | small |
| compile/full/grapheme | 6.29 µs | 6.10 µs | 0.969 | 0.956 to 0.982 | small |
| match/groups/memo/hits | 1.74 ms | 1.69 ms | 0.968 | 0.955 to 0.975 | small |
| compile/fast/grapheme | 2.03 µs | 1.96 µs | 0.968 | 0.945 to 0.984 | small |
| match/iter/prefilter/space-word | 1.76 ms | 1.70 ms | 0.967 | 0.962 to 0.970 | small |
| compile/single-walk/literal | 607.30 ns | 586.15 ns | 0.967 | 0.959 to 0.971 | small |
| parse/light/literal | 64.47 ns | 62.38 ns | 0.967 | 0.955 to 0.980 | small |
| compile/fallback/lookahead | 2.56 µs | 2.47 µs | 0.967 | 0.946 to 0.981 | small |
| match/iter/run/24 | 58.06 µs | 56.13 µs | 0.967 | 0.961 to 0.988 | small |
| match/whole/alternation | 2.12 µs | 2.05 µs | 0.965 | 0.960 to 0.967 | small |
| match/iter/run/16 | 46.61 µs | 44.98 µs | 0.964 | 0.952 to 0.979 | small |
| match/iter/run/17 | 48.00 µs | 46.11 µs | 0.963 | 0.949 to 0.980 | small |
| match/groups/memo/no-hits | 17.54 ms | 16.93 ms | 0.962 | 0.955 to 0.982 | small |
| compile/full/empty-ways/4000 | 12.77 ms | 12.23 ms | 0.962 | 0.944 to 0.977 | small |
| compile/fast/backreference | 5.41 µs | 5.20 µs | 0.961 | 0.956 to 0.964 | small |
| match/exists/usual/html | 15.89 ns | 15.29 ns | 0.961 | 0.956 to 0.970 | small |
| compile/fallback/late-assertion | 112.04 µs | 107.24 µs | 0.960 | 0.953 to 0.967 | small |
| compile/full/unicode | 13.11 µs | 12.60 µs | 0.960 | 0.955 to 0.965 | small |
| match/iter/usual/newlines | 23.56 ns | 22.53 ns | 0.959 | 0.942 to 0.963 | small |
| compile/single-walk/class | 1.85 µs | 1.77 µs | 0.959 | 0.930 to 0.965 | small |
| match/exists/loop/early | 13.64 ns | 13.06 ns | 0.958 | 0.951 to 0.968 | small |
| compile/fast/shared-ends | 38.32 µs | 36.71 µs | 0.957 | 0.951 to 0.969 | small |
| compile/fast/unicode | 3.80 µs | 3.65 µs | 0.956 | 0.940 to 0.970 | small |
| match/groups/date/miss | 37.30 ns | 35.51 ns | 0.956 | 0.944 to 0.966 | small |
| compile/fast/literal | 363.63 ns | 346.63 ns | 0.954 | 0.947 to 0.956 | small |
| match/groups/backreference/miss | 1.42 µs | 1.36 µs | 0.954 | 0.951 to 0.958 | small |
| match/first/backreference/named | 7.05 µs | 6.71 µs | 0.954 | 0.951 to 0.959 | small |
| match/groups/non-one-pass | 190.58 ns | 181.54 ns | 0.953 | 0.938 to 0.962 | small |
| match/exists/date/hit | 82.52 ns | 78.55 ns | 0.952 | 0.942 to 0.957 | small |
| compile/full/lookahead | 5.52 µs | 5.23 µs | 0.951 | 0.940 to 0.955 | small |
| match/iter/run/4 | 30.92 µs | 29.28 µs | 0.948 | 0.934 to 0.956 | faster |
| compile/single-walk/anchored | 2.32 µs | 2.21 µs | 0.948 | 0.941 to 0.959 | faster |
| match/first/date/4096 | 5.27 µs | 5.00 µs | 0.947 | 0.938 to 0.952 | faster |
| compile/full/alternation | 16.92 µs | 16.08 µs | 0.945 | 0.941 to 0.966 | faster |
| match/groups/backreference/minimal | 83.70 ns | 79.01 ns | 0.944 | 0.928 to 0.958 | faster |
| match/groups/scanner/quoted/1 | 30.32 ns | 28.58 ns | 0.942 | 0.935 to 0.948 | faster |
| compile/fast/class | 1.19 µs | 1.13 µs | 0.942 | 0.937 to 0.944 | faster |
| compile/single-walk/alternation | 1.14 µs | 1.07 µs | 0.941 | 0.935 to 0.959 | faster |
| compile/fallback/counted | 5.17 µs | 4.86 µs | 0.937 | 0.928 to 0.949 | faster |
| compile/fast/anchored | 1.35 µs | 1.27 µs | 0.937 | 0.925 to 0.945 | faster |
| parse/tree/named | 791.20 ns | 741.21 ns | 0.937 | 0.931 to 0.940 | faster |
| compile/fast/counted | 4.01 µs | 3.73 µs | 0.928 | 0.913 to 0.946 | faster |
| match/first/single-walk | 3.09 µs | 2.88 µs | 0.927 | 0.918 to 0.939 | faster |
| match/exists/usual/comment | 20.31 ns | 18.77 ns | 0.925 | 0.921 to 0.931 | faster |
| match/groups/date/hit | 87.75 ns | 81.12 ns | 0.924 | 0.919 to 0.929 | faster |
| match/exists/date/miss | 35.97 ns | 33.28 ns | 0.924 | 0.919 to 0.935 | faster |
| match/whole/literal/start | 28.79 ns | 26.49 ns | 0.923 | 0.911 to 0.928 | faster |
| match/groups/failed-first | 181.30 ns | 167.19 ns | 0.923 | 0.918 to 0.924 | faster |
| compile/full/literal | 5.65 µs | 5.21 µs | 0.923 | 0.914 to 0.930 | faster |
| compile/fallback/nullable-loop | 4.70 µs | 4.34 µs | 0.920 | 0.905 to 0.937 | faster |
| compile/fast/alternation | 697.17 ns | 638.37 ns | 0.916 | 0.909 to 0.924 | faster |
| match/groups/scanner/quoted/4 | 26.19 ns | 23.91 ns | 0.914 | 0.905 to 0.925 | faster |
| compile/single-walk/capture | 2.92 µs | 2.68 µs | 0.913 | 0.904 to 0.925 | faster |
| compile/fast/nullable-loop | 3.70 µs | 3.36 µs | 0.909 | 0.898 to 0.921 | faster |
| match/exists/prefilter/1000 | 133.85 ns | 120.89 ns | 0.904 | 0.890 to 0.909 | faster |
| match/groups/scanner/quoted/2 | 24.64 ns | 22.18 ns | 0.898 | 0.876 to 0.914 | faster |
| match/iter/prefilter/space-capital | 401.44 µs | 360.05 µs | 0.894 | 0.886 to 0.904 | faster |
| compile/fast/capture | 2.08 µs | 1.84 µs | 0.889 | 0.881 to 0.891 | faster |
| match/groups/scanner/quoted/8 | 29.73 ns | 26.34 ns | 0.886 | 0.881 to 0.895 | faster |
| parse/tree/literal | 128.11 ns | 113.26 ns | 0.885 | 0.875 to 0.927 | faster |
| match/whole/date/miss | 32.90 ns | 29.08 ns | 0.884 | 0.882 to 0.891 | faster |
| match/groups/scanner/spaces | 24.99 ns | 22.09 ns | 0.883 | 0.859 to 0.902 | faster |
| match/groups/scanner/field | 30.79 ns | 27.15 ns | 0.880 | 0.879 to 0.884 | faster |
| match/iter/prefilter/separator-digit | 697.66 µs | 612.33 µs | 0.878 | 0.875 to 0.907 | faster |
| match/iter/prefilter/space-digit | 697.22 µs | 608.53 µs | 0.873 | 0.864 to 0.879 | faster |
| compile/full/ignore-case | 14.49 µs | 12.60 µs | 0.870 | 0.865 to 0.875 | faster |
| match/exists/usual/blank | 44.51 ns | 38.63 ns | 0.870 | 0.860 to 0.879 | faster |
| parse/light/named | 396.92 ns | 345.17 ns | 0.870 | 0.862 to 0.877 | faster |
| match/iter/prefilter/digit-space/hit/32 | 681.35 µs | 592.17 µs | 0.870 | 0.862 to 0.881 | faster |
| compile/fast/ignore-case | 3.30 µs | 2.86 µs | 0.869 | 0.853 to 0.879 | faster |
| match/iter/usual/separator | 213.82 ns | 183.88 ns | 0.860 | 0.854 to 0.865 | faster |
| compile/fast/optional-chain/16000 | 6.03 ms | 5.12 ms | 0.850 | 0.840 to 0.863 | faster |
| match/iter/prefilter/digit-space/hit/1024 | 35.97 µs | 30.55 µs | 0.850 | 0.847 to 0.854 | faster |
| match/first/date/4097 | 23.36 µs | 19.85 µs | 0.848 | 0.843 to 0.854 | faster |
| compile/single-walk/optional | 1.21 µs | 1.02 µs | 0.843 | 0.826 to 0.849 | faster |
| match/groups/scanner/quoted/16 | 36.84 ns | 30.94 ns | 0.840 | 0.833 to 0.843 | faster |
| compile/fast/optional-chain/1000 | 356.01 µs | 297.44 µs | 0.835 | 0.831 to 0.842 | faster |
| compile/fast/optional-chain/4000 | 1.48 ms | 1.23 ms | 0.835 | 0.827 to 0.839 | faster |
| match/exists/usual/platform | 38.44 ns | 31.80 ns | 0.827 | 0.814 to 0.832 | faster |
| match/exists/prefilter/5000 | 372.97 ns | 304.98 ns | 0.818 | 0.817 to 0.822 | faster |
| match/groups/capture | 61.38 ns | 50.00 ns | 0.814 | 0.811 to 0.817 | faster |
| parse/fragments/warnings/40000 | 1040.67 µs | 824.19 µs | 0.790 | 0.780 to 0.800 | faster |
| compile/full/counted | 14.41 µs | 11.33 µs | 0.788 | 0.784 to 0.791 | faster |
| match/iter/prefilter/digit-space/miss/32 | 15.60 µs | 12.27 µs | 0.786 | 0.783 to 0.789 | faster |
| parse/fragments/warnings/10000 | 259.84 µs | 204.30 µs | 0.785 | 0.784 to 0.804 | faster |
| match/iter/prefilter/digit-space/miss/1024 | 15.62 µs | 12.29 µs | 0.785 | 0.778 to 0.787 | faster |
| match/groups/scanner/quoted/100 | 49.21 ns | 37.69 ns | 0.767 | 0.762 to 0.773 | faster |
| match/groups/scanner/quoted/32 | 46.14 ns | 35.10 ns | 0.761 | 0.754 to 0.769 | faster |
| match/exists/prefilter/miss | 1.75 µs | 1.31 µs | 0.752 | 0.747 to 0.754 | faster |
| match/exists/usual/present | 29.31 ns | 21.82 ns | 0.744 | 0.733 to 0.752 | faster |
| match/groups/usual/log | 181.04 ns | 132.86 ns | 0.736 | 0.728 to 0.739 | faster |
| match/exists/date/bytes-33 | 115.34 ns | 69.41 ns | 0.603 | 0.599 to 0.607 | faster |
| match/exists/date/bytes-32 | 109.97 ns | 66.18 ns | 0.602 | 0.598 to 0.604 | faster |
| match/groups/scanner/newline | 16.26 ns | 9.30 ns | 0.578 | 0.568 to 0.600 | faster |
| match/groups/scanner/number | 16.42 ns | 9.31 ns | 0.569 | 0.544 to 0.576 | faster |
| match/iter/read-ahead/5000 | 1015.36 µs | 510.53 µs | 0.502 | 0.500 to 0.505 | faster |
| match/exists/date/bytes-15 | 57.85 ns | 29.02 ns | 0.502 | 0.500 to 0.506 | faster |
| match/iter/read-ahead/40000 | 8.18 ms | 4.09 ms | 0.501 | 0.498 to 0.504 | faster |
| match/exists/date/bytes-16 | 64.43 ns | 30.08 ns | 0.466 | 0.463 to 0.485 | faster |
| match/exists/date/bytes-17 | 71.51 ns | 31.14 ns | 0.439 | 0.418 to 0.449 | faster |
| compile/fast/boundaries | 298.57 µs | 28.72 µs | 0.096 | 0.095 to 0.097 | faster |

### Naraku heap per operation

Peak is the increase in live bytes above setup during the first operation. Allocations include reallocations.

| Case | Base peak | Head peak | Peak ratio | Base allocations | Head allocations |
|---|---:|---:|---:|---:|---:|
| compile/fallback/counted | 20448 B | 20448 B | 1.000 | 10 | 10 |
| compile/fallback/late-assertion | 340086 B | 340086 B | 1.000 | 30 | 29 |
| compile/fallback/lookahead | 10715 B | 10715 B | 1.000 | 9 | 9 |
| compile/fallback/nullable-loop | 19980 B | 19980 B | 1.000 | 15 | 14 |
| compile/fallback/unicode | 19530 B | 19530 B | 1.000 | 11 | 11 |
| compile/fast/alternation | 1390 B | 1390 B | 1.000 | 3 | 3 |
| compile/fast/backreference | 18761 B | 18761 B | 1.000 | 6 | 6 |
| compile/fast/capture | 2744 B | 2744 B | 1.000 | 3 | 3 |
| compile/fast/class | 1856 B | 1856 B | 1.000 | 3 | 3 |
| compile/fast/counted | 18161 B | 18161 B | 1.000 | 6 | 6 |
| compile/fast/grapheme | 9708 B | 9708 B | 1.000 | 5 | 5 |
| compile/fast/ignore-case | 9743 B | 9743 B | 1.000 | 5 | 5 |
| compile/fast/literal | 976 B | 976 B | 1.000 | 3 | 3 |
| compile/fast/lookahead | 9473 B | 9473 B | 1.000 | 5 | 5 |
| compile/fast/nullable-loop | 18404 B | 18404 B | 1.000 | 8 | 7 |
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
| compile/full/empty-ways/4000 | 10131264 B | 10131264 B | 1.000 | 65 | 64 |
| compile/full/grapheme | 11705 B | 11705 B | 1.000 | 6 | 6 |
| compile/full/ignore-case | 26064 B | 26064 B | 1.000 | 10 | 10 |
| compile/full/literal | 11978 B | 11978 B | 1.000 | 6 | 6 |
| compile/full/lookahead | 11679 B | 11679 B | 1.000 | 6 | 6 |
| compile/full/nullable-loop | 21004 B | 21004 B | 1.000 | 8 | 8 |
| compile/full/shared-ends | 2531040 B | 2531040 B | 1.000 | 48 | 43 |
| compile/full/unicode | 26034 B | 26034 B | 1.000 | 11 | 11 |
| compile/single-walk/alternation | 2782 B | 2782 B | 1.000 | 5 | 5 |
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
| compile/fast/anchored | 3368 B | 3352 B | 0.995 | 3 | 3 |
| compile/single-walk/anchored | 5884 B | 5868 B | 0.997 | 5 | 5 |
| compile/fast/boundaries | 276117 B | 142965 B | 0.518 | 12 | 9 |
