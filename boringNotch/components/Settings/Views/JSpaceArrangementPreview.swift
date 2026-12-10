//
//  JSpaceArrangementPreview.swift
//  boringNotch
//
//  Settings › JSpace: the closed notch on one line — left wing, camera,
//  right wing — drawn with the real number blocks. Drag a number to reorder
//  it or to move it across the camera. Until the first drag the notch uses
//  the automatic layout, which is what this shows.
//

import Defaults
import SwiftUI

struct JSpaceArrangementPreview: View {
    @Default(.jspaceClosedMetrics) private var metrics
    @Default(.jspaceClosedArrangement) private var arrangement
    /// Read by the drawing code; observed so a change repaints at once.
    @Default(.jspaceColors) private var colors
    private let manager = JSpaceManager.shared
    /// The drop target under the pointer: an item, or a wing's empty space.
    @State private var target: DropTarget?
    /// Set when the last drop was refused for making the notch too wide.
    @State private var tooWide = false

    private enum DropTarget: Hashable {
        case item(JSpaceItem)
        case wing(JSpaceSide)
    }

    /// Whether the saved arrangement fits with the numbers now ticked; the
    /// notch falls back to the automatic layout when it doesn't.
    private var savedFits: Bool {
        arrangement.map { JSpaceIndicatorLayout.fits(metrics, $0, maxWingWidth: maxWing) } ?? true
    }

    /// What the notch shows: the saved arrangement, or the automatic layout frozen.
    private var shown: JSpaceArrangement {
        if let arrangement, savedFits { return arrangement }
        return JSpaceIndicatorLayout.arrangement(from: JSpaceIndicatorLayout.wings(metrics))
    }

    var body: some View {
        let wing = max(wingWidth(.left), wingWidth(.right), 24)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                wingView(.left, width: wing)
                Rectangle()
                    .fill(Color(white: 0.16))
                    .frame(width: cameraWidth, height: 22)
                    .clipShape(Capsule())
                    .overlay(Image(systemName: "camera.fill").font(.system(size: 8)).foregroundStyle(.gray))
                    .padding(.horizontal, 4)
                wingView(.right, width: wing)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(
                UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12).fill(.black))
            .frame(maxWidth: .infinity)

            HStack {
                Text(tooWide
                     ? "Too many numbers on one side: the notch would not fit. Move some across the camera."
                     : !savedFits
                     ? "Your layout is too wide with these numbers, so the notch uses the automatic one."
                     : arrangement == nil
                     ? "Automatic layout. Drag a number to reorder it or move it across the camera."
                     : "Your layout. Drag a number to reorder it or move it across the camera.")
                    .font(.caption)
                    .foregroundStyle(tooWide || !savedFits ? Color.orange : .secondary)
                Spacer(minLength: 8)
                Button("Reset to automatic") {
                    tooWide = false
                    withAnimation(.smooth) { arrangement = nil }
                }
                .disabled(arrangement == nil)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }

    /// The camera gap, scaled down so a wide arrangement still fits the pane.
    private var cameraWidth: CGFloat {
        min(getClosedNotchSize().width, 120)
    }

    /// The real notch's limit (same centre as `ContentView`'s stats activity).
    private var maxWing: CGFloat {
        JSpaceIndicatorLayout.maxClosedWingWidth(
            centerWidth: getClosedNotchSize().width - 4 + 2 * liveActivityEdgeMargin)
    }

    private func visible(_ side: JSpaceSide) -> [JSpaceItem] {
        shown.items(on: side).filter { JSpaceIndicatorLayout.isOn($0, metrics) }
    }

    private func wingWidth(_ side: JSpaceSide) -> CGFloat {
        let items = visible(side)
        guard !items.isEmpty else { return 0 }
        return items.map { JSpaceIndicatorLayout.block(for: $0).width }.reduce(0, +)
            + CGFloat(items.count - 1) * (JSpaceIndicatorLayout.columnGap + 4)
    }

    private func wingView(_ side: JSpaceSide, width: CGFloat) -> some View {
        HStack(spacing: JSpaceIndicatorLayout.columnGap + 4) {
            ForEach(visible(side), id: \.self) { item in
                itemView(item, side: side)
            }
        }
        // As on the notch: both wings hug their outer edge.
        .frame(width: width, height: 34, alignment: side == .left ? .leading : .trailing)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(target == .wing(side) ? Color.white.opacity(0.08) : .clear))
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { names, _ in
            // Empty space is on the camera side: the left wing's end, the
            // right wing's start.
            drop(names, side: side, before: side == .left ? nil : visible(.right).first)
        } isTargeted: { on in
            setTarget(.wing(side), on)
        }
    }

    private func itemView(_ item: JSpaceItem, side: JSpaceSide) -> some View {
        JSpaceStatPieces.block(JSpaceIndicatorLayout.block(for: item), manager.state)
            .padding(.horizontal, 2)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.07)))
            // Insertion mark: the dragged number lands before this one.
            .overlay(alignment: .leading) {
                if target == .item(item) {
                    Capsule().fill(Color.effectiveAccent).frame(width: 2).offset(x: -4)
                }
            }
            .contentShape(Rectangle())
            .draggable(item.rawValue) {
                JSpaceStatPieces.block(JSpaceIndicatorLayout.block(for: item), manager.state)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(.black))
            }
            .dropDestination(for: String.self) { names, _ in
                drop(names, side: side, before: item)
            } isTargeted: { on in
                setTarget(.item(item), on)
            }
            .help(name(item))
    }

    private func setTarget(_ t: DropTarget, _ on: Bool) {
        if on { target = t } else if target == t { target = nil }
    }

    private func drop(_ names: [String], side: JSpaceSide, before: JSpaceItem?) -> Bool {
        target = nil
        guard let item = names.first.flatMap(JSpaceItem.init(rawValue:)) else { return false }
        let moved = shown.moving(item, to: side, before: before)
        // A drop that changes nothing must not leave the automatic layout.
        guard moved != shown else { return false }
        guard JSpaceIndicatorLayout.fits(metrics, moved, maxWingWidth: maxWing) else {
            tooWide = true
            return false
        }
        tooWide = false
        withAnimation(.smooth(duration: 0.25)) { arrangement = moved }
        return true
    }

    private func name(_ item: JSpaceItem) -> String {
        switch item {
        case .network: "Network ↑ / ↓"
        case .ram: "RAM pressure"
        case .disk: "Free disk"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .power: "Power"
        }
    }
}
