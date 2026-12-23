import SwiftUI
import StrandDesign

/// Picker for the smart wake window on the Alarms screen (Pulse Lab). The window ends at the strap
/// alarm's time; `SmartWakeController` buzzes the strap earlier inside it when heart rate shows lighter
/// sleep, and the strap alarm stays the guaranteed latest wake-up.
struct SmartWakeWindowCard: View {
    @AppStorage(SmartWakeController.windowKey) private var windowMinutes = 0

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Smart wake window").strandOverline()
                Picker("Smart wake window", selection: $windowMinutes) {
                    ForEach(SmartWakeController.windowChoices, id: \.self) { m in
                        if m == 0 { Text("Off").tag(m) } else { Text("\(m) min").tag(m) }
                    }
                }
                .pickerStyle(.segmented)
                Text("Buzzes your strap early when your heart rate shows lighter sleep inside the window before your strap alarm. The strap alarm still wakes you at the set time if not. Leave Pulse Lab running in the background overnight; don't swipe it closed.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
