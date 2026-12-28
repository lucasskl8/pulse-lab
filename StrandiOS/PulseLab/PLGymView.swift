import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

/// Gym: a lifting session, with or without a plan, a paced run or a sauna.
struct PLGymView: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var session: LiftSessionController

    var body: some View {
        PLPage(overline: "", title: "", refresh: { await repo.refresh() }) {
            PLSegment(options: [(PLState.GymMode.lift, "Lift"), (.run, "Run"), (.sauna, "Sauna")], selection: $state.gymMode)
            if state.gymMode != .sauna, !session.isActive, app.activeWorkout == nil { PLSaunaAfterWorkout() }
            switch state.gymMode {
            case .lift: PLLiftView()
            case .run: PLRunView()
            case .sauna: PLSaunaView()
            }
        }
    }
}

private struct PLLiftView: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: LiftSessionController
    @EnvironmentObject private var live: LiveState
    @StateObject private var voice = CoachVoiceInput()
    @AppStorage(LiftAutoRest.detectKey) private var autoRest = false
    @AppStorage(LiftAutoRest.modeKey) private var restMode = "time"
    @AppStorage(LiftAutoRest.restSecKey) private var restSeconds = 90
    @AppStorage("pulselab.gym.program") private var programId = ""

    @State private var programs: [LiftProgramRow] = []
    @State private var items: [LiftProgramItemRow] = []
    @State private var editing: String?
    @State private var creating = false
    @State private var revising = false
    @State private var adding = false
    @State private var known: [LiftExerciseRow] = []
    @State private var heard: String?

    private var program: LiftProgramRow? { programs.first { $0.id == programId } ?? programs.first }

    var body: some View {
        PLHeader(overline: session.isActive ? "In progress" : program == nil ? "No plan yet" : "Your plan",
                 title: session.isActive ? session.programName ?? "Workout" : program?.name ?? "Lift") {
            Button { state.sheet = .coachLink } label: { Text(verbatim: "Coach link") }.buttonStyle(PLButtonStyle(kind: .ghost, full: false, height: 38))
        }
        liveCard
        autoRestCard.id("guide-rest")
        planCard
        if let engine = session.engine, !engine.sets.isEmpty { loggedCard(engine) }
        PLIntervalCard()
        PLLastSessionCard()
            .task(id: "\(session.savedSessions)-\(repo.refreshSeq)") { await load() }
            .task(id: program?.id) { await loadItems() }
            .onChange(of: state.sheet) { _, sheet in if sheet == nil { Task { await load() } } }
            .sheet(isPresented: $creating) { PLPlanSheet(program: nil) { await saved($0) } }
            .sheet(isPresented: $adding) {
                PLExercisePicker(known: known, already: Set(session.engine?.plan.map(\.exercise) ?? [])) { names in Task { await addToWorkout(names) } }
            }
            .sheet(isPresented: $revising) { PLPlanSheet(program: program) { await saved($0) } }
    }

    // MARK: Live

    private var liveCard: some View {
        PLCard {
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: phase).font(PL.font(13)).foregroundStyle(PL.mute).lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(verbatim: heartRate.map { "\($0)" } ?? "–").font(PL.font(46, .heavy)).tracking(-1).foregroundStyle(PL.ink)
                            Text(verbatim: "bpm").font(PL.font(15, .medium)).foregroundStyle(PL.mute)
                        }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(verbatim: timerLabel).font(PL.font(13)).foregroundStyle(PL.mute)
                        Text(verbatim: timer(at: Int(clock.date.timeIntervalSince1970))).font(PL.mono(36)).foregroundStyle(PL.mint)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
            }
            HStack(spacing: 8) {
                Button(action: act) { Text(verbatim: action) }.buttonStyle(.plMint)
                Button(action: toggleVoice) {
                    Image(systemName: "mic").font(.system(size: 18, weight: .medium)).foregroundStyle(voice.isRecording ? PL.bad : PL.ink)
                        .frame(width: 46, height: 46).background(Circle().fill(PL.card2))
                        .overlay(Circle().strokeBorder(voice.isRecording ? PL.bad : PL.lineStrong))
                }
                .buttonStyle(.plain)
                .disabled(session.engine?.sets.isEmpty ?? true)
                .opacity(session.engine?.sets.isEmpty ?? true ? 0.45 : 1)
                .accessibilityLabel(Text(verbatim: "Log the last set by voice"))
            }
            .padding(.top, 4)
            Text(verbatim: hint).plSmall()
            if session.isActive {
                Button { session.isPresented = true } label: { Text(verbatim: "Open full log or finish") }.buttonStyle(.plGhost)
            } else {
                Button(action: dropIn) { Text(verbatim: "Drop-in workout, no plan") }.buttonStyle(.plGhost)
            }
        }
    }

    private var heartRate: Int? { session.isActive ? live.heartRate.flatMap { $0 > 0 ? $0 : nil } : nil }

    private var phase: String {
        guard let engine = session.engine else { return "Ready" }
        switch engine.stage {
        case .warmup: return "Warm-up"
        case .working(let slot): return "\(name(slot, engine)), set \(slot.setIndex + 1)"
        case .resting(let slot, _): return engine.isDropIn ? engine.slotAfter(slot).map { "Resting, next \(name($0, engine))" } ?? "Resting" : "Resting"
        case .finished: return "Workout done"
        }
    }

    private var action: String {
        guard let engine = session.engine else { return items.isEmpty ? "Make a plan" : "Start workout" }
        switch engine.stage {
        case .warmup: return engine.plan.isEmpty ? "Add an exercise" : "Start first set"
        case .working: return "End set"
        case .resting(let slot, _): return engine.slotAfter(slot) == nil ? "Finish workout" : "Skip rest, start next set"
        case .finished: return "Save workout"
        }
    }

    private var resting: Bool { if case .resting = session.engine?.stage { return true } else { return false } }

    private var timerLabel: String {
        guard resting || !session.isActive else { return "Time" }
        return restMode == "heartRate" && autoRest ? "Rest until HR" : "Rest timer"
    }

    private func timer(at now: Int) -> String {
        guard let engine = session.engine else { return restMode == "heartRate" && autoRest ? "≤ –" : PLFormat.clock(restSeconds > 0 ? restSeconds : 90) }
        if case .resting(_, let endsAt) = engine.stage {
            // Heart-rate rest has no planned end, so the time rested is what can be shown.
            return restMode == "heartRate" && autoRest ? PLFormat.clock(now - engine.stageStartedAt) : PLFormat.clock(endsAt - now)
        }
        return PLFormat.clock(now - engine.stageStartedAt)
    }

    private var hint: String {
        if voice.isRecording { return voice.partialTranscript.isEmpty ? "Listening… say “80 kilos, 5 reps”" : "“\(voice.partialTranscript)”" }
        if let message = voice.statusMessage { return message }
        if let heard { return heard }
        if let engine = session.engine, engine.isDropIn {
            if engine.plan.isEmpty { return "Time and heart rate count from now. Adding exercises is optional: finish whenever you like." }
            if case .working = engine.stage { return "Tap when the set is done. A set still running when you finish isn't saved." }
            if engine.stage != .finished, live.connected { return "You stay on the same exercise until you start another one below." }
        }
        if session.isActive, !live.connected { return "The strap isn't connected, so sets can't be detected. Tap to end each set." }
        return autoRest ? "Rest starts by itself when your heart rate peaks and drops after a set; one beep. Two beeps when rest is over."
                        : "Auto rest is off: tap to start each rest."
    }

    private func act() {
        heard = nil
        guard let engine = session.engine else {
            if items.isEmpty { makePlan() } else { Task { await start() } }
            return
        }
        switch engine.stage {
        case .finished: session.isPresented = true
        case .warmup where engine.plan.isEmpty: adding = true
        case .resting(let slot, _) where engine.slotAfter(slot) == nil: session.isPresented = true
        default: session.advance()
        }
    }

    private func makePlan() { if program == nil { creating = true } else { revising = true } }

    private func start() async {
        guard let program, !items.isEmpty, let store = await repo.storeHandle() else { return }
        let known = (try? await store.liftExercises(deviceId: repo.deviceId)) ?? []
        let plan = items.map { item -> LiftPlanItem in
            let exercise = known.first { $0.name == item.exercise }
            return LiftPlanItem(exercise: item.exercise, primaryMuscle: exercise?.primaryMuscle, secondaryMuscles: exercise?.secondaryMuscles ?? [],
                                targetSets: item.targetSets, restSec: item.restSec, targetRepsLow: item.targetRepsLow, targetRepsHigh: item.targetRepsHigh,
                                targetRpe: item.targetRpe, targetWeightKg: item.targetWeightKg, note: item.note, programItemId: item.id)
        }
        editing = nil
        session.start(plan: plan, programId: program.id, programName: program.name)
        // The controls live on this screen; the full log opens only when asked for.
        session.isPresented = false
    }

    /// Starts right away with an empty sheet; exercises are added as they are done.
    private func dropIn() {
        heard = nil
        editing = nil
        session.start(plan: [], programId: nil, programName: "Drop-in workout")
        session.isPresented = false
    }

    /// Goes to another exercise of a drop-in workout: its next set starts now.
    private func startSet(of exercise: Int) {
        guard let engine = session.engine else { return }
        if engine.slots(forExercise: exercise).allSatisfy(engine.isCompleted) { session.addSet(toExercise: exercise) }
        guard let next = session.engine.flatMap({ e in e.slots(forExercise: exercise).first { !e.isCompleted($0) } }) else { return }
        session.start(next)
    }

    // MARK: Voice

    private func toggleVoice() {
        if voice.isRecording {
            voice.stopTranscribing { apply($0) }
        } else {
            voice.requestAuthorization { granted in
                guard granted == .authorized else { heard = "Allow the microphone and speech recognition for Pulse Lab in Settings to log by voice."; return }
                voice.startTranscribing { _ in }
            }
        }
    }

    /// Puts the spoken weight and reps on the set just finished.
    private func apply(_ text: String) {
        guard let set = session.engine?.sets.last else { return }
        let said = PLSpokenSet.parse(text)
        guard said.weightKg != nil || said.reps != nil else {
            heard = text.isEmpty ? "Nothing heard. Try again closer to the phone." : "Heard “\(text)”, but no weight or reps in it."
            return
        }
        session.updateSet(set.slot, weightKg: said.weightKg ?? set.weightKg, reps: said.reps ?? set.reps, rpe: set.rpe, isWarmup: set.isWarmup)
        heard = "Heard: “\(text)”"
    }

    // MARK: Auto rest

    private var autoRestCard: some View {
        PLCard {
            HStack {
                Text(verbatim: "Auto rest").font(PL.font(13.5, .semibold)).foregroundStyle(PL.mute)
                Spacer()
                Button { autoRest.toggle() } label: { Text(verbatim: autoRest ? "On" : "Off") }
                    .buttonStyle(PLButtonStyle(kind: autoRest ? .mint : .ghost, full: false, height: 34))
                    .accessibilityLabel(Text(verbatim: "Auto rest")).accessibilityValue(Text(verbatim: autoRest ? "On" : "Off"))
            }
            PLSegment(options: [("time", restSeconds > 0 ? "After \(PLFormat.clock(restSeconds))" : "As planned"), ("heartRate", "Heart rate back down")], selection: $restMode)
            if restMode == "time" {
                PLAdjust(label: "Rest", value: restSeconds > 0 ? PLFormat.clock(restSeconds) : "plan", width: 52) { d in
                    restSeconds = min(600, max(0, restSeconds + d * 15))
                }
            }
            Text(verbatim: restMode == "heartRate"
                 ? "Rest ends when your heart rate is back within 5 bpm of where the set started (at least 30 s, at most 4 min)."
                 : restSeconds > 0 ? "Rest ends after \(PLFormat.clock(restSeconds)), whatever the plan says." : "Rest ends after the time planned for each exercise.").plSmall()
        }
    }

    // MARK: Plan

    private var planCard: some View {
        PLCard {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: session.engine?.isDropIn == true ? "Exercises" : "Plan").font(PL.font(13.5, .semibold)).foregroundStyle(PL.mute)
                Spacer()
                if let engine = session.engine {
                    Text(verbatim: "\(engine.sets.count) set\(engine.sets.count == 1 ? "" : "s") done").font(PL.font(12.5, .medium)).foregroundStyle(PL.mute)
                } else if program != nil {
                    Menu {
                        ForEach(programs, id: \.id) { p in Button { programId = p.id } label: { Text(verbatim: p.name) } }
                        Button { revising = true } label: { Label { Text(verbatim: "Edit this plan") } icon: { Image(systemName: "pencil") } }
                        Button { creating = true } label: { Label { Text(verbatim: "New plan") } icon: { Image(systemName: "plus") } }
                        Button { state.sheet = .route(.liftLog) } label: { Label { Text(verbatim: "All plans and history") } icon: { Image(systemName: "list.bullet") } }
                    } label: { Text(verbatim: "Edit or change plan").font(PL.font(12.5, .medium)).foregroundStyle(PL.mint) }
                }
            }
            if let engine = session.engine {
                ForEach(engine.plan.indices, id: \.self) { i in
                    if engine.isDropIn { dropInLine(i, engine) } else { planLine(i, engine) }
                }
                if engine.stage != .finished {
                    Button { adding = true } label: { Text(verbatim: "Add an exercise") }.buttonStyle(.plGhost)
                        .disabled(engine.plan.count >= LiftSessionEngine.maxExercises)
                }
            } else if items.isEmpty {
                Text(verbatim: programs.isEmpty ? "Pick from classic exercises, start from a ready-made plan, or open a link from your coach." : "This plan has no exercises yet.").plNote()
                Button { makePlan() } label: { Text(verbatim: programs.isEmpty ? "New plan" : "Add exercises") }.buttonStyle(.plGhost)
            } else {
                ForEach(items, id: \.id) { editLine($0) }
                Button { revising = true } label: { Text(verbatim: "Add exercises or edit") }.buttonStyle(.plGhost)
            }
        }
    }

    private func planLine(_ i: Int, _ engine: LiftSessionEngine) -> some View {
        let item = engine.plan[i], done = engine.sets.filter { $0.exerciseIndex == i }.count
        return PLInset(highlighted: engine.currentSlot?.exerciseIndex == i) {
            line(item.exercise, PLTargets.text(sets: item.targetSets, low: item.targetRepsLow, high: item.targetRepsHigh, kg: item.targetWeightKg), "\(done)/\(item.targetSets)", done > 0)
        }
        .opacity(done >= item.targetSets ? 0.55 : 1)
    }

    /// An exercise of a drop-in workout: what was lifted last, how many sets, and a way to go to it.
    private func dropInLine(_ i: Int, _ engine: LiftSessionEngine) -> some View {
        let done = engine.sets.filter { $0.exerciseIndex == i }
        let last = done.last.map { session.values(of: $0.slot) }
        let detail = [last?.reps.flatMap { $0 > 0 ? "\($0) reps" : nil }, last?.weightKg.flatMap { $0 > 0 ? "\($0.formatted()) kg" : nil }].compactMap { $0 }
        let working: Bool = { if case .working = engine.stage { return true } else { return false } }()
        let current = engine.currentSlot?.exerciseIndex == i
        return PLInset(highlighted: current) {
            VStack(alignment: .leading, spacing: 8) {
                line(engine.plan[i].exercise, done.isEmpty ? "Not started" : detail.isEmpty ? "No weight or reps yet" : "Last set: " + detail.joined(separator: ", "),
                     "\(done.count) set\(done.count == 1 ? "" : "s")", !done.isEmpty)
                if !current, !working, engine.stage != .finished {
                    Button { startSet(of: i) } label: { Text(verbatim: "Start a set") }.buttonStyle(PLButtonStyle(kind: .ghost, full: false, height: 34))
                }
            }
        }
    }

    private func line(_ name: String, _ detail: String, _ count: String, _ started: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                Text(verbatim: detail).font(PL.font(12.5)).foregroundStyle(PL.mute)
            }
            Spacer(minLength: 8)
            Text(verbatim: count).font(PL.mono(15)).foregroundStyle(started ? PL.mint : PL.mute)
        }
        .multilineTextAlignment(.leading)
    }

    @ViewBuilder private func editLine(_ item: LiftProgramItemRow) -> some View {
        if editing == item.id {
            PLInset(highlighted: true) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: item.exercise).font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                    PLTargets(item: item) { edit(item, $0) }
                    Button { editing = nil } label: { Text(verbatim: "Done") }.buttonStyle(PLButtonStyle(height: 40))
                }
            }
        } else {
            Button { editing = item.id } label: {
                PLInset { line(item.exercise, PLTargets.text(sets: item.targetSets, low: item.targetRepsLow, high: item.targetRepsHigh, kg: item.targetWeightKg), "0/\(item.targetSets ?? 1)", false) }
            }
            .buttonStyle(.plain)
        }
    }

    private func edit(_ item: LiftProgramItemRow, _ change: (inout LiftProgramItemRow) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        change(&items[i])
        let (saved, id) = (items, item.programId)
        Task { if let store = await repo.storeHandle() { _ = try? await store.replaceLiftProgramItems(programId: id, items: saved) } }
    }

    private func name(_ slot: LiftSlot, _ engine: LiftSessionEngine) -> String {
        engine.plan.indices.contains(slot.exerciseIndex) ? engine.plan[slot.exerciseIndex].exercise : "Set"
    }

    private func loggedCard(_ engine: LiftSessionEngine) -> some View {
        PLCard(title: "Logged", value: "\(engine.sets.count) set\(engine.sets.count == 1 ? "" : "s")") {
            ForEach(Array(engine.sets.suffix(5).reversed().enumerated()), id: \.offset) { _, set in
                let values = session.values(of: set.slot)
                PLInset {
                    HStack {
                        Text(verbatim: name(set.slot, engine) + (values.reps.map { " · \($0) reps" } ?? "") + (values.weightKg.flatMap { $0 > 0 ? " · \($0.formatted()) kg" : nil } ?? ""))
                            .font(PL.font(15)).foregroundStyle(PL.ink)
                        Spacer(minLength: 8)
                        Text(verbatim: PLFormat.clock(set.endTs - set.startTs)).font(PL.font(12.5)).foregroundStyle(PL.mute)
                    }
                }
            }
        }
    }

    /// Adds exercises to the running workout, three sets each. Saving the workout asks whether the plan keeps
    /// them. Without a plan an exercise has no set count: each set done makes room for one more.
    private func addToWorkout(_ names: [String]) async {
        if let store = await repo.storeHandle() { known = (try? await store.liftExercises(deviceId: repo.deviceId)) ?? known }
        for name in names {
            let own = known.first { $0.name == name }, classic = PLExercise.byName[name]
            guard session.addExercise(name, primaryMuscle: own?.primaryMuscle ?? classic?.primary,
                                      secondaryMuscles: own?.secondaryMuscles ?? classic?.secondary ?? [],
                                      restSec: restSeconds > 0 ? restSeconds : nil),
                  let last = session.engine?.plan.indices.last else { return }
            if session.engine?.isDropIn == true { continue }
            for _ in 0..<2 { session.addSet(toExercise: last) }
        }
    }

    /// Shows the plan just written; after a delete, whichever is left.
    private func saved(_ id: String?) async {
        if let id { programId = id }
        await load()
    }

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        programs = ((try? await store.liftPrograms(deviceId: repo.deviceId)) ?? []).filter { !$0.archived }.sorted { $0.updatedAt > $1.updatedAt }
        known = (try? await store.liftExercises(deviceId: repo.deviceId)) ?? known
        await loadItems()
    }

    private func loadItems() async {
        guard let program, let store = await repo.storeHandle() else { items = []; return }
        items = ((try? await store.liftProgramItems(programId: program.id)) ?? []).sorted { $0.ord < $1.ord }
    }
}

/// Reads "80 kilos, 5 reps" (or the French) into numbers.
enum PLSpokenSet {
    static func parse(_ text: String) -> (weightKg: Double?, reps: Int?) {
        func number(_ pattern: String) -> Double? {
            let s = text.lowercased()
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range(at: 1), in: s) else { return nil }
            return Double(s[r].replacingOccurrences(of: ",", with: "."))
        }
        let kg = number(#"(\d+(?:[.,]\d+)?)\s*(?:kg|kilo)"#)
        let reps = number(#"(\d+)\s*(?:reps?\b|rép|repetition|répétition|fois|times)"#)
        return (kg.flatMap { $0 <= 500 ? $0 : nil }, reps.flatMap { $0 >= 1 && $0 <= 200 ? Int($0) : nil })
    }
}

// MARK: - Intervals

/// Quick interval plans with strap buzzes. It keeps its own time from the clock, so a paused screen
/// never makes it drift.
private struct PLIntervalCard: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var state: PLState
    @AppStorage("pulselab.interval.workSeconds") private var work = 20
    @AppStorage("pulselab.interval.restSeconds") private var rest = 10
    @AppStorage("pulselab.interval.rounds") private var rounds = 8
    @State private var startedAt: Date?
    @State private var lastStep: Step?
    private let ticker = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    struct Step: Equatable { let working: Bool; let round: Int; let left: Int }

    /// Where `elapsed` seconds falls in the plan; nil once it is over. There is no rest after the last round.
    static func step(elapsed: Double, work: Int, rest: Int, rounds: Int) -> Step? {
        guard work > 0, rounds > 0, elapsed < Double((work + rest) * rounds - rest) else { return nil }
        let cycle = work + rest, round = Int(elapsed) / cycle, inside = elapsed - Double(round * cycle)
        let working = inside < Double(work)
        return Step(working: working, round: round + 1, left: Int((Double(working ? work : cycle) - inside).rounded(.up)))
    }

    /// What each quick plan is, in plain words: what to do, how long it takes and what it is good for.
    private static func about(_ plan: IntervalQuickPlan) -> (name: String, text: String)? {
        switch (plan.work, plan.rest) {
        case (20, 10): return ("Tabata", "20 seconds as hard as you can, 10 seconds rest, 8 times. Very short and very hard: 4 minutes in all.")
        case (30, 30): return ("30 s on, 30 s off", "30 seconds hard, 30 seconds easy, 10 times. A good first interval session: 10 minutes.")
        case (40, 20): return ("40 s on, 20 s off", "40 seconds of an exercise, 20 seconds to rest or change exercise, 8 times. Good for circuits: 8 minutes.")
        case (15, 45): return ("Sprints", "15 seconds flat out, 45 seconds walking, 10 times. For speed and power: 10 minutes.")
        case (240, 180): return ("4 × 4 minutes", "4 minutes hard, 3 minutes easy, 4 times. Go hard enough that you can only say a few words. It builds endurance and VO2max: 25 minutes. Often called the Norwegian 4x4.")
        default: return nil
        }
    }

    var body: some View {
        PLCard(title: "Interval timer", value: "") {
            PLFlow(spacing: 6) {
                ForEach(IntervalQuickPlan.all) { plan in
                    let on = plan.work == work && plan.rest == rest && plan.rounds == rounds
                    Button { work = plan.work; rest = plan.rest; rounds = plan.rounds } label: { Text(verbatim: Self.about(plan)?.name ?? plan.detail) }
                        .buttonStyle(PLButtonStyle(kind: .ghost, full: false, height: 38))
                        .overlay { if on { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(PL.mint) } }
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .disabled(startedAt != nil)
            if let about = IntervalQuickPlan.all.first(where: { $0.work == work && $0.rest == rest && $0.rounds == rounds }).flatMap(Self.about) {
                Text(verbatim: about.text).plNote()
            }
            PLTiles([.init(PLFormat.interval(work), "Work"), .init(PLFormat.interval(rest), "Rest"), .init("× \(rounds)", "Rounds")])
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: lastStep.map { "\($0.working ? "Work" : "Rest") · round \($0.round) of \(rounds)" } ?? "Ready").font(PL.font(13)).foregroundStyle(PL.mute)
                    Text(verbatim: PLFormat.interval(lastStep?.left ?? work)).font(PL.mono(36)).foregroundStyle(lastStep?.working == false ? PL.strain : PL.mint)
                }
                Spacer()
                Button { startedAt == nil ? start() : stop() } label: { Text(verbatim: startedAt == nil ? "Start" : "Stop") }
                    .buttonStyle(PLButtonStyle(kind: startedAt == nil ? .mint : .ghost, full: false))
            }
            HStack {
                Text(verbatim: "The strap buzzes at every work and rest change.").plSmall()
                Spacer(minLength: 6)
                Button { state.sheet = .route(.intervals) } label: { Text(verbatim: "Custom").font(PL.font(12.5, .semibold)).foregroundStyle(PL.mint) }
                    .disabled(startedAt != nil)
            }
        }
        .onReceive(ticker) { tick($0) }
        .onDisappear { stop() }
    }

    private func start() {
        startedAt = Date()
        lastStep = nil
        ScreenIdle.keepAwake(true)
        tick(Date())
    }

    private func stop() {
        guard startedAt != nil else { return }
        startedAt = nil
        lastStep = nil
        ScreenIdle.keepAwake(false)
    }

    private func tick(_ now: Date) {
        guard let startedAt else { return }
        guard let step = Self.step(elapsed: now.timeIntervalSince(startedAt), work: work, rest: rest, rounds: rounds) else {
            app.buzz(loops: 5, gate: HapticPrefs.intervals)
            return stop()
        }
        guard step != lastStep else { return }
        if step.working != lastStep?.working || step.round != lastStep?.round {
            app.buzz(loops: step.working ? 3 : 1, gate: HapticPrefs.intervals)
        } else if step.left <= 3, step.left >= 1 {
            app.buzz(loops: 1, gate: HapticPrefs.intervals)
        }
        lastStep = step
    }
}

// MARK: - Last session

/// The last strength workout as heart-rate peaks: green for a likely set, grey for the rest.
private struct PLLastSessionCard: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @State private var surges: [PLSetDetector.Surge] = []
    @State private var loadedTs: Int?

    var body: some View {
        // A zero-height view keeps the parent's loading alive before the first strength workout exists.
        if let row = state.workouts.first(where: \.isStrength) {
            let sets = surges.filter(\.isSet).count
            PLCard(title: "Last session", value: "\(PLFormat.date(Date(timeIntervalSince1970: TimeInterval(row.startTs)), "EEE d MMM")) · \(row.minutes) min") {
                if loadedTs != row.startTs {
                    Text(verbatim: "Reading the strap data…").plSmall()
                } else if surges.isEmpty {
                    Text(verbatim: "No clear sets in this workout's heart rate.").plNote()
                } else {
                    Canvas { ctx, size in
                        let length = Double(max(1, row.endTs - row.startTs))
                        for s in surges {
                            let h = size.height * CGFloat(min(1, max(0.05, Double(s.peak - 80) / 90)))
                            let rect = CGRect(x: (size.width - 4) * CGFloat(Double(s.at) / length), y: size.height - h, width: 4, height: h)
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(s.isSet ? PL.mint : PL.stop))
                        }
                    }
                    .frame(height: 80)
                    .accessibilityHidden(true)
                    Text(verbatim: "\(sets) sets found automatically from your heart rate, \(surges.count - sets) surges set aside as walking or outside the main block. Counts are unvalidated estimates.").plNote()
                }
            }
            .task(id: row.startTs) { await load(row) }
        } else {
            Color.clear.frame(height: 1)
        }
    }

    private func load(_ row: WorkoutRow) async {
        guard loadedTs != row.startTs, row.endTs > row.startTs, row.endTs - row.startTs < 6 * 3600 else { return }
        let a = row.startTs, b = row.endTs
        let hr = await repo.hrSamples(from: a, to: b, limit: 30_000)
        var heart = [Double?](repeating: nil, count: b - a + 1), steps = [Double](repeating: 0, count: b - a + 1)
        for s in hr where s.ts >= a && s.ts <= b { heart[s.ts - a] = Double(s.bpm) }
        if let store = await repo.storeHandle() {
            var last: Int?
            for s in ((try? await store.stepSamples(deviceId: repo.deviceId, from: a, to: b, limit: 30_000)) ?? []) where s.ts >= a && s.ts <= b {
                // Bigger jumps are the counter resetting or catching up, not steps in one second.
                if let last, (0...20).contains(s.counter - last) { steps[s.ts - a] = Double(s.counter - last) }
                last = s.counter
            }
        }
        let (h, st) = (heart, steps)
        let found = await Task.detached(priority: .utility) { PLSetDetector.detect(heart: h, steps: st) }.value
        guard !Task.isCancelled else { return }
        surges = found
        loadedTs = row.startTs
    }
}

// MARK: - Run

private struct PLRunView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View { PLRunContent(recorder: app.gpsRecorder) }
}

private struct PLRunContent: View {
    @ObservedObject var recorder: GpsWorkoutRecorder
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var ghost = GhostPaceCoach.shared
    @AppStorage(GhostPaceCoach.enabledKey) private var enabled = false
    @AppStorage(GhostPaceCoach.paceKey) private var goal = 330
    @AppStorage(GhostPaceCoach.marginKey) private var margin = 10
    @State private var finalGap: Double?
    @State private var note: String?

    private var running: Bool { app.activeWorkout?.sport == "Running" }

    var body: some View {
        if !running, let row = app.lastWorkout, row.sport == "Running", finalGap != nil { saved(row) } else { live }
    }

    @ViewBuilder private var live: some View {
        PLCard(title: "Ghost run", value: "GPS run") {
            PLAdjust(label: "Goal pace", value: GhostPaceCard.pace(Double(goal)) + " /km", width: 96) { goal = min(720, max(150, goal + $0 * 15)) }
            PLAdjust(label: "Margin", value: "± \(margin) s/km", width: 96) { margin = min(60, max(0, margin + $0 * 5)) }
            Text(verbatim: "Two beeps when you're too slow, one when you're too fast, then 30 s quiet.").plSmall()
        }
        .disabled(running)
        .opacity(running ? 0.6 : 1)
        PLCard {
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: status.text).font(PL.font(15, .bold)).foregroundStyle(status.color)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(verbatim: running ? pace.map { GhostPaceCard.pace($0) } ?? "–" : GhostPaceCard.pace(Double(goal)))
                            .font(PL.font(46, .heavy)).tracking(-1).foregroundStyle(PL.ink)
                        Text(verbatim: "/km").font(PL.font(15, .medium)).foregroundStyle(PL.mute)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: "Ghost").font(PL.font(13)).foregroundStyle(PL.mute)
                    Text(verbatim: gap(running ? ghost.gapMeters : 0)).font(PL.mono(26)).foregroundStyle(PL.mint)
                    if running { Text(verbatim: String(format: "%.2f km", recorder.distanceM / 1000)).font(PL.font(12.5)).foregroundStyle(PL.mute) }
                }
            }
            Button { running ? finish() : start() } label: { Text(verbatim: running ? "Finish run" : "Start run") }
                .buttonStyle(PLButtonStyle(kind: running ? .stop : .mint)).disabled(app.activeWorkout != nil && !running)
            Text(verbatim: note ?? (app.activeWorkout != nil && !running ? "Another workout is running. Finish it first."
                                    : "Runs on the phone's GPS, so take the phone with you. You can lock the screen.")).plSmall()
        }
    }

    @ViewBuilder private func saved(_ row: WorkoutRow) -> some View {
        let seconds = row.durationS ?? Double(row.endTs - row.startTs), distance = row.distanceM ?? 0
        PLCard(title: "Run saved", value: String(format: "%.2f km · ", distance / 1000) + PLFormat.clock(Int(seconds))) {
            PLTiles([.init(distance > 50 ? GhostPaceCard.pace(seconds / (distance / 1000)) : "–", "Avg /km"),
                     .init(gap(finalGap ?? 0), "vs ghost"), .init(row.avgHr.map { "\($0)" } ?? "–", "Avg bpm")])
        }
        PLStravaCard(name: "Run", startTs: row.startTs, endTs: row.endTs, sport: row.sport, row: row)
        Button { finalGap = nil } label: { Text(verbatim: "New run") }.buttonStyle(.plGhost)
    }

    private var pace: Double? { ghost.recentPace ?? recorder.paceSecPerKm }

    private var status: (text: String, color: Color) {
        guard running else { return ("Ready", PL.mute) }
        switch ghost.verdict {
        case .warmingUp: return (recorder.pointCount == 0 ? "Waiting for GPS…" : "Reading your pace…", PL.mute)
        case .onPace: return ("On pace", PL.mint)
        case .tooSlow: return ("Too slow", PL.bad)
        case .tooFast: return ("Too fast", PL.warn)
        }
    }

    private func gap(_ meters: Double) -> String { (meters >= 0 ? "+" : "−") + "\(Int(abs(meters).rounded())) m" }

    private func start() {
        note = nil
        finalGap = nil
        enabled = true
        ghost.attach(to: recorder)
        app.startWorkout(sport: "Running")
    }

    private func finish() {
        let gap = ghost.gapMeters
        let tooShort = (app.activeWorkout?.elapsed(at: Date()) ?? 0) < 60
        app.endWorkout()
        if tooShort { note = "Under a minute, so that run wasn't saved." } else { finalGap = gap }
        Task { await repo.refresh() }
    }
}
