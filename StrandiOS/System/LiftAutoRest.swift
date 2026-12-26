import Foundation
import Combine
import AVFoundation

/// Pulse Lab auto rest for the Lift Log (iOS).
///
/// While a set is running, heart rate climbs and peaks as the set ends. When it has risen a clear
/// margin above where the set started and then falls back from that peak, the set is ended for the user
/// and the rest starts, the same as tapping. The rest then ends either at the planned rest time (the
/// existing Lift Log timer) or, in heart-rate mode, once heart rate has come back down near where the
/// set started. Both end with a phone beep. The Lift Log's own tap still works when detection misses.
/// The thresholds come from the set-detection prototype on past sessions; not yet tested live.
@MainActor
final class LiftAutoRest {
    static let shared = LiftAutoRest()

    static let detectKey = "pulselab.autoRest.detectSetEnd"
    static let modeKey = "pulselab.autoRest.mode"   // "time" or "heartRate"
    /// The user's rest time in seconds; 0 keeps the rest planned for the exercise.
    static let restSecKey = "pulselab.autoRest.restSec"

    /// How far above the set's starting heart rate counts as a real set (bpm).
    static let riseBpm = 12
    /// How far it must fall from the peak to call the set over (bpm).
    static let dropBpm = 4
    /// Heart-rate rest ends when within this many bpm of the set's starting heart rate.
    static let recoveredBpm = 5

    private weak var controller: LiftSessionController?
    private var cancellables = Set<AnyCancellable>()
    private var setStartHR: Int?
    private var peakHR = 0
    private var trackedSlot: LiftSlot?
    private var restSlot: LiftSlot?
    private var restStartedAt = Date()
    private var beepedRestEnd = false
    private var player: AVAudioPlayer?

    private init() {}

    func attach(controller: LiftSessionController, live: LiveState) {
        self.controller = controller
        live.$heartRate
            .receive(on: RunLoop.main)
            .sink { [weak self] hr in if let hr, hr > 0 { self?.tick(hr: hr) } }
            .store(in: &cancellables)
    }

    private func tick(hr: Int, now: Date = Date()) {
        guard let controller, let engine = controller.engine else { return }
        let d = UserDefaults.standard
        switch engine.stage {
        case .working(let slot):
            restSlot = nil
            if trackedSlot != slot {
                trackedSlot = slot
                setStartHR = hr
                peakHR = hr
            }
            peakHR = max(peakHR, hr)
            guard d.bool(forKey: Self.detectKey), let start = setStartHR,
                  Int(now.timeIntervalSince1970) - engine.stageStartedAt >= 15 else { return }
            if Self.setEnded(startHR: start, peakHR: peakHR, currentHR: hr) {
                controller.advance()
                beep(times: 1)
            }
        case .resting(let slot, let endsAt):
            trackedSlot = nil
            if restSlot != slot {
                restSlot = slot
                restStartedAt = now
                beepedRestEnd = false
                let chosen = d.object(forKey: Self.restSecKey) as? Int ?? 90
                if chosen > 0, d.string(forKey: Self.modeKey) != "heartRate" {
                    controller.setRestLength(chosen)
                    return
                }
            }
            let nowSec = Int(now.timeIntervalSince1970)
            if d.string(forKey: Self.modeKey) == "heartRate" {
                let elapsed = now.timeIntervalSince(restStartedAt)
                if let base = setStartHR,
                   Self.restOver(baseHR: base, currentHR: hr, elapsedSec: elapsed),
                   controller.engine?.slotAfter(slot) != nil {
                    beep(times: 2)
                    controller.advance()
                }
            } else if nowSec >= endsAt, !beepedRestEnd, controller.engine?.slotAfter(slot) != nil {
                // Time mode: beep as the planned rest runs out (the strap buzz fires too).
                beep(times: 2)
                beepedRestEnd = true
            }
        default:
            trackedSlot = nil
            restSlot = nil
        }
    }

    /// Pure: the set is over once heart rate has climbed `riseBpm` above the start and fallen `dropBpm`
    /// from its peak.
    nonisolated static func setEnded(startHR: Int, peakHR: Int, currentHR: Int) -> Bool {
        peakHR - startHR >= riseBpm && peakHR - currentHR >= dropBpm
    }

    /// Pure: heart-rate rest ends once heart rate is back within `recoveredBpm` of where the set began,
    /// never before 30 s and always by 4 minutes.
    nonisolated static func restOver(baseHR: Int, currentHR: Int, elapsedSec: Double) -> Bool {
        if elapsedSec < 30 { return false }
        if elapsedSec >= 240 { return true }
        return currentHR <= baseHR + recoveredBpm
    }

    private func beep(times: Int) {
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
