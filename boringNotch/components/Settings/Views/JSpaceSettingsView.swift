//
//  JSpaceSettingsView.swift
//  boringNotch
//
//  The JSpace integration's pane: the master switch that connects the notch
//  to the JSpace system monitor, the connection status, and one switch per
//  notch surface. Off until the master switch is turned on; while off,
//  nothing is sent to JSpace.
//

import Defaults
import SwiftUI

struct JSpaceSettingsView: View {
    @Default(.jspaceIntegration) private var integrationEnabled
    @Default(.jspaceShowIndicators) private var showIndicators
    @Default(.jspaceShowInHeader) private var showInHeader
    @Default(.jspaceClosedMetrics) private var closedMetrics
    @Default(.jspaceOpenMetrics) private var openMetrics
    @Default(.jspaceShowAlerts) private var showAlerts
    @Default(.jspaceAlertKinds) private var alertKinds
    @Default(.jspaceColors) private var colors

    private let manager = JSpaceManager.shared

    var body: some View {
        Form {
            connectionSection
            notchSection
            colorsSection
        }
        .formStyle(.grouped)
        .accentColor(.effectiveAccent)
        .navigationTitle("JSpace")
    }

    // MARK: Connection

    private var connectionSection: some View {
        Section {
            Defaults.Toggle(key: .jspaceIntegration) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect to JSpace")
                    Text("Shows network, RAM pressure, free disk and CPU from the JSpace app and sends its actions (kill, flush DNS, purge RAM) through it. While connected, JSpace may fold its menu-bar items into one icon.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            LabeledContent("Status") {
                HStack(spacing: 10) {
                    Text(statusText)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                    if manager.availability == .notRunning {
                        Button("Open JSpace") { manager.openJSpace() }
                    }
                }
            }
        } header: {
            Text("JSpace")
        }
    }

    private var statusText: String {
        switch manager.availability {
        case .disabled:
            return "Turned off"
        case .notInstalled:
            return "JSpace is not installed"
        case .notRunning:
            return "JSpace is not running"
        case .running:
            guard let state = manager.state else { return "Connecting…" }
            return "Connected · CPU \(JSpaceFormat.percent(state.cpu)) · RAM pressure \(JSpaceFormat.percent(state.ramPressure))"
        }
    }

    // MARK: Notch

    private var notchSection: some View {
        Section {
            Defaults.Toggle(key: .jspaceShowIndicators) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show on closed notch")
                    Text("Around the camera, arranged in the preview below. With music playing, swipe the closed notch sideways to reach them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Defaults.Toggle(key: .jspaceShowInHeader) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show in open notch")
                    Text("When the notch expands on hover. Standard layout: in the header (hidden on the System tab, which has the full gauges; click to open it). Compact layout: a row under the player.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            JSpaceArrangementPreview()
                .disabled(!showIndicators)
                .opacity(showIndicators ? 1 : 0.5)
            metricsGrid
            Defaults.Toggle(key: .jspaceShowTab) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("System tab")
                    Text("Gauges, top processes and dev ports in the open notch. Not shown in compact mode, which has no tab bar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Defaults.Toggle(key: .jspaceAllowActions) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow actions")
                    Text("Kill buttons (two taps to confirm), Flush DNS and Purge RAM in the System tab. Off makes the tab read-only.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Defaults.Toggle(key: .jspaceShowAlerts) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Alerts")
                    Text("JSpace's warnings (RAM pressure, low disk, dev ports, speed test) as a short peek on the closed notch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if showAlerts {
                Toggle("RAM pressure high", isOn: $alertKinds.ramPressure)
                Toggle("Disk almost full", isOn: $alertKinds.diskLow)
                Toggle("Dev port started / stopped", isOn: $alertKinds.devPorts)
                Toggle("Speed test finished", isOn: $alertKinds.speedtest)
            }
        } header: {
            Text("Notch")
        }
        .disabled(!integrationEnabled)
    }

    // MARK: Which numbers

    private var metricsGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
            GridRow {
                Text("Numbers").foregroundStyle(.secondary)
                Text("Closed").foregroundStyle(.secondary).gridColumnAlignment(.center)
                Text("Open").foregroundStyle(.secondary).gridColumnAlignment(.center)
            }
            .font(.caption)
            metricRow("Network ↑ / ↓", \.network)
            metricRow("RAM pressure", \.ram)
            metricRow("Free disk", \.disk)
            metricRow("CPU", \.cpu)
            metricRow("GPU", \.gpu)
            metricRow("Power (charger / battery W)", \.power)
        }
        .padding(.vertical, 2)
    }

    private func metricRow(_ title: String, _ key: WritableKeyPath<JSpaceMetrics, Bool>) -> some View {
        GridRow {
            Text(title)
            Toggle("", isOn: Binding(
                get: { closedMetrics[keyPath: key] },
                set: { closedMetrics[keyPath: key] = $0 }))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(!showIndicators)
                .gridColumnAlignment(.center)
            Toggle("", isOn: Binding(
                get: { openMetrics[keyPath: key] },
                set: { openMetrics[keyPath: key] = $0 }))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(!showInHeader)
                .gridColumnAlignment(.center)
        }
    }

    // MARK: Warning colours

    private var colorsSection: some View {
        Section {
            Toggle(isOn: $colors.enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Warning colours")
                    Text("Numbers turn orange, then red, as they cross the thresholds below. Off keeps every number white.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Group {
                HStack(spacing: 18) {
                    ColorPicker("Orange", selection: colorBinding(\.elevatedColor, system: .orange), supportsOpacity: false)
                    ColorPicker("Red", selection: colorBinding(\.highColor, system: .red), supportsOpacity: false)
                    Spacer()
                    Button("Reset colours") {
                        colors.elevatedColor = nil
                        colors.highColor = nil
                    }
                    .controlSize(.small)
                    .disabled(colors.elevatedColor == nil && colors.highColor == nil)
                }
                thresholdsGrid
                Toggle("Power / battery colours (yellow, green / orange)", isOn: $colors.powerColors)
            }
            .disabled(!colors.enabled)
        } header: {
            Text("Colours")
        }
        .disabled(!integrationEnabled)
    }

    /// nil in the settings shows (and means) the system colour.
    private func colorBinding(_ key: WritableKeyPath<JSpaceColorSettings, JSpaceRGBA?>, system: Color)
        -> Binding<Color>
    {
        Binding(
            get: { colors[keyPath: key]?.color ?? system },
            set: { colors[keyPath: key] = JSpaceRGBA($0) })
    }

    private var thresholdsGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
            GridRow {
                Text("Number").foregroundStyle(.secondary)
                Text("Colour").foregroundStyle(.secondary).gridColumnAlignment(.center)
                Text("Orange from").foregroundStyle(.secondary)
                Text("Red from").foregroundStyle(.secondary)
            }
            .font(.caption)
            thresholdRow("CPU", .cpu)
            thresholdRow("GPU", .gpu)
            thresholdRow("RAM pressure", .ram)
            thresholdRow("Disk used", .disk)
        }
        .padding(.vertical, 2)
    }

    private func thresholdRow(_ title: String, _ metric: JSpaceColorMetric) -> some View {
        let rule = colors[metric]
        return GridRow {
            Text(title)
            Toggle("", isOn: Binding(
                get: { colors[metric].on },
                set: { colors[metric].on = $0 }))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .gridColumnAlignment(.center)
            percentStepper(Binding(
                get: { colors[metric].elevated },
                set: { colors[metric].elevated = $0 }))
                .disabled(!rule.on)
            // Red never below orange: shown and stored at least the orange value.
            percentStepper(Binding(
                get: { max(colors[metric].high, colors[metric].elevated) },
                set: { colors[metric].high = max($0, colors[metric].elevated) }))
                .disabled(!rule.on)
        }
    }

    private func percentStepper(_ value: Binding<Double>) -> some View {
        Stepper(value: value, in: 0...100, step: 5) {
            Text("\(Int(value.wrappedValue.rounded())) %")
                .monospacedDigit()
                .frame(width: 40, alignment: .trailing)
        }
    }
}
