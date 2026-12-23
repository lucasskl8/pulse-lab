import Foundation

/// Pulse Lab nutrition balance: compares what was eaten with what the day burned and with protein and
/// carb targets scaled to the day's effort. Rough guidance from common sports-nutrition ranges, not
/// medical advice.
struct NutritionBalance {
    enum Level { case low, ok, high }

    let intakeKcal: Double
    /// Calories burned that day: the strap's whole-day estimate (resting + active) when there is one,
    /// otherwise resting metabolism (Mifflin-St Jeor) times 1.4.
    let burnedKcal: Double
    let burnedFromStrap: Bool
    let protein: Double
    let proteinTarget: Double
    let carbs: Double
    let carbsTarget: Double
    let trainingDay: Bool

    /// Intake minus burn. Negative is a deficit.
    var balanceKcal: Double { intakeKcal - burnedKcal }

    static func level(_ value: Double, target: Double) -> Level {
        guard target > 0 else { return .ok }
        if value < target * 0.8 { return .low }
        if value > target * 1.3 { return .high }
        return .ok
    }

    var proteinLevel: Level { Self.level(protein, target: proteinTarget) }
    var carbsLevel: Level { Self.level(carbs, target: carbsTarget) }

    /// Resting metabolism, Mifflin-St Jeor (kcal/day).
    static func restingKcal(weightKg: Double, heightCm: Double, age: Int, sex: String) -> Double {
        let base = 10 * weightKg + 6.25 * heightCm - 5 * Double(age)
        return sex == "female" ? base - 161 : base + 5
    }

    static func make(entries: [FoodEntry], strapKcal: Double?, trainingDay: Bool,
                     weightKg: Double, heightCm: Double, age: Int, sex: String) -> NutritionBalance {
        let resting = restingKcal(weightKg: weightKg, heightCm: heightCm, age: age, sex: sex)
        let burned = strapKcal.flatMap { $0 > 0 ? $0 : nil } ?? resting * 1.4
        return NutritionBalance(
            intakeKcal: entries.reduce(0) { $0 + $1.kcal },
            burnedKcal: burned,
            burnedFromStrap: strapKcal.map { $0 > 0 } ?? false,
            protein: entries.reduce(0) { $0 + $1.protein },
            // 1.4 g/kg on a rest day, 1.8 g/kg on a training day.
            proteinTarget: weightKg * (trainingDay ? 1.8 : 1.4),
            carbs: entries.reduce(0) { $0 + $1.carbs },
            // 3 g/kg on a rest day, 5 g/kg on a training day.
            carbsTarget: weightKg * (trainingDay ? 5 : 3),
            trainingDay: trainingDay)
    }

    /// Weight change per week (kg) implied by an average daily balance, at 7,700 kcal per kg.
    static func weeklyWeightChangeKg(averageBalanceKcal: Double) -> Double {
        averageBalanceKcal * 7 / 7700
    }
}
