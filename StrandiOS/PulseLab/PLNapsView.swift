import StrandDesign
import SwiftUI
import WhoopStore

/// Naps of the shown day: recorded ones, likely ones to confirm, and a way to log your own.
struct PLNapsSection: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @State private var likely: [Range<Int>] = []
    @State private var adding = false
    @State private var busy = false
    @State private var failed = false
    /// Start times of likely naps the wearer turned down, as "start:end".
    @AppStorage("pulselab.naps.dismissed") private var dismissed = ""

    var body: some View {
        let naps = state.naps[state.dayKey] ?? []
        let night = state.nights[state.dayKey] == nil ? nil : state.metric(repo)?.totalSleepMin
        PLCard {
            PLTiles([.init("\(naps.count)", naps.count == 1 ? "Nap" : "Naps"),
                     .init(PLFormat.hm(naps.reduce(0) { $0 + minutes($1.effectiveStartTs..<$1.endTs) }), "Nap time"),
                     .init(night.map { PLFormat.hm($0) } ?? "–", "Night before")])
        }
        ForEach(likely, id: \.lowerBound) { span in
            PLCard {
                Text(verbatim: "Did you nap here?").font(PL.font(17, .bold)).foregroundStyle(PL.ink)
                Text(verbatim: "\(window(span)) · \(PLFormat.hm(minutes(span))). You were still and your heart rate dropped.").plNote()
                HStack(spacing: 8) {
                    Button { save(span) } label: { Text(verbatim: "Yes, add it") }.buttonStyle(.plMint)
                    Button { dismiss(span) } label: { Text(verbatim: "No") }.buttonStyle(.plGhost)
                }
                .disabled(busy)
            }
        }
        PLCard(title: state.dayOffset == 0 ? "Naps today" : "Naps this day") {
            if naps.isEmpty { Text(verbatim: "None recorded.").plNote() }
            ForEach(naps, id: \.startTs) { nap in
                PLInset {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: window(nap.effectiveStartTs..<nap.endTs)).font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                            Text(verbatim: PLFormat.hm(minutes(nap.effectiveStartTs..<nap.endTs)) + (nap.userEdited ? " · added by you" : " · detected"))
                                .font(PL.font(12.5)).foregroundStyle(PL.mute)
                        }
                        Spacer(minLength: 8)
                        PLRoundButton(icon: "xmark", label: "Remove this nap") { remove(nap) }.disabled(busy)
                    }
                }
            }
            Button { adding = true } label: { Text(verbatim: "Log a nap") }.buttonStyle(.plMint).disabled(busy)
            if failed { Text(verbatim: "That nap could not be saved.").font(PL.font(13)).foregroundStyle(PL.warn) }
        }
        Text(verbatim: "Naps of 90 minutes or more are added by themselves. Shorter ones look a lot like sitting still, so Pulse Lab asks you first. This needs the strap on and synced.")
            .plSmall().padding(.horizontal, 2)
            .task(id: "\(state.dayKey)-\(state.sleepSpans.count)-\(repo.refreshSeq)") { await look() }
            .sheet(isPresented: $adding) { PLNapSheet(day: state.day, taken: state.sleepSpans) { save($0) } }
    }

    private func minutes(_ span: Range<Int>) -> Double { Double(span.count) / 60 }
    private func window(_ span: Range<Int>) -> String { "\(PLFormat.time(span.lowerBound)) to \(PLFormat.time(span.upperBound))" }

    private func save(_ span: Range<Int>) {
        busy = true
        failed = false
        Task {
            await repo.addManualNap(startTs: span.lowerBound, endTs: span.upperBound)
            // As after any sleep edit: scores that use the day's sleep are worked out again.
            await intelligence.analyzeRecent()
            await repo.refresh()
            await state.load(repo)
            failed = !state.sleepSpans.contains { $0.overlaps(span) }
            busy = false
        }
    }

    private func remove(_ nap: CachedSleepSession) {
        busy = true
        failed = false
        Task {
            await repo.deleteSleepSession(detectedStartTs: nap.startTs, endTs: nap.endTs)
            // Or the same stretch would be offered again as a likely nap.
            dismiss(nap.effectiveStartTs..<nap.endTs)
            await intelligence.analyzeRecent()
            await repo.refresh()
            busy = false
        }
    }

    private var turnedDown: [Range<Int>] {
        dismissed.split(separator: ",").compactMap { item in
            let parts = item.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 && parts[0] < parts[1] ? parts[0]..<parts[1] : nil
        }
    }

    private func dismiss(_ span: Range<Int>) {
        dismissed = (turnedDown.suffix(99) + [span]).map { "\($0.lowerBound):\($0.upperBound)" }.joined(separator: ",")
        likely.removeAll { $0.overlaps(span) }
    }

    private func look() async {
        let midnight = Calendar.current.startOfDay(for: state.day)
        guard let from = Calendar.current.date(byAdding: .hour, value: NapFinder.hours.lowerBound, to: midnight),
              let to = Calendar.current.date(byAdding: .hour, value: NapFinder.hours.upperBound, to: midnight) else { return }
        let start = Int(from.timeIntervalSince1970), end = min(Int(to.timeIntervalSince1970), Int(Date().timeIntervalSince1970))
        guard end > start else { likely = []; return }
        let gravity = await repo.gravitySamplesUnion(from: start, to: end)
        let rates = await repo.hrBuckets(from: start, to: end, bucketSeconds: 60)
        let sleep = state.sleepSpans + turnedDown
        let workouts = state.workouts.filter { $0.endTs > $0.startTs }.map { $0.startTs..<$0.endTs }
        let found = await Task.detached(priority: .utility) {
            let bpm = Dictionary(rates.map { ($0.ts, $0.bpm) }, uniquingKeysWith: { a, _ in a })
            return NapFinder.find(NapFinder.minutes(gravity: gravity, bpm: bpm), sleep: sleep, workouts: workouts)
        }.value
        guard !Task.isCancelled else { return }
        likely = found
    }
}

/// Logs a nap by hand.
private struct PLNapSheet: View {
    let day: Date
    let taken: [Range<Int>]
    let save: (Range<Int>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var length = 30

    init(day: Date, taken: [Range<Int>], save: @escaping (Range<Int>) -> Void) {
        self.day = day
        self.taken = taken
        self.save = save
        // Half an hour ago for today, early afternoon for an earlier day.
        let afternoon = Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: day) ?? day
        let recent = Date().addingTimeInterval(-1800)
        _start = State(initialValue: Calendar.current.isDateInToday(day) ? recent : min(afternoon, recent))
    }

    private var span: Range<Int> {
        let from = Int(start.timeIntervalSince1970) / 60 * 60
        return from..<(from + length * 60)
    }

    private var problem: String? {
        if span.upperBound > Int(Date().timeIntervalSince1970) { return "That nap would end in the future." }
        if taken.contains(where: { $0.overlaps(span) }) { return "You already have sleep recorded at that time." }
        return nil
    }

    var body: some View {
        PLSheetPage(title: "Log a nap", subtitle: "If you wore the strap, its data fills in the sleep stages.") {
            PLInset {
                HStack {
                    Text(verbatim: "Fell asleep").font(PL.font(15)).foregroundStyle(PL.ink)
                    Spacer()
                    DatePicker(selection: $start, in: ...Date(), displayedComponents: [.date, .hourAndMinute]) { Text(verbatim: "Fell asleep") }
                        .labelsHidden().tint(PL.mint)
                }
            }
            PLInset { PLAdjust(label: "Length", value: PLFormat.hm(Double(length)), width: 56) { length = min(240, max(5, length + $0 * 5)) } }
            PLSegment(options: [20, 30, 45, 60, 90].map { ($0, "\($0) min") }, selection: $length)
            Text(verbatim: problem ?? "Until \(PLFormat.time(span.upperBound)).").font(PL.font(13)).foregroundStyle(problem == nil ? PL.mute : PL.warn)
            Button { save(span); dismiss() } label: { Text(verbatim: "Add nap") }.buttonStyle(.plMint).disabled(problem != nil)
        }
    }
}
