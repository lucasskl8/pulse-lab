import SwiftUI
import StrandDesign

/// Settings for Pulse Lab's auto rest, shown at the top of the Lift Log session sheet.
struct LiftAutoRestCard: View {
    @AppStorage(LiftAutoRest.detectKey) private var detect = false
    @AppStorage(LiftAutoRest.modeKey) private var mode = "time"

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $detect) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto rest").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        Text("Ends the set when your heart rate peaks and starts to drop.")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    }
                }
                .tint(StrandPalette.accent)
                Picker("Rest ends", selection: $mode) {
                    Text("Planned time").tag("time")
                    Text("Heart rate back down").tag("heartRate")
                }
                .pickerStyle(.segmented)
                Text(mode == "time"
                     ? "Beeps when the planned rest runs out. Set it per exercise in your program, for example 90 s."
                     : "Beeps and starts the next set when your heart rate is back near where the set began (at least 30 s, at most 4 min).")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }
}
