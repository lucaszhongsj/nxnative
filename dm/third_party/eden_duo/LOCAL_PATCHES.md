# Local changes to the vendored Eden Duo companion

Upstream baseline: Eden Duo companion 1.0.1 (commit in `UPSTREAM.json`). This file records the
local edits kept on top of upstream, so a later upstream bump can replay them by function name
(line numbers move). Paths are under `dm/third_party/eden_duo/acnh/` unless noted; Apple-side
files (`dm/ios/Sources/EdenCompanion.swift`, `ACNHCompanion.swift`, `dm/host/companion_apple.mm`,
`dm/host/companion_layout.h`, ...) are nxnative's own adaptation layer, not vendored upstream
sources.

## Local adaptations carried from the first integration

- `acnh_bag.h`, `acnh_bag.cpp`, `acnh_bag_live.cpp`, `acnh_bag_pins.inc`: Apple write path
  (dirty save-range journal, stable permutation sort plan, expect-guarded write batches), live
  pocket-menu command focus/label reads and pins, item image recipes.
- `acnh_live.h`, `acnh_live.cpp`, `acnh_live_extra.cpp`, `acnh_live_pins.inc`: visitor
  (Land-only) save object support, network-to-resident player mapping and related pins.
- `acnh_draw.h`, `acnh_draw.cpp`, `acnh_lyt.h`, `acnh_lyt.cpp`, `acnh_ui_art.cpp`,
  `acnh_ui_pages.cpp`, `acnh_font.cpp`, `acnh_publish.cpp`: Apple Canvas rendering support
  (linear/sRGB tint and colour stages, material texture SRT, `ui/label` image recipe using the
  RomFS faces, pocket symbol fallback, home-grid icon matching, shorter Today tab date).
- `manifest.json`, `acnh_font.txt`: the 1.0.1 interface data with the local layout adaptations
  described in `NOTICES-nxnative.md`.

## Companion interaction changes on top of 1.0.1

- `Writer::Action`, `Writer::StepDrive` in `acnh_bag_live.cpp`: equipping while a tool is
  already out writes the `EquipTool`/`SetItem` stores plus the tool cursor `R+0x10` directly in
  one batch (the cursor `Op` is built in `acnh_bag_live.cpp`; upstream `BuildEquip` is
  unchanged), so no `L` press and no game tool-change action plays. Empty-handed equip keeps the
  upstream deferred-request route.
- `Writer::Sample` in `acnh_bag_live.cpp`: pocket sort uses `EffectiveId` and dense
  category/kind ranks assigned in ItemParam table order (`catalog->Items()`) instead of
  comparing CRC32 hashes; up to five non-overlapping swaps share one write batch; a temporarily
  closed gate pauses the sort instead of aborting; `bag_cancel` sets `SortWork::undo` and the
  loop unwinds applied swaps in reverse; publishes `bag.sorting`, `bag.sort.total`,
  `bag.sort.done`.
- `acnh_bag.h`: `SortKey` comment; `SortWork` adds `undo` and `done`.
- `Writer::CardCode` in `acnh_bag_live.cpp`: a sort paused by a closed gate shows that gate's
  card; a running sort shows none.
- `dm/ios/Sources/EdenCompanion.swift`, `zh-Hans.lproj/Companion.strings` (nxnative code): hide
  the sort/progress capsule under modal cards and the ring picker, add confirm/tap haptics and
  accessibility labels, and show progress/cancel while sorting (`bag.sorting` -> `bag_cancel`).

## Replaying on an upstream bump

1. Start from the new upstream tree and re-apply the edits above, matching by function name.
2. Keep `acnh_bag_pins.inc`, `acnh_live_pins.inc` and the profile's `companion.json`
   `write_builds` in sync with the game build; never run mismatched pins.
3. Rebuild and verify: syntax check of the touched module files, the companion library target
   `make -C dm/host GAME=<id> gen/<id>/companion/libcompanion.a`, `compile_check.py`, Swift
   `swiftc -typecheck`, and the companion Python tests.
4. On device: equip/swap a tool with the panel (no character hop), sort full and partial
   pockets, cancel mid-sort (order restored), interrupt with a gate (sort pauses, then resumes),
   and confirm modal cards/ring picker block the sort button.
