import SwiftUI
import UIKit
import StrandDesign

/// Pulse Lab's shell: seven tabs over the notebook grid, and the routing the rest of the app relies on
/// (strap and coach requests, Home Screen quick actions, the running gym session, the launch refresh).
struct PLRootView: View {
    /// External entry points wait until the first-run gates are done.
    let homeScreenQuickActionsEnabled: Bool

    @StateObject private var state = PLState()
    @State private var visited: Set<PLTab> = [.today]
    @State private var keyboardUp = false
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @EnvironmentObject private var liftSession: LiftSessionController
    @EnvironmentObject private var homeScreenQuickActions: HomeScreenQuickActionSceneDelegate

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ForEach(PLTab.allCases) { tab in
                    if visited.contains(tab) {
                        root(tab)
                            .opacity(state.tab == tab ? 1 : 0)
                            .allowsHitTesting(state.tab == tab)
                            .accessibilityHidden(state.tab != tab)
                    }
                }
            }
            .overlay(alignment: .bottom) { PLGuideBubble() }
            if !keyboardUp {
                if liftSession.isActive, state.tab != .gym {
                    LiftSessionBar().padding(.horizontal, 14).padding(.vertical, 6)
                }
                PLTabBar(select: select)
            }
        }
        .background(PL.bg.ignoresSafeArea())
        .environmentObject(state)
        .tint(PL.mint)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        .onChange(of: state.tab) { _, tab in visited.insert(tab) }
        .task {
            #if DEBUG
            openDemoTab()
            #endif
            await repo.refresh()
            // Detached: a large database must never hold up launch.
            let backupRepo = repo
            Task.detached(priority: .utility) {
                await FolderBackup.catchUpIfDue(checkpoint: { await backupRepo.checkpointForBackup() })
            }
        }
        .task(id: repo.refreshSeq) { await state.load(repo) }
        .sheet(item: $state.sheet) { sheet($0).environmentObject(state) }
        .sheet(isPresented: $liftSession.isPresented) { LiftSessionView { } }
        .background(PLLiveStream(wanted: liftSession.isActive))
        .onChange(of: router.requestedDestination) { _, destination in
            guard let destination else { return }
            open(destination)
            router.requestedDestination = nil
        }
        .onChange(of: router.quickActionsRequested) { _, requested in
            guard requested else { return }
            state.sheet = .quickActions
            router.quickActionsRequested = false
        }
        .onAppear { runPendingQuickAction() }
        .onChange(of: homeScreenQuickActions.pendingAction) { _, _ in runPendingQuickAction() }
        .onChange(of: homeScreenQuickActionsEnabled) { _, _ in runPendingQuickAction() }
    }

    private func path(_ tab: PLTab) -> Binding<NavigationPath> {
        Binding(get: { state.paths[tab] ?? NavigationPath() }, set: { state.paths[tab] = $0 })
    }

    private func root(_ tab: PLTab) -> some View {
        NavigationStack(path: path(tab)) {
            Group {
                switch tab {
                case .today: PLTodayView()
                case .sleep: PLSleepView()
                case .food: PLFoodView()
                case .ski: PLSkiView()
                case .gym: PLGymView()
                case .trends: PLTrendsView()
                case .lab: PLLabView()
                }
            }
            .navigationDestination(for: PLRoute.self) { $0.hosted }
            .tabRouteDestinations()
        }
    }

    /// Tapping the open tab again goes back to its first screen, then to the top.
    private func select(_ tab: PLTab) {
        guard tab == state.tab else { state.tab = tab; return }
        if state.paths[tab]?.isEmpty == false { state.paths[tab] = NavigationPath() } else { state.scrollTop += 1 }
        Task { await repo.refresh() }
    }

    private func open(_ destination: NavRouter.Destination) {
        switch destination {
        case .devices: state.sheet = .route(.devices)
        case .insightsHub: state.sheet = .route(.insightsHub)
        case .labBook: state.sheet = .route(.labBook)
        case .fusedRecord: state.sheet = .route(.fused)
        case .rhythm: state.sheet = .route(.rhythm)
        case .alarms: state.sheet = .alarm
        case .coach: state.sheet = .route(.coach)
        case .activeWorkout: state.sheet = .route(.live)
        case .journal: state.sheet = .route(.journal)
        case .trends: state.go(.trends)
        case .liveSession: state.go(.today)
        }
    }

    private func runPendingQuickAction() {
        guard homeScreenQuickActionsEnabled, let action = homeScreenQuickActions.pendingAction else { return }
        homeScreenQuickActions.consume(action)
        switch action {
        case .liveHeartRate: state.sheet = .route(.live)
        case .startWorkout: state.sheet = .route(.workouts)
        case .logJournal: state.sheet = .route(.journal)
        case .breathe: state.sheet = .route(.breathing)
        }
    }

    @ViewBuilder private func sheet(_ sheet: PLSheet) -> some View {
        switch sheet {
        case .route(let route):
            NavigationStack {
                route.hosted
                    .tabRouteDestinations()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { state.sheet = nil } label: { Text(verbatim: "Done") }
                        }
                    }
            }
        case .workout(let row): NavigationStack { WorkoutDetailView(row: row) }
        case .quickActions: PLQuickActions()
        case .exportAI: PLExportSheet()
        case .coachLink: PLCoachLinkSheet()
        case .alarm: PLAlarmSheet()
        case .about: PLAboutSheet()
        case .newPlan: PLPlanSheet(program: nil) { _ in }
        case .strap: PLStrapSheet()
        case .bodyAge: PLBodyAgeSheet()
        }
    }

    #if DEBUG
    /// `--pl-tab <name>` opens a tab at launch, for simulator screenshots.
    private func openDemoTab() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--pl-tab"), i + 1 < args.count,
              let tab = PLTab.allCases.first(where: { $0.title.lowercased() == args[i + 1].lowercased() }) else { return }
        state.go(tab)
        // `--pl-part <naps|clock|past|sauna|dropin>` picks a part of the Sleep, Food or Gym tab.
        if args.contains("naps") { state.sleepSection = .naps; state.dayOffset = 1 }
        if args.contains("clock") { state.sleepSection = .clock }
        if args.contains("past") { state.foodSection = .past }
        if args.contains("sauna") { state.gymMode = .sauna }
        if args.contains("dropin") {
            liftSession.start(plan: [], programId: nil, programName: "Drop-in workout")
            liftSession.isPresented = false
            _ = liftSession.addExercise("Bench press", primaryMuscle: .chest, secondaryMuscles: [])
            _ = liftSession.addExercise("Lat pulldown", primaryMuscle: nil, secondaryMuscles: [])
            liftSession.advance()
            liftSession.advance()
        }
        // `--pl-open <plan|alarm|strap|pairing|bodyage|more>` also opens one of the screens behind the tabs.
        guard let j = args.firstIndex(of: "--pl-open"), j + 1 < args.count else { return }
        switch args[j + 1] {
        case "alarm": state.sheet = .alarm
        case "strap", "pairing": state.sheet = .strap
        case "plan": state.sheet = .newPlan
        case "bodyage": state.sheet = .bodyAge
        case "more": state.open(.more)
        default: break
        }
    }
    #endif
}

private struct PLTabBar: View {
    let select: (PLTab) -> Void
    @EnvironmentObject private var state: PLState

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PLTab.allCases) { tab in
                let on = state.tab == tab
                Button { select(tab) } label: {
                    VStack(spacing: 3) {
                        PLTabIcon(tab: tab)
                        Text(verbatim: tab.title).font(PL.fixed(10)).lineLimit(1)
                    }
                    .foregroundStyle(on ? PL.mint : PL.tabIdle)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: tab.title))
                .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .background(PL.bg.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(PL.line).frame(height: 1) }
    }
}

/// The guided tour: four stops, each on the wearer's own data.
enum PLGuide {
    static let steps: [(tab: PLTab, target: String, text: String)] = [
        (.today, "guide-ai", "Export to AI packs your week into a summary for the AI app you already use. No key, nothing sent by itself."),
        (.sleep, "guide-stages", "Your stages for the night. Use the arrows to move through your nights."),
        (.ski, "guide-timeline", "Each block is a run, a lift or a stop, found from the strap alone. Tap one for its times and heart rate."),
        (.gym, "guide-rest", "With auto rest on, the rest timer starts by itself when your heart rate drops after a set."),
    ]
}

private struct PLGuideBubble: View {
    @EnvironmentObject private var state: PLState

    var body: some View {
        if let step = state.guide, PLGuide.steps.indices.contains(step) {
            let last = step == PLGuide.steps.count - 1
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: PLGuide.steps[step].text).font(PL.font(14)).foregroundStyle(PL.ink)
                HStack {
                    Text(verbatim: "\(step + 1) / \(PLGuide.steps.count)").font(PL.mono(12, bold: false)).foregroundStyle(PL.mute)
                    Spacer()
                    Button { state.guide = nil } label: { Text(verbatim: "End").font(PL.font(13.5, .semibold)).foregroundStyle(PL.mute).padding(8) }
                    Button { last ? (state.guide = nil) : show(step + 1) } label: { Text(verbatim: last ? "Done" : "Next") }
                        .buttonStyle(PLButtonStyle(full: false, height: 40))
                }
            }
            .padding(14)
            .plSurface(PL.sheet, radius: 14, border: PL.warn)
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
    }

    private func show(_ step: Int) {
        state.go(PLGuide.steps[step].tab)
        state.guide = step
    }
}

/// Keeps the strap streaming heart rate through a whole gym session: auto rest needs every beat, with
/// the screen on any tab. Its own view, so the shell doesn't redraw each time the strap reports.
private struct PLLiveStream: View {
    let wanted: Bool
    @EnvironmentObject private var app: AppModel
    @State private var streaming = false

    var body: some View {
        Color.clear.onChange(of: wanted, initial: true) { _, on in
            guard on != streaming else { return }
            streaming = on
            if on { app.startRealtimeHR() } else { app.stopRealtimeHR() }
        }
    }
}
