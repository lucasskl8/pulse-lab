import Foundation

/// Builds a Garmin TCX file for one workout with its heart-rate trace, plus GPS positions when the
/// session recorded a route. Strava's free web upload (strava.com/upload) accepts TCX and keeps the
/// heart rate, so any workout, gym and ski sessions included, can reach Strava without its paid API
/// (Pulse Lab). Pure: no I/O, so it is easy to test and runs off the main actor.
enum TcxExporter {
    struct HR { let ts: Int; let bpm: Int }
    struct Fix { let ts: Int; let lat: Double; let lon: Double }

    /// TCX only knows three sports; Strava lets the wearer pick the real type after upload.
    static func tcxSport(_ sport: String) -> String {
        let s = sport.lowercased()
        if s.contains("run") { return "Running" }
        if s.contains("cycl") || s.contains("bik") || s.contains("ride") { return "Biking" }
        return "Other"
    }

    static func render(startTs: Int, endTs: Int, sport: String, hr: [HR], route: [Fix],
                       energyKcal: Double?, distanceM: Double?, avgHr: Int?, maxHr: Int?) -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        func time(_ ts: Int) -> String { iso.string(from: Date(timeIntervalSince1970: TimeInterval(ts))) }

        let inside = hr.filter { $0.ts >= startTs && $0.ts <= endTs }.sorted { $0.ts < $1.ts }
        let fixes = route.filter { $0.ts >= startTs && $0.ts <= endTs }.sorted { $0.ts < $1.ts }
        // One trackpoint per second that has either a heart-rate sample or a GPS fix.
        var byTs: [Int: (bpm: Int?, fix: Fix?)] = [:]
        for s in inside { byTs[s.ts, default: (nil, nil)].bpm = s.bpm }
        for f in fixes { byTs[f.ts, default: (nil, nil)].fix = f }

        let avg = avgHr ?? (inside.isEmpty ? nil : inside.map(\.bpm).reduce(0, +) / inside.count)
        let peak = maxHr ?? inside.map(\.bpm).max()

        var x = """
        <?xml version="1.0" encoding="UTF-8"?>
        <TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2">
          <Activities>
            <Activity Sport="\(tcxSport(sport))">
              <Id>\(time(startTs))</Id>
              <Lap StartTime="\(time(startTs))">
                <TotalTimeSeconds>\(max(0, endTs - startTs))</TotalTimeSeconds>
                <DistanceMeters>\(String(format: "%.1f", distanceM ?? 0))</DistanceMeters>
                <Calories>\(Int((energyKcal ?? 0).rounded()))</Calories>

        """
        if let avg { x += "        <AverageHeartRateBpm><Value>\(avg)</Value></AverageHeartRateBpm>\n" }
        if let peak { x += "        <MaximumHeartRateBpm><Value>\(peak)</Value></MaximumHeartRateBpm>\n" }
        x += "        <Intensity>Active</Intensity>\n        <TriggerMethod>Manual</TriggerMethod>\n        <Track>\n"
        for ts in byTs.keys.sorted() {
            let p = byTs[ts]!
            x += "          <Trackpoint><Time>\(time(ts))</Time>"
            if let f = p.fix {
                x += "<Position><LatitudeDegrees>\(String(format: "%.6f", f.lat))</LatitudeDegrees>"
                x += "<LongitudeDegrees>\(String(format: "%.6f", f.lon))</LongitudeDegrees></Position>"
            }
            if let b = p.bpm { x += "<HeartRateBpm><Value>\(b)</Value></HeartRateBpm>" }
            x += "</Trackpoint>\n"
        }
        x += """
                </Track>
              </Lap>
              <Creator xsi:type="Device_t" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><Name>Pulse Lab</Name></Creator>
            </Activity>
          </Activities>
        </TrainingCenterDatabase>

        """
        return Data(x.utf8)
    }
}
