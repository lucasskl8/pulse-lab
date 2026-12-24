import SwiftUI
import StrandDesign

/// Lab: every tool and setting that isn't on a tab of its own.
struct PLLabView: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var live: LiveState

    private struct Tile: Identifiable { let title: String; let detail: String; let open: () -> Void; var id: String { title } }

    var body: some View {
        PLPage(overline: "Tools and experiments", title: "Lab") {
            section("Tools", [
                .init(title: "Export to AI", detail: "Your week as a summary for ChatGPT, Claude or Gemini.") { state.sheet = .exportAI },
                .init(title: "Workout notes", detail: "Flags altitude that pushed your heart rate up on a ski day.") { state.go(.ski) },
                .init(title: "Ghost run", detail: "Run against your goal pace, live.") { state.gymMode = .run; state.go(.gym) },
                .init(title: "Live guides", detail: "Highlights where things are, on your own data.") { state.go(PLGuide.steps[0].tab); state.guide = 0 },
                .init(title: "Coach link", detail: "Your coach builds a plan on a web page and sends you a link.") { state.sheet = .coachLink },
                push("Stress", "How hard your body works while you sit still.", .stress),
            ])
            section("Health", [
                push("Breathing coherence", "Paced breathing with a live coherence score.", .breathing),
                push("HRV spot-check", "A short HRV reading, any time.", .hrvSpot),
                .init(title: "Smart alarm", detail: "Wakes you in light sleep inside a window.") { state.sheet = .alarm },
                push("Journal", "Tag caffeine, alcohol, late meals; see what moves your numbers.", .journal),
                push("Health and cycle", "Vitals, skin temperature and cycle phase.", .health),
                push("Lab book", "Keep blood results, import a CSV, plot them beside strap data.", .labBook),
                .init(title: "VO2max estimate", detail: "From your resting heart rate, updated as you sleep.") { state.go(.trends) },
                push("Strava", "Open a workout to send it, or share a free file to upload.", .workouts),
            ])
            section("App", [
                push("Strap", live.connected ? "Connected" + (live.batteryPct.map { ", battery \(Int($0)) %" } ?? "") : "Not connected. Tap to pair.", .devices),
                push("Settings", "Your profile, units, heart rate zones and notifications.", .settings),
            ])
            PLCard {
                row("Workouts", .workouts)
                row("Lift log and history", .liftLog)
                row("Live heart rate", .live)
                row("Insights", .insightsHub)
                row("Compare two metrics", .compare)
                row("Explore every metric", .explore)
                row("Heart rhythm", .rhythm)
                row("Apple Health", .appleHealth)
                row("Backup and restore", .backup)
                row("Data sources", .dataSources)
                row("Automations", .automations)
                row("Siri and Shortcuts", .siri)
                row("Export to Shortcuts", .shortcuts)
                row("Battery saving", .power)
                row("Coach with your own API key", .coach)
                row("What the numbers can't do", .limitations)
                row("Test centre", .testCentre)
                Button { state.sheet = .about } label: { rowLabel("About and credits") }.buttonStyle(.plain)
            }
            Text(verbatim: "Everything is computed on the phone. Credits: built on Noop; ideas from OpenStrap.").plSmall().padding(.horizontal, 2)
        }
    }

    private func push(_ title: String, _ detail: String, _ route: PLRoute) -> Tile {
        Tile(title: title, detail: detail) { state.open(route) }
    }

    @ViewBuilder private func section(_ title: String, _ tiles: [Tile]) -> some View {
        Text(verbatim: title).font(PL.font(14, .bold)).foregroundStyle(PL.mute).padding(.horizontal, 2).padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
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
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                    .plSurface(radius: 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func row(_ title: String, _ route: PLRoute) -> some View {
        Button { state.open(route) } label: { rowLabel(title) }.buttonStyle(.plain)
    }

    private func rowLabel(_ title: String) -> some View {
        HStack {
            Text(verbatim: title).font(PL.font(15)).foregroundStyle(PL.ink)
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(PL.mute)
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}
