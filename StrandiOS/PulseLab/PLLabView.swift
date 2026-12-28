import SwiftUI
import StrandDesign

/// Lab: the few tools worth a tap, then the strap and settings. Everything rarer is one level down.
struct PLLabView: View {
    @EnvironmentObject private var state: PLState
    @AppStorage(UnitPrefs.liveActivityKey) private var lockScreenHeartRate = true

    private struct Tile: Identifiable { let title: String; let detail: String; let open: () -> Void; var id: String { title } }

    var body: some View {
        PLPage(overline: "Tools and settings", title: "Lab") {
            tiles([
                push("Stress", "Your stress through the day", .stress),
                push("Breathing", "Calm down with paced breaths", .breathing),
                push("Journal", "See what helps or hurts your recovery", .journal),
                .init(title: "Export to AI", detail: "Your week, ready to paste") { state.sheet = .exportAI },
            ])
            PLCard {
                PLStrapReader { status in PLLinkRow(title: "Strap", value: status.short) { state.sheet = .strap } }
                PLLinkRow(title: "Alarm") { state.sheet = .alarm }
                PLLinkRow(title: "Coach link") { state.sheet = .coachLink }
                PLLinkRow(title: "Settings") { state.open(.settings) }
                PLLinkRow(title: "More tools") { state.open(.more) }
            }
            PLCard {
                Toggle(isOn: $lockScreenHeartRate) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Heart rate on Lock Screen").font(PL.font(15)).foregroundStyle(PL.ink)
                        Text(verbatim: "And at the top of your Home Screen. When off, it is still recorded.").plSmall()
                    }
                }
                .tint(PL.mint)
            }
            Button { state.go(PLGuide.steps[0].tab); state.guide = 0 } label: { Text(verbatim: "Show me around") }.buttonStyle(.plGhost)
        }
    }

    private func push(_ title: String, _ detail: String, _ route: PLRoute) -> Tile {
        Tile(title: title, detail: detail) { state.open(route) }
    }

    private func tiles(_ tiles: [Tile]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 9, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 9) {
            ForEach(tiles) { tile in
                Button(action: tile.open) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: tile.title).font(PL.font(14.5, .bold)).foregroundStyle(PL.ink)
                        Text(verbatim: tile.detail).font(PL.font(12.5)).foregroundStyle(PL.mute).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
                    .plSurface(radius: 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The rarer tools, grouped, opened from Lab.
struct PLMoreView: View {
    @EnvironmentObject private var state: PLState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PL.gap) {
                group("Your data", [("Apple Health", .appleHealth), ("Backup and restore", .backup), ("Import data", .dataSources)])
                group("Workouts", [("All workouts and Strava", .workouts), ("Lifting history", .liftLog), ("Live heart rate", .live)])
                group("Health", [("Vitals and cycle", .health), ("Quick HRV reading", .hrvSpot), ("Heart rhythm", .rhythm), ("Blood test results", .labBook)])
                group("Look deeper", [("Insights", .insightsHub), ("Compare two numbers", .compare), ("Every number over time", .explore)])
                group("Advanced", [("Automations", .automations), ("Siri and Shortcuts", .siri), ("Send data to Shortcuts", .shortcuts), ("Battery saving", .power),
                                   ("AI coach with your own key", .coach), ("What the numbers can't do", .limitations), ("Test centre", .testCentre)])
                PLCard { PLLinkRow(title: "About and credits") { state.sheet = .about } }
            }
            .padding(.horizontal, PL.pagePadding)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .navigationTitle(Text(verbatim: "More tools"))
    }

    private func group(_ title: String, _ rows: [(title: String, route: PLRoute)]) -> some View {
        PLCard(title: title) {
            ForEach(rows, id: \.title) { row in PLLinkRow(title: row.title) { state.open(row.route) } }
        }
    }
}

/// A line that opens another screen.
struct PLLinkRow: View {
    let title: String
    var value = ""
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                Text(verbatim: title).font(PL.font(15)).foregroundStyle(PL.ink)
                Spacer()
                if !value.isEmpty { Text(verbatim: value).font(PL.font(13)).foregroundStyle(PL.mute) }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(PL.mute)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
