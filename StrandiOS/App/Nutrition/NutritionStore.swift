import Foundation

/// Pulse Lab nutrition log: what a food holds per 100 g.
struct FoodItem: Codable, Hashable, Identifiable {
    var name: String
    var kcalPer100: Double
    var proteinPer100: Double
    var carbsPer100: Double
    var fatPer100: Double
    var barcode: String?
    /// Where the values came from ("Open Food Facts", "Manual").
    var source: String
    /// Grams in the whole pack, when the label data has it.
    var packGrams: Double? = nil

    var id: String { (barcode ?? "") + "|" + name.lowercased() }
}

/// One logged portion.
struct FoodEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var food: FoodItem
    var grams: Double

    var kcal: Double { food.kcalPer100 * grams / 100 }
    var protein: Double { food.proteinPer100 * grams / 100 }
    var carbs: Double { food.carbsPer100 * grams / 100 }
    var fat: Double { food.fatPer100 * grams / 100 }
}

/// On-device store for the nutrition log: one JSON file in Application Support. Nothing leaves the
/// phone except a food search or barcode lookup the user starts (Open Food Facts).
@MainActor
final class NutritionStore: ObservableObject {
    static let shared = NutritionStore()

    @Published private(set) var entries: [FoodEntry] = []
    @Published private(set) var favourites: [FoodItem] = []

    private struct Saved: Codable {
        var entries: [FoodEntry]
        var favourites: [FoodItem]
    }

    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("nutrition-log.json")
    }()

    private init() {
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            entries = saved.entries
            favourites = saved.favourites
        }
    }

    func entries(on day: Date, calendar: Calendar = .current) -> [FoodEntry] {
        entries.filter { calendar.isDate($0.date, inSameDayAs: day) }.sorted { $0.date > $1.date }
    }

    /// The last foods logged, newest first, one per food.
    var recents: [FoodItem] {
        var seen = Set<String>()
        var out: [FoodItem] = []
        for e in entries.sorted(by: { $0.date > $1.date }) where !seen.contains(e.food.id) {
            seen.insert(e.food.id)
            out.append(e.food)
            if out.count == 15 { break }
        }
        return out
    }

    func add(_ food: FoodItem, grams: Double, at date: Date = Date()) {
        entries.append(FoodEntry(date: date, food: food, grams: grams))
        save()
    }

    func delete(_ entry: FoodEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    func isFavourite(_ food: FoodItem) -> Bool { favourites.contains { $0.id == food.id } }

    func toggleFavourite(_ food: FoodItem) {
        if isFavourite(food) { favourites.removeAll { $0.id == food.id } } else { favourites.append(food) }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(Saved(entries: entries, favourites: favourites)) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Open Food Facts lookups (free, open database, ODbL). Called only when the user searches or scans.
enum OpenFoodFacts {
    private static let fields = "code,product_name,brands,nutriments,product_quantity"

    private struct Product: Decodable {
        let code: String?
        let product_name: String?
        let brands: String?
        let product_quantity: FlexibleNumber?
        let nutriments: [String: FlexibleNumber]?
    }
    private struct SearchResponse: Decodable { let products: [Product] }
    private struct ProductResponse: Decodable { let product: Product? }

    /// Open Food Facts returns numbers as numbers or strings; accept both.
    private struct FlexibleNumber: Decodable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) { value = d }
            else if let s = try? c.decode(String.self) { value = Double(s) }
            else { value = nil }
        }
    }

    private static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.setValue("PulseLab/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        return r
    }

    private static func item(_ p: Product) -> FoodItem? {
        guard let n = p.nutriments, let kcal = n["energy-kcal_100g"]?.value else { return nil }
        var name = (p.product_name ?? "").trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return nil }
        if let brand = p.brands?.split(separator: ",").first, !brand.isEmpty { name += " (\(brand.trimmingCharacters(in: .whitespaces)))" }
        return FoodItem(name: name, kcalPer100: kcal,
                        proteinPer100: n["proteins_100g"]?.value ?? 0,
                        carbsPer100: n["carbohydrates_100g"]?.value ?? 0,
                        fatPer100: n["fat_100g"]?.value ?? 0,
                        barcode: p.code, source: "Open Food Facts",
                        packGrams: p.product_quantity?.value.flatMap { $0 > 0 ? $0 : nil })
    }

    static func search(_ text: String) async throws -> [FoodItem] {
        var c = URLComponents(string: "https://world.openfoodfacts.org/cgi/search.pl")!
        c.queryItems = [.init(name: "search_terms", value: text), .init(name: "search_simple", value: "1"),
                        .init(name: "action", value: "process"), .init(name: "json", value: "1"),
                        .init(name: "page_size", value: "25"), .init(name: "fields", value: fields)]
        let (data, _) = try await URLSession.shared.data(for: request(c.url!))
        return try JSONDecoder().decode(SearchResponse.self, from: data).products.compactMap(item)
    }

    static func product(barcode: String) async throws -> FoodItem? {
        guard let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(barcode).json?fields=\(fields)") else { return nil }
        let (data, _) = try await URLSession.shared.data(for: request(url))
        return try JSONDecoder().decode(ProductResponse.self, from: data).product.flatMap(item)
    }
}

/// Turns a spoken or typed sentence like "200 g chicken and a banana, 150g rice" into items.
/// Rule-based, works on every iPhone, English and French connectors.
enum FoodPhraseParser {
    struct Item: Equatable {
        var grams: Double?
        var name: String
    }

    static func parse(_ text: String) -> [Item] {
        var s = " " + text.lowercased() + " "
        for sep in [" and ", " et ", " plus ", " then ", ";"] { s = s.replacingOccurrences(of: sep, with: ",") }
        return s.split(separator: ",").compactMap { part in
            var p = part.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard !p.isEmpty else { return nil }
            var grams: Double?
            let pattern = #"^(\d+(?:[.,]\d+)?)\s*(kg|kilos?|g|gr|grams?|grammes?)?\b\s*(?:of |de |d'|d’)?"#
            if let r = p.range(of: pattern, options: .regularExpression) {
                let head = String(p[r])
                let numText = head.prefix { "0123456789.,".contains($0) }.replacingOccurrences(of: ",", with: ".")
                if var n = Double(numText) {
                    if head.contains("kg") || head.contains("kilo") { n *= 1000 }
                    let hasUnit = head.range(of: #"\d\s*(kg|kilo|g)"#, options: .regularExpression) != nil
                    grams = hasUnit ? n : nil
                    // A bare count ("2 eggs") is kept in the name for the search, not read as grams.
                    if hasUnit { p = String(p[r.upperBound...]) }
                }
            }
            for article in ["a ", "an ", "un ", "une ", "some ", "du ", "des "] where p.hasPrefix(article) {
                p = String(p.dropFirst(article.count))
            }
            p = p.trimmingCharacters(in: .whitespaces)
            return p.isEmpty ? nil : Item(grams: grams, name: p)
        }
    }
}
