import SwiftUI
import StrandDesign
import UIKit
import WhoopStore

/// The Home Screen style shortcuts, opened from a widget or the strap.
struct PLQuickActions: View {
    @EnvironmentObject private var state: PLState

    var body: some View {
        PLSheetPage(title: "Quick actions") {
            action("Live heart rate", .live)
            action("Start a workout", .workouts)
            action("Journal", .journal)
            action("Breathe", .breathing)
        }
        .presentationDetents([.medium])
    }

    private func action(_ title: String, _ route: PLRoute) -> some View {
        Button { state.sheet = .route(route) } label: { Text(verbatim: title) }.buttonStyle(.plGhost)
    }
}

/// The last seven days as text to paste into any AI app. Nothing is sent from here.
struct PLExportSheet: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var coach: AICoachEngine
    @Environment(\.openURL) private var openURL
    @State private var full: String?
    @State private var detailed = false
    @State private var copied = false

    private static let apps = [("ChatGPT", "https://chatgpt.com/"), ("Claude", "https://claude.ai/new"), ("Gemini", "https://gemini.google.com/app")]

    var body: some View {
        let text = detailed ? full ?? "Collecting your data…" : summary
        PLSheetPage(title: "Export to AI", subtitle: "Copy this, then paste it into the AI app you already use. It holds health numbers, so pick one you trust.") {
            PLSegment(options: [(false, "Short, 7 days"), (true, "Everything")], selection: $detailed)
            ScrollView {
                Text(verbatim: text).font(PL.mono(12, bold: false)).foregroundStyle(PL.note).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .frame(height: 280)
            .background(RoundedRectangle(cornerRadius: 12).fill(PL.card2))
            Button { copy(text) } label: { Text(verbatim: copied ? "Copied" : "Copy summary") }.buttonStyle(.plMint).disabled(detailed && full == nil)
            HStack(spacing: 8) {
                ForEach(Self.apps, id: \.0) { app in
                    Button {
                        copy(text)
                        if let url = URL(string: app.1) { openURL(url) }
                    } label: { Text(verbatim: app.0).lineLimit(1).minimumScaleFactor(0.8) }.buttonStyle(.plGhost)
                }
            }
            .disabled(detailed && full == nil)
            Text(verbatim: "These copy the text and open the app. You paste it yourself.").plSmall()
        }
        .task(id: detailed) { if detailed, full == nil { full = await ExportToAICard.build(coach: coach) } }
        .onChange(of: detailed) { _, _ in copied = false }
    }

    private func copy(_ text: String) {
        // Health numbers: kept off other devices and gone from the clipboard after ten minutes.
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
        copied = true
    }

    private var summary: String {
        let end = state.dayKey
        let week = Array(repo.days.filter { $0.day <= end }.sorted { $0.day < $1.day }.suffix(7))
        guard let first = week.first, let last = week.last else { return "No strap data yet. Wear the strap for a night first." }
        let lines = week.map { d -> String in
            var parts: [String] = []
            if let v = d.recovery { parts.append("recovery \(Int(v.rounded()))%") }
            if let v = d.totalSleepMin { parts.append("sleep \(PLFormat.hm(v))") }
            if let v = d.avgHrv { parts.append("HRV \(Int(v.rounded())) ms") }
            if let v = d.restingHr { parts.append("resting HR \(v)") }
            if let v = d.strain { parts.append("strain \(PLFormat.one(v)) of 100") }
            return "\(d.day): " + (parts.isEmpty ? "no data" : parts.joined(separator: ", "))
        }
        let workouts = state.workouts.filter {
            let day = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.startTs)))
            return day >= first.day && day <= last.day
        }.reversed().map { w in
            "\(PLFormat.date(Date(timeIntervalSince1970: TimeInterval(w.startTs)), "yyyy-MM-dd HH:mm")) \(WorkoutSource.displaySport(w.sport)) \(w.minutes) min" + (w.avgHr.map { ", avg HR \($0)" } ?? "")
        }
        let month = Array(repo.days.filter { $0.day <= end }.sorted { $0.day < $1.day }.suffix(21))
        func average(_ v: (DailyMetric) -> Double?) -> String { PLFormat.mean(month.compactMap(v)).map { "\(Int($0.rounded()))" } ?? "–" }
        return """
        My strap data from Pulse Lab, \(first.day) to \(last.day).
        \(lines.joined(separator: "\n"))
        Workouts: \(workouts.isEmpty ? "none" : workouts.joined(separator: "; ")).
        My \(month.count)-day averages: recovery \(average(\.recovery))%, HRV \(average(\.avgHrv)) ms, resting HR \(average { $0.restingHr.map(Double.init) }).
        Question: how should I train and sleep this week? Keep it short and practical.
        """
    }
}

/// How a coach's plan gets into the app.
struct PLCoachLinkSheet: View {
    @State private var importing = false
    static let page = URL(string: "https://lucasskl8.github.io/pulse-lab/coach/")!

    var body: some View {
        PLSheetPage(title: "Coach link", subtitle: "No account and nothing stored online: the whole plan lives inside the link.") {
            step("1. Send your coach the page", "They type the exercises, sets, reps, weight and rest.")
            ShareLink(item: Self.page) { Text(verbatim: "Share the coach page") }.buttonStyle(.plMint)
            step("2. They send you a link", "Open it on this phone and tap Open in Pulse Lab.")
            step("3. Import", "You see the plan first. It is saved as a new plan you can still edit.")
            Button { importing = true } label: { Text(verbatim: "Import a plan file instead") }.buttonStyle(.plGhost)
        }
        .sheet(isPresented: $importing) { LiftProgramImportSheet(onImported: {}) }
    }

    private func step(_ title: String, _ text: String) -> some View {
        PLInset {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                Text(verbatim: text).plSmall()
            }
        }
    }
}

/// Version, licence and credit. The licence asks for the notice to stay with the app.
struct PLAboutSheet: View {
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    var body: some View {
        PLSheetPage(title: "About Pulse Lab", subtitle: "Version \(version)") {
            HStack { Spacer(); BrandMark(size: 96); Spacer() }
            Text(verbatim: "Pulse Lab reads your strap over Bluetooth and computes everything on your phone. It has no account, no server and no tracking.").plNote()
            Text(verbatim: "Built on NOOP. Copyright 2026 NoopApp. Some strap fixes come from NOOP Forge (github.com/DX23876/noop_forge). Copyright 2026 DX23876. Pulse Lab is a modified version of NOOP (github.com/ryanbr/noop), used under the PolyForm Noncommercial License 1.0.0. Pulse Lab is free and noncommercial, and comes with no warranty.").plNote()
            Link(destination: URL(string: "https://github.com/ryanbr/noop")!) { Text(verbatim: "NOOP on GitHub") }.buttonStyle(.plGhost)
            Link(destination: URL(string: "https://polyformproject.org/licenses/noncommercial/1.0.0")!) { Text(verbatim: "Read the licence") }.buttonStyle(.plGhost)
            Link(destination: URL(string: "https://github.com/lucasskl8/pulse-lab")!) { Text(verbatim: "Pulse Lab source code") }.buttonStyle(.plGhost)
            Text(verbatim: "Ideas from OpenStrap. Packaged food data from Open Food Facts. Fonts: Inter and JetBrains Mono, SIL Open Font License. Not a medical device, and not affiliated with WHOOP or Oura.").plSmall()
        }
    }
}
