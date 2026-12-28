import SwiftUI
import MapKit
import StrandAnalytics
import StrandDesign
import WhoopProtocol
import WhoopStore

/// Ski: one day cut into runs, lifts, stops and breaks from the strap, with the phone's GPS on top when
/// it was recorded.
struct PLSkiView: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var recorder = SkiTrackRecorder.shared
    @State private var day: Date?
    @State private var result = SkiDayResult()
    @State private var loading = false
    @State private var selected: Int?
    @State private var picking = false

    private var skiDays: [Date] {
        var seen = Set<Date>()
        return state.workouts.filter(\.isSki)
            .map { Calendar.current.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0.startTs))) }
            .filter { seen.insert($0).inserted }.sorted()
    }

    var body: some View {
        let shown = day ?? Calendar.current.startOfDay(for: Date())
        PLPage(overline: overline(shown), title: "Ski day", refresh: { await repo.refresh(); await load() }) {
            HStack(spacing: 6) {
                PLRoundButton(icon: "calendar", label: "Pick a day") { picking = true }
                PLStepper(canGoBack: skiDays.contains { $0 < shown }, canGoForward: skiDays.contains { $0 > shown }, what: "ski day") { delta in
                    day = delta < 0 ? skiDays.last { $0 < shown } : skiDays.first { $0 > shown }
                }
            }
        } content: {
            if let s = result.summary, s.runs > 0 { found(s) } else { nothing; mapCard(nil) }
        }
        .task(id: state.workouts.count) { chooseDay() }
        .task(id: day) { selected = nil; await load() }
        .onChange(of: state.skiDay) { _, asked in if asked != nil { chooseDay() } }
        .sheet(isPresented: $picking) {
            PLSheetPage(title: "Pick a day", subtitle: "Any day you wore the strap can be replayed.") {
                DatePicker(selection: Binding(get: { shown }, set: { day = Calendar.current.startOfDay(for: $0) }), in: ...Date(), displayedComponents: .date) {
                    Text(verbatim: "Day")
                }
                .datePickerStyle(.graphical).labelsHidden()
            }
            .presentationDetents([.large])
        }
    }

    private func overline(_ day: Date) -> String {
        let date = PLFormat.date(day, "EEEE, d MMMM")
        guard let a = result.active.first?.startSec, let b = result.active.last?.endSec else { return date }
        return "\(date) · \(PLFormat.time(a)) → \(PLFormat.time(b))"
    }

    /// The day another screen asked for, else the last ski workout.
    private func chooseDay() {
        if let asked = state.skiDay {
            day = Calendar.current.startOfDay(for: asked)
            state.skiDay = nil
        } else if day == nil {
            day = skiDays.last
        }
    }

    private var nothing: some View {
        PLCard {
            Text(verbatim: loading ? "Reading the strap data…" : skiDays.isEmpty && day == nil
                 ? "No ski day yet. Wear the strap on the slopes and your runs, lifts and breaks show up here after it syncs."
                 : "No ski runs found on this day. Pick a day you skied with the strap on.").plNote()
        }
    }

    @ViewBuilder private func found(_ s: SkiDaySummary) -> some View {
        PLTiles([.init("\(s.runs)", "Runs"), .init("\(s.lifts)", "Lifts"),
                 .init(distance.map { "\(PLFormat.one($0 / 1000)) km" } ?? "–", "Distance")])
        PLTiles([.init(PLFormat.hm(Double(s.runSeconds) / 60), "Skiing"), .init(PLFormat.hm(Double(s.liftSeconds) / 60), "On lifts"),
                 .init(PLFormat.hm(Double(s.breakSeconds) / 60), "Breaks")])
        mapCard(s)
        timeline.id("guide-timeline")
        PLCard(title: "Heart rate, per minute", value: s.maxBpm.map { "peak \($0) bpm" } ?? "") {
            if let range {
                PLLineChart(points: result.heart, range: range, color: PL.ink,
                            bands: result.active.map { .init(from: $0.startSec, to: $0.endSec, color: PLSkiView.color($0.state), opacity: $0.state == .stop ? 0.1 : 0.16) },
                            maxGap: 300, height: 100)
                PLAxis(labels: [PLFormat.time(range.lowerBound), PLFormat.time((range.lowerBound + range.upperBound) / 2), PLFormat.time(range.upperBound)])
            }
        }
        if let top = result.track.compactMap(\.altM).max(), top >= 1500 {
            PLCard(title: "Workout note") {
                Text(verbatim: "High up: your day reached \(PLFormat.int(top)) m. Heart rate runs higher for the same effort at altitude, so this day's strain reads a little high. The note explains your numbers, it never changes them.").plNote()
            }
        }
        PLCard(title: "Ghost run") {
            Text(verbatim: "Run against a ghost that holds your goal pace, with beeps when you drift off it. It works for running for now: skiing against your own best run still needs building.").plNote()
            Button { state.gymMode = .run; state.go(.gym) } label: { Text(verbatim: "Open Ghost run") }.buttonStyle(.plGhost)
        }
        if let range {
            PLStravaCard(name: "Ski day", startTs: workout?.startTs ?? range.lowerBound, endTs: workout?.endTs ?? range.upperBound,
                         sport: workout?.sport ?? "Skiing", row: workout,
                         fixes: result.track.map { .init(ts: $0.ts, lat: $0.lat, lon: $0.lon) })
        }
    }

    private var range: ClosedRange<Int>? {
        guard let a = result.active.first?.startSec, let b = result.active.last?.endSec, b > a else { return nil }
        return a...b
    }

    private var workout: WorkoutRow? { day.flatMap { state.workouts(on: $0).first(where: \.isSki) } }

    private var distance: Double? { result.trackDistance ?? workout?.distanceM.flatMap { $0 > 0 ? $0 : nil } }

    // MARK: Map

    private func mapCard(_ s: SkiDaySummary?) -> some View {
        PLCard(title: "Map") {
            Button {
                if recorder.isRecording { recorder.stop(); Task { await load() } } else { recorder.start() }
            } label: { Text(verbatim: recorder.isRecording ? "● Recording ski day… tap to stop" : "Record ski day") }
                .buttonStyle(PLButtonStyle(kind: recorder.isRecording ? .stop : .ghost))
            if recorder.isRecording { Text(verbatim: "\(PLFormat.int(Double(recorder.fixCount))) GPS points so far. You can lock your phone.").plSmall() }
            if let error = recorder.lastError { Text(verbatim: error).font(PL.font(12.5)).foregroundStyle(PL.warn) }
            if result.track.count >= 2 {
                PLTiles([.init(s?.maxSpeedMps.map { "\(Int(($0 * 3.6).rounded())) km/h" } ?? "–", "Max speed"),
                         .init(s?.verticalDownMeters.map { "\(PLFormat.int($0)) m" } ?? "–", "Vertical down"),
                         .init(result.trackDistance.map { "\(PLFormat.one($0 / 1000)) km" } ?? "–", "Distance")])
                PLSkiMap(track: result.track, segments: result.segments)
                    .frame(height: 230).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                PLLegend(items: [(PL.mint, "Run"), (PL.strain, "Lift"), (PL.warn, "Break")])
            } else if s != nil {
                Text(verbatim: "No GPS was recorded on this day, so there is no route, speed or vertical.").plSmall()
            }
            Text(verbatim: "Tap Record before your first lift. GPS runs with the screen off and stays on the phone; climbs mark lifts, speed gives max speed, descent gives vertical.").plNote()
        }
    }

    // MARK: Timeline

    private var timeline: some View {
        PLCard(title: "Timeline", value: "tap a block") {
            GeometryReader { geo in
                let total = CGFloat(max(1, result.active.reduce(0) { $0 + $1.durationSec }))
                HStack(spacing: 0) {
                    ForEach(result.active.indices, id: \.self) { i in
                        let seg = result.active[i]
                        Rectangle().fill(PLSkiView.color(seg.state)).opacity(seg.isShort && seg.state == .run ? 0.45 : 1)
                            .overlay { if selected == i { Rectangle().strokeBorder(.white, lineWidth: 2) } }
                            .frame(width: geo.size.width * CGFloat(seg.durationSec) / total)
                    }
                }
                .contentShape(Rectangle())
                // One gesture over the strip: many blocks are only a few points wide.
                .gesture(DragGesture(minimumDistance: 0).onEnded { g in
                    guard abs(g.translation.height) < 20 else { return }
                    selected = index(at: g.location.x / geo.size.width * total)
                })
            }
            .frame(height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "Ski day timeline"))
            .accessibilityValue(Text(verbatim: selected.map { describe($0) } ?? "\(result.active.count) blocks"))
            .accessibilityAdjustableAction { direction in
                let next = (selected ?? -1) + (direction == .increment ? 1 : -1)
                if result.active.indices.contains(next) { selected = next }
            }
            PLLegend(items: [(PL.mint, "Run"), (PL.strain, "Lift"), (PL.stop, "Stop"), (PL.warn, "Break")])
            Text(verbatim: selected.map { describe($0) }
                 ?? "Lifts are found from the strap alone: long, still stretches at a steady heart rate between bursts of movement.").plNote()
        }
    }

    private func index(at seconds: CGFloat) -> Int? {
        var end: CGFloat = 0
        return result.active.firstIndex { end += CGFloat($0.durationSec); return seconds < end }
    }

    private func describe(_ i: Int) -> String {
        guard result.active.indices.contains(i) else { return "" }
        let seg = result.active[i]
        var name = PLSkiView.name(seg.state)
        if seg.state == .run {
            name += seg.isShort ? " (under 90 s, not counted)" : " \(result.active[...i].filter { $0.state == .run && !$0.isShort }.count)"
        }
        let bpm = seg.avgBpm.map { " · avg \($0)" + (seg.maxBpm.map { ", max \($0)" } ?? "") + " bpm" } ?? ""
        return "\(name) · \(PLFormat.time(seg.startSec)) → \(PLFormat.time(seg.endSec)) · \(PLFormat.one(Double(seg.durationSec) / 60)) min\(bpm)"
    }

    static func color(_ state: SkiState) -> Color {
        switch state {
        case .run: return PL.mint
        case .lift, .walkOrDragLift: return PL.strain
        case .stop: return PL.stop
        case .breakTime: return PL.warn
        }
    }

    static func name(_ state: SkiState) -> String {
        switch state {
        case .run: return "Run"
        case .lift: return "Lift"
        case .walkOrDragLift: return "Drag lift or walk"
        case .stop: return "Stop"
        case .breakTime: return "Break"
        }
    }

    private func load() async {
        guard let day else { return }
        loading = true
        let loaded = await SkiDayResult.load(day: day, repo: repo)
        guard !Task.isCancelled else { return }
        result = loaded
        loading = false
    }
}

/// One ski day read from the strap (and the phone's GPS track, when there is one).
struct SkiDayResult {
    var segments: [SkiSegment] = []
    var summary: SkiDaySummary?
    var track: [SkiTrackFix] = []
    var heart: [(ts: Int, value: Double)] = []

    /// From the first run or lift to the last, so the morning and evening don't stretch the timeline.
    var active: [SkiSegment] {
        let moving: (SkiSegment) -> Bool = { ($0.state == .run && !$0.isShort) || $0.state == .lift }
        guard let a = segments.firstIndex(where: moving), let b = segments.lastIndex(where: moving) else { return [] }
        return Array(segments[a...b])
    }

    var trackDistance: Double? {
        guard track.count >= 2 else { return nil }
        return zip(track, track.dropFirst()).reduce(0) { sum, pair in
            // A long hole in the track isn't a straight line on the snow.
            guard pair.1.ts - pair.0.ts <= 60 else { return sum }
            return sum + CLLocation(latitude: pair.0.lat, longitude: pair.0.lon).distance(from: CLLocation(latitude: pair.1.lat, longitude: pair.1.lon))
        }
    }

    /// Lifts run roughly 08:30 to 17:00; 08:00 to 18:00 leaves sleep and the evening out.
    @MainActor static func load(day: Date, repo: Repository) async -> SkiDayResult {
        let cal = Calendar.current, start = cal.startOfDay(for: day)
        guard let from = cal.date(byAdding: .hour, value: 8, to: start), let to = cal.date(byAdding: .hour, value: 18, to: start) else { return .init() }
        let a = Int(from.timeIntervalSince1970), b = Int(to.timeIntervalSince1970)
        let gravity = await repo.gravitySamplesUnion(from: a, to: b, limit: 100_000)
        let hr = await repo.hrSamples(from: a, to: b, limit: 100_000)
        var steps: [StepSample] = []
        if let store = await repo.storeHandle() {
            steps = (try? await store.stepSamples(deviceId: repo.deviceId, from: a, to: b, limit: 100_000)) ?? []
        }
        let track = SkiTrackRecorder.load(day: SkiTrackRecorder.dayKey(start)).filter { $0.ts >= a && $0.ts < b }
        let motion = gravity.map { SkiMotionSample(ts: $0.ts, dynAccelG: $0.dynAccel) }
        guard motion.contains(where: { $0.dynAccelG != nil }) else { return SkiDayResult(track: track) }
        let heart = hr.map { SkiHRSample(ts: $0.ts, bpm: $0.bpm) }
        let counter = steps.map { SkiStepSample(ts: $0.ts, counter: $0.counter) }
        let gps = track.map { SkiGPSSample(ts: $0.ts, altitudeM: $0.altM, speedMps: $0.speedMps) }
        let (segments, summary) = await Task.detached(priority: .userInitiated) { () -> ([SkiSegment], SkiDaySummary) in
            let classifier = SkiDayClassifier()
            let segments = classifier.classify(start: a, end: b, motion: motion, heartRate: heart, steps: counter, gps: gps)
            return (segments, classifier.summarize(segments))
        }.value
        let minutes = await repo.hrBuckets(from: a, to: b, bucketSeconds: 60)
        return SkiDayResult(segments: segments, summary: summary, track: track, heart: minutes.map { ($0.ts, $0.bpm) })
    }
}

/// The GPS route, coloured like the timeline.
private struct PLSkiMap: View {
    let track: [SkiTrackFix]
    let segments: [SkiSegment]

    var body: some View {
        let parts = pieces
        Map {
            ForEach(parts.indices, id: \.self) { i in
                MapPolyline(coordinates: parts[i].points).stroke(PLSkiView.color(parts[i].state), lineWidth: 4)
            }
        }
        .mapStyle(.standard(elevation: .realistic))
    }

    private var pieces: [(state: SkiState, points: [CLLocationCoordinate2D])] {
        var out: [(state: SkiState, points: [CLLocationCoordinate2D])] = [], k = 0
        for seg in segments {
            while k < track.count, track[k].ts < seg.startSec { k += 1 }
            var points: [CLLocationCoordinate2D] = out.last?.points.last.map { [$0] } ?? []
            while k < track.count, track[k].ts < seg.endSec {
                points.append(CLLocationCoordinate2D(latitude: track[k].lat, longitude: track[k].lon))
                k += 1
            }
            if points.count >= 2 { out.append((seg.state, points)) }
        }
        return out
    }
}
