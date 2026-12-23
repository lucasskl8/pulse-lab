import SwiftUI
import StrandDesign
import StrandAnalytics

/// Pulse Lab: a one-tap heart rate check on Today.
///
/// A tap arms the live HR stream for a short reading (`AppModel.startRealtimeHR`, balanced by exactly one
/// `stopRealtimeHR`), shows the current bpm and the zone it falls in, and ends on the average of the
/// reading. Zones come from the user's own zone set (`ProfileStore.hrZoneSet`), so custom zones apply.
/// A leaf view that owns its `LiveState` observation, so the 1 Hz tick never re-renders Today's body.
struct BPMCheckCard: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var profile: ProfileStore

    /// Length of one check, in seconds.
    private static let checkSeconds = 15

    @State private var running = false
    @State private var secondsLeft = 0
    @State private var readings: [Int] = []
    @State private var resultBPM: Int?
    @State private var noSignal = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        NoopCard(tint: tint) {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                HStack(spacing: 8) {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(tint ?? StrandPalette.textSecondary)
                    Text("Heart rate check")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: 8)
                    if running {
                        Text("\(secondsLeft) s")
                            .font(StrandFont.caption)
                            .monospacedDigit()
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }

                if let bpm = shownBPM {
                    let zone = profile.hrZoneSet.zoneNumber(forBPM: Double(bpm))
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(bpm)")
                            .font(StrandFont.display(44))
                            .monospacedDigit()
                            .foregroundStyle(zoneColor(zone))
                        Text("bpm")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textTertiary)
                        Spacer(minLength: 8)
                        Text(zoneTitle(zone))
                            .font(StrandFont.subhead)
                            .foregroundStyle(zoneColor(zone))
                    }
                    ZoneBar(zone: zone)
                    Text(running ? "Stay still while it reads." : "Average over \(Self.checkSeconds) seconds.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                } else if running {
                    Text("Waiting for your strap's heart rate…")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                } else if noSignal {
                    Text("No heart rate came in. Check that the strap is on your wrist and connected.")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                } else {
                    Text("See your heart rate right now and which zone it is in.")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                }

                Button {
                    running ? stop(keepResult: false) : start()
                } label: {
                    Text(running ? "Stop" : (resultBPM == nil ? "Check heart rate" : "Check again"))
                        .font(StrandFont.subhead)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(StrandPalette.accent)
            }
        }
        .onDisappear { if running { stop(keepResult: false) } }
    }

    /// While running: the latest live value. Afterwards: the reading's average.
    private var shownBPM: Int? {
        if running { return readings.last }
        return resultBPM
    }

    private var tint: Color? {
        guard let bpm = shownBPM else { return nil }
        return zoneColor(profile.hrZoneSet.zoneNumber(forBPM: Double(bpm)))
    }

    private func zoneColor(_ zone: Int) -> Color {
        zone == 0 ? StrandPalette.textSecondary : StrandPalette.hrZoneColor(zone)
    }

    private func zoneTitle(_ zone: Int) -> String {
        switch zone {
        case 1: return String(localized: "Zone 1 · Very light")
        case 2: return String(localized: "Zone 2 · Light")
        case 3: return String(localized: "Zone 3 · Moderate")
        case 4: return String(localized: "Zone 4 · Hard")
        case 5: return String(localized: "Zone 5 · Maximum")
        default: return String(localized: "Resting · below Zone 1")
        }
    }

    private func start() {
        readings = []
        resultBPM = nil
        noSignal = false
        secondsLeft = Self.checkSeconds
        running = true
        app.startRealtimeHR()
        if let hr = live.heartRate, hr > 0 { readings.append(hr) }
        task = Task { @MainActor in
            while secondsLeft > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled || !running { return }
                // Sample once a second rather than on change, so a steady heart rate still counts.
                if let hr = live.heartRate, hr > 0 { readings.append(hr) }
                secondsLeft -= 1
            }
            stop(keepResult: true)
        }
    }

    private func stop(keepResult: Bool) {
        guard running else { return }
        running = false
        task?.cancel()
        task = nil
        app.stopRealtimeHR()
        if keepResult {
            if readings.isEmpty {
                noSignal = true
            } else {
                resultBPM = Int((Double(readings.reduce(0, +)) / Double(readings.count)).rounded())
            }
        } else {
            readings = []
        }
    }
}

/// Five segments, one per zone, with the current zone filled in its colour.
private struct ZoneBar: View {
    let zone: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { z in
                Capsule()
                    .fill(z == zone ? StrandPalette.hrZoneColor(z) : StrandPalette.hrZoneColor(z).opacity(0.22))
                    .frame(height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}
