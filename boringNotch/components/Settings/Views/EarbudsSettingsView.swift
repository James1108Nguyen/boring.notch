//
//  EarbudsSettingsView.swift
//  boringNotch
//
//  The J-Buds integration's own pane: the switch that connects the notch to
//  the J-Buds app, what J-Buds says about the earbuds right now, and the two
//  notch surfaces (the mode HUD and the Noise control slot). The integration
//  is off until the switch is turned on, and this pane never talks to the
//  earbuds itself: everything shown here is what J-Buds reported.
//

import Defaults
import SwiftUI

struct EarbudsSettingsView: View {
    @Default(.jbudsIntegration) private var integrationEnabled
    @Default(.jbudsShowHUD) private var showHUD
    @Default(.musicControlSlots) private var musicControlSlots
    @Default(.musicControlSlotLimit) private var musicControlSlotLimit

    private let manager = JBudsManager.shared

    var body: some View {
        Form {
            jbudsSection
            notchSection
        }
        .formStyle(.grouped)
        .accentColor(.effectiveAccent)
        .navigationTitle("Earbuds")
    }

    // MARK: J-Buds

    private var jbudsSection: some View {
        Section {
            Defaults.Toggle(key: .jbudsIntegration) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect to J-Buds")
                    Text("Shows the earbuds' noise mode and battery from the J-Buds app and changes the mode through it. Boring Notch itself never uses Bluetooth.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            statusRow
        } header: {
            Text("J-Buds")
        }
    }

    private var statusRow: some View {
        LabeledContent("Status") {
            HStack(spacing: 10) {
                Text(statusText)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                if manager.availability == .notRunning {
                    Button("Open J-Buds") { manager.openJBuds() }
                }
            }
        }
    }

    private var statusText: String {
        switch manager.availability {
        case .disabled:
            return "Turned off"
        case .notInstalled:
            return "J-Buds is not installed"
        case .notRunning:
            return "J-Buds is not running"
        case .running:
            guard let state = manager.state, state.connected else {
                return "Earbuds not connected"
            }
            // While J-Buds is mid-change the mode in the state is not confirmed yet.
            let mode = manager.externalPending ? "switching…" : state.mode?.label
            let parts = [state.deviceName ?? "Earbuds", mode, JBudsHUD.batteryText(state)]
            return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    // MARK: Notch

    private var inControlRow: Bool {
        musicControlSlots.contains(.noiseControl)
    }

    private var notchSection: some View {
        Section {
            Defaults.Toggle(key: .jbudsShowHUD) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show the mode when it changes")
                    Text("A short HUD on the closed notch, like volume. Works even when the system HUD replacement is off.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Defaults.Toggle(key: .jbudsShowConnection) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show when the earbuds connect or disconnect")
                    Text("Off by default: J-Buds shows its own card.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!showHUD)
            LabeledContent {
                if inControlRow {
                    Text("In the control row")
                        .foregroundStyle(.secondary)
                } else {
                    Button("Add to the control row") {
                        musicControlSlots = JBudsSlotPresentation.placingNoiseControl(
                            in: musicControlSlots,
                            limit: min(
                                max(musicControlSlotLimit, MusicControlButton.minSlotCount),
                                MusicControlButton.maxSlotCount))
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Noise control button")
                    Text("Move it in Settings › Media.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Notch")
        }
    }
}
