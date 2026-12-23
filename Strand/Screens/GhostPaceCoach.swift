import SwiftUI
import Combine
import StrandDesign
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Pulse Lab ghost run: the user sets a goal pace, and while a GPS workout records, a ghost runs at that
/// pace. Every few seconds the pace over the last minute is compared with the goal: slower than goal +
/// margin beeps twice, faster than goal - margin beeps once. Lives outside any view so it keeps working
/// with the screen off (GPS keeps the app awake in the background).
@MainActor
final class GhostPaceCoach: ObservableObject {
    static let shared = GhostPaceCoach()

    static let enabledKey = "pulselab.ghost.enabled"
    static let paceKey = "pulselab.ghost.goalSecPerKm"
    static let marginKey = "pulselab.ghost.marginSec"

    enum Verdict { case onPace, tooSlow, tooFast, warmingUp }

    @Published private(set) var verdict: Verdict = .warmingUp
    @Published private(set) var recentPace: Double?
    /// Metres ahead of the ghost (negative = behind).
    @Published private(set) var gapMeters: Double = 0

    private var samples: [(t: Date, d: Double)] = []
    private var startedAt: Date?
    private var lastBeep = Date.distantPast
    private var cancellables = Set<AnyCancellable>()
    #if canImport(AVFoundation)
    private var player: AVAudioPlayer?
    #endif

    private init() {}

    func attach(to recorder: GpsWorkoutRecorder) {
        guard cancellables.isEmpty else { return }
        recorder.$isRecording.sink { [weak self] on in
            guard let self else { return }
            if on { self.startedAt = Date(); self.samples = []; self.verdict = .warmingUp; self.gapMeters = 0 }
        }.store(in: &cancellables)
        recorder.$distanceM.sink { [weak self] d in
            Task { @MainActor in self?.update(distance: d, recording: recorder.isRecording) }
        }.store(in: &cancellables)
    }

    private func update(distance: Double, recording: Bool, now: Date = Date()) {
        let d = UserDefaults.standard
        guard recording, d.bool(forKey: Self.enabledKey) else { return }
        let goal = Double(d.integer(forKey: Self.paceKey))
        let margin = Double(d.object(forKey: Self.marginKey) as? Int ?? 10)
        guard goal > 0 else { return }
        if let startedAt {
            gapMeters = distance - now.timeIntervalSince(startedAt) / goal * 1000
        }
        samples.append((now, distance))
        samples.removeAll { now.timeIntervalSince($0.t) > 60 }
        guard let first = samples.first, now.timeIntervalSince(first.t) >= 30, distance - first.d > 20 else {
            verdict = .warmingUp
            return
        }
        let pace = now.timeIntervalSince(first.t) / ((distance - first.d) / 1000)
        recentPace = pace
        let next = Self.verdict(pace: pace, goal: goal, margin: margin)
        verdict = next
        // At most one cue every 30 seconds, so it nudges rather than nags.
        guard now.timeIntervalSince(lastBeep) >= 30 else { return }
        switch next {
        case .tooSlow: beep(times: 2); lastBeep = now
        case .tooFast: beep(times: 1); lastBeep = now
        default: break
        }
    }

    /// Pure: slower than goal + margin is too slow, faster than goal - margin is too fast (seconds per km).
    nonisolated static func verdict(pace: Double, goal: Double, margin: Double) -> Verdict {
        if pace > goal + margin { return .tooSlow }
        if pace < goal - margin { return .tooFast }
        return .onPace
    }

    private func beep(times: Int) {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.mixWithOthers, .duckOthers])
        try? session.setActive(true)
        if player == nil { player = try? AVAudioPlayer(data: Self.beepWav()) }
        guard let player else { return }
        for i in 0..<times {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.35) {
                player.currentTime = 0
                player.play()
            }
        }
        #endif
    }

    /// A 0.18 s 880 Hz tone as an in-memory WAV, so no audio asset ships.
    private static func beepWav() -> Data {
        let rate = 44_100, n = Int(Double(rate) * 0.18)
        var pcm = Data(capacity: n * 2)
        for i in 0..<n {
            let env = min(1, Double(min(i, n - i)) / 400)
            let v = Int16(sin(2 * .pi * 880 * Double(i) / Double(rate)) * 0.6 * env * Double(Int16.max))
            withUnsafeBytes(of: v.littleEndian) { pcm.append(contentsOf: $0) }
        }
        var h = Data()
        func u32(_ x: UInt32) { withUnsafeBytes(of: x.littleEndian) { h.append(contentsOf: $0) } }
        func u16(_ x: UInt16) { withUnsafeBytes(of: x.littleEndian) { h.append(contentsOf: $0) } }
        h.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count)); h.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        h.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count))
        return h + pcm
    }
}

/// The ghost run card on the live workout screen: goal pace, margin, and how you stand against the ghost.
struct GhostPaceCard: View {
    @ObservedObject var recorder: GpsWorkoutRecorder
    @ObservedObject private var coach = GhostPaceCoach.shared
    @AppStorage(GhostPaceCoach.enabledKey) private var enabled = false
    @AppStorage(GhostPaceCoach.paceKey) private var goal = 330
    @AppStorage(GhostPaceCoach.marginKey) private var margin = 10

    var body: some View {
        if recorder.isRecording {
            NoopCard {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $enabled) {
                        Text("Ghost run").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    }
                    .tint(StrandPalette.accent)
                    Stepper(value: $goal, in: 150...720, step: 5) {
                        Text("Goal pace \(Self.pace(Double(goal))) /km").font(StrandFont.body)
                    }
                    Stepper(value: $margin, in: 0...60, step: 5) {
                        Text("Margin ±\(margin) s/km").font(StrandFont.body)
                    }
                    if enabled {
                        Text(status).font(StrandFont.subhead).foregroundStyle(statusColor)
                        Text(coach.gapMeters >= 0 ? "\(Int(coach.gapMeters)) m ahead of the ghost"
                                                  : "\(Int(-coach.gapMeters)) m behind the ghost")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        Text("Two beeps: speed up. One beep: slow down.")
                            .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    }
                }
            }
            .onAppear { GhostPaceCoach.shared.attach(to: recorder) }
        }
    }

    private var status: String {
        let now = coach.recentPace.map { Self.pace($0) } ?? "–"
        switch coach.verdict {
        case .warmingUp: return String(localized: "Reading your pace…")
        case .onPace: return String(localized: "On pace (\(now) /km)")
        case .tooSlow: return String(localized: "Too slow (\(now) /km)")
        case .tooFast: return String(localized: "Too fast (\(now) /km)")
        }
    }

    private var statusColor: Color {
        switch coach.verdict {
        case .onPace: return StrandPalette.accent
        case .tooSlow, .tooFast: return StrandPalette.statusWarning
        case .warmingUp: return StrandPalette.textSecondary
        }
    }

    static func pace(_ secPerKm: Double) -> String {
        let s = Int(secPerKm.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
