# JSpace notch: drag-to-arrange closed numbers, and configurable warning colours

Date: 2026-12-10 · Branch: `feat/jspace-bridge`

## Why

1. The closed notch arranges the JSpace numbers by a fixed rule
   (`JSpaceIndicatorLayout.wings`): network left, RAM/SSD right, CPU/GPU/power
   join the lighter wing. The user can switch numbers on and off but cannot
   choose where they sit.
2. The orange/red load colours (and the always-on yellow power / green-orange
   battery) pull the user's eye while working. They want to move the
   thresholds, pick calmer colours, or switch colouring off — per number.

## Goals

- Settings › JSpace: a one-line preview of the closed notch (left wing ·
  camera · right wing) placed directly above the "Numbers" grid. Drag a number
  to reorder it or move it across the camera to the other wing.
- Per-number warning colours (approach B below), applied everywhere the
  numbers appear: closed notch, open header, compact row, System tab.

## Non-goals

- Arranging the open-notch header (it keeps its fixed split from the
  2026-12-10 fix: CPU/GPU/network left, RAM/SSD/power right).
- Per-number colour pickers (approach C).

## Anti-goals

- Nothing changes on screen until the user touches the new settings: the
  defaults reproduce today's automatic layout and today's colours.
- The black centre must stay over the camera whatever the arrangement.

## Approaches considered

Colours:
- A. One global switch (full / red only / off). Simple, but no thresholds.
- **B. Per number: colour on/off + orange-from / red-from thresholds; one
  global orange and one global red colour; a master switch. — chosen.**
- C. B plus a colour per number. Rejected: cluttered settings for little gain.

Arrangement: the user chose free placement (either side of the camera) over
"reorder only, app balances the sides".

## Design

### Arrangement (closed notch)

- New `Defaults` key `jspaceClosedArrangement: JSpaceArrangement?`
  (`left: [JSpaceItem]`, `right: [JSpaceItem]`), items `network, ram, disk,
  cpu, gpu, power`. `nil` = automatic (today's `wings` rule) — the default.
- The arrangement always holds all six items; unticked items are skipped when
  drawing, so re-ticking one puts it back where it was. Decoding repairs a
  saved value (drops duplicates/unknowns, appends missing items to the right).
- Drawing: RAM and SSD next to each other on the same side merge into the
  existing two-row stack (`memoryAndDisk`); apart, each is a labelled column.
  Wing width stays `max(left, right)` so the camera stays centred — a lopsided
  arrangement makes the notch wider, which the preview shows.
- Preview: black notch-shaped strip, camera gap at the real closed-notch
  width, the real `JSpaceStatPieces` blocks with live values (sample values
  when JSpace isn't connected). Each item is draggable; dropping on an item
  inserts before it, dropping on empty wing space appends. The first drag
  freezes the current automatic layout into an arrangement. A "Reset to
  automatic" button sets the key back to `nil`. Unticked items are not shown.
- The closed-notch width calculation in `ContentView` (line ~249) uses the same
  wing width function so the panel sizes correctly.

### Warning colours

- New `Defaults` key `jspaceColors: JSpaceColorSettings`:
  - `enabled` (master, default on)
  - `elevatedColor`, `highColor` — RGBA, default orange / red
  - rules `cpu`, `gpu`, `ram`, `disk`: `{ on, elevated, high }`, defaults
    50/80, 50/80, 60/80, 85/92 (disk = % used)
  - `powerColors` (default on): yellow power, green/orange battery
  - decoding tolerates missing keys (like `JSpaceMetrics`).
- `JSpaceLoadLevel` level functions take thresholds from the settings;
  `high` is clamped to ≥ `elevated`. A rule that is off, or the master off,
  yields `.normal` → neutral white (System tab meters fall back to the accent
  colour, as they do for normal today). The process list's CPU tint follows
  the CPU rule.
- Settings UI under the arrangement preview / numbers grid: master toggle,
  two `ColorPicker`s, then a grid row per number: "Colour" checkbox, two
  percentage fields (stepper), plus a "Power / battery colours" checkbox.

## Left to the builder

- Exact drag/drop API (`draggable`/`dropDestination` with a `String`
  payload is expected to be enough on macOS 14+).
- Sample values for the disconnected preview.
- Unit tests for the pure parts: arrangement → blocks (merge rule, skipping
  unticked, repair), wing width, threshold levels with rules off / clamped,
  settings decoding with missing keys.
