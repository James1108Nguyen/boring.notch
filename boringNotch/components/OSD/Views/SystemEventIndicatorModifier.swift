//
    //  SystemEventIndicatorModifier.swift
    //  boringNotch
    //
    //  Created by Richard Kunkli on 12/08/2024.
    //

import SwiftUI
import Defaults

struct SystemEventIndicatorModifier: View {
    @EnvironmentObject var vm: BoringViewModel
    @Binding var eventType: SneakContentType
    @Binding var value: CGFloat
    @Binding var icon: String
    @Binding var accent: Color?
    var sendEventBack: (CGFloat) -> Void

    var body: some View {
        HStack(spacing: 14) {
            OSDIconView(eventType: eventType, icon: icon, value: value, accent: accent)
            if eventType == .systemAlert {
                JSpaceAlertTitle(font: .system(size: 12, weight: .medium))
                Spacer()
                JSpaceAlertDetail(font: .system(size: 12, weight: .medium))
            } else if eventType == .earbuds {
                Text(JBudsHUD.title(forValue: value))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer()
                Text(JBudsHUD.detailText(forValue: value, state: JBudsManager.shared.state))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.gray)
                    .lineLimit(1)
            } else if eventType != .mic {
                DraggableProgressBar(value: $value, onChange: sendEventBack, accentColor: accent)
                if Defaults[.showClosedNotchOSDPercentage] {
                    Text(value, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                        .frame(width: 35, alignment: .trailing)
                }
            } else {
                Text("Mic \(value > 0 ? "unmuted" : "muted")")
                    .foregroundStyle(.gray)
                    .lineLimit(1)
                    .allowsTightening(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .imageScale(.large)
    }
}
