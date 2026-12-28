import SwiftUI
import StrandDesign
import WhoopStore

/// Writes or edits a lifting plan: a name, exercises picked from the classics or typed, and their targets.
struct PLPlanSheet: View {
    /// Nil writes a new plan.
    let program: LiftProgramRow?
    /// Called with the plan's id after a save, or nil after a delete.
    let onDone: (String?) async -> Void

    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var items: [LiftProgramItemRow] = []
    @State private var known: [LiftExerciseRow] = []
    @State private var editing: String?
    @State private var picking = false
    @State private var creating = false
    @State private var loaded = false
    @State private var saving = false
    @State private var confirmDelete = false
    @State private var problem: String?

    var body: some View {
        PLSheetPage(title: program == nil ? "New plan" : "Edit plan") {
            TextField(text: $name, prompt: Text(verbatim: "Name, for example Upper body").foregroundStyle(PL.mute)) { Text(verbatim: "Plan name") }
                .font(PL.font(16)).foregroundStyle(PL.ink).padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(PL.card2))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PL.lineStrong))
            if program == nil, items.isEmpty {
                Text(verbatim: "Start from a ready-made plan and change it, or pick exercises one by one.").plNote()
                PLFlow(spacing: 6) {
                    ForEach(PLExercise.starters, id: \.name) { starter in
                        Button { start(from: starter) } label: { Text(verbatim: starter.name) }
                            .buttonStyle(PLButtonStyle(kind: .ghost, full: false, height: 40))
                    }
                }
            }
            ForEach(items, id: \.id) { row($0) }
            Button { picking = true } label: { Text(verbatim: items.isEmpty ? "Pick exercises" : "Add exercises") }.buttonStyle(.plGhost)
            Button { creating = true } label: { Text(verbatim: "Create your own exercise") }.buttonStyle(.plGhost)
            if let problem { Text(verbatim: problem).font(PL.font(13)).foregroundStyle(PL.warn) }
            Button { Task { await save() } } label: { Text(verbatim: "Save plan") }.buttonStyle(.plMint).disabled(items.isEmpty || saving)
            if program != nil {
                Button { confirmDelete = true } label: { Text(verbatim: "Delete plan").foregroundStyle(PL.bad) }.buttonStyle(.plGhost)
                    .confirmationDialog(Text(verbatim: "Delete this plan? Workouts you already logged stay."), isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button(role: .destructive) { Task { await delete() } } label: { Text(verbatim: "Delete plan") }
                    }
            }
        }
        .interactiveDismissDisabled(program == nil && !items.isEmpty)
        .task { await load() }
        .sheet(isPresented: $picking) { PLExercisePicker(known: known, already: Set(items.map(\.exercise))) { names in Task { await reloadKnown(); add(names) } } }
        .sheet(isPresented: $creating) { PLOwnExerciseSheet { name in Task { await reloadKnown(); add([name]) } } }
    }

    // MARK: One exercise

    @ViewBuilder private func row(_ item: LiftProgramItemRow) -> some View {
        let open = editing == item.id
        PLInset(highlighted: open) {
            VStack(alignment: .leading, spacing: 8) {
                Button { editing = open ? nil : item.id } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.exercise).font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                            Text(verbatim: summary(item)).font(PL.font(12.5)).foregroundStyle(PL.mute)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(PL.mute)
                    }
                    .multilineTextAlignment(.leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open {
                    PLTargets(item: item) { change(item, $0) }
                    PLAdjust(label: "Rest", value: item.restSec.map { PLFormat.clock($0) } ?? "–") { d in
                        change(item) { $0.restSec = min(600, max(15, ($0.restSec ?? 90) + d * 15)) }
                    }
                    HStack(spacing: 8) {
                        PLRoundButton(icon: "arrow.up", label: "Move up") { move(item, -1) }
                        PLRoundButton(icon: "arrow.down", label: "Move down") { move(item, 1) }
                        Spacer()
                        Button { items.removeAll { $0.id == item.id } } label: { Text(verbatim: "Remove").foregroundStyle(PL.bad) }
                            .buttonStyle(PLButtonStyle(kind: .ghost, full: false, height: 38))
                    }
                }
            }
        }
    }

    private func summary(_ item: LiftProgramItemRow) -> String {
        PLTargets.text(sets: item.targetSets, low: item.targetRepsLow, high: item.targetRepsHigh, kg: item.targetWeightKg)
            + (item.restSec.map { " · rest \(PLFormat.clock($0))" } ?? "")
    }

    private func change(_ item: LiftProgramItemRow, _ edit: (inout LiftProgramItemRow) -> Void) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { edit(&items[i]) }
    }

    private func move(_ item: LiftProgramItemRow, _ by: Int) {
        guard let i = items.firstIndex(where: { $0.id == item.id }), items.indices.contains(i + by) else { return }
        withAnimation { items.swapAt(i, i + by) }
    }

    // MARK: Adding

    private func start(from starter: (name: String, exercises: [String])) {
        if name.isEmpty { name = starter.name }
        add(starter.exercises)
    }

    private func add(_ names: [String]) {
        items += names.map { exercise in
            LiftProgramItemRow(id: UUID().uuidString, deviceId: repo.deviceId, programId: program?.id ?? "", ord: 0, exercise: exercise,
                               targetSets: 3, targetRepsLow: 8, targetRepsHigh: 10, targetRpe: nil, targetWeightKg: nil, restSec: 90, note: nil)
        }
    }

    // MARK: Store

    private func reloadKnown() async {
        guard let store = await repo.storeHandle(), let rows = try? await store.liftExercises(deviceId: repo.deviceId) else { return }
        known = rows
    }

    private func load() async {
        guard !loaded, let store = await repo.storeHandle() else { return }
        loaded = true
        known = (try? await store.liftExercises(deviceId: repo.deviceId)) ?? []
        guard let program else { return }
        name = program.name
        items = ((try? await store.liftProgramItems(programId: program.id)) ?? []).sorted { $0.ord < $1.ord }
    }

    private func save() async {
        guard !saving, let store = await repo.storeHandle() else { return }
        saving = true
        defer { saving = false }
        let now = Int(Date().timeIntervalSince1970), id = program?.id ?? UUID().uuidString
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await store.upsertLiftPrograms([LiftProgramRow(id: id, deviceId: repo.deviceId, name: title.isEmpty ? "My plan" : title, note: program?.note,
                                                                   createdAt: program?.createdAt ?? now, updatedAt: now, archived: program?.archived ?? false)])
            let ordered = items.enumerated().map { i, item -> LiftProgramItemRow in
                var item = item
                item.programId = id
                item.ord = i
                return item
            }
            _ = try await store.replaceLiftProgramItems(programId: id, items: ordered)
        } catch {
            problem = "The plan could not be saved. Try again."
            return
        }
        // The muscles feed the weekly volume per muscle. An exercise already known keeps its own.
        let names = Set(known.map(\.name))
        for exercise in Set(items.map(\.exercise)).subtracting(names) {
            let classic = PLExercise.byName[exercise]
            // A full vocabulary only means the muscles aren't remembered; the plan itself is saved.
            try? await LiftExerciseVocabulary.remember(exercise, primary: classic?.primary, secondaries: classic?.secondary ?? [],
                                                       known: known, deviceId: repo.deviceId, in: store)
        }
        await onDone(id)
        dismiss()
    }

    private func delete() async {
        guard let program, let store = await repo.storeHandle() else { return }
        _ = try? await store.deleteLiftProgram(id: program.id)
        await onDone(nil)
        dismiss()
    }
}

/// Sets, reps and weight steppers for one exercise, shared by the plan card and the plan editor.
struct PLTargets: View {
    let item: LiftProgramItemRow
    let change: ((inout LiftProgramItemRow) -> Void) -> Void

    static func text(sets: Int?, low: Int?, high: Int?, kg: Double?) -> String {
        let range = [low, high].compactMap { $0 }.filter { $0 > 0 }
        let reps = range.count == 2 && range[0] == range[1] ? "\(range[0])" : range.map(String.init).joined(separator: "–")
        return "\(sets ?? 1)" + (reps.isEmpty ? " sets" : " × \(reps)") + (kg.flatMap { $0 > 0 ? " · \($0.formatted()) kg" : nil } ?? "")
    }

    private var reps: String {
        guard let low = item.targetRepsLow else { return "–" }
        if let high = item.targetRepsHigh, high > low { return "\(low)–\(high)" }
        return "\(low)"
    }

    var body: some View {
        PLAdjust(label: "Sets", value: "\(item.targetSets ?? 1)") { d in change { $0.targetSets = min(20, max(1, ($0.targetSets ?? 1) + d)) } }
        PLAdjust(label: "Reps", value: reps) { d in
            change {
                // Moves both ends of a range, keeping its width.
                let low = $0.targetRepsLow ?? 8
                let width = max(0, ($0.targetRepsHigh ?? low) - low)
                let next = min(100, max(1, low + d))
                $0.targetRepsLow = next
                $0.targetRepsHigh = next + width
            }
        }
        PLAdjust(label: "kg", value: (item.targetWeightKg ?? 0).formatted()) { d in
            change {
                let kg = min(500, max(0, ($0.targetWeightKg ?? 0) + Double(d) * 2.5))
                $0.targetWeightKg = kg > 0 ? kg : nil
            }
        }
    }
}

/// Tick as many exercises as wanted: the classics by muscle group, the wearer's own, or a new name.
struct PLExercisePicker: View {
    let known: [LiftExerciseRow]
    let already: Set<String>
    let onAdd: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var filter = "All"
    @State private var chosen: [String] = []
    @State private var creating = false

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var mine: [String] { known.map(\.name).filter { PLExercise.byName[$0] == nil } }

    private var names: [String] {
        let pool: [String]
        switch filter {
        case "All": pool = mine + PLExercise.all.map(\.name)
        case "Mine": pool = mine
        default: pool = PLExercise.all.filter { $0.group.rawValue == filter }.map(\.name)
        }
        return typed.isEmpty ? pool : pool.filter { $0.localizedCaseInsensitiveContains(typed) }
    }

    var body: some View {
        PLSheetPage(title: "Pick exercises") {
            TextField(text: $query, prompt: Text(verbatim: "Search").foregroundStyle(PL.mute)) { Text(verbatim: "Exercise") }
                .font(PL.font(16)).foregroundStyle(PL.ink).autocorrectionDisabled().padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(PL.card2))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PL.lineStrong))
            PLFlow(spacing: 6) {
                ForEach(["All"] + (mine.isEmpty ? [] : ["Mine"]) + PLExercise.Group.allCases.map(\.rawValue), id: \.self) { f in
                    Button { filter = f } label: { Text(verbatim: f) }
                        .buttonStyle(PLButtonStyle(kind: filter == f ? .mint : .ghost, full: false, height: 34))
                        .accessibilityAddTraits(filter == f ? .isSelected : [])
                }
            }
            Button { creating = true } label: {
                Label { Text(verbatim: typed.isEmpty || !names.isEmpty ? "Create your own exercise" : "Create “\(typed)”") } icon: { Image(systemName: "plus") }
            }
            .buttonStyle(.plGhost)
            // Own names just typed aren't in any list yet, so they are shown on their own.
            ForEach(chosen.filter { !names.contains($0) }, id: \.self) { line($0) }
            LazyVStack(spacing: 8) { ForEach(names, id: \.self) { line($0) } }
        }
        .sheet(isPresented: $creating) {
            PLOwnExerciseSheet(name: names.isEmpty ? typed : "") { name in
                if !chosen.contains(name) { chosen.append(name) }
                query = ""
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !chosen.isEmpty {
                Button { onAdd(chosen); dismiss() } label: { Text(verbatim: "Add \(chosen.count) exercise\(chosen.count == 1 ? "" : "s")") }
                    .buttonStyle(.plMint).padding(.horizontal, 18).padding(.vertical, 10).background(PL.sheet)
            }
        }
    }

    private func toggle(_ name: String) {
        if let i = chosen.firstIndex(of: name) { chosen.remove(at: i) } else { chosen.append(name) }
    }

    private func line(_ name: String) -> some View {
        let on = chosen.contains(name)
        return Button { toggle(name) } label: {
            PLInset(highlighted: on) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: name).font(PL.font(15)).foregroundStyle(PL.ink)
                        if already.contains(name) { Text(verbatim: "Already in this plan").font(PL.font(12)).foregroundStyle(PL.mute) }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20)).foregroundStyle(on ? PL.mint : PL.lineStrong)
                }
                .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Names an exercise of the wearer's own and says what it works, then keeps it for every later plan.
struct PLOwnExerciseSheet: View {
    @State var name = ""
    let onAdd: (String) -> Void

    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var muscle: LiftMuscle?
    @State private var problem: String?

    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static let muscles: [(title: String, muscle: LiftMuscle)] = [
        ("Chest", .chest), ("Back", .lats), ("Shoulders", .sideDelts), ("Biceps", .biceps), ("Triceps", .triceps),
        ("Quads", .quads), ("Hamstrings", .hamstrings), ("Glutes", .glutes), ("Calves", .calves), ("Abs", .abs),
    ]

    var body: some View {
        PLSheetPage(title: "Your own exercise") {
            TextField(text: $name, prompt: Text(verbatim: "Name, for example Sled push").foregroundStyle(PL.mute)) { Text(verbatim: "Exercise name") }
                .font(PL.font(16)).foregroundStyle(PL.ink).autocorrectionDisabled().padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(PL.card2))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PL.lineStrong))
            Text(verbatim: "Main muscle, if you want it counted in your training per muscle.").plNote()
            PLFlow(spacing: 6) {
                ForEach(Self.muscles, id: \.title) { m in
                    Button { muscle = muscle == m.muscle ? nil : m.muscle } label: { Text(verbatim: m.title) }
                        .buttonStyle(PLButtonStyle(kind: muscle == m.muscle ? .mint : .ghost, full: false, height: 36))
                        .accessibilityAddTraits(muscle == m.muscle ? .isSelected : [])
                }
            }
            if let problem { Text(verbatim: problem).font(PL.font(13)).foregroundStyle(PL.warn) }
            Button { Task { await add() } } label: { Text(verbatim: "Add exercise") }.buttonStyle(.plMint).disabled(typed.isEmpty)
        }
    }

    private func add() async {
        guard !typed.isEmpty else { return }
        // A classic keeps its own spelling and muscles.
        if let classic = PLExercise.all.first(where: { $0.name.caseInsensitiveCompare(typed) == .orderedSame }) {
            onAdd(classic.name)
            dismiss()
            return
        }
        guard let store = await repo.storeHandle() else { problem = "The exercise could not be saved. Try again."; return }
        do {
            let known = try await store.liftExercises(deviceId: repo.deviceId)
            let same = known.first { $0.name.caseInsensitiveCompare(typed) == .orderedSame }
            let kept = same?.name ?? typed
            try await LiftExerciseVocabulary.remember(kept, primary: muscle ?? same?.primaryMuscle, secondaries: same?.secondaryMuscles ?? [],
                                                      known: known, deviceId: repo.deviceId, in: store)
            onAdd(kept)
            dismiss()
        } catch {
            problem = "The exercise could not be saved. Try again."
        }
    }
}
