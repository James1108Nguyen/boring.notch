# JSpace closed-notch arrangement + warning colours — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the user drag the closed-notch JSpace numbers into any order on either side of the camera, and configure (or switch off) the orange/red warning colours per number.

**Architecture:** Pure, `Codable` settings models in a new `managers/JSpaceDisplaySettings.swift` (arrangement + colour rules), stored with `Defaults`. The layout layer (`JSpaceIndicatorLayout`) turns an arrangement into wing blocks; the drawing layer (`JSpaceStatPieces`, System page) asks `JSpaceColorSettings` for tints. Settings gets a drag-and-drop preview strip and a colour section.

**Tech Stack:** Swift 5 / SwiftUI, macOS 14+, sindresorhus/Defaults, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-10-jspace-closed-arrangement-and-colors-design.md`

## Global Constraints

- Defaults reproduce today exactly: `jspaceClosedArrangement` default `nil` (= automatic `wings`), `jspaceColors` default = orange/red, thresholds CPU 50/80, GPU 50/80, RAM 60/80, disk-used 85/92, power colours on.
- Camera stays centred: both closed wings use `max(left, right)` width.
- Open-notch header layout is not changed.
- `managers/` is NOT a synchronized group: a new file there needs 4 pbxproj entries (PBXBuildFile, PBXFileReference, managers group child, Sources phase), following the `AA10JSM…` pattern with ids `AA10JSD12E7A0001` / `AA10JSD22E7A0001`. `components/Settings` and `boringNotchTests` are synchronized (no pbxproj edit).
- Verify with `nice xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Debug -derivedDataPath build build-for-testing` → `** TEST BUILD SUCCEEDED **`. Do not run XCTest (it hosts the app and once froze it) unless the user asks.
- No commits unless the user asks.

## Review Focus

1. Saved arrangement from an older/newer build with missing, duplicate or unknown items → decodes to all six items, no crash (test in Task 3).
2. RAM and SSD on the same side but not adjacent → two separate columns, not merged (Task 3).
3. Everything dragged to one side → other wing empty but same width; chin width in `ContentView` matches (Task 3 + Task 4).
4. User sets red threshold below orange → red clamps to orange, never "high before elevated" (Task 1).
5. Colour master off → no orange/red anywhere, including the System tab process list and meters (Task 2 manual check).

---

### Task 1: Colour settings model

**Files:**
- Create: `boringNotch/managers/JSpaceDisplaySettings.swift` (+ pbxproj entries)
- Test: `boringNotchTests/JSpaceDisplaySettingsTests.swift`

**Interfaces — Produces:**
- `struct JSpaceRGBA: Codable, Hashable, Sendable { var r, g, b, a: Double; init(r:g:b:a:); init(_ color: Color); var color: Color; static let orange, red }`
- `struct JSpaceThresholdRule: Codable, Hashable, Sendable { var on: Bool; var elevated: Double; var high: Double; func level(_ value: Double?) -> JSpaceLoadLevel }` — `high` treated as `max(high, elevated)`.
- `enum JSpaceColorMetric { case cpu, gpu, ram, disk }`
- `struct JSpaceColorSettings: Codable, Hashable, Sendable, Defaults.Serializable { var enabled, elevatedColor, highColor, cpu, gpu, ram, disk, powerColors; subscript(_ m: JSpaceColorMetric) -> JSpaceThresholdRule (get/set); func level(_ m: JSpaceColorMetric, _ value: Double?) -> JSpaceLoadLevel; func tint(_ m: JSpaceColorMetric, _ value: Double?) -> Color }` — `disk` value is used fraction 0…1 (×100 before the rule). Tolerant decoding (missing keys → defaults). `tint` returns `JSpaceStatPieces.neutral`-equivalent `.white.opacity(0.85)` for `.normal`.
- `Defaults.Keys.jspaceColors = Key<JSpaceColorSettings>("jspaceColors", default: .init())`

- [ ] **Step 1: Failing tests** — `testDefaultsMatchTodaysThresholds` (cpu 49→normal, 50→elevated, 80→high; ram 60/80; disk 0.85/0.92 fraction), `testRuleOffOrMasterOffIsNormal` (cpu rule off → 95 normal; enabled=false → ram 99 normal), `testHighClampsToElevated` (elevated 70, high 40 → 69 normal, 70 high), `testDecodesWithMissingKeys` (`{"enabled":false}` → enabled false, cpu.elevated 50), `testRGBARoundTrip` (`JSpaceRGBA(r:1,g:0.5,b:0,a:1)` encode/decode equal).
- [ ] **Step 2:** Build-for-testing → fails to compile (types missing).
- [ ] **Step 3:** Implement the file + pbxproj entries.
- [ ] **Step 4:** Build-for-testing → succeeds.

### Task 2: Use colour settings everywhere + Settings colour section

**Files:**
- Modify: `boringNotch/components/Notch/JSpaceNotch.swift` (`JSpaceStatPieces.block`, `ramTint`, `diskTint`, `batteryTint`, power row tint, compact row `inline`)
- Modify: `boringNotch/components/Notch/JSpaceSystemPage.swift` (meters at ~L96-113, process CPU tint ~L222)
- Modify: `boringNotch/components/Settings/Views/JSpaceSettingsView.swift` (new `colorsSection` after `notchSection`)

**Interfaces — Consumes:** Task 1. Drawing code reads `Defaults[.jspaceColors]` once per render (state updates re-render it); Settings binds with `@Default(.jspaceColors)`.

- [ ] **Step 1:** Replace every `JSpaceLoadLevel.cpu/pressure/diskUsed(...).tint` with `colors.tint(.cpu/.gpu/.ram/.disk, value)`; GPU uses `.gpu`. Power yellow / battery green-orange become neutral when `!(enabled && powerColors)`. System page meter: fill = accent when level `.normal`, else `colors.elevatedColor/highColor`.
- [ ] **Step 2:** Settings section "Warning colours": `Toggle` master; two `ColorPicker`s (Orange / Red) bound through `JSpaceRGBA`; a `Grid` with rows CPU, GPU, RAM pressure, Disk used: checkbox + two `Stepper`-backed `%` fields (step 5, range 0…100); checkbox "Power / battery colours". Rows disabled while master off.
- [ ] **Step 3:** Build-for-testing → succeeds. Relaunch; manual check: master off → no orange/red in closed notch, header, System tab.

### Task 3: Arrangement model + layout

**Files:**
- Modify: `boringNotch/managers/JSpaceDisplaySettings.swift`
- Modify: `boringNotch/components/Notch/JSpaceNotch.swift` (`JSpaceIndicatorLayout`)
- Test: `boringNotchTests/JSpaceDisplaySettingsTests.swift`

**Interfaces — Produces:**
- `enum JSpaceItem: String, Codable, CaseIterable, Sendable { case network, ram, disk, cpu, gpu, power }`
- `enum JSpaceSide: Sendable { case left, right }`
- `struct JSpaceArrangement: Codable, Hashable, Sendable, Defaults.Serializable { var left, right: [JSpaceItem]; init(left:right:) /* repairs */; func moving(_ item: JSpaceItem, to side: JSpaceSide, before: JSpaceItem?) -> JSpaceArrangement }` — repair: drop unknown (decode raw strings) and duplicates (first wins), append missing items to `right` in `allCases` order.
- `Defaults.Keys.jspaceClosedArrangement = Key<JSpaceArrangement?>("jspaceClosedArrangement", default: nil)`
- In `JSpaceIndicatorLayout`: `static func arrangement(from wings: (left: [JSpaceStatBlock], right: [JSpaceStatBlock])) -> JSpaceArrangement` (memoryAndDisk → ram, disk); `static func closedWings(_ m: JSpaceMetrics, _ a: JSpaceArrangement?) -> (left: [JSpaceStatBlock], right: [JSpaceStatBlock])` (nil → `wings(m)`; else skip unticked, adjacent ram+disk on a side → `.memoryAndDisk`); `static func closedWingWidth(_ m: JSpaceMetrics, _ a: JSpaceArrangement?) -> CGFloat`.

- [ ] **Step 1: Failing tests** — `testArrangementRepairs` (decode `{"left":["cpu","cpu","bogus"],"right":["ram"]}` → left [cpu], right [ram, network, disk, gpu, power]); `testMovingAcrossCamera` (move .network to .right before .ram); `testClosedWingsMergeOnlyAdjacentRamDisk` (right [ram, disk] → [.memoryAndDisk]; right [ram, cpu, disk] → [.ram, .cpu, .disk]); `testClosedWingsSkipUnticked`; `testNilArrangementIsAutomatic` (equals `wings(m)`); `testLopsidedWingWidth` (all on left → width = width(of: left), right empty); `testFreezeAutoLayout` (`arrangement(from: wings(JSpaceMetrics()))` → closedWings equal to auto).
- [ ] **Step 2:** Build-for-testing → fails to compile.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Build-for-testing → succeeds.

### Task 4: Closed notch uses the arrangement

**Files:**
- Modify: `boringNotch/components/Notch/JSpaceNotch.swift` (`JSpaceStatsLiveActivity`)
- Modify: `boringNotch/ContentView.swift` (~L52 add `@Default(.jspaceClosedArrangement)`, ~L249 chin width)

- [ ] **Step 1:** `JSpaceStatsLiveActivity` reads `@Default(.jspaceClosedArrangement)` and uses `closedWings` / `closedWingWidth`; `ContentView` chin width uses `closedWingWidth(jspaceClosedMetrics, jspaceClosedArrangement)`.
- [ ] **Step 2:** Build-for-testing → succeeds.

### Task 5: Settings preview strip with drag and drop

**Files:**
- Create: `boringNotch/components/Settings/Views/JSpaceArrangementPreview.swift`
- Modify: `boringNotch/components/Settings/Views/JSpaceSettingsView.swift` (insert above `metricsGrid`)

**Interfaces — Consumes:** Task 3, `JSpaceStatPieces.block`, `JSpaceManager.shared.state`.

- [ ] **Step 1:** `struct JSpaceArrangementPreview: View` — black rounded strip: left wing items (trailing-aligned), black camera gap of `vm`-independent width `164` (closed-notch width on a notched Mac; use the real screen's `closedNotchSize` helper if one is reachable from Settings), right wing items. Each visible item drawn with `JSpaceStatPieces.block` for its single-item block (`.ram`/`.disk` columns, not merged, so each is draggable), using live state or a static sample `JSpaceState`. `.draggable(item.rawValue)`; `.dropDestination(for: String.self)` on each item (insert before) and on each wing (append). First drop when arrangement is `nil` freezes `arrangement(from: wings(metrics))` then applies the move. Caption below: "Drag to reorder or move across the camera" + "Reset to automatic" button (disabled when nil).
- [ ] **Step 2:** Build-for-testing → succeeds. Relaunch app, monitor CPU ~1 min.
