import Foundation

/// Finds likely sets in a strength workout from heart rate and steps alone: each hard set shows as a
/// surge in heart rate. A Swift port of the prototype run on six recorded sessions; the counts are
/// estimates and have not been checked against a hand-kept log.
enum PLSetDetector {
    struct Surge: Equatable {
        /// Seconds into the workout.
        let at: Int
        let peak: Int
        /// False for walking, or for a surge outside the main block of training.
        let isSet: Bool
    }

    static let minProminence = 12.0
    static let highProminence = 18.0
    static let minSpacing = 45
    static let walkingStepsPerMinute = 40.0
    static let maxGap = 900

    /// `heart` is bpm by second into the workout; `steps` is steps taken in each of those seconds.
    static func detect(heart: [Double?], steps: [Double]) -> [Surge] {
        guard let hr = smooth(heart), hr.count > minSpacing else { return [] }
        struct Candidate { let at, start: Int; let prominence: Double; let walking: Bool }
        let found: [Candidate] = peaks(hr).map { p in
            // The surge starts where heart rate first climbs a quarter of the way to its peak.
            let low = max(0, p.index - 90)
            let base = (low...p.index).min { hr[$0] < hr[$1] } ?? low
            let threshold = hr[base] + 0.25 * (hr[p.index] - hr[base])
            var start = p.index
            while start > base, hr[start - 1] > threshold { start -= 1 }
            let from = max(0, start - 20), to = min(steps.count - 1, p.index + 5)
            let taken = to >= from ? steps[from...to].reduce(0, +) : 0
            return Candidate(at: p.index, start: from, prominence: p.prominence,
                             walking: taken / Double(max(1, to - from + 1)) * 60 > walkingStepsPerMinute)
        }
        // The main block: sets no more than 15 minutes apart, starting and ending on a clear one.
        var chains: [[Int]] = [], chain: [Int] = []
        for i in found.indices where !found[i].walking {
            if let last = chain.last, found[i].start - found[last].at > maxGap { chains.append(chain); chain = [] }
            chain.append(i)
        }
        if !chain.isEmpty { chains.append(chain) }
        func clear(_ c: [Int]) -> [Int] { c.filter { found[$0].prominence >= highProminence } }
        var block = Set<Int>()
        if let best = chains.max(by: { (clear($0).count, $0.count) < (clear($1).count, $1.count) }) {
            let strong = clear(best)
            if let a = strong.first, let b = strong.last { block = Set(best.filter { $0 >= a && $0 <= b }) } else { block = Set(best) }
        }
        return found.indices.map { Surge(at: found[$0].at, peak: Int(hr[found[$0].at].rounded()), isSet: block.contains($0)) }
    }

    /// Fills gaps in a straight line, then averages over five seconds.
    private static func smooth(_ values: [Double?]) -> [Double]? {
        let known = values.indices.filter { values[$0] != nil }
        guard let first = known.first, let last = known.last else { return nil }
        var out = values.map { $0 ?? 0 }
        for i in 0..<first { out[i] = out[first] }
        for i in last..<out.count { out[i] = out[last] }
        for (a, b) in zip(known, known.dropFirst()) where b - a > 1 {
            for i in (a + 1)..<b { out[i] = out[a] + (out[b] - out[a]) * Double(i - a) / Double(b - a) }
        }
        return out.indices.map { i in
            let window = out[max(0, i - 2)...min(out.count - 1, i + 2)]
            return window.reduce(0, +) / Double(window.count)
        }
    }

    /// Local maxima at least `minSpacing` apart, highest kept first, that stand `minProminence` clear.
    private static func peaks(_ x: [Double]) -> [(index: Int, prominence: Double)] {
        var maxima: [Int] = [], i = 1
        while i < x.count - 1 {
            if x[i - 1] < x[i] {
                var j = i
                while j < x.count - 1, x[j + 1] == x[i] { j += 1 }
                if j < x.count - 1, x[j + 1] < x[i] { maxima.append((i + j) / 2) }
                i = j + 1
            } else { i += 1 }
        }
        var kept: [Int] = []
        for m in maxima.sorted(by: { x[$0] > x[$1] }) where !kept.contains(where: { abs($0 - m) < minSpacing }) { kept.append(m) }
        return kept.sorted().compactMap { p in
            var left = x[p], right = x[p], k = p
            while k >= 0, x[k] <= x[p] { left = min(left, x[k]); k -= 1 }
            k = p
            while k < x.count, x[k] <= x[p] { right = min(right, x[k]); k += 1 }
            let prominence = x[p] - max(left, right)
            return prominence >= minProminence ? (p, prominence) : nil
        }
    }
}
