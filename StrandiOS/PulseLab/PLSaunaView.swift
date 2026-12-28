import StrandDesign
import SwiftUI
import WhoopStore

extension WorkoutRow {
    var isSauna: Bool { sport == WorkoutCatalog.saunaSport }
}

/// Saunas: a timer that runs on the clock, and a way to log one afterwards. Each is saved as its own entry
/// next to the day's workouts, without calories or strain, which the heat would inflate.
struct PLSaunaView: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var session: LiftSessionController
    /// Unix time the running sauna began, 0 when none. Kept so a closed app loses nothing.
    @AppStorage(Self.startedKey) private var startedAt = 0
    @State private var logging: Draft?
    @State private var note: String?
    @State private var busy = false

    static let startedKey = "pulselab.sauna.startedAt"
    static let question = "Did you use a sauna?"
    /// Past this the timer was most likely forgotten, so the times are asked for instead of saved.
    static let forgottenAfter = 90 * 60

    struct Draft: Identifiable { let id = UUID(); let start: Date; let minutes: Int }

    private var saunas: [WorkoutRow] { state.workouts.filter(\.isSauna) }

    var body: some View {
        PLHeader(overline: startedAt > 0 ? "In progress" : "Timer or by hand", title: "Sauna") {}
        PLCard {
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: startedAt > 0 ? "Since \(PLFormat.time(startedAt))" : "Ready").font(PL.font(13)).foregroundStyle(PL.mute)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(verbatim: heartRate.map { "\($0)" } ?? "–").font(PL.font(46, .heavy)).tracking(-1).foregroundStyle(PL.ink)
                            Text(verbatim: "bpm").font(PL.font(15, .medium)).foregroundStyle(PL.mute)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(verbatim: PLFormat.clock(startedAt > 0 ? Int(clock.date.timeIntervalSince1970) - startedAt : 0))
                        .font(PL.mono(36)).foregroundStyle(PL.mint).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            if startedAt > 0 {
                Button(action: end) { Text(verbatim: "End sauna") }.buttonStyle(.plMint).disabled(busy)
                Button { startedAt = 0; note = "Nothing was saved." } label: { Text(verbatim: "Cancel without saving") }.buttonStyle(.plGhost)
            } else {
                Button { note = nil; startedAt = Int(Date().timeIntervalSince1970) } label: { Text(verbatim: "Start sauna") }.buttonStyle(.plMint).disabled(busy)
                Button { logging = Draft(start: Date().addingTimeInterval(-15 * 60), minutes: 15) } label: { Text(verbatim: "Log one you already did") }
                    .buttonStyle(.plGhost).disabled(busy)
            }
            if session.isActive {
                Text(verbatim: "Your workout is still running. Finish it first, or the sauna counts as part of it.").font(PL.font(13)).foregroundStyle(PL.warn)
            }
            if let note { Text(verbatim: note).plSmall() }
            Text(verbatim: "You can leave your phone outside: the timer keeps going. Drink water, and get out if you feel dizzy or unwell.").plSmall()
        }
        if !saunas.isEmpty {
            PLCard(title: "Your saunas", value: "\(saunas.count)") {
                ForEach(saunas.prefix(6), id: \.startTs) { row in
                    PLInset {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: "\(PLFormat.date(Date(timeIntervalSince1970: TimeInterval(row.startTs)), "EEE d MMM")), \(PLFormat.time(row.startTs))")
                                    .font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                                Text(verbatim: "\(row.minutes) min" + (row.avgHr.map { " · avg \($0) bpm" } ?? "")).font(PL.font(12.5)).foregroundStyle(PL.mute)
                            }
                            Spacer(minLength: 8)
                            PLRoundButton(icon: "xmark", label: "Remove this sauna") { remove(row) }.disabled(busy)
                        }
                    }
                }
            }
        }
        Text(verbatim: "Heat raises your heart rate without exercise, so a sauna gets no calories or strain of its own. Your day's strain counts your heart rate all day, so it can still go up a little. Each sauna also answers the sauna question in your journal.")
            .plSmall().padding(.horizontal, 2)
            .sheet(item: $logging) { draft in PLSaunaSheet(draft: draft, taken: saunas) { startedAt = 0; save($0) } }
    }

    private var heartRate: Int? { startedAt > 0 && live.connected ? live.heartRate.flatMap { $0 > 0 ? $0 : nil } : nil }

    private func end() {
        let now = Int(Date().timeIntervalSince1970), length = now - startedAt
        if length < 60 {
            startedAt = 0
            note = "Under a minute, so nothing was saved."
        } else if length > Self.forgottenAfter {
            // The timer stays until the real times are saved.
            logging = Draft(start: Date(timeIntervalSince1970: TimeInterval(startedAt)), minutes: 15)
        } else {
            let span = startedAt..<now
            startedAt = 0
            save(span)
        }
    }

    private func save(_ span: Range<Int>) {
        busy = true
        Task {
            // Heart rate is read from the strap's own record when shown, also if it syncs later.
            await repo.saveManualWorkout(WorkoutRow(
                startTs: span.lowerBound, endTs: span.upperBound, sport: WorkoutCatalog.saunaSport, source: "manual",
                durationS: Double(span.count), energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                distanceM: nil, zonesJSON: nil, notes: nil, steps: nil))
            await repo.saveJournalAnswer(day: day(span.lowerBound), question: Self.question, answeredYes: true)
            await reload()
            note = state.workouts.contains { $0.isSauna && $0.startTs == span.lowerBound } ? "Saved." : "The sauna could not be saved."
            busy = false
        }
    }

    private func remove(_ row: WorkoutRow) {
        busy = true
        Task {
            await repo.deleteWorkout(row)
            await reload()
            if !saunas.contains(where: { day($0.startTs) == day(row.startTs) }) {
                await repo.clearJournalAnswer(day: day(row.startTs), question: Self.question)
            }
            busy = false
        }
    }

    private func reload() async {
        await repo.refresh()
        await state.load(repo)
    }

    private func day(_ ts: Int) -> String { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(ts))) }
}

/// Logs a sauna by hand, or corrects a timer that was left running.
private struct PLSaunaSheet: View {
    let taken: [WorkoutRow]
    let save: (Range<Int>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var length: Int

    init(draft: PLSaunaView.Draft, taken: [WorkoutRow], save: @escaping (Range<Int>) -> Void) {
        self.taken = taken
        self.save = save
        _start = State(initialValue: draft.start)
        _length = State(initialValue: draft.minutes)
    }

    private var span: Range<Int> {
        let from = Int(start.timeIntervalSince1970) / 60 * 60
        return from..<(from + length * 60)
    }

    private var problem: String? {
        if span.upperBound > Int(Date().timeIntervalSince1970) { return "That sauna would end in the future." }
        if taken.contains(where: { $0.startTs < span.upperBound && $0.endTs > span.lowerBound }) { return "You already have a sauna at that time." }
        return nil
    }

    var body: some View {
        PLSheetPage(title: "Log a sauna", subtitle: "If you wore the strap, its heart rate is added.") {
            PLInset {
                HStack {
                    Text(verbatim: "Started").font(PL.font(15)).foregroundStyle(PL.ink)
                    Spacer()
                    DatePicker(selection: $start, in: ...Date(), displayedComponents: [.date, .hourAndMinute]) { Text(verbatim: "Started") }
                        .labelsHidden().tint(PL.mint)
                }
            }
            PLInset { PLAdjust(label: "Length", value: "\(length) min", width: 64) { length = min(120, max(1, length + $0)) } }
            PLSegment(options: [10, 15, 20, 30].map { ($0, "\($0) min") }, selection: $length)
            Text(verbatim: problem ?? "Until \(PLFormat.time(span.upperBound)).").font(PL.font(13)).foregroundStyle(problem == nil ? PL.mute : PL.warn)
            Button { save(span); dismiss() } label: { Text(verbatim: "Add sauna") }.buttonStyle(.plMint).disabled(problem != nil)
        }
    }
}

/// Offered for a few hours after a workout, until a sauna is logged.
struct PLSaunaAfterWorkout: View {
    @EnvironmentObject private var state: PLState
    @AppStorage(PLSaunaView.startedKey) private var startedAt = 0

    var body: some View {
        let now = Int(Date().timeIntervalSince1970)
        if startedAt == 0, let last = state.workouts.first, !last.isSauna, last.endTs <= now, now - last.endTs < 3 * 3600 {
            PLCard {
                Text(verbatim: "Sauna after your workout?").font(PL.font(17, .bold)).foregroundStyle(PL.ink)
                Text(verbatim: "Your last workout ended at \(PLFormat.time(last.endTs)). Time a sauna, or add one you already did.").plNote()
                Button { state.gymMode = .sauna } label: { Text(verbatim: "Add a sauna") }.buttonStyle(.plGhost)
            }
        }
    }
}
