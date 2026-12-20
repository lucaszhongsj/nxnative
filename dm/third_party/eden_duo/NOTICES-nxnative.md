# Eden Duo companion in nxnative

The `eden_duo/` tree in this directory is a copy of the Eden Duo ACNH companion
integration from AnimalDuo 1.3 (application build 3.0.76), brought up to the
Animal Crossing: New Horizons companion 1.0.1 (tag
`animal-crossing-new-horizons-1.0.1`, commit `50a087bf`): `acnh_tex.cpp/.h`
include its array-layer decode (`BntxDecodeLayer`, `BntxLayers`) and the
interface manifest and flavor files are the 1.0.1 originals without local
edits (the default 1240x1080 canvas, the 102-point dock bar, the authored
phone and DIY pages, and the 4:3 wide canvas `canvas_wide` 1440x1080 with its
`rect_alt` rectangles, exactly as the 1.0.1 package ships them). The iPhone
portrait adaptation lives in the renderer's scaling layer
(`companion_layout.h`, `EdenCompanion.swift`) only: it never rewrites the
manifest's data. The local edits kept on top of upstream are recorded in
`LOCAL_PATCHES.md`. Its own provenance,
component licenses and historical modification notices are in `NOTICES.txt`;
the exact upstream commits are in `UPSTREAM.json`.

Original component licenses:

- ACNH native module, portable C ABI headers and the data-driven interface
  renderer ported to this repository: GPL-3.0-or-later (`LICENSE-GPL-3.0.txt`).
- Apple-side host adapter, portrait layout and SwiftUI presentation
  (`companion_apple.mm`, `companion_layout.h`, `EdenCompanion.swift`,
  `ACNHCompanion.swift`): added for the companion-enabled build, supplied
  under GPL-3.0-or-later with that combined build (`NOTICES.txt:16,33-34`).
- BC decoder: MPL-2.0 (`LICENSE-MPL-2.0.txt`).
- stb_image / stb_truetype: MIT or public domain (`LICENSE-STB.txt`).
- Zstandard decompression sources, in `../zstd`: BSD (`../zstd/LICENSE`).
- The original nxnative sources keep their MIT notices.

No extracted game images are added to this source directory. All companion
pictures, names and island information come from the player's own running game
and RomFS.

A build that includes this companion is supplied with its corresponding source
and build instructions under GPL-3.0-or-later, preserving the original notices
and the licenses of its component source files. The remainder of the nxnative
source tree is MIT-licensed.
