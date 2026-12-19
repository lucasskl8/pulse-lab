import Foundation
import CoreLocation

/// One stored GPS fix of a ski day: time, position, altitude and speed as CoreLocation reported them.
struct SkiTrackFix: Codable, Equatable {
    let ts: Int
    let lat: Double
    let lon: Double
    let altM: Double?
    let speedMps: Double?
}

/// Records the phone's GPS during a ski day so the Ski Day screen can draw a map and measure speed and
/// vertical (Pulse Lab). Unlike the workout route recorder it keeps altitude and speed and has no
/// running-speed gate, since skiing is faster than any run. Fixes are appended to one JSON-lines file
/// per local day under Application Support/ski-tracks and never leave the device.
@MainActor
final class SkiTrackRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = SkiTrackRecorder()

    @Published private(set) var isRecording = false
    @Published private(set) var fixCount = 0
    @Published private(set) var lastError: String?

    private let manager = CLLocationManager()
    private var pending: [SkiTrackFix] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        lastError = nil
        fixCount = 0
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        isRecording = true
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        flush()
        isRecording = false
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.compactMap { l -> SkiTrackFix? in
            guard l.horizontalAccuracy >= 0, l.horizontalAccuracy <= 50 else { return nil }
            return SkiTrackFix(ts: Int(l.timestamp.timeIntervalSince1970),
                               lat: l.coordinate.latitude, lon: l.coordinate.longitude,
                               altM: l.verticalAccuracy >= 0 ? l.altitude : nil,
                               speedMps: l.speed >= 0 ? l.speed : nil)
        }
        Task { @MainActor in
            self.pending.append(contentsOf: fixes)
            self.fixCount += fixes.count
            if self.pending.count >= 20 { self.flush() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let text = error.localizedDescription
        Task { @MainActor in self.lastError = text }
    }

    private func flush() {
        guard !pending.isEmpty else { return }
        let byDay = Dictionary(grouping: pending) { Self.dayKey(Date(timeIntervalSince1970: TimeInterval($0.ts))) }
        pending.removeAll()
        let enc = JSONEncoder()
        for (day, fixes) in byDay {
            let url = Self.fileURL(day: day)
            var blob = Data()
            for f in fixes {
                if let line = try? enc.encode(f) { blob.append(line); blob.append(0x0A) }
            }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(blob); try? h.close()
            } else {
                try? blob.write(to: url)
            }
        }
    }

    // MARK: Storage

    nonisolated static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    nonisolated static func fileURL(day: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ski-tracks", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("\(day).jsonl")
    }

    /// Every stored fix for a local day, oldest first.
    nonisolated static func load(day: String) -> [SkiTrackFix] {
        guard let data = try? Data(contentsOf: fileURL(day: day)) else { return [] }
        let dec = JSONDecoder()
        return data.split(separator: 0x0A).compactMap { try? dec.decode(SkiTrackFix.self, from: Data($0)) }
            .sorted { $0.ts < $1.ts }
    }
}
