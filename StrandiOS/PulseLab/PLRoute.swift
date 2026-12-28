import SwiftUI
import StrandDesign
import WhoopStore

/// Every engine screen Pulse Lab can open, pushed from Lab or presented as a sheet.
enum PLRoute: String, Hashable, Identifiable {
    case breathing, hrvSpot, alarms, journal, labBook, fused, rhythm, insightsHub, intelligence, coach, explore, compare
    case live, workouts, liftLog, health, stress, intervals, appleHealth, dataSources, limitations, backup, shortcuts
    case automations, testCentre, siri, power, settings, devices, foodLog, more

    var id: String { rawValue }

    @ViewBuilder var screen: some View {
        switch self {
        case .breathing: BreathingView()
        case .hrvSpot: HRVSnapshotView()
        case .alarms: SmartAlarmView()
        case .journal: InsightsView()
        case .labBook: LabBookView()
        case .fused: FusedRecordHost()
        case .rhythm: RhythmHost()
        case .insightsHub: InsightsHubView()
        case .intelligence: IntelligenceView()
        case .coach: CoachView()
        case .explore: MetricExplorerView()
        case .compare: CompareView()
        case .live: LiveView()
        case .workouts: WorkoutsView()
        case .liftLog: LiftLogView()
        case .health: HealthView()
        case .stress: StressView()
        case .intervals: IntervalTimerView()
        case .appleHealth: AppleHealthView()
        case .dataSources: DataSourcesView()
        case .limitations: NoopLimitationsView()
        case .backup: BackupSyncView()
        case .shortcuts: ShortcutExportSettingsView()
        case .automations: AutomationsView()
        case .testCentre: TestCentreView()
        case .siri: SiriShortcutsSettingsView()
        case .power: PowerSavingView()
        case .settings: SettingsView()
        case .devices: DevicesView()
        case .foodLog: NutritionView()
        case .more: PLMoreView()
        }
    }

    /// The screen with the chrome a pushed or presented engine screen needs.
    var hosted: some View {
        screen
            .background(PLGrid())
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}

/// Sheets the shell presents.
enum PLSheet: Identifiable, Equatable {
    case route(PLRoute), workout(WorkoutRow), quickActions, exportAI, coachLink, alarm, about, newPlan, strap, bodyAge

    var id: String {
        switch self {
        case .route(let r): return "route-\(r.rawValue)"
        case .workout(let w): return "workout-\(w.startTs)"
        case .quickActions: return "quick"
        case .exportAI: return "ai"
        case .coachLink: return "coach"
        case .alarm: return "alarm"
        case .about: return "about"
        case .newPlan: return "plan"
        case .strap: return "strap"
        case .bodyAge: return "body-age"
        }
    }
}
