import StrandAnalytics
import SwiftUI

/// Body age in words: the weekly figure from Noop's published-studies model, next to the wearer's real age.
enum PLBodyAge {
    static func years(_ bodyAge: Double) -> String { "\(Int(bodyAge.rounded()))" }

    /// Compares the two figures as shown, so the words always match the numbers.
    static func compared(_ bodyAge: Double, realAge: Int) -> String {
        let d = Int(bodyAge.rounded()) - realAge
        return d == 0 ? "same as your age" : "\(abs(d)) year\(abs(d) == 1 ? "" : "s") \(d < 0 ? "younger" : "older")"
    }

    static func color(_ bodyAge: Double, realAge: Int) -> Color {
        let d = Int(bodyAge.rounded()) - realAge
        return d < 0 ? PL.mint : d == 0 ? PL.mute : PL.warn
    }
}

/// The small tile on Today and Trends.
struct PLBodyAgeTile: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var profile: ProfileStore

    var body: some View {
        Button { state.sheet = .bodyAge } label: {
            PLBigCard(title: "Body age", value: state.bodyAge.map(PLBodyAge.years) ?? "–",
                      detail: state.bodyAge.map { PLBodyAge.compared($0, realAge: profile.age) } ?? "After your first night",
                      detailColor: state.bodyAge.map { PLBodyAge.color($0, realAge: profile.age) } ?? PL.mute)
        }
        .buttonStyle(.plain)
    }
}

/// What the body age is, and what is moving it.
struct PLBodyAgeSheet: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore

    var body: some View {
        PLSheetPage(title: "Body age", subtitle: "How old your habits and heart look, next to your real age.") {
            PLInset {
                PLTiles([.init(state.bodyAge.map(PLBodyAge.years) ?? "–", "Body age"), .init("\(profile.age)", "Real age")])
            }
            if let age = state.bodyAge {
                Text(verbatim: PLBodyAge.compared(age, realAge: profile.age).prefix(1).uppercased() + PLBodyAge.compared(age, realAge: profile.age).dropFirst())
                    .font(PL.font(21, .bold)).foregroundStyle(PLBodyAge.color(age, realAge: profile.age))
            } else {
                Text(verbatim: "It appears after a night with the strap on, once your heart rate and sleep are in.").plNote()
            }
            let factors = VitalityDrivers.contributions(days: repo.days, age: profile.age).sorted { $0.lnHazard < $1.lnHazard }
            if !factors.isEmpty {
                Text(verbatim: "What moves it, last 7 days").font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                ForEach(factors, id: \.key) { factor in
                    let effect = Self.effect(factor.lnHazard)
                    PLInset {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(verbatim: factor.label).font(PL.font(15, .semibold)).foregroundStyle(PL.ink)
                                Spacer(minLength: 8)
                                Text(verbatim: effect.word).font(PL.font(13, .semibold)).foregroundStyle(effect.color)
                            }
                            if factor.lnHazard > Self.small, let tip = Self.tips[factor.key] { Text(verbatim: tip).plSmall() }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Text(verbatim: "Your real age comes from your date of birth in Settings. Check it is right, or this number is wrong too.").plSmall()
            Button { state.sheet = .route(.settings) } label: { Text(verbatim: "Open Settings") }.buttonStyle(.plGhost)
            Text(verbatim: "Worked out once a week from published studies that link these numbers to long-term health. Give or take 5 years. The studies mostly follow older adults, so it says less about you if you're young. It isn't WHOOP Age and it isn't medical advice.").plSmall()
        }
    }

    /// Log-hazard that moves the figure by about a quarter of a year; less is called neutral.
    private static let small = 0.03

    private static func effect(_ lnHazard: Double) -> (word: String, color: Color) {
        lnHazard < -small ? ("Makes you younger", PL.mint) : lnHazard > small ? ("Adds years", PL.warn) : ("Neutral", PL.mute)
    }

    private static let tips = [
        "rhr": "Regular easy cardio brings it down over weeks.",
        "sleep": "Aim for 7 to 8 hours a night.",
        "consistency": "Try to sleep about the same number of hours every night.",
        "hrv": "Steady sleep, less alcohol and easy days help.",
        "steps": "Walk a little more: around 7,000 steps a day is where the studies see most of the gain.",
    ]
}
