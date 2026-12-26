import SwiftUI
import StrandDesign

/// Pulse Lab's design tokens: the colours, fonts and shapes of the app's own interface. Every Pulse Lab
/// screen takes its styling from here, and `NoopVisualStyle` carries the same dark surfaces so the
/// engine's remaining screens match.
enum PL {
    static let bg = Color(hex: "#0b100f")
    static let grid = Color(hex: "#ffffff").opacity(0.024)
    static let card = Color(hex: "#121917")
    static let card2 = Color(hex: "#18211e")
    static let line = Color(hex: "#1f2a27")
    static let lineStrong = Color(hex: "#2a3934")
    static let track = Color(hex: "#1c2623")
    static let selected = Color(hex: "#1f2c28")
    static let sheet = Color(hex: "#101614")

    static let ink = Color(hex: "#e9f1ee")
    static let note = Color(hex: "#c9d8d2")
    static let mute = Color(hex: "#8fa59d")
    static let tabIdle = Color(hex: "#7d928b")
    static let onMint = Color(hex: "#04140e")

    static let mint = Color(hex: "#3ee0a8")
    static let sleep = Color(hex: "#a78bfa")
    static let strain = Color(hex: "#4fb3ff")
    static let warn = Color(hex: "#f0b54a")
    static let bad = Color(hex: "#ef6a6a")
    static let light = Color(hex: "#5d7b8a")
    static let stop = Color(hex: "#51605b")
    static let strava = Color(hex: "#fc5200")

    /// Zone 1 to 5, in order.
    static let zones: [(name: String, color: Color)] = [
        ("Easy", Color(hex: "#7dd3fc")), ("Fat burn", Color(hex: "#3ee0a8")), ("Aerobic", Color(hex: "#facc15")),
        ("Threshold", Color(hex: "#fb923c")), ("Max", Color(hex: "#f87171")),
    ]

    static let cardRadius: CGFloat = 20
    static let gap: CGFloat = 11
    static let pagePadding: CGFloat = 16

    enum Weight: String { case regular = "Inter-Regular", medium = "Inter-Medium", semibold = "Inter-SemiBold", bold = "Inter-Bold", heavy = "Inter-ExtraBold" }

    static func font(_ size: CGFloat, _ weight: Weight = .regular) -> Font { .custom(weight.rawValue, size: size).monospacedDigit() }
    static func fixed(_ size: CGFloat, _ weight: Weight = .regular) -> Font { .custom(weight.rawValue, fixedSize: size).monospacedDigit() }
    static func mono(_ size: CGFloat, bold: Bool = true) -> Font { .custom(bold ? "JetBrainsMono-Bold" : "JetBrainsMono-SemiBold", size: size) }

    static func recovery(_ score: Double) -> Color { score >= 67 ? mint : score >= 34 ? warn : bad }
    /// The second colour of the recovery ring's gradient.
    static func glowEnd(_ score: Double) -> Color { score >= 67 ? strain : score >= 34 ? strava : sleep }
}

/// Number and date wording shared by the Pulse Lab screens.
enum PLFormat {
    /// "8h40" from minutes.
    static func hm(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return "\(total / 60)h" + String(format: "%02d", total % 60)
    }

    /// "1:30" from seconds.
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "20 s", or "4:00" from a minute up.
    static func interval(_ seconds: Int) -> String { seconds >= 60 ? clock(seconds) : "\(seconds) s" }

    static func int(_ value: Double) -> String { Int(value.rounded()).formatted(.number.locale(Locale(identifier: "en_GB"))) }
    static func one(_ value: Double) -> String { String(format: "%.1f", value) }

    private static var cache: [String: DateFormatter] = [:]
    @MainActor static func date(_ date: Date, _ format: String) -> String {
        let f = cache[format] ?? {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_GB")
            f.dateFormat = format
            cache[format] = f
            return f
        }()
        return f.string(from: date)
    }

    /// Clock time in the app's own 12/24-hour setting.
    static func time(_ ts: Int) -> String { AppClock.hourMinuteFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(ts))) }

    static func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }

    /// Pearson correlation; nil with fewer than 5 pairs or no spread.
    static func correlation(_ pairs: [(Double, Double)]) -> Double? {
        guard pairs.count >= 5, let mx = mean(pairs.map(\.0)), let my = mean(pairs.map(\.1)) else { return nil }
        var sxy = 0.0, sx = 0.0, sy = 0.0
        for (x, y) in pairs { sxy += (x - mx) * (y - my); sx += (x - mx) * (x - mx); sy += (y - my) * (y - my) }
        return sx > 0 && sy > 0 ? sxy / (sx * sy).squareRoot() : nil
    }
}
