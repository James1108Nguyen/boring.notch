//
//  JSpaceSystemPage.swift
//  boringNotch
//
//  The page behind the open notch's "System" tab: what JSpace reports right
//  now, in three columns that fit the tab page height (NormalAnalyzer.
//  tabPageHeight) without scrolling, since this frame is also the notch's
//  hover region.
//
//    • gauges — CPU, RAM, SSD bars and network speed;
//    • top processes (up to 5, from JSpace) with Kill;
//    • dev ports (up to 3, "+N" beyond) with Kill, and the quick actions.
//
//  Kills take two taps: the first turns the button into "Chắc chưa?" for
//  three seconds (JSpaceConfirmGate). Protected processes have no button.
//  With "Allow actions" off in Settings the page is read-only, except for
//  the buttons that only open JSpace.
//

import Defaults
import SwiftUI

/// The System tab's page, or Home when the tab is gone (setting changed while
/// it was the current page), the same way NormalAnalyzerPage falls back.
struct JSpaceSystemPageContainer: View {
    @Default(.jspaceIntegration) private var integration
    @Default(.jspaceShowTab) private var showTab
    @ObservedObject private var coordinator = BoringViewCoordinator.shared

    let albumArtNamespace: Namespace.ID
    let horizontalMediaGestureFeedback: CGFloat
    @Binding var isHoveringMusicArea: Bool

    var body: some View {
        let enabled = JSpaceNotchTab.isEnabled(integration: integration, showTab: showTab)
        if JSpaceNotchTab.effectivePage(.system, systemEnabled: enabled) == .system {
            JSpaceSystemPage()
                .frame(maxWidth: .infinity)
                .frame(height: NormalAnalyzer.tabPageHeight)
        } else {
            NormalHomeContainer(
                albumArtNamespace: albumArtNamespace,
                horizontalMediaGestureFeedback: horizontalMediaGestureFeedback,
                isHoveringMusicArea: $isHoveringMusicArea
            )
            .onAppear { coordinator.currentView = .home }
        }
    }
}

struct JSpaceSystemPage: View {
    @Default(.jspaceAllowActions) private var allowActions
    @Default(.jspaceColors) private var colors
    private let manager = JSpaceManager.shared

    @State private var gate = JSpaceConfirmGate()
    @State private var gateExpiry: Task<Void, Never>?

    private static let maxProcesses = 5
    private static let maxPorts = 3
    private static let sideColumnWidth: CGFloat = 176

    var body: some View {
        Group {
            if let state = manager.state {
                content(state)
            } else {
                emptyState
            }
        }
        .onDisappear {
            gateExpiry?.cancel()
            gate.disarm()
        }
    }

    // MARK: Content

    private func content(_ state: JSpaceState) -> some View {
        HStack(alignment: .top, spacing: 14) {
            gauges(state)
                .frame(width: Self.sideColumnWidth)
            processes(state)
                .frame(maxWidth: .infinity)
            portsAndActions(state)
                .frame(width: Self.sideColumnWidth)
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Gauges

    private func gauges(_ state: JSpaceState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                meter(
                    "CPU", fraction: state.cpu.map { $0 / 100 },
                    value: JSpaceFormat.percent(state.cpu),
                    level: colors.level(.cpu, state.cpu))
                meter(
                    "GPU", fraction: state.gpu.map { $0 / 100 },
                    value: JSpaceFormat.percent(state.gpu),
                    level: colors.level(.gpu, state.gpu))
            }
            meter(
                "RAM", fraction: state.ramUsedFraction,
                value: JSpaceFormat.gbPair(used: state.ramUsedGB, total: state.ramTotalGB),
                level: colors.level(.ram, state.ramPressure))
            meter(
                "SSD", fraction: state.diskUsedFraction,
                value: "\(JSpaceFormat.gb(state.diskFreeGB)) trống",
                level: colors.level(.disk, state.diskUsedFraction))
            HStack(spacing: 8) {
                label("NET")
                Label(JSpaceFormat.speed(state.netDownBps), systemImage: "arrow.down")
                Label(JSpaceFormat.speed(state.netUpBps), systemImage: "arrow.up")
                Spacer(minLength: 0)
            }
            .labelStyle(CompactLabelStyle())
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.85))
            if let power = state.power {
                powerLine(power)
            }
            if let footer = footerText(state) {
                Text(footer)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.gray)
                    .lineLimit(1)
            }
        }
    }

    /// "PWR ⚡8.1W → Mac 8.1W · Pin +0W": where the charger's power goes.
    private func powerLine(_ p: JSpacePower) -> some View {
        HStack(spacing: 6) {
            label("PWR")
            if p.external {
                Label(JSpaceFormat.watts(p.inW), systemImage: "bolt.fill")
                    .foregroundStyle(colors.showsPowerColors ? .yellow.opacity(0.9) : JSpaceStatPieces.neutral)
                Text("Mac \(JSpaceFormat.watts(p.loadW))")
            } else {
                Label(JSpaceFormat.watts(p.loadW), systemImage: "laptopcomputer")
            }
            Label(JSpaceFormat.watts(p.batteryW, signed: true), systemImage: "battery.50percent")
                .foregroundStyle(JSpaceStatPieces.batteryTint(p))
            Spacer(minLength: 0)
        }
        .labelStyle(CompactLabelStyle())
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(.white.opacity(0.85))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .help(JSpacePowerText.explanation(p))
    }

    private func footerText(_ state: JSpaceState) -> String? {
        var parts: [String] = []
        if let pressure = state.ramPressure { parts.append("Pressure \(JSpaceFormat.percent(pressure))") }
        if let temp = state.cpuTempC { parts.append("\(Int(temp.rounded()))°C") }
        if let thermal = state.thermal, !thermal.isEmpty { parts.append(thermal) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func meter(_ title: String, fraction: Double?, value: String, level: JSpaceLoadLevel)
        -> some View
    {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                label(title)
                Spacer(minLength: 4)
                Text(value)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule()
                        .fill(level == .normal ? Color.effectiveAccent : colors.color(for: level))
                        .frame(width: geo.size.width * min(max(fraction ?? 0, 0), 1))
                }
            }
            .frame(height: 4)
            .animation(.smooth(duration: 0.4), value: fraction)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.gray)
    }

    // MARK: Processes

    private func processes(_ state: JSpaceState) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionHeader("TIẾN TRÌNH", systemImage: "list.bullet")
            if state.topProcesses.isEmpty {
                placeholder("Không có dữ liệu")
            }
            ForEach(state.topProcesses.prefix(Self.maxProcesses)) { process in
                HStack(spacing: 6) {
                    Text(process.name ?? "pid \(process.pid)")
                        .font(.system(size: 11))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    if let ram = process.ramMB {
                        Text(JSpaceFormat.megabytes(ram))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.gray)
                            .lineLimit(1)
                    }
                    Text(JSpaceFormat.percent(process.cpu))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(colors.tint(.cpu, process.cpu))
                        .frame(width: 36, alignment: .trailing)
                    if allowActions {
                        killButton(
                            key: "proc-\(process.pid)", enabled: process.canKill,
                            help: process.canKill
                                ? "Dừng \(process.name ?? "tiến trình")"
                                : "Tiến trình hệ thống được bảo vệ"
                        ) {
                            manager.perform(
                                .killProcess(pid: process.pid, name: process.name ?? "pid \(process.pid)"))
                        }
                    }
                }
                .frame(height: 17)
            }
        }
    }

    // MARK: Ports and actions

    private func portsAndActions(_ state: JSpaceState) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionHeader("CỔNG DEV", systemImage: "point.3.connected.trianglepath.dotted")
            if state.devPorts.isEmpty {
                placeholder("Không có cổng dev")
            }
            ForEach(state.devPorts.prefix(Self.maxPorts)) { port in
                HStack(spacing: 6) {
                    Text(":\(port.port)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white)
                    Text(port.process ?? "pid \(port.pid)")
                        .font(.system(size: 10))
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if allowActions {
                        killButton(
                            key: "port-\(port.port)-\(port.pid)", enabled: port.canKill,
                            help: "Dừng tiến trình đang nghe cổng \(port.port)"
                        ) {
                            manager.perform(.killPort(pid: port.pid, port: port.port))
                        }
                    }
                }
                .frame(height: 17)
            }
            if state.devPorts.count > Self.maxPorts {
                Text("+\(state.devPorts.count - Self.maxPorts) cổng khác")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.gray)
            }
            Spacer(minLength: 2)
            actionRow
            statusLine
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var actionRow: some View {
        HStack(spacing: 6) {
            if allowActions {
                actionButton("network", help: "Xoá cache DNS") { manager.perform(.flushDNS) }
                actionButton("memorychip", help: "Giải phóng RAM (purge)") {
                    manager.perform(.purgeRAM)
                }
            }
            actionButton("menubar.arrow.down.rectangle", help: "Mở popover JSpace") {
                manager.perform(.openPopover)
            }
            actionButton("macwindow", help: "Mở Dashboard JSpace") {
                manager.perform(.openDashboard)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        let status = manager.actionStatus
        HStack(spacing: 4) {
            if let status {
                switch status.phase {
                case .pending:
                    ProgressView().controlSize(.mini)
                case .succeeded:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed:
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                }
                Text(status.text)
                    .foregroundStyle(status.phase == .failed ? .orange : .white.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .font(.system(size: 9.5, weight: .medium))
        .frame(height: 13, alignment: .leading)
        .animation(.smooth(duration: 0.2), value: status)
    }

    // MARK: Pieces

    private func sectionHeader(_ text: String, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text(text)
        }
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(.gray)
        .padding(.bottom, 1)
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(.gray.opacity(0.8))
    }

    private func actionButton(_ symbol: String, help: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 30, height: 22)
                .background(Capsule().fill(.white.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .disabled(manager.actionStatus?.phase == .pending)
    }

    /// First tap arms ("Chắc chưa?"), a second within 3 s fires.
    private func killButton(
        key: String, enabled: Bool, help: String, perform: @escaping () -> Void
    ) -> some View {
        let armed = gate.isArmed(key, now: Date())
        return Button {
            if gate.tap(key, now: Date()) {
                gateExpiry?.cancel()
                perform()
            } else {
                gateExpiry?.cancel()
                gateExpiry = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(JSpaceConfirmGate.window))
                    guard !Task.isCancelled else { return }
                    if gate.armed == key { gate.disarm() }
                }
            }
        } label: {
            Group {
                if armed {
                    Text("Chắc chưa?")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(height: 15)
                        .background(Capsule().fill(Color.red.opacity(0.85)))
                } else {
                    Image(systemName: enabled ? "xmark.circle.fill" : "lock.fill")
                        .font(.system(size: enabled ? 11 : 9))
                        .foregroundStyle(enabled ? .white.opacity(0.55) : .gray.opacity(0.5))
                        .frame(width: 15, height: 15)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(armed ? "Bấm lần nữa để xác nhận" : help)
        .animation(.smooth(duration: 0.15), value: armed)
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "cpu")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.gray)
            switch manager.availability {
            case .notInstalled:
                emptyText("Chưa cài JSpace", "Cài JSpace để xem CPU, RAM, SSD và mạng ở đây.")
            case .notRunning:
                emptyText("JSpace chưa chạy", "Mở JSpace để xem thông số hệ thống.")
                Button {
                    manager.openJSpace()
                } label: {
                    Text("Mở JSpace")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 22)
                        .background(Capsule().fill(Color.effectiveAccent))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            case .running:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    emptyText("Đang kết nối JSpace…", nil)
                }
            case .disabled:
                emptyText("Tích hợp JSpace đang tắt", "Bật trong Settings › JSpace.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func emptyText(_ title: String, _ subtitle: String?) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.gray)
            }
        }
    }
}

/// Icon and title, close together, for the dense gauge rows.
private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.font(.system(size: 8, weight: .bold))
            configuration.title
        }
    }
}
