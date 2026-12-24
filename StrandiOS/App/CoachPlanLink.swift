import Foundation

/// Pulse Lab coach link: a workout plan carried inside the URL itself, so nothing is stored online.
/// The coach page (docs/coach/ on the fork's GitHub Pages) writes the plan as the Lift Log's program CSV
/// and encodes it as base64url in `pulselab://plan?d=…`. The app decodes it and shows the usual import
/// preview, so nothing is written until the user taps Import.
struct CoachPlanLink: Identifiable {
    let id = UUID()
    let csv: Data

    init?(url: URL) {
        guard let d = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "d" })?.value,
              let data = Self.base64URLDecode(d), !data.isEmpty, data.count <= 200_000 else { return nil }
        csv = data
    }

    static func base64URLDecode(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}
