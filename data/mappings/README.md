# Mapping tables

The mapping tables of coded character sets that the compat charsets use as
correct data (`tools/lib/compat_rules.rb`). They are taken from their original
sources outside Ruby, so that Naraku does not depend on Ruby's data.

| File | Source | Retrieved | SHA-256 |
|---|---|---|---|
| `JIS0208.TXT` | https://www.unicode.org/Public/MAPPINGS/OBSOLETE/EASTASIA/JIS/JIS0208.TXT | 2026-11-25T19:34Z | `1c571870457f19c97720631fa83ee491549a96ba1436da1296786a67d8632e87` |
| `JIS0201.TXT` | https://www.unicode.org/Public/MAPPINGS/OBSOLETE/EASTASIA/JIS/JIS0201.TXT | 2026-11-25T19:34Z | `3f26a4c8c083cb6303dcdfcac2b73e8119c1cc1a7da1736fc7435f6efbd037de` |
| `8859-1.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-1.TXT | 2026-11-25T19:34Z | `2a06a462bf74ae65a77b700f235ac05156ac20f4aaefe39f09cc20d50628bb5e` |
| `JIS0212.TXT` | https://www.unicode.org/Public/MAPPINGS/OBSOLETE/EASTASIA/JIS/JIS0212.TXT | 2026-11-26T02:49Z | `477820bb3055bbcc90880d788cd95607d221dc94457bae249231adecf13c12e6` |
| `CP932.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP932.TXT | 2026-11-26T02:49Z | `c9bc0b0cd42e0fbcb82a09635bb5abed86afbdd4abc9e76fa5716638217cb59f` |
| `euc-jis-2004-std.txt` | https://x0213.org/codetable/euc-jis-2004-std.txt | 2026-11-26T02:49Z | `efcf5545f25abc359796ecebededdfb13b44d3cfe4f9c82aa42e3b9aae80c281` |
| `sjis-0213-2004-std.txt` | https://x0213.org/codetable/sjis-0213-2004-std.txt | 2026-11-26T02:49Z | `0def02d3e7a05b126318338a4b71cf30d281816ef6b340c74bd3e906df1ee21a` |
| `KSX1001.TXT` | https://www.unicode.org/Public/MAPPINGS/OBSOLETE/EASTASIA/KSC/KSX1001.TXT | 2026-11-26T03:58Z | `d8d2a35206ac0ea2865f5d801c9d6717f735bf46f263a658a64a960abe59e371` |
| `CP949.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP949.TXT | 2026-11-26T03:58Z | `f57e6fef9d1ed44f445e319a8e1b879ce6b6064520ab571c341e47b892e32abc` |
| `GB2312.TXT` | https://web.archive.org/web/20030822130421id_/http://www.unicode.org:80/Public/MAPPINGS/OBSOLETE/EASTASIA/GB/GB2312.TXT (removed from unicode.org) | 2026-11-26T03:58Z | `52335c54396c41d3e04856cb6018bd600469f210556233aa9895b1f396b257ed` |
| `GB12345.TXT` (downloaded into `data/mappings/downloaded/`) | https://web.archive.org/web/20020313064201id_/http://www.unicode.org:80/Public/MAPPINGS/OBSOLETE/EASTASIA/GB/GB12345.TXT (removed from unicode.org) | 2026-11-26T03:58Z | `8631e79686e088d9c1defe68b08ec7f40f4bc725c20335db6b7714e4c0e014fa` |
| `CP936.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP936.TXT | 2026-11-26T03:58Z | `b86f601c575e9ab457380b6f7abef03c75499cc6075bdc8b4b27f3f2de74bf6a` |
| `index-gb18030.txt` | https://encoding.spec.whatwg.org/index-gb18030.txt | 2026-11-26T04:04Z | `746b3c55f1a8ec4b90b451f384437a17fd37cd51cd668456a28071a758d10784` |
| `index-gb18030-ranges.txt` | https://encoding.spec.whatwg.org/index-gb18030-ranges.txt | 2026-11-26T04:04Z | `874c6b6f6f74cf7d427ad228d5b41ddd9354fffd92a2259bf429f86e6baa7a1e` |
| `BIG5.TXT` | https://www.unicode.org/Public/MAPPINGS/OBSOLETE/EASTASIA/OTHER/BIG5.TXT | 2026-11-26T03:58Z | `d1b60c58a1d327918f1616a620162c60ad2079a229ee42a73488f186e11f3aac` |
| `CP950.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP950.TXT | 2026-11-26T03:58Z | `ed403857b05e07ecd5667c7eff6b25898cb1fefe2d06cfe718d82d631e6058b6` |
| `index-big5.txt` | https://encoding.spec.whatwg.org/index-big5.txt | 2026-11-26T04:04Z | `08e24270c8e95d998c994c03f907e972480dc01f58743e078654cc466203c8ff` |
| `uao250-b2u.txt` (downloaded into `data/mappings/downloaded/`) | https://moztw.org/docs/big5/table/uao250-b2u.txt (Big5-UAO 2.50) | 2026-11-26T04:04Z | `73e6457e39ca6d09efeaa32a7ad760d02f6fb35acd9ea0b2102114d584c37995` |
| `eucjp-ms/eucJP-0201A.txt` (downloaded into `data/mappings/downloaded/`) | https://web.archive.org/web/19981201034114id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-0201A.txt | 2026-11-26T03:22Z | `d39d1d4967278af9a53268f68621399a1744783ef4e47bb58cc0e73977cc7b57` |
| `eucjp-ms/eucJP-0208M.txt` (downloaded into `data/mappings/downloaded/`) | https://web.archive.org/web/20000915202321id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-0208M.txt | 2026-11-26T03:21Z | `e352ceb40f26dc812f41bfdc657a1e4ff3e51a25c7bf85351c8a3712e35e6d71` |
| `eucjp-ms/eucJP-0212M.txt` (downloaded into `data/mappings/downloaded/`) | https://web.archive.org/web/20000915202338id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-0212M.txt | 2026-11-26T03:21Z | `9d10055a9c74038365053067093eeef3e698d01b7a2a4b03f5525e4aeb3df6bb` |
| `eucjp-ms/eucJP-13th.txt` (downloaded into `data/mappings/downloaded/`) | https://web.archive.org/web/19981205194352id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-13th.txt | 2026-11-26T03:21Z | `d95b9841f5f295ba7001bbb89d36b7d5a3f0a8ae94704ca8d2f1f65d3c5c70e4` |
| `eucjp-ms/eucJP-udc.txt` (downloaded into `data/mappings/downloaded/`) | https://web.archive.org/web/19981205012155id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-udc.txt | 2026-11-26T03:21Z | `ee4de99424de328e648e292eefbcaaed077a7906b3a02e25635c9cc2b6e2b482` |
| `eucjp-ms/eucJP-ibmext.txt` (downloaded into `data/mappings/downloaded/`) | https://web.archive.org/web/19981201230401id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-ibmext.txt | 2026-11-26T03:21Z | `a553946b869c71a833d8c1ad55d992a8e9f1b2e1e3a75765ae0b63b7e63f3583` |
<!-- Single-byte -->
| `single_byte/8859-2.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-2.TXT | 2026-11-26T04:57Z | `020946e114335b17e7d29fe8a8449786cffed714cf409b11d0b3a375197188d1` |
| `single_byte/8859-3.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-3.TXT | 2026-11-26T04:57Z | `23b2d7815946cb1232c71a1543033afc396c750ffa19a3771662cf23e6194552` |
| `single_byte/8859-4.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-4.TXT | 2026-11-26T04:57Z | `e717699903bef2144234279a598ce39b44502942c9cc23a2ce2069a65f46b00d` |
| `single_byte/8859-5.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-5.TXT | 2026-11-26T04:57Z | `9a2efea39673f95c5daa277c46ad09a41e95f27c225270424a604d033db9bd8f` |
| `single_byte/8859-6.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-6.TXT | 2026-11-26T04:57Z | `7012241bd7143a3bf98861e497cd3cc092edebc3e063fc7d576420f22d22f11e` |
| `single_byte/8859-7.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-7.TXT | 2026-11-26T04:57Z | `94f4a1c89ba6b2e1c1f8b30676cb5d15f232dbac36ae4ad20018a65e0f3fb9a3` |
| `single_byte/8859-8.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-8.TXT | 2026-11-26T04:57Z | `cbe3205c5c6f92589d6a8673d56c51d89659ae290185457e6e2f81fee7a1ad2d` |
| `single_byte/8859-9.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-9.TXT | 2026-11-26T04:57Z | `4397082eb5cbbc299264b3b73405cc0946ec5c79328eb9de75f8a5da1ab8e712` |
| `single_byte/8859-10.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-10.TXT | 2026-11-26T04:57Z | `3441c37377c6721586255282ef4302c0ca61796674361959b3a2591f823a0e67` |
| `single_byte/8859-11.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-11.TXT | 2026-11-26T04:57Z | `a6c8891b5e43bbcf55ac356b0a31be8c8322a09fba183b7b7507e9252587bc13` |
| `single_byte/8859-13.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-13.TXT | 2026-11-26T04:57Z | `375cc8d45b331c29e5630bf5c821c85572ffba60487d4d279341bbd13f46750f` |
| `single_byte/8859-14.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-14.TXT | 2026-11-26T04:57Z | `5e72e1c79b2907504111c0965953261c4584cb984465cd88d616452c12fd3782` |
| `single_byte/8859-15.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-15.TXT | 2026-11-26T04:57Z | `bc72d7bd5be1d15bdad8e684f9ae9f573c361bb73812c3084ed1b7622a05e58f` |
| `single_byte/8859-16.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-16.TXT | 2026-11-26T04:57Z | `9164ce844b2bf3f56805c2e9ab8453cc53868757e7f75c4b8dcee7376894d55c` |
| `single_byte/CP874.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP874.TXT | 2026-11-26T04:57Z | `f45277e205ff5aa8f0625c52b04614bbd9d8836c142e9b90235748b0a9921ec9` |
| `single_byte/CP1250.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP1250.TXT | 2026-11-26T04:57Z | `e6535e3c81f4aff1a4b369c46e588a2423d6a75da341e01a6cea108c7542c19a` |
| `single_byte/CP1251.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP1251.TXT | 2026-11-26T04:57Z | `d9d491808bd7956c26ef8ed07fa63015bfab32860720e07d5bf3a64a609927ee` |
| `single_byte/CP1252.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP1252.TXT | 2026-11-26T04:57Z | `f607ae328b4dff5e9bfef725f5fff0ae23f38797f8a5b95998a0d2735c0e8fad` |
| `single_byte/CP1253.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP1253.TXT | 2026-11-26T04:57Z | `85d917854926ef09b22abefd19c7b61494e229fa391b648dc332f1fac0879ce3` |
| `single_byte/CP1254.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP1254.TXT | 2026-11-26T04:57Z | `f93569399f81abce90441793c118d2524770b58d9c5774de3233c64d88c9fca0` |
| `single_byte/CP1255.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP1255.TXT | 2026-11-26T04:57Z | `67ab4e3e7c088be41e0f230fa9c2c5b9a803395bec8027a5ee77df74432290c7` |
| `single_byte/CP1256.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP1256.TXT | 2026-11-26T04:57Z | `fd5835c5e3be668d4fa3dc3d0d3a6491795646fc9629c0892f45dd08aa72f367` |
| `single_byte/CP1257.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP1257.TXT | 2026-11-26T04:57Z | `5ac72f382ea4f64fe61854e0dae7d311583bd1dd20797697d4dce32b175a268b` |
| `single_byte/CP1258.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP1258.TXT | 2026-11-26T04:57Z | `2457d5d0fbb1d444136c579edc488d0a34474d58a36b6eb2adacba88c068df2e` |
| `single_byte/CP437.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP437.TXT | 2026-11-26T04:57Z | `6bad4dabcdf5940227c7d81fab130dcb18a77850b5d79de28b5dc4e047b0aaac` |
| `single_byte/CP737.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP737.TXT | 2026-11-26T04:57Z | `9bf9ffe61e03bdeecd68e806e12af562fd638285a8f0fbabc8fc9cd137d65fbf` |
| `single_byte/CP775.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP775.TXT | 2026-11-26T04:57Z | `3853eeb4f9bd2d760ba616dd857646efa653549d1532e7bce509f7fda65e470b` |
| `single_byte/CP850.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP850.TXT | 2026-11-26T04:57Z | `ffdcc3c1c72f1aef600a63547100ef3dc452a09ad84923d382085519751c7479` |
| `single_byte/CP852.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP852.TXT | 2026-11-26T04:57Z | `440d098e9f2b79eeacbe2bbc1814960b6554c885740615047f5b528c2947afb6` |
| `single_byte/CP855.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP855.TXT | 2026-11-26T04:57Z | `b77ca096db4ff4fb1323c33804271575ce15d778c8b983f28405438e73ca5925` |
| `single_byte/CP857.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP857.TXT | 2026-11-26T04:57Z | `6396619b918ce2fe3c366630e5652b25153bbd4bb01c8109ba8f7ed8a261658d` |
| `single_byte/CP860.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP860.TXT | 2026-11-26T04:57Z | `1b3f983eac02d9ae9fc28106f2f3476ca1e4b337c7287f1a004372e14dd11e6a` |
| `single_byte/CP861.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP861.TXT | 2026-11-26T04:57Z | `51c7f3ef5a435e69637237be2a414aef8dfc4f891365b686ff8d56b681f32074` |
| `single_byte/CP862.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP862.TXT | 2026-11-26T04:57Z | `054c7d796da8c57a437955948e156077f3cc1b85c8f240fc375150fea89b438a` |
| `single_byte/CP863.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP863.TXT | 2026-11-26T04:57Z | `f467a2a652ce3f74bb3fa86c8767dd06cbde90edfb73bf3a5541ae4cbe806d7b` |
| `single_byte/CP864.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP864.TXT | 2026-11-26T04:57Z | `113a62a7cdaba406cdf4091cf1f1e794387ee09a4d53f33b01c1178c35ec4f1b` |
| `single_byte/CP865.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP865.TXT | 2026-11-26T04:57Z | `e31eeb03a39a5fbdd5e23de60a22af4219c9987de2088386855ab20f273f470a` |
| `single_byte/CP866.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP866.TXT | 2026-11-26T04:57Z | `abcc96dd4253321eb5e542c1ece3adab10df0cc20ec5d1124a0cec22d636c924` |
| `single_byte/CP869.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/PC/CP869.TXT | 2026-11-26T04:57Z | `a98207634e459cbfe895e98a5e58c4f787283191d9cbfb977fec3207a2d85203` |
| `single_byte/KOI8-R.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MISC/KOI8-R.TXT | 2026-11-26T04:57Z | `83d73a3884a33784fc4a6b3711067ff3ea2c606b5d2e72cb326ad857d973363c` |
| `single_byte/KOI8-U.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MISC/KOI8-U.TXT | 2026-11-26T04:57Z | `854bad6ab67c3644c7b60758cff3d0f30eb54dc45a354c3e5ce470da4015f042` |
| `single_byte/APPLE-CENTEURO.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/CENTEURO.TXT | 2026-11-26T04:57Z | `5f2e262a66a7d08317555835dcc8445f4666928f13f84a19951b19b42fe0b623` |
| `single_byte/APPLE-CROATIAN.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/CROATIAN.TXT | 2026-11-26T04:57Z | `cd3b6a79271664df7e4a935766906961bcfc6bf85cc8b9c877381a22044cf84e` |
| `single_byte/APPLE-CYRILLIC.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/CYRILLIC.TXT | 2026-11-26T04:57Z | `092ca7d0fe584b3fde176af4f2a175ceeba07b4c1a1c0b472c2016a6c92eafcc` |
| `single_byte/APPLE-GREEK.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/GREEK.TXT | 2026-11-26T04:57Z | `d57b3e0644a54f33396d53f3ca63a8483e96526de0d62be1dcd6eb40399a398e` |
| `single_byte/APPLE-ICELAND.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/ICELAND.TXT | 2026-11-26T04:57Z | `39b8d242bd0995a3b9f205273f098c1ff9bab4505a213c4e0313a700e47f26ce` |
| `single_byte/APPLE-ROMAN.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/ROMAN.TXT | 2026-11-26T04:57Z | `18e571645be895e9553ed5c842ea8f65f9c5d3c9ccb43e66e0c33a132ed0d721` |
| `single_byte/APPLE-ROMANIAN.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/ROMANIAN.TXT | 2026-11-26T04:57Z | `a05436e00507e757e8badb5d582985b3c9d765b07609c2aeae9033dcfa02f43a` |
| `single_byte/APPLE-THAI.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/THAI.TXT | 2026-11-26T04:57Z | `ab10c28e8b2b3ee72ea67eed920d67ca8cb2ee86980294769633dc5d1cc9dbd5` |
| `single_byte/APPLE-TURKISH.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/TURKISH.TXT | 2026-11-26T04:57Z | `afce027def8db108de0607a76f1aae00787a4b2c7a44f68a359d9053c50a30bf` |
| `single_byte/APPLE-UKRAINE.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/UKRAINE.TXT | 2026-11-26T04:57Z | `5a121b8f45b0a32db3df63c79deba201cd22b2f7624f240c8e4ea1e45910bb04` |
| `single_byte/ibm-720_P100-1997.ucm` | https://raw.githubusercontent.com/unicode-org/icu/main/icu4c/source/data/mappings/ibm-720_P100-1997.ucm | 2026-11-26T04:58Z | `a9baf26bb6e3d8e02f5a3b32aca9682a4bc7126cbce853c3818ba01a7bb40d3d` |
<!-- Simplified Chinese -->
| `gb18030-mapping-change-recommendations.txt` (not kept: its 18 mappings are `GB18030_2022_CHANGES` of `tools/lib/compat/simplified_chinese.rb`) | The attachment of https://www.unicode.org/L2/L2023/23003r-gb18030-recommendations.pdf (L2/23-003R, "Industry Recommendations for GB 18030 Testing & Certification", UTC, 2023-01-17; the PDF has SHA-256 `6dac3b5490be9a053c76c6cf9093eaef8da3bc37be7e48cfe64628b9d5191d8c`), extracted with `pdfdetach` | 2026-11-26T04:56Z | `771ea1b77a40a255b5eebde2890ea6c3873090b980659f596f463bdb2c318156` |
<!-- Traditional Chinese -->
| `hkscs/HKSCS2016.json` | https://www.digitalpolicy.gov.hk/open_data/ccli/HKSCS2016.json (the HKSCS-2016 open data of the Hong Kong government: https://data.gov.hk/en-data/dataset/hk-ogcio-ogcio_hp-hong-kong-supplementary-character-set-related-information) | 2026-11-26T05:00Z | `a28a3b74e469726c7df2174346e9a3992760f5842c02ac07b834529bc5b931e5` |
| `cns11643/CNS2UNICODE_Unicode_BMP.txt` | `Unicode/CNS2UNICODE_Unicode BMP.txt` of https://data.cns11643.gov.tw/opendata/MapingTables.zip (the CNS 11643 full character set open data, data.gov.tw dataset 5961; version 20261028) | 2026-11-26T05:02Z | `9f0d89dc002f0848e4ab88704b4940c5b74d9321eb4ccf1a1283d440cf73b782` |
| `cns11643/CNS2UNICODE_Unicode_2.txt` | `Unicode/CNS2UNICODE_Unicode 2.txt` of the same zip | 2026-11-26T05:02Z | `6b8964063c651d2caea30d03e1bee1e4b3df87f3ebee435ac16a4aa856020eaf` |
| `cns11643/CNS2UNICODE_Unicode_3.txt` | `Unicode/CNS2UNICODE_Unicode 3.txt` of the same zip | 2026-11-26T05:02Z | `3afc7842d2a21d6bd2de586f1b63966a92feb6541d44cfaa011f0bec8638512a` |
| `cns11643/CNS2UNICODE_Unicode_15.txt` | `Unicode/CNS2UNICODE_Unicode 15.txt` of the same zip | 2026-11-26T05:02Z | `70895f73b6605731a256b616bbb1c0c1bd51d74c105c2f108fcae0896411dbc3` |
| `cns11643/CNS_radical.txt` | `CNS_radical.txt` of https://data.cns11643.gov.tw/opendata/Properties.zip (the attribute data of the same open data; version 20261028; zip SHA-256 `d20fb0ee58a2602b2d9dc1f7a50ef573d33e8fbf52607bc9a30a4fdc3401fb76`) | 2026-11-26T05:50Z | `073e5b3df8dad11e12efaa90dd7cf1fdd8a96c86f6879c136083e2baf084b810` |
<!-- Special -->
| `JAPANESE.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/APPLE/JAPANESE.TXT (Mac OS Japanese, version c02 2005-04-05) | 2026-11-26T03:27Z | `a0443474f88dd56c8de52189b8c07c9098b77a396607afe46ed05ff1e8356af4` |
| `rfc1456.txt` | https://www.rfc-editor.org/rfc/rfc1456.txt (RFC 1456, VISCII; "Distribution of this memo is unlimited") | 2026-11-26T06:08Z | `4bd921e49d84cf4e265ae8eb201f87fbe9ea596943464605b3010b634bf6f87d` |

The tables marked "downloaded into `data/mappings/downloaded/`" are not in the
repository: the terms of `GB12345.TXT` exclude redistributing it, and the
sources of `eucjp-ms/` and `uao250-b2u.txt` state no terms.
`tools/download_mappings.rb` downloads them from the URLs above into
`data/mappings/downloaded/` (not in the repository, as `data/unicode/`) and
checks their SHA-256; `rake generate`, `rake lint` and `rake test:ruby` run it
first when a table is missing (`rake data:mappings`). The tables generated
from them are in the repository.

The copyright notices and the terms of these files, and of the files generated
from them, are in `COPYRIGHT` at the top of the repository. The files of the
WHATWG Encoding Standard are under its license (CC BY 4.0). The files of
unicode.org are under the Terms of Use of Unicode
(https://www.unicode.org/terms_of_use.html) and the notices in each file; the
tables of `VENDORS/MICSFT` and `VENDORS/APPLE` are Microsoft's and Apple's
(© Apple Computer, Inc.). The files of x0213.org are
distributed under the terms noted in each file. The files of `eucjp-ms/` are the
tables of TOG/JVC CDE/Motif Technical WG (the appendix of "日本語 EUC・シフト JIS
と UCS とのコード変換仕様", archived at
https://web.archive.org/web/19990202134611/http://www.opengroup.or.jp:80/jvc/cde/appendix.html;
the original site no longer serves them).

<!-- Traditional Chinese -->
`hkscs/HKSCS2016.json` is data of DATA.GOV.HK, from the Hong Kong Supplementary
Character Set related information of the Digital Policy Office of the Government
of the Hong Kong SAR, used under the Terms and Conditions of DATA.GOV.HK
(https://data.gov.hk/en/terms-and-conditions: commercial and non-commercial use
and redistribution, with attribution). It is used instead of the Big5 tables of
www.ccli.gov.hk (`hkscs-2008-big5-iso.txt`), whose notice allows only
non-commercial reproduction. The files of `cns11643/` are the mapping tables to
Unicode of the CNS 11643 full character set (全字庫) of the Ministry of Digital
Affairs, Taiwan, renamed without spaces (the zip's SHA-256 is
`605cadc2074cb5399bf03a268ab1f66a52384f08acb27021178c13d041cb87d2`;
Last-Modified 2026-10-27T14:33:22Z). 此開放資料依政府資料開放授權條款 (Open
Government Data License) 進行公眾釋出，使用者於遵守本條款各項規定之前提下，得利用之。
政府資料開放授權條款：https://data.gov.tw/license (version 1).

The names of the original tables do not match the names of Ruby's encodings
(e.g. WHATWG's `shift_jis` is Windows-31J). The tables for each Ruby encoding:

| Ruby encoding | Compat charset | Tables |
|---|---|---|
| US-ASCII, ASCII-8BIT | `ascii` | none (ASCII: U+0000..U+007F) |
| ISO-8859-1 | `iso_8859_1` | `8859-1.TXT` |
| Windows-31J | `windows_31j` | `CP932.TXT` (its lines without a mapping, such as the lead bytes, are not entries), and the user-defined area 0xF040..0xF9FC mapped to U+E000..U+E757 in order (windows-31j-user-defined-area-to-private-use, as Ruby's converter and Microsoft's) |
| EUC-JP | `euc_jp` | ASCII for 0x00..0x7F, the katakana part of `JIS0201.TXT` after 0x8E (SS2), `JIS0208.TXT` (its second column is the JIS code; the EUC code is it with 0x8080) for the double-byte characters, and `JIS0212.TXT` after 0x8F (SS3) for the triple-byte ones, with the alignments euc-jp-* |
| SJIS-DoCoMo, SJIS-KDDI, SJIS-SoftBank | (consistent only) | the ones of Windows-31J, with the emoji of `EmojiSources.txt` of the UCD (`data/unicode/<version>/ucd/`, downloaded by `tools/download_ucd.rb`), and the rules sjis-softbank-* (`tools/lib/compat/japanese_carriers.rb`) |
| UTF8-MAC | `unicode` (the same as UTF-8) | none (Ruby's converters differ from UTF-8's by NFD and NFC only) |
| UTF8-DoCoMo, UTF8-KDDI, UTF8-SoftBank | `unicode` (the consistent charsets are `utf8_docomo`, `utf8_kddi`, `utf8_softbank`) | the code points as themselves, but the private use characters of the carrier's emoji, mapped as their Shift_JIS codes in SJIS-DoCoMo and so on (`EmojiSources.txt`), by the carriers' lists of their emoji (utf8-docomo-emoji-private-use, utf8-kddi-emoji-private-use, utf8-softbank-emoji-private-use: below) |
| eucJP-ms | (consistent only) | ASCII for 0x00..0x7F, and the tables of eucJP-ms in the appendix: `eucJP-0201A.txt`, `eucJP-0208M.txt`, `eucJP-0212M.txt`, `eucJP-13th.txt`, `eucJP-udc.txt` and `eucJP-ibmext.txt` |
| CP51932 | (consistent only) | ASCII for 0x00..0x7F, and `CP932.TXT` in the EUC form (rows 1..94, and the katakana after SS2) |
| EUC-JIS-2004, Shift_JIS-2004 | (consistent only) | ASCII for 0x00..0x7F, and `euc-jis-2004-std.txt` or `sjis-0213-2004-std.txt` (a code mapped to a sequence has no single character), with the alignments jis-x0213-1-17-fullwidth-macron and jis-x0213-1-79-fullwidth-yen for EUC-JIS-2004 |
| Shift_JIS (the JIS flavor: 0x8160 is U+301C) | `shift_jis` | ASCII for 0x00..0x7F, the katakana part of `JIS0201.TXT` for 0xA1..0xDF, `JIS0208.TXT` (its first column is the Shift_JIS code) for the double-byte characters, and the alignments shift-jis-0x815c-em-dash and shift-jis-0x815f-fullwidth-reverse-solidus |
<!-- Korean -->
| EUC-KR | `euc_kr` | ASCII for 0x00..0x7F, and `KSX1001.TXT` (its first column is the KS X 1001 code; the EUC code is it with 0x8080), with the alignments euc-kr-0xa2e6-euro-sign and euc-kr-0xa2e7-registered-sign, and euc-kr-0xa2e8-postal-code-mark (0xA2E8 → U+327E; a character of KS X 1001:2002 that Ruby's converter lacks, see below). The rows 41 (0xC9A1..0xC9FE) and 94 (0xFEA1..0xFEFE) of KS X 1001 are the user-defined area (Co in the consistent charset) |
| CP949 | `cp949` | `CP949.TXT` (its lines without a mapping, 0x80 and the lead bytes, are not entries; the single byte 0x80 is a valid character without a mapping). The user-defined area is the one of EUC-KR. Microsoft's table has no 0xA2E8 (the postal code mark of KS X 1001:2002), so it stays unmapped (Cn) |
<!-- Single-byte -->
| ISO-8859-2..ISO-8859-16 (no 12) | `iso_8859_<n>` | `single_byte/8859-<n>.TXT` (with the C1 controls 0x80..0x9F) |
| Windows-1250..Windows-1257 | `windows_<n>` | `single_byte/CP<n>.TXT`, with the alignment windows-1255-0xca-hebrew-point-holam-haser-for-vav for Windows-1255 |
| Windows-874 | `windows_874` | `single_byte/CP874.TXT` |
| KOI8-R, KOI8-U | `koi8_r`, `koi8_u` | `single_byte/KOI8-R.TXT`, `single_byte/KOI8-U.TXT` |
| TIS-620 | `iso_8859_11` (consistent: `tis_620`) | `single_byte/8859-11.TXT` without 0x80..0xA0 (TIS 620-2533 assigns only the Thai characters 0xA1..0xFB) |
| IBM437, IBM737, IBM775, CP850, IBM852, CP852, IBM855, CP855, IBM857, IBM860..IBM866, IBM869 | `ascii` (consistent: `ibm<n>`, `cp<n>`) | `single_byte/CP<n>.TXT` (IBM852 and CP852 from `CP852.TXT`, IBM855 and CP855 from `CP855.TXT`); ASCII for 0x25 of IBM864 (`CP864.TXT` has ARABIC PERCENT SIGN), with the alignments ibm864-* |
| IBM720 | `ascii` (consistent: `ibm720`) | `single_byte/ibm-720_P100-1997.ucm` (IBM's table as distributed by ICU; unicode.org has none, and Ruby's converter was made from it): the mappings `\|0` and `\|3`, with ASCII for 0x1A, 0x1C and 0x7F (IBM exchanges these controls) |
| Windows-1258 | `ascii` (consistent: `windows_1258`) | `single_byte/CP1258.TXT` (no converter in Ruby) |
| macCentEuro, macCroatian, macCyrillic, macGreek, macIceland, macRoman, macRomania, macThai, macTurkish | `ascii` (consistent: `mac_<name>`) | `single_byte/APPLE-<NAME>.TXT` (`APPLE-ROMANIAN.TXT` for macRomania; macCentEuro and macThai have no converter in Ruby), ASCII for 0x00..0x7F (Apple's current tables; Ruby's older versions are fixed on Ruby's side) |
| macUkraine | `ascii` (consistent: `mac_ukraine`) | `single_byte/APPLE-CYRILLIC.TXT` (`APPLE-UKRAINE.TXT` has no mappings: Apple merged Mac OS Ukrainian into Mac OS Cyrillic) |
| GB1988 | `ascii` (consistent: `gb1988`) | none (ASCII; 0x80..0xFF unassigned; no converter in Ruby, and GB 1988 defines only 7 bits) |
<!-- Simplified Chinese -->
| GB2312 (EUC-CN), GB12345 | `gb2312`, `gb12345` (the CJK quirk on the EUC-KR structure, as Onigmo's EUC-KR of which Ruby's GB2312 is a replica) | ASCII for 0x00..0x7F, and `GB2312.TXT` or `GB12345.TXT` in the EUC form (the GB code + 0x8080), with the alignments gb2312-* or gb12345-* |
| GBK (CP936) | `gbk` | `CP936.TXT` (0x80 is U+20AC; its lines of the lead bytes are not entries). Ruby's GBK converter is the same table, so GBK is separate from GB18030 (whose two-byte part maps 2,149 more codes) |
| GB18030 | `gb18030` (the consistent charset is `gb18030_2022`) | GB 18030-2022 with L2/23-003 (the current edition; Ruby's converter follows GB 18030-2000): ASCII for 0x00..0x7F, `index-gb18030.txt` for the two-byte codes, with the alignment gb18030-0xa3a0-private-use; `index-gb18030-ranges.txt` for the four-byte codes of the BMP (each entry up to the next one; the pointer 7457 = 0x8135F437 is U+E7C7, as the WHATWG decoder), and the pointers 189000..1237575 for U+10000..U+10FFFF |
| (GB18030-2005, a charset component only) | `gb18030_2005` | The ones of GB18030, with the 18 two-byte codes of L2/23-003R (`GB18030_2022_CHANGES`) mapped to the private use area again ("Transcoding From Unicode Standard to GB 18030") |
<!-- Traditional Chinese -->
| Big5 | `big5` | ASCII for 0x00..0x7F, the double-byte entries of `CP950.TXT` (Ruby's converter is glibc's BIG5, which follows Microsoft's CP950), and the user-defined area 0xC6A1..0xC8FE mapped to U+F6B1..U+F848 as Microsoft's (big5-user-defined-area-c6a1-to-private-use; the user-defined area 0xFA40..0xFEFE stays unmapped) |
| CP950 | (consistent only; the compat charset is `big5`) | ASCII for 0x00..0x7F, the double-byte entries of `CP950.TXT`, and the user-defined areas 0xFA40..0xFEFE, 0xC6A1..0xC8FE mapped to U+E000.. and U+F6B1.. as Microsoft's (cp950-user-defined-area-to-private-use) |
| Big5-HKSCS | `big5_hkscs` | ASCII for 0x00..0x7F, `BIG5.TXT` without its U+FFFD lines and its range 0xC6A1..0xC8FE (uncertain in its note 1), then the characters with a Big5 code (`H-Source` `H-XXXX`) of `hkscs/HKSCS2016.json` (the current edition; Ruby's converter has HKSCS-2008), and the four codes 0x8862, 0x8864, 0x88A3, 0x88A5 mapped to sequences as the WHATWG Encoding Standard's big5 decoder |
| CP951 | (consistent only; the compat charset is `big5_hkscs`) | the ones of CP950 (from 0x8740 for the user-defined areas), where the characters of HKSCS-2001 (`hkscs-ver` up to 2001 in `hkscs/HKSCS2016.json`) whose code points are in Unicode 3.0 (ISO/IEC 10646-1:2000, by `DerivedAge.txt` of the UCD) replace the private use area (cp951-hkscs-2001-in-unicode-3-0, as Ruby's converter, ICU's `windows-950_hkscs-2001.ucm`), and the alignment cp951-hkscs-2001-mappings |
| Big5-UAO | `big5_uao` | ASCII for 0x00..0x7F, and the double-byte entries of `uao250-b2u.txt` (Big5-UAO 2.50, the current edition; Ruby's converter has 2.41) |
| EUC-TW | `euc_tw` | ASCII for 0x00..0x7F, and the planes 1..16 of `cns11643/` (plane 1 as the double bytes and as 8E A1; plane p as 8E A0+p). Ruby has no converter. The planes 17, 18, 19 and 24 of the open data are out of EUC-TW. The characters mapped to the supplementary private use area (U+F0000..) are not in Unicode yet: they have no mapping, and their properties directly (euc-tw-characters-not-in-unicode): those with a radical in `cns11643/CNS_radical.txt` are ideographs (Lo, Han, Ideographic; as U+4E00 without its block, age and Unified_Ideograph), and the radicals and components of the rows 0x2B..0x30 of plane 1 are So, Han (as the Kangxi radical U+2F00 without its block, age and Radical). The two others (1-234F, 1-2575) stay in the private use area |
<!-- Special -->
| MacJapanese | (consistent only; the compat charset is `shift_jis`) | ASCII for 0x00..0x7F (not the YEN SIGN of the table at 0x5C), `JAPANESE.TXT` for the characters of the Shift_JIS scheme (its single bytes 0x80, 0xA0 and 0xFD..0xFF are not characters of the scheme), 55 codes mapped to a sequence (52 with Apple's transcoding hints U+F860..U+F87F, 3 with COMBINING ENCLOSING CIRCLE), and the user-defined area 0xF040..0xFCFC mapped to U+E000..U+E98B in order (mac-japanese-user-defined-area-to-private-use, as the header of the table states) |
| Emacs-Mule | `emacs_mule` | no table of its own: the slots of its leading codes hold the charset components of the other encodings, as Emacs assigns them (the list below) |
| stateless-ISO-2022-JP | (consistent only; the compat charset is `emacs_mule`) | ASCII, and the JIS X 0208 of EUC-JP (`JIS0208.TXT` with the alignments euc-jp-*) after 0x92 and after 0x90 (stateless-iso-2022-jp-jisx0208-1978-as-jisx0208, as Ruby's converter to EUC-JP); the other codes are characters of Emacs-Mule (Cn) |
| stateless-ISO-2022-JP-KDDI | (consistent only; the compat charset is `emacs_mule`) | the ones of SJIS-KDDI (rows 1..84 and 92..94 of Windows-31J, and the emoji of `EmojiSources.txt`) in the JIS form after 0x92 (and JIS X 0208 after 0x90, which Ruby's converter does not convert), with the emoji at the JIS rows 85..91 (the Shift_JIS rows 107..110 are the JIS rows 85..88, and 101..103 are 89..91, by KDDI's list of the emoji (below); the codes of these rows without an emoji are Co) |

- `JIS0201.TXT`: only the katakana part (0xA1..0xDF) is used. Its Roman part
  maps 0x5C to YEN SIGN and 0x7E to OVERLINE, but in Naraku 0x00..0x7F are
  always ASCII in every charset, as Ruby's encodings treat them (they are ASCII-compatible).
- Double-byte codes of the Shift_JIS structure that `JIS0208.TXT` does not map
  are valid characters without a Unicode mapping.

Where the original tables and Ruby's converters disagree, Naraku follows Ruby's
converter by the alignments in `tools/lib/compat_rules.rb`
(`CONVERTER_ALIGNMENTS`), each with its source in Ruby's conversion tables:

| Id | Code | Original table | Ruby's converter |
|---|---|---|---|
| shift-jis-0x815c-em-dash | Shift_JIS 0x815C | U+2015 HORIZONTAL BAR | U+2014 EM DASH |
| shift-jis-0x815f-fullwidth-reverse-solidus | Shift_JIS 0x815F | U+005C REVERSE SOLIDUS | U+FF3C FULLWIDTH REVERSE SOLIDUS |
| jis-x0213-1-17-fullwidth-macron | EUC-JIS-2004 0xA1B1 | U+203E OVERLINE | U+FFE3 FULLWIDTH MACRON |
| jis-x0213-1-79-fullwidth-yen | EUC-JIS-2004 0xA1EF | U+00A5 YEN SIGN | U+FFE5 FULLWIDTH YEN SIGN |
<!-- Korean -->
| euc-kr-0xa2e6-euro-sign | EUC-KR 0xA2E6 | none (added by KS X 1001:1998) | U+20AC EURO SIGN (as CP949.TXT) |
| euc-kr-0xa2e7-registered-sign | EUC-KR 0xA2E7 | none (added by KS X 1001:1998) | U+00AE REGISTERED SIGN (as CP949.TXT) |
<!-- Single-byte -->
| windows-1255-0xca-hebrew-point-holam-haser-for-vav | Windows-1255 0xCA | none (CP1255.TXT of 1998) | U+05BA (as Microsoft's later bestfit1255.txt) |
| ibm864-0x9f-arabic-tail-fragment | IBM864 0x9F | none | U+FE73 ARABIC TAIL FRAGMENT |
| ibm864-0xa7-euro-sign | IBM864 0xA7 | none | U+20AC EURO SIGN (CCSID 864) |
<!-- Simplified Chinese -->
| gb2312-0xa1a4-middle-dot, gb12345-0xa1a4-middle-dot | GB2312, GB12345 0xA1A4 | U+30FB KATAKANA MIDDLE DOT | U+00B7 MIDDLE DOT |
| gb2312-0xa1aa-em-dash, gb12345-0xa1aa-em-dash | GB2312, GB12345 0xA1AA | U+2015 HORIZONTAL BAR | U+2014 EM DASH |
| gb12345-0xa1ac-double-vertical-line | GB12345 0xA1AC | U+2225 PARALLEL TO | U+2016 DOUBLE VERTICAL LINE |
| gb18030-0xa3a0-private-use (and gb18030-2005-, gb18030-2022-) | GB18030 0xA3A0 | U+3000 IDEOGRAPHIC SPACE (a compatibility exception of WHATWG) | U+E5E5 (as GB 18030 itself) |
<!-- Traditional Chinese -->
| cp951-hkscs-2001-mappings | CP951 0x91B5, 0x9D73, 0x9EE5, 0xC87E | U+E53B, U+EC77, U+ED64 (private use: their HKSCS-2016 characters are not in Unicode 3.0), U+4491 | U+3D1D, U+4CA4, U+47B6, U+F7EA (HKSCS-2001 in ISO/IEC 10646-1:2000) |

Where Ruby's converter is wrong (an older edition of the standard or of the
vendor's table), Naraku follows the correct data, and `rake lint:mappings`
lists the differences as ones to fix on Ruby's side, with their reasons
(`RUBY_SIDE_FIXES` in `tools/check_mappings.rb`):

| Codes | Naraku (correct data) | Ruby's converter | Reason |
|---|---|---|---|
| SJIS-DoCoMo 0xF9A7, SJIS-KDDI 0xF65A, SJIS-SoftBank 0xF961 (and 0xF061) | U+2757 (EmojiSources.txt) | U+2762 | Ruby's emoji table predates the final mapping of EmojiSources.txt |
| SJIS-KDDI 0xF3D1, SJIS-SoftBank 0xFBB0 (and 0xF6E9) | U+1F1EC U+1F1E7 (GB) | U+1F1FA U+1F1F0 (UK) | Ruby's emoji table predates the final mapping of EmojiSources.txt |
| UTF8-DoCoMo U+E702, UTF8-KDDI U+E482, UTF8-SoftBank U+E021 (the emoji of 0xF9A7 and so on) | U+2757 (EmojiSources.txt) | U+2762 | Ruby's emoji table predates the final mapping of EmojiSources.txt |
| UTF8-KDDI U+EB10, UTF8-SoftBank U+E510 (the emoji of 0xF3D1 and 0xFBB0) | U+1F1EC U+1F1E7 (GB) | U+1F1FA U+1F1F0 (UK) | Ruby's emoji table predates the final mapping of EmojiSources.txt |
<!-- Korean -->
| EUC-KR 0xA2E8 (euc-kr-0xa2e8-postal-code-mark) | U+327E CIRCLED HANGUL IEUNG U | none (not converted) | Ruby's converter lacks the postal code mark of KS X 1001:2002 |
<!-- Single-byte -->
| macCroatian, macIceland, macRoman, macRomania, macTurkish 0xBD | U+03A9 GREEK CAPITAL LETTER OMEGA | U+2126 OHM SIGN | Apple's current table (Ruby's converter: an older version of it) |
| macCroatian, macIceland, macRoman, macRomania 0xDB | U+20AC EURO SIGN (Mac OS 8.5) | U+00A4 CURRENCY SIGN | Apple's current table (Ruby's converter: an older version of it) |
| macRomania 0xAF, 0xBF, 0xDE, 0xDF | U+0218, U+0219, U+021A, U+021B (comma below) | U+015E, U+015F, U+0162, U+0163 (cedilla) | Apple's current table (Ruby's converter: an older version of it) |
| macCyrillic 0xA2, 0xB6, 0xFF | U+0490, U+0491, U+20AC (Mac OS 9.0) | U+00A2, U+2202, U+00A4 | Apple's current table (Ruby's converter: an older version of it) |
| macUkraine 0xFF | U+20AC (CYRILLIC.TXT) | U+00A4 | Apple's current table (Ruby's converter: an older version of it) |
| macGreek 0x9C, 0xFF | U+20AC, U+00AD (Mac OS 9.2.2) | U+00AD, none | Apple's current table (Ruby's converter: an older version of it) |
| macGreek 0xAF | U+00B7 MIDDLE DOT | U+0387 GREEK ANO TELEIA | Apple's current table (Ruby's converter: an older version of it) |
<!-- Simplified Chinese -->
| GB18030 0xA6D9..0xA6DF, 0xA6EC, 0xA6ED, 0xA6F3 | U+FE10..U+FE19 (GB 18030-2022) | U+E78D..U+E796 | GB 18030-2022 maps it out of the private use area (Ruby's converter: GB 18030-2000) |
| GB18030 0xFE59, 0xFE61, 0xFE66, 0xFE67, 0xFE6D, 0xFE7E, 0xFE90, 0xFEA0 | U+9FB4..U+9FBB (GB 18030-2022) | U+E81E, U+E826, U+E82B, U+E82C, U+E832, U+E843, U+E854, U+E864 | GB 18030-2022 maps it out of the private use area (Ruby's converter: GB 18030-2000) |
| GB18030 0xA8BC, 0x8135F437 | U+1E3F, U+E7C7 (GB 18030-2005) | U+E7C7, U+1E3F (GB 18030-2000) | GB 18030-2005 swapped U+1E3F and U+E7C7 (Ruby's converter: GB 18030-2000) |
<!-- Traditional Chinese -->
| Big5-HKSCS 0x8FA8, 0x91B5, 0x9D73 | U+270F0, U+2A3ED, U+9FD0 (HKSCS-2016) | U+2F9B2, U+3D1D, U+4CA4 (HKSCS-2008) | HKSCS-2016 changed the mapping (Ruby's converter: HKSCS-2008) |
| Big5-UAO 0x9841..0x984A | U+2776..U+277F (UAO 2.50) | U+278A..U+2793 (UAO 2.41) | Big5-UAO 2.50 changed the mapping (Ruby's converter: 2.41) |

Ruby's table is based on the draft WG2 N3585 (2009), not on the final WG2 N3835
(2010-04-24). The SoftBank codes in parentheses are the same emoji through
sjis-softbank-user-defined-area-as-softbank-emoji.

<!-- Korean -->
euc-kr-0xa2e8-postal-code-mark: KS X 1001:2002 added the postal code mark ㉾ at
2-72 (0xA2E8), after `KSX1001.TXT` was made. U+327E CIRCLED HANGUL IEUNG U was
added in Unicode 4.1 for it: `NamesList.txt` of the UCD annotates it as
"postal code mark" (https://www.unicode.org/Public/17.0.0/ucd/NamesList.txt),
and `DerivedAge.txt` gives 4.1. No table of the sources has it (the WHATWG
`index-euc-kr.txt` of 2024-09-18 neither), so it is one rule in
`tools/lib/compat/korean.rb`, for EUC-KR only (CP949 follows Microsoft's table).

<!-- Single-byte -->
The files of `single_byte/` come from unicode.org (`MAPPINGS/ISO8859`,
`VENDORS/MICSFT/WINDOWS`, `VENDORS/MICSFT/PC`, `VENDORS/MISC` and
`VENDORS/APPLE`; the Apple files are prefixed with `APPLE-`), except
`ibm-720_P100-1997.ucm`, which is IBM's table of code page 720 in the ICU
repository (© 2016 and later Unicode, Inc. and others, © 1995-2007 IBM;
under the Unicode License, https://www.unicode.org/copyright.html). Codes 0x00..0x7F
are ASCII in every charset. Ruby's converters do not have Apple's corporate use
characters (the Apple logo U+F8FF at 0xF0 of macRoman, macIceland, macRomania
and macTurkish and at 0xD8 of macCroatian, and U+F8A0 at 0xF5 of
macTurkish): they are characters of the tables that Ruby's converter lacks
(`NOT_IN_RUBY_CONVERTER` of `tools/lib/compat_rules.rb`).

## The slots of Emacs-Mule

<!-- Special -->

Emacs-Mule has no mapping table of its own (and no converter in Ruby): a multibyte
character is a leading code, then the code of a character set with 0x80
(`code | 0x80`). Each id (`:emacs-mule-id`: a leading code 81..99, or the
character set byte A0..FE after a private leading code) is a slot, and holds
the charset component that Emacs assigns to it. The source is Emacs 30.2 (the
same in 31.1): the `:emacs-mule-id` of each charset in
`lisp/international/mule-conf.el`, and `EMACS_MULE_LEADING_CODES` and
`emacs_mule_char` in `src/coding.c`. Emacs writes an id A0..DF after 9A,
E0..EF after 9B, F0..F4 after 9C and F5..FE after 9D, and reads a private id
of one dimension (A0..EF) after 9A or 9B, and of two dimensions (F0..FE) after
9C or 9D (as `src/encoding/scheme/next.c` reads them); each leading code of an id
is a slot of its own (`tools/lib/compat/special.rb`). Emacs's files are under
the GPL and are not used as data: only the ids and the code-spaces of its
character sets are taken from them. The files and their SHA-256:
`https://raw.githubusercontent.com/emacs-mirror/emacs/emacs-30.2/lisp/international/mule-conf.el`
(`cba998ca0de3ca70e560d45cdd7e85bb7258d72d369574883e0f7a9e9f8ede54`) and
`.../src/coding.c` (`9095235dccfe94fd7a44d39ee086beef173262297893ef1335216e9feca19984`),
retrieved 2026-11-26T04:57Z. Only the character sets with a public source
besides Emacs are connected.

Connected (`tools/lib/compat/special.rb`):

| Slot | Emacs's charset (id) | Charset component |
|---|---|---|
| 81 | latin-iso8859-1 (129) | the right-hand part of `8859-1.TXT` (A0..FF) |
| 89 | katakana-jisx0201 (137) | the katakana part of `JIS0201.TXT` (A1..DF; E0..FE unassigned) |
| 8A | latin-jisx0201 (138) | the Roman part of `JIS0201.TXT` (A1..FE: 0x5C is YEN SIGN, 0x7E is OVERLINE) |
| 90 | japanese-jisx0208-1978 (144) | JIS C 6226-1978 made from its differences: JIS X 0208 of EUC-JP with the changes of 1983 undone, as JIS X 0208:1997 (annex 2) describes them: the 39 symbols of row 2, the 32 box drawing characters of row 8 and row 84 are not in it, the 22 pairs of variants exchanged between the levels are at their places of 1978, and the 4 kanji moved to row 84 (堯 槇 遙 瑤) are at 22-38, 43-74, 45-58 and 64-86. The lists are the ones of Ken Lunde, *CJKV Information Processing* (O'Reilly, 1999), appendix Q (https://resources.oreilly.com/examples/9781565922242/tree/master/AppQ, files 78-vs-83-1..3, retrieved 2026-11-26T06:10Z) |
| 92 | japanese-jisx0208 (146) | JIS X 0208 of EUC-JP (with the alignments euc-jp-*) |
| 94 | japanese-jisx0212 (148) | JIS X 0212 of EUC-JP (`JIS0212.TXT`) |
| 97 | japanese-jisx0213-1 (151) | JIS X 0213 plane 1 of EUC-JIS-2004, without the 10 characters of 2004 (emacs-mule-jisx0213-plane-1-2000-edition: Emacs's charset is the 2000 edition; japanese-jisx0213-a has no id) |
| 9A/9B A2, A3 | vietnamese-viscii-lower, -upper (162, 163) | the small letters of VISCII (`rfc1456.txt`, Table 1, the VIQR mnemonics of Table 2 composed by the canonical compositions of the UCD) at their byte less 0x80, and their capitals at the same codes of the upper set |
| 9C/9D F2, F3, F4 | mule-unicode-2500-33ff, -e000-ffff, -0100-24ff (242..244) | Unicode U+2500..U+33FF, U+E000..U+FFFF (max-code 30015), U+0100..U+24FF (code-offset; no table) |
| 9C/9D FE | japanese-jisx0213-2 (254) | JIS X 0213 plane 2 of EUC-JIS-2004 |

Private use (Co: characters in Emacs-Mule without a meaning of a usable
standard; Emacs itself reads them as private characters above U+10FFFF): the
character sets that only Emacs defines,
chinese-sisheng (A0), ipa (A1), arabic-digit (A4), lao (A7), ethiopic (F5) and
tibetan (FC); the ones without a source besides Emacs to connect,
indian-is13194 (E1; IS 13194:1991: the Unicode Standard describes Devanagari as
isomorphic with ISCII-1988, whose layout differs from the one of 1991); and
Emacs's glyphs without Unicode, arabic-1-column (A5),
arabic-2-column (E0), indian-glyph (F0), tibetan-1-column (F1) and
indian-2-column (FB), in the code-space of each, after either leading code of
their dimension.

Not connected yet (their codes are valid characters without a mapping, Cn,
until their charset components are connected):

| Slot | Emacs's charset (id) | Charset component (family) |
|---|---|---|
| 82, 83, 84 | latin-iso8859-2, -3, -4 (130..132) | the right-hand parts of ISO-8859-2, -3, -4 (single-byte) |
| 85 | thai-tis620 (133) | the right-hand part of TIS-620 (single-byte; Emacs defines it by code-offset U+0E00) |
| 86, 87, 88 | greek-iso8859-7 (134), arabic-iso8859-6 (135), hebrew-iso8859-8 (136) | ISO-8859-7, -6, -8 (single-byte) |
| 8C, 8D, 8E, 8F | cyrillic-iso8859-5 (140), latin-iso8859-9 (141), latin-iso8859-15 (142), latin-iso8859-14 (143) | ISO-8859-5, -9, -15, -14 (single-byte) |
| 91 | chinese-gb2312 (145) | GB 2312 (simplified Chinese) |
| 93 | korean-ksc5601 (147) | KS X 1001 (Korean) |
| 95, 96 | chinese-cns11643-1, -2 (149, 150) | CNS 11643 planes 1, 2 (traditional Chinese) |
| 9C/9D F6..FA | chinese-cns11643-3..7 (246..250) | CNS 11643 planes 3..7 (traditional Chinese) |
| 98, 99 | chinese-big5-1, -2 (152, 153) | Big5 (traditional Chinese), with Emacs's division of Big5 into two 94x94 sets (to be written from a source besides Emacs) |

The ids without a character set (8B, A6, A8..DF, E2..EF, FD) are unassigned (Cn).

## The emoji of stateless-ISO-2022-JP-KDDI

<!-- Special -->

KDDI's "EZweb絵文字一覧【タイプD】" gives, for each emoji, its Shift_JIS code and
its JIS code for e-mail ("Eメール送出用JISコード"): the Shift_JIS rows 107..110
are the JIS rows 85..88, and 101..103 are 89..91, at the same cell
(checked on all of its 641 emoji). The document is not copied
here: https://web.archive.org/web/20161018040038id_/http://www.au.kddi.com/ezfactory/tec/spec/pdf/typeD.pdf
(created 2004-06-02), retrieved 2026-11-26T06:12Z, SHA-256
`6d29d0108f4631a9a5f6765c3f8b6a4f9005b48491c58f748f9df508f6bc3753`. Ruby's converter to
UTF8-KDDI puts the NEC-selected IBM extensions into the cells of row 91
without an emoji (0x7B74..0x7B7E); Naraku keeps the row for the emoji (Co),
and check_mappings lists them as to be fixed on Ruby's side.

## The emoji of the UTF-8 of the mobile carriers

<!-- Japanese -->

UTF8-DoCoMo, UTF8-KDDI and UTF8-SoftBank put each emoji at the private use
character that the carrier's list of its emoji gives with its Shift_JIS code.
`EmojiSources.txt` gives the characters by the Shift_JIS codes, so the
consistent charsets map the private use characters through these lists
(`tools/lib/compat/japanese_carriers.rb`). The documents are not copied here:

- utf8-docomo-emoji-private-use: DoCoMo's lists ("基本絵文字一覧" and
  "拡張絵文字一覧": the columns "S-JIS" and "Unicode"), whose 252 emoji are
  at the private use characters of their codes in the user-defined area of
  Windows-31J (0xF89F is U+E63E). The lists:
  https://web.archive.org/web/20111020142546id_/http://www.nttdocomo.co.jp/service/developer/make/content/pictograph/basic/index.html
  (retrieved 2026-12-04T09:13Z, SHA-256
  `2acff786bd17cec2e05d71ebdefa3cf9f8b07680197fb1c40830c40fc02442cb`) and
  https://web.archive.org/web/20111020142904id_/http://www.nttdocomo.co.jp/service/developer/make/content/pictograph/extention/index.html
  (retrieved 2026-12-04T09:14Z, SHA-256
  `337d8676cfae2e1f91b904d0a4a8b10a53503310c8d0154833064bfa34069e8b`); the
  later snapshots
  https://web.archive.org/web/20120706171901id_/http://www.nttdocomo.co.jp/service/developer/make/content/pictograph/basic/
  (2026-12-04T09:14Z, `98657d27dab27a322705e275e75640685d9dd4fb07fee8ff0fb08435dd6b9bfa`)
  and
  https://web.archive.org/web/20130903075212id_/http://www.nttdocomo.co.jp:80/service/developer/make/content/pictograph/extention/
  (2026-12-04T09:14Z, `e3a9fe71f371f7d14e71bee1b69ae7595779c05674388c3506a2bf14c18eaab9`)
  have the same codes.
- utf8-kddi-emoji-private-use: KDDI's list of the emoji (typeD.pdf, above:
  the column "Unicode"), whose 641 emoji are at U+E468..U+EB88 in 12 runs of
  Shift_JIS codes (`KDDI_PRIVATE_USE`). It is the only layout that KDDI's
  documents give (and the one of Ruby's converters). The private use
  characters of the Shift_JIS codes less 0x700 (U+EF59 for 0xF659), which
  some software uses, are in no document of KDDI, and stay Co.
- utf8-softbank-emoji-private-use: SoftBank's "ウェブコンテンツ開発ガイド
  [HTML 編]" Version 2.1.1 (Appendix A, the tables A-6..A-11 "絵文字#1..#6":
  the columns "UTF-8" and "Shift_JIS"), whose 471 emoji are at
  U+E001..U+E537 in 6 groups (`SOFTBANK_PRIVATE_USE`):
  https://web.archive.org/web/20120227071316id_/http://creation.mb.softbank.jp:80/mc/tech/doc/A-005-111-HTML_2.1.1.pdf
  (retrieved 2026-12-04T09:16Z, SHA-256
  `a0597887d10fd40cfcdb5253685128025bba24f0be6ead0f07c6b2fb001756d7`).

The emoji of a list without a character in `EmojiSources.txt` (8 of DoCoMo,
8 of KDDI, 2 of SoftBank) stay private use characters (Co), as in UTF-8.

## The slots of the other consistent charsets

<!-- Special -->

The case mapping maps to a code in the slot of the original code, or else to
the code that encoding chooses: the slots are in the order of
Ruby's converter from UTF-8. `tools/list_duplicate_codes.rb` lists the
characters of several codes of each charset.

| Charset | Slots, in the order of encoding | Source of the order |
|---|---|---|
| Windows-31J | JIS X 0208 (rows 1..8, 16..84), NEC special characters (row 13), IBM extensions (0xFA40..), NEC-selected IBM extensions (rows 89..92), user-defined area | `enc/trans/japanese_sjis.trans` (JISX0208:MS, JISX0208VDC:NEC, CP932VDC:IBM, CP932VDC:NEC_IBM, CP932UDA) |
| SJIS-DoCoMo, SJIS-KDDI, SJIS-SoftBank | NEC special characters, NEC-selected IBM extensions, IBM extensions, user-defined area, JIS X 0208 | `enc/trans/emoji_sjis_*.trans` (after the emoji: JISX0208VDC:NEC, CP932VDC:NEC_IBM, CP932VDC:IBM, CP932UDA, JISX0208:MS) |
| UTF8-DoCoMo, UTF8-KDDI, UTF8-SoftBank | the carrier's emoji, the other code points | `enc/trans/emoji.trans` (the converter from UTF-8 writes the private use character of an emoji: U+2600 is U+E63E of UTF8-DoCoMo) |
| eucJP-ms | JIS X 0208, NEC special characters (row 13), user-defined area, IBM extensions (SS3 rows 83..84), user-defined area (SS3), JIS X 0212 | `enc/trans/japanese_euc.trans` (JISX0208:MS, JISX0208VDC:NEC, JISX0208UDC, then JISX0212VDC:IBM, JISX0212UDC, JISX0212:MS) |
| stateless-ISO-2022-JP | JIS X 0208 (0x92), JIS X 0208-1978 (0x90) | `enc/trans/iso2022.trans` (eucjp_to_stateless_iso2022jp writes 0x92) |
| Emacs-Mule | each id after each leading code, by the id, the leading code Emacs writes first | no converter; Emacs's EMACS_MULE_LEADING_CODES |
