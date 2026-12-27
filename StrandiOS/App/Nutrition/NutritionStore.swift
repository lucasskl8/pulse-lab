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
    /// Foods logged together, and the name of the meal's photo. nil for entries from older versions.
    var mealID: UUID? = nil

    var kcal: Double { food.kcalPer100 * grams / 100 }
    var protein: Double { food.proteinPer100 * grams / 100 }
    var carbs: Double { food.carbsPer100 * grams / 100 }
    var fat: Double { food.fatPer100 * grams / 100 }
}

/// Foods eaten together.
struct LoggedMeal: Identifiable {
    let id: String
    let date: Date
    let entries: [FoodEntry]
    var photo: URL?
    /// How often the same foods were logged.
    var times = 1

    var kcal: Double { entries.reduce(0) { $0 + $1.kcal } }
    var name: String { entries.map(\.food.name).joined(separator: ", ") }
}

/// On-device store for the nutrition log: one JSON file in Application Support, and a folder of meal photos. Nothing leaves the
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

    private let photos: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("meal-photos")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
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

    func add(_ food: FoodItem, grams: Double, at date: Date = Date()) { add([(food, grams)], at: date) }

    /// Logs foods eaten together, with a JPEG of the meal if there is one.
    func add(_ foods: [(food: FoodItem, grams: Double)], at date: Date, photo: Data? = nil) {
        guard !foods.isEmpty else { return }
        let id = UUID()
        if let photo { try? photo.write(to: photoFile(id), options: .atomic) }
        entries += foods.map { FoodEntry(date: date, food: $0.food, grams: $0.grams, mealID: id) }
        save()
    }

    /// Removes one food. The meal's photo goes with its last food.
    func delete(_ entry: FoodEntry) {
        entries.removeAll { $0.id == entry.id }
        if let id = entry.mealID, !entries.contains(where: { $0.mealID == id }) { try? FileManager.default.removeItem(at: photoFile(id)) }
        save()
    }

    private func photoFile(_ id: UUID) -> URL { photos.appendingPathComponent(id.uuidString + ".jpg") }

    func photo(of entry: FoodEntry) -> URL? {
        guard let id = entry.mealID, FileManager.default.fileExists(atPath: photoFile(id).path) else { return nil }
        return photoFile(id)
    }

    /// Every different meal eaten so far, newest first. The same foods logged again count as one meal, which
    /// keeps the latest amounts and the latest photo. Older entries have no meal, so theirs is the time of day.
    var pastMeals: [LoggedMeal] {
        let groups = Dictionary(grouping: entries) { e in
            e.mealID?.uuidString ?? "\(Calendar.current.startOfDay(for: e.date).timeIntervalSince1970)-\(PLMeal(date: e.date).rawValue)"
        }
        var order: [Set<String>] = []
        var meals: [Set<String>: LoggedMeal] = [:]
        for (id, group) in groups.sorted(by: { ($0.value[0].date, $0.key) > ($1.value[0].date, $1.key) }) {
            let foods = Set(group.map(\.food.id))
            if meals[foods] == nil {
                order.append(foods)
                meals[foods] = LoggedMeal(id: id, date: group[0].date, entries: group, photo: photo(of: group[0]))
            } else {
                meals[foods]?.times += 1
                if meals[foods]?.photo == nil { meals[foods]?.photo = photo(of: group[0]) }
            }
        }
        return order.compactMap { meals[$0] }
    }

    #if DEBUG
    /// A few meals for simulator screenshots.
    func seedDemo(photo: Data?) {
        guard entries.isEmpty else { return }
        func foods(_ names: [String]) -> [(food: FoodItem, grams: Double)] { names.compactMap { MealFood.match($0) }.map { ($0.item, $0.grams) } }
        add(foods(["chicken", "rice", "broccoli"]), at: Date().addingTimeInterval(-86_400), photo: photo)
        add(foods(["egg", "bread"]), at: Date().addingTimeInterval(-2 * 86_400))
        add(foods(["banana", "yogurt"]), at: Date(), photo: photo)
        add(foods(["egg", "bread"]), at: Date().addingTimeInterval(-3 * 86_400))
    }
    #endif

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
