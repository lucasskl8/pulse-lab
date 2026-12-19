import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopProtocol
import MapKit

// MARK: - Ski day (Pulse Lab)
//
// Replays one ski day from the strap's own 1 Hz streams: motion (dynamic acceleration), heart rate and
// the step counter. `SkiDayClassifier` (Packages/StrandAnalytics) cuts the day into runs, lifts, stops
// and breaks; this screen only reads the streams, runs the classifier off the main actor and draws the
// result. With a phone GPS track recorded by `SkiTrackRecorder` it also draws the route on a map, coloured
// by segment, and reports max speed and vertical; without one it stays strap-only.

/// Local-time window a ski day is analysed over. Lifts run roughly 08:30–17:00, so 08:00–18:00 keeps
/// the morning walk to the lift and the last run while leaving sleep and the evening out.
private let skiDayStartHour = 8
private let skiDayEndHour = 18

struct SkiDayView: View {
    @EnvironmentObject var repo: Repository

    @State private var day: Date = Calendar.current.startOfDay(for: Date())
    @State private var segments: [SkiSegment] = []
    @State private var summary: SkiDaySummary?
    @State private var hasMotion = false
    @State private var track: [SkiTrackFix] = []
    @ObservedObject private var recorder = SkiTrackRecorder.shared
    @State private var loading = false

    var body: some View {
        ScreenScaffold(title: "Ski Day", subtitle: "Runs, lifts and breaks from your strap") {
            NoopCard {
                DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .tint(StrandPalette.accent)
            }

            recordCard

            if loading {
                NoopCard {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Reading the strap data…")
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let summary, hasMotion, summary.runs > 0 {
                tiles(summary)
                if track.count >= 2 {
                    SectionHeader("Map")
                    NoopCard(padding: 0) {
                        SkiRouteMap(track: track, segments: segments)
                            .frame(height: 280)
                            .clipShape(RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous))
                    }
                }
                SectionHeader("Timeline")
                NoopCard { SkiTimelineStrip(segments: segments) }
                SectionHeader("Segments")
                NoopCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(segments.filter { $0.state != .stop && !$0.isShort }, id: \.startSec) { seg in
                            SkiSegmentRow(segment: seg)
                        }
                    }
                }
                if track.count < 2 {
                    Text("No GPS track for this day. Tap Record ski day next time to get the map, speed and vertical.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            } else {
                NoopCard {
                    Text("No ski runs found on this day. Pick a day you skied with the strap on.")
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .task(id: day) { await load() }
    }

    @ViewBuilder
    private func tiles(_ s: SkiDaySummary) -> some View {
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        LazyVGrid(columns: columns, spacing: 12) {
            StatTile(label: "Runs", value: "\(s.runs)", accent: StrandPalette.metricCyan)
            StatTile(label: "Lifts", value: "\(s.lifts)", accent: StrandPalette.metricPurple)
            StatTile(label: "Time skiing", value: skiDuration(s.runSeconds))
            StatTile(label: "Time on lifts", value: skiDuration(s.liftSeconds))
            StatTile(label: "Run heart rate", value: s.avgRunBpm.map { "\($0) bpm" } ?? "–")
            StatTile(label: "Max heart rate", value: s.maxBpm.map { "\($0) bpm" } ?? "–",
                     accent: StrandPalette.zone5)
            if let v = s.maxSpeedMps {
                StatTile(label: "Max speed", value: "\(Int((v * 3.6).rounded())) km/h", accent: StrandPalette.metricAmber)
            }
            if let d = s.verticalDownMeters {
                StatTile(label: "Vertical down", value: "\(Int(d.rounded())) m")
            }
        }
    }

    /// Start or stop the phone GPS for today's ski day. Recording keeps going with the screen off.
    private var recordCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    if recorder.isRecording { recorder.stop(); Task { await load() } } else { recorder.start() }
                } label: {
                    Label(recorder.isRecording ? String(localized: "Stop recording") : String(localized: "Record ski day"),
                          systemImage: recorder.isRecording ? "stop.circle.fill" : "location.circle.fill")
                        .font(StrandFont.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(recorder.isRecording ? StrandPalette.statusCritical : StrandPalette.accent)
                if recorder.isRecording {
                    Text("Recording GPS: \(recorder.fixCount) points. You can lock your phone.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                } else {
                    Text("Uses the phone's GPS for the map, max speed and vertical. It costs battery, so stop it when you're done.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                if let err = recorder.lastError {
                    Text(verbatim: err)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.statusWarning)
                }
            }
        }
    }

    private func load() async {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        guard let from = cal.date(byAdding: .hour, value: skiDayStartHour, to: dayStart),
              let to = cal.date(byAdding: .hour, value: skiDayEndHour, to: dayStart) else { return }
        let a = Int(from.timeIntervalSince1970), b = Int(to.timeIntervalSince1970)
        loading = true
        defer { loading = false }

        let gravity = await repo.gravitySamplesUnion(from: a, to: b, limit: 100_000)
        let hr = await repo.hrSamples(from: a, to: b, limit: 100_000)
        var steps: [StepSample] = []
        if let store = await repo.storeHandle() {
            steps = (try? await store.stepSamples(deviceId: repo.deviceId, from: a, to: b, limit: 100_000)) ?? []
        }
        let fixes = SkiTrackRecorder.load(day: SkiTrackRecorder.dayKey(dayStart))
            .filter { $0.ts >= a && $0.ts < b }
        guard !Task.isCancelled else { return }

        let gps = fixes.map { SkiGPSSample(ts: $0.ts, altitudeM: $0.altM, speedMps: $0.speedMps) }
        let motion = gravity.map { SkiMotionSample(ts: $0.ts, dynAccelG: $0.dynAccel) }
        let heart = hr.map { SkiHRSample(ts: $0.ts, bpm: $0.bpm) }
        let counter = steps.map { SkiStepSample(ts: $0.ts, counter: $0.counter) }
        let result = await Task.detached(priority: .userInitiated) { () -> ([SkiSegment], SkiDaySummary) in
            let classifier = SkiDayClassifier()
            let segs = classifier.classify(start: a, end: b, motion: motion, heartRate: heart, steps: counter, gps: gps)
            return (segs, classifier.summarize(segs))
        }.value
        guard !Task.isCancelled else { return }
        hasMotion = motion.contains { $0.dynAccelG != nil }
        track = fixes
        segments = result.0
        summary = result.1
    }
}

/// "1 h 05" / "42 min", from seconds.
private func skiDuration(_ seconds: Int) -> String {
    let minutes = max(0, seconds) / 60
    if minutes < 60 { return "\(minutes) min" }
    return String(format: "%d h %02d", minutes / 60, minutes % 60)
}

private func skiStateColor(_ state: SkiState) -> Color {
    switch state {
    case .run: return StrandPalette.metricCyan
    case .lift, .walkOrDragLift: return StrandPalette.metricPurple
    case .breakTime: return StrandPalette.textTertiary
    case .stop: return StrandPalette.hairline
    }
}

private func skiStateTitle(_ state: SkiState) -> String {
    switch state {
    case .run: return String(localized: "Run")
    case .lift: return String(localized: "Lift")
    case .walkOrDragLift: return String(localized: "Drag lift or walk")
    case .breakTime: return String(localized: "Break")
    case .stop: return String(localized: "Stop")
    }
}

/// The whole analysed window as one horizontal strip, each segment sized by its duration.
private struct SkiTimelineStrip: View {
    let segments: [SkiSegment]

    var body: some View {
        let total = max(1, segments.reduce(0) { $0 + $1.durationSec })
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(segments, id: \.startSec) { seg in
                        Rectangle()
                            .fill(skiStateColor(seg.state))
                            .frame(width: geo.size.width * CGFloat(seg.durationSec) / CGFloat(total))
                    }
                }
            }
            .frame(height: 28)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            HStack(spacing: 14) {
                legend(.run)
                legend(.lift)
                legend(.breakTime)
            }
        }
    }

    private func legend(_ state: SkiState) -> some View {
        HStack(spacing: 5) {
            Circle().fill(skiStateColor(state)).frame(width: 8, height: 8)
            Text(verbatim: skiStateTitle(state))
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
        }
    }
}

/// One segment: colour dot, state, local start–end time, duration and average heart rate.
private struct SkiSegmentRow: View {
    let segment: SkiSegment

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(skiStateColor(segment.state)).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: skiStateTitle(segment.state))
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(verbatim: timeRange)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: skiDuration(segment.durationSec))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
                if let bpm = segment.avgBpm {
                    Text(verbatim: "\(bpm) bpm")
                        .font(StrandFont.captionNumber)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) {
            Rectangle().fill(StrandPalette.hairline).frame(height: 1).padding(.leading, 16)
        }
    }

    private var timeRange: String {
        let a = Date(timeIntervalSince1970: TimeInterval(segment.startSec))
        let b = Date(timeIntervalSince1970: TimeInterval(segment.endSec))
        return "\(a.formatted(date: .omitted, time: .shortened)) – \(b.formatted(date: .omitted, time: .shortened))"
    }
}

/// The ski day's GPS track on a map, one polyline per segment, coloured like the timeline.
private struct SkiRouteMap: View {
    let track: [SkiTrackFix]
    let segments: [SkiSegment]

    var body: some View {
        let parts = pieces
        Map {
            ForEach(parts.indices, id: \.self) { i in
                MapPolyline(coordinates: parts[i].coords)
                    .stroke(skiStateColor(parts[i].state), lineWidth: 4)
            }
        }
        .mapStyle(.standard(elevation: .realistic))
    }

    /// Consecutive fixes grouped by the segment they fall in; fixes outside every segment are dropped.
    private var pieces: [(state: SkiState, coords: [CLLocationCoordinate2D])] {
        var out: [(state: SkiState, coords: [CLLocationCoordinate2D])] = []
        var k = 0
        for seg in segments {
            var coords: [CLLocationCoordinate2D] = []
            while k < track.count && track[k].ts < seg.startSec { k += 1 }
            var j = k
            while j < track.count && track[j].ts < seg.endSec {
                coords.append(CLLocationCoordinate2D(latitude: track[j].lat, longitude: track[j].lon))
                j += 1
            }
            if let last = out.last?.coords.last { coords.insert(last, at: 0) }
            if coords.count >= 2 { out.append((seg.state, coords)) }
            k = j
        }
        return out
    }
}
