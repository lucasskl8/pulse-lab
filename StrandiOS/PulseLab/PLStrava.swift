import SwiftUI
import StrandDesign
import WhoopStore

/// The Strava card shown under a ski day and a finished run.
struct PLStravaCard: View {
    let name: String
    let startTs: Int
    let endTs: Int
    let sport: String
    var row: WorkoutRow?
    /// GPS fixes recorded outside the workout recorder, such as a ski track.
    var fixes: [TcxExporter.Fix] = []
    @EnvironmentObject private var repo: Repository
    @State private var sending = false
    @State private var failed = false

    private var fileName: String { "pulse-lab-\(startTs).tcx" }

    var body: some View {
        PLCard {
            Text(verbatim: "Strava").font(PL.font(13.5, .semibold)).foregroundStyle(PL.mute)
            Button { sending = true } label: { Text(verbatim: "Send to Strava") }.buttonStyle(PLButtonStyle(kind: .strava))
            Text(verbatim: "Requires a paid Strava plan.").plSmall()
            Button { Task { await share() } } label: { Text(verbatim: "Share for Strava (free file)") }.buttonStyle(.plGhost)
            if failed { Text(verbatim: "The file could not be written. Check the free space on your phone.").plSmall() }
        }
        .sheet(isPresented: $sending) { StravaSendSheet(workoutName: name, fileName: fileName, makeTcx: { await tcx() }) }
    }

    private func tcx() async -> Data {
        let hr = await repo.hrSamples(from: startTs, to: endTs, limit: 100_000).map { TcxExporter.HR(ts: $0.ts, bpm: $0.bpm) }
        let recorded = (RouteStore.loadWithPoints(startTs: startTs, sport: sport)?.points ?? [])
            .map { TcxExporter.Fix(ts: Int($0.tMs / 1000), lat: $0.lat, lon: $0.lon) }
        let route = recorded.isEmpty ? fixes : recorded
        let (start, end, sport, row) = (startTs, endTs, sport, row)
        return await Task.detached(priority: .userInitiated) {
            TcxExporter.render(startTs: start, endTs: end, sport: sport, hr: hr, route: route, energyKcal: row?.energyKcal,
                               distanceM: row?.distanceM, avgHr: row?.avgHr, maxHr: row?.maxHr)
        }.value
    }

    @MainActor private func share() async {
        let data = await tcx()
        let url = NoopScratch.file(fileName)
        do { try data.write(to: url); failed = false } catch { failed = true; return }
        FileExport.exportFile(at: url, suggestedName: fileName)
    }
}
