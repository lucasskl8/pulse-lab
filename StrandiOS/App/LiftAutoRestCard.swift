import SwiftUI
import StrandDesign

/// Settings for Pulse Lab's auto rest, shown at the top of the Lift Log session sheet.
struct LiftAutoRestCard: View {
    @AppStorage(LiftAutoRest.detectKey) private var detect = false
    @AppStorage(LiftAutoRest.modeKey) private var mode = "time"
    @AppStorage(LiftAutoRest.restSecKey) private var restSec = 90
    @State private var typing = false
    @State private var typed = ""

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
                if mode == "time" {
                    HStack {
                        Text("Rest time").font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                        Spacer()
                        Menu {
                            ForEach(Array(stride(from: 60, through: 300, by: 30)), id: \.self) { s in
                                Button(Self.label(s)) { restSec = s }
                            }
                            Button("Type a time…") { typed = String(restSec); typing = true }
                        } label: {
                            Text(Self.label(restSec)).font(StrandFont.subhead)
                        }
                        .tint(StrandPalette.accent)
                    }
                    Text("Beeps when the rest is over.")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                } else {
                    Text("Beeps and starts the next set when your heart rate is back near where the set began (at least 30 s, at most 4 min).")
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
        .alert("Rest time in seconds", isPresented: $typing) {
            TextField("90", text: $typed).keyboardType(.numberPad)
            Button("Save") { if let v = Int(typed), v >= 10, v <= 1800 { restSec = v } }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// "1:30" style label for a rest length in seconds.
    static func label(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }
}
