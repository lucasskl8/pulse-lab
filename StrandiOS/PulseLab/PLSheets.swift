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

/// Wake time and window: the strap buzzes first, the phone rings as the backup.
struct PLAlarmSheet: View {
    @EnvironmentObject private var behavior: BehaviorStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PLState
    @AppStorage(SmartWakeController.windowKey) private var window = 0
    @AppStorage("pulselab.phoneAlarm.enabled") private var phoneAlarm = false
    @AppStorage("pulselab.phoneAlarm.minutes") private var phoneMinutes = 7 * 60

    static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60 % 24, minutes % 60) }

    var body: some View {
        PLSheetPage(title: "Smart alarm", subtitle: "The strap wakes you quietly, the phone is the backup.") {
            HStack {
                DatePicker(selection: time, displayedComponents: .hourAndMinute) { Text(verbatim: "Wake time") }
                    .labelsHidden().datePickerStyle(.wheel).frame(height: 130).clipped()
            }
            .frame(maxWidth: .infinity)
            PLSegment(options: SmartWakeController.windowChoices.map { ($0, $0 == 0 ? "On time" : "\($0) min") }, selection: $window)
            Text(verbatim: window == 0 ? "The strap buzzes at \(Self.clock(behavior.smartAlarmMinutes))."
                 : "Buzzes at the first light-sleep moment between \(Self.clock((behavior.smartAlarmMinutes - window + 1440) % 1440)) and \(Self.clock(behavior.smartAlarmMinutes)). Leave Pulse Lab running in the background overnight.").plNote()
            PLInset {
                Toggle(isOn: Binding(get: { behavior.smartAlarmEnabled }, set: { behavior.smartAlarmEnabled = $0; model.applySmartAlarm() })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "1. Strap buzz").font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                        Text(verbatim: "At \(Self.clock(behavior.smartAlarmMinutes))" + (behavior.smartAlarmWeekdays.isEmpty || behavior.smartAlarmWeekdays.count == 7 ? ", every day" : ", on your chosen days")).plSmall()
                    }
                }
                .tint(PL.mint)
            }
            // The phone alarm keeps its own scheduling, so its card is used as it is.
            PhoneAlarmCard()
            if phoneAlarm, behavior.smartAlarmEnabled, phoneMinutes != behavior.smartAlarmMinutes {
                Button { phoneMinutes = behavior.smartAlarmMinutes } label: { Text(verbatim: "Ring the phone at \(Self.clock(behavior.smartAlarmMinutes)) too") }.buttonStyle(.plGhost)
            }
            Button { state.sheet = .route(.alarms) } label: { Text(verbatim: "Days and more alarm settings") }.buttonStyle(.plGhost)
        }
    }

    private var time: Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: behavior.smartAlarmMinutes / 60, minute: behavior.smartAlarmMinutes % 60, second: 0, of: Date()) ?? Date() },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    behavior.smartAlarmMinutes = (c.hour ?? 7) * 60 + (c.minute ?? 0)
                    model.applySmartAlarm()
                })
    }
}

/// Version, licence and credit. The licence asks for the notice to stay with the app.
struct PLAboutSheet: View {
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    var body: some View {
        PLSheetPage(title: "About Pulse Lab", subtitle: "Version \(version)") {
            HStack { Spacer(); BrandMark(size: 96); Spacer() }
            Text(verbatim: "Pulse Lab reads your strap over Bluetooth and computes everything on your phone. It has no account, no server and no tracking.").plNote()
            Text(verbatim: "Built on NOOP. Copyright 2026 NoopApp. Pulse Lab is a modified version of NOOP (github.com/ryanbr/noop), used under the PolyForm Noncommercial License 1.0.0. Pulse Lab is free and noncommercial, and comes with no warranty.").plNote()
            Link(destination: URL(string: "https://github.com/ryanbr/noop")!) { Text(verbatim: "NOOP on GitHub") }.buttonStyle(.plGhost)
            Link(destination: URL(string: "https://polyformproject.org/licenses/noncommercial/1.0.0")!) { Text(verbatim: "Read the licence") }.buttonStyle(.plGhost)
            Link(destination: URL(string: "https://github.com/lucasskl8/pulse-lab")!) { Text(verbatim: "Pulse Lab source code") }.buttonStyle(.plGhost)
            Text(verbatim: "Ideas from OpenStrap. Packaged food data from Open Food Facts. Fonts: Inter and JetBrains Mono, SIL Open Font License. Not a medical device, and not affiliated with WHOOP or Oura.").plSmall()
        }
    }
}
