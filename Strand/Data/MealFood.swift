import Foundation

/// Pulse Lab's built-in food table: common foods with average values per 100 g, a usual portion, and the
/// names they go by. It turns what a photo or a spoken meal contains into calories with no network and no
/// account. The values are rounded averages for the food as eaten, so treat totals as estimates.
struct MealFood: Equatable, Identifiable {
    let name: String
    let kcal: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    /// A usual portion, used until the person corrects it. A photo can't weigh the food.
    let grams: Double
    /// Labels from Apple's image classifier that mean this food.
    let labels: [String]
    /// Other words for it, English and French.
    let words: [String]
    /// True for a catch-all such as "meat", used only when nothing more exact was seen.
    let generic: Bool

    var id: String { name }

    init(_ name: String, _ kcal: Double, _ protein: Double, _ carbs: Double, _ fat: Double, grams: Double,
         labels: [String] = [], words: [String] = [], generic: Bool = false) {
        self.name = name
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.grams = grams
        self.labels = labels
        self.words = words
        self.generic = generic
    }

    static let byLabel: [String: MealFood] = Dictionary(all.flatMap { f in f.labels.map { ($0, f) } }, uniquingKeysWith: { a, _ in a })

    /// The foods in a picture, best first, from classifier labels and their confidence.
    static func foods(seen: [(label: String, confidence: Double)], limit: Int = 4) -> [MealFood] {
        var best: [String: Double] = [:]
        for s in seen { if let f = byLabel[s.label] { best[f.name] = max(best[f.name] ?? 0, s.confidence) } }
        let ranked = all.filter { best[$0.name] != nil }.sorted { best[$0.name]! > best[$1.name]! }
        let exact = ranked.filter { !$0.generic }
        return Array((exact.isEmpty ? ranked : exact).prefix(limit))
    }

    /// The table's best match for a typed or spoken name, or nil.
    static func match(_ text: String) -> MealFood? { search(text).first }

    static func search(_ text: String, limit: Int = 8) -> [MealFood] {
        let query = fold(text)
        guard query.count >= 2 else { return [] }
        func score(_ food: MealFood) -> Int {
            ([food.name] + food.words).map { word -> Int in
                let w = fold(word)
                if w == query { return 4 }
                if singular(w) == singular(query) { return 3 }
                // Whole words only, so "pea" doesn't find "peach".
                let a = Set(w.split(whereSeparator: { !$0.isLetter }).map { singular(String($0)) })
                let b = Set(query.split(whereSeparator: { !$0.isLetter }).map { singular(String($0)) })
                if !b.isEmpty, b.isSubset(of: a) || (!a.isEmpty && a.isSubset(of: b)) { return 2 }
                return w.hasPrefix(query) ? 1 : 0
            }.max() ?? 0
        }
        let scored: [(food: MealFood, score: Int)] = all.map { (food: $0, score: score($0)) }
        let hits = scored.filter { $0.score > 0 }
        // Best match first; between equals, the shorter and so plainer name.
        let ranked = hits.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.food.name.count < b.food.name.count
        }
        return ranked.prefix(limit).map { $0.food }
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "œ", with: "oe").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func singular(_ s: String) -> String { s.count > 3 && s.hasSuffix("s") ? String(s.dropLast()) : s }

    static let all: [MealFood] = [
        .init("Apple", 52, 0.3, 14, 0.2, grams: 150, labels: ["apple"], words: ["pomme"]),
        .init("Apricot", 48, 1.4, 11, 0.4, grams: 100, labels: ["apricot"], words: ["abricot"]),
        .init("Avocado", 160, 2, 8.5, 14.7, grams: 100, labels: ["avocado"], words: ["avocat"]),
        .init("Banana", 89, 1.1, 23, 0.3, grams: 120, labels: ["banana"], words: ["banane"]),
        .init("Blackberries", 43, 1.4, 9.6, 0.5, grams: 80, labels: ["blackberry"], words: ["mûre"]),
        .init("Blueberries", 57, 0.7, 14.5, 0.3, grams: 80, labels: ["blueberry"], words: ["myrtille"]),
        .init("Cherries", 63, 1.1, 16, 0.2, grams: 100, labels: ["cherry"], words: ["cerise"]),
        .init("Figs", 74, 0.8, 19, 0.3, grams: 80, labels: ["fig"], words: ["figue"]),
        .init("Grapefruit", 42, 0.8, 10.7, 0.1, grams: 200, labels: ["grapefruit"], words: ["pamplemousse"]),
        .init("Grapes", 69, 0.7, 18, 0.2, grams: 120, labels: ["grape"], words: ["raisin"]),
        .init("Kiwi", 61, 1.1, 14.7, 0.5, grams: 80, labels: ["kiwi"]),
        .init("Lemon", 29, 1.1, 9.3, 0.3, grams: 20, labels: ["lemon", "lime"], words: ["citron"]),
        .init("Mango", 60, 0.8, 15, 0.4, grams: 150, labels: ["mango"], words: ["mangue"]),
        .init("Melon", 34, 0.8, 8.2, 0.2, grams: 200, labels: ["melon", "cantaloupe", "honeydew"]),
        .init("Orange", 47, 0.9, 11.8, 0.1, grams: 150, labels: ["orange", "mandarine", "oranges"], words: ["clementine", "clémentine", "mandarin"]),
        .init("Peach", 39, 0.9, 9.5, 0.3, grams: 150, labels: ["peach", "nectarine"], words: ["pêche", "nectarine"]),
        .init("Pear", 57, 0.4, 15, 0.1, grams: 170, labels: ["pear"], words: ["poire"]),
        .init("Pineapple", 50, 0.5, 13, 0.1, grams: 150, labels: ["pineapple"], words: ["ananas"]),
        .init("Pomegranate", 83, 1.7, 18.7, 1.2, grams: 100, labels: ["pomegranate"], words: ["grenade"]),
        .init("Raspberries", 52, 1.2, 12, 0.7, grams: 80, labels: ["raspberry"], words: ["framboise"]),
        .init("Strawberries", 32, 0.7, 7.7, 0.3, grams: 120, labels: ["strawberry"], words: ["fraise"]),
        .init("Watermelon", 30, 0.6, 7.6, 0.2, grams: 250, labels: ["watermelon"], words: ["pastèque"]),
        .init("Fruit salad", 55, 0.7, 13.5, 0.2, grams: 180, labels: ["fruit", "berry", "citrus_fruit"], words: ["salade de fruits"], generic: true),
        .init("Artichoke", 53, 2.9, 12, 0.3, grams: 120, labels: ["artichoke"], words: ["artichaut"]),
        .init("Asparagus", 22, 2.4, 4.1, 0.2, grams: 100, labels: ["asparagus"], words: ["asperge"]),
        .init("Aubergine, cooked", 35, 0.8, 8.7, 0.2, grams: 120, labels: ["eggplant"], words: ["aubergine", "eggplant"]),
        .init("Beans, cooked", 127, 8.7, 22.8, 0.5, grams: 150, labels: ["bean"], words: ["haricots rouges", "kidney beans", "beans"]),
        .init("Beetroot", 44, 1.7, 10, 0.2, grams: 100, labels: ["beet"], words: ["betterave", "beet"]),
        .init("Broccoli", 35, 2.4, 7, 0.4, grams: 100, labels: ["broccoli"], words: ["brocoli"]),
        .init("Brussels sprouts", 36, 2.6, 7.1, 0.5, grams: 100, labels: ["brussels_sprouts"], words: ["choux de bruxelles"]),
        .init("Cabbage", 23, 1.3, 5.5, 0.1, grams: 100, labels: ["cabbage"], words: ["chou"]),
        .init("Carrots", 41, 0.9, 9.6, 0.2, grams: 80, labels: ["carrot"], words: ["carotte"]),
        .init("Cauliflower", 23, 1.8, 4.1, 0.5, grams: 100, labels: ["cauliflower"], words: ["chou-fleur"]),
        .init("Chickpeas, cooked", 164, 8.9, 27.4, 2.6, grams: 150, labels: ["chickpea"], words: ["pois chiche"]),
        .init("Corn", 96, 3.4, 21, 1.5, grams: 100, labels: ["corn"], words: ["maïs", "sweetcorn"]),
        .init("Courgette", 17, 1.2, 3.1, 0.3, grams: 120, labels: ["zucchini"], words: ["courgette", "zucchini"]),
        .init("Cucumber", 15, 0.7, 3.6, 0.1, grams: 100, labels: ["cucumber"], words: ["concombre"]),
        .init("Green beans", 35, 1.9, 7.9, 0.3, grams: 120, labels: ["green_beans"], words: ["haricots verts"]),
        .init("Lentils, cooked", 116, 9, 20, 0.4, grams: 180, labels: ["lentil"], words: ["lentilles"]),
        .init("Lettuce", 15, 1.4, 2.9, 0.2, grams: 60, labels: ["lettuce"], words: ["laitue", "salade verte"]),
        .init("Mushrooms, cooked", 28, 2.2, 5.3, 0.5, grams: 80, labels: ["mushroom"], words: ["champignon"]),
        .init("Olives", 145, 1, 3.8, 15.3, grams: 30, labels: ["olive"]),
        .init("Peas", 84, 5.4, 15.6, 0.2, grams: 100, labels: ["pea"], words: ["petits pois"]),
        .init("Peppers", 31, 1, 6, 0.3, grams: 80, labels: ["pepper_veggie", "bell_pepper"], words: ["poivron", "bell pepper"]),
        .init("Potatoes, boiled", 87, 1.9, 20, 0.1, grams: 200, labels: ["potato"], words: ["potatoes", "potato", "pomme de terre", "pommes de terre"]),
        .init("Mashed potatoes", 113, 1.9, 16.9, 4.2, grams: 200, labels: ["mashed_potato"], words: ["purée"]),
        .init("Sweet potato", 90, 2, 20.7, 0.2, grams: 180, labels: ["sweet_potato", "yam"], words: ["patate douce"]),
        .init("Spinach, cooked", 23, 3, 3.8, 0.3, grams: 100, labels: ["spinach"], words: ["épinard"]),
        .init("Tomatoes", 18, 0.9, 3.9, 0.2, grams: 120, labels: ["tomato"], words: ["tomate"]),
        .init("Vegetables, mixed", 60, 2.5, 10, 1, grams: 150, labels: ["vegetable"], words: ["légumes"], generic: true),
        .init("Green salad", 50, 1.5, 5, 3, grams: 150, labels: ["salad"], words: ["salade"], generic: true),
        .init("Caesar salad", 150, 8, 6, 11, grams: 250, labels: ["caesar_salad"], words: ["salade césar"]),
        .init("Chicken breast", 165, 31, 0, 3.6, grams: 150, labels: ["grilled_chicken"], words: ["poulet", "chicken"]),
        .init("Fried chicken", 260, 21, 10, 15, grams: 150, labels: ["fried_chicken"], words: ["poulet frit"]),
        .init("Roast chicken with skin", 223, 24, 0, 13.6, grams: 150, labels: ["poultry", "rotisserie"], words: ["poulet rôti"]),
        .init("Turkey breast", 135, 30, 0, 0.7, grams: 120, labels: ["turkey_food"], words: ["dinde", "turkey"]),
        .init("Steak", 250, 26, 0, 16, grams: 180, labels: ["steak", "beef"], words: ["bœuf", "boeuf", "beef"]),
        .init("Minced beef 5%", 155, 24, 0, 6.5, grams: 125, words: ["steak haché", "minced beef", "ground beef"]),
        .init("Pork chop", 231, 25.7, 0, 14, grams: 150, labels: ["pork"], words: ["porc"]),
        .init("Ham", 120, 19, 1.5, 4, grams: 60, labels: ["ham"], words: ["jambon"]),
        .init("Bacon", 500, 34, 1.4, 40, grams: 30, labels: ["bacon"], words: ["lardons"]),
        .init("Sausage", 300, 14, 2.5, 26, grams: 100, labels: ["sausage"], words: ["saucisse", "merguez"]),
        .init("Meatballs", 210, 15, 8, 13, grams: 120, labels: ["meatball"], words: ["boulettes"]),
        .init("Meat, cooked", 235, 26, 0, 14, grams: 150, labels: ["meat"], words: ["viande"], generic: true),
        .init("Ribs", 290, 24, 3, 20, grams: 200, labels: ["ribs", "spareribs"], words: ["travers"]),
        .init("Kebab", 215, 15, 16, 10, grams: 300, labels: ["kebab", "shawarma", "souvlaki", "satay"], words: ["döner", "doner"]),
        .init("Duck", 280, 25, 0, 19, grams: 150, words: ["canard"]),
        .init("Lamb", 258, 25.5, 0, 16.5, grams: 150, labels: ["lamb"], words: ["agneau"]),
        .init("Salmon", 208, 20, 0, 13, grams: 140, labels: ["salmon"], words: ["saumon"]),
        .init("Tuna, canned", 116, 25.5, 0, 0.8, grams: 100, labels: ["tuna"], words: ["thon"]),
        .init("White fish", 96, 20, 0, 1.5, grams: 150, labels: ["fish_food", "seabass", "snapper", "trout"], words: ["cabillaud", "cod", "poisson", "colin", "fish"]),
        .init("Prawns", 99, 24, 0.2, 0.3, grams: 100, labels: ["shrimp", "prawn"], words: ["crevettes", "shrimp"]),
        .init("Lobster", 89, 19, 0, 0.9, grams: 150, labels: ["lobster"], words: ["homard"]),
        .init("Crab", 97, 19, 0, 1.5, grams: 100, labels: ["crab"], words: ["crabe"]),
        .init("Mussels", 172, 24, 7.4, 4.5, grams: 120, labels: ["mussel", "clam"], words: ["moules"]),
        .init("Oysters", 81, 9.5, 5, 2.3, grams: 80, labels: ["oyster"], words: ["huîtres"]),
        .init("Squid, fried", 175, 18, 7.8, 7.5, grams: 120, labels: ["calamari", "squid", "cephalopod"], words: ["calamar"]),
        .init("Seafood", 110, 19, 3, 2.5, grams: 150, labels: ["seafood", "shellfish_prepared"], words: ["fruits de mer"], generic: true),
        .init("Egg, boiled", 155, 13, 1.1, 11, grams: 55, labels: ["egg"], words: ["egg", "oeuf"]),
        .init("Fried egg", 196, 14, 0.8, 15, grams: 50, labels: ["fried_egg"], words: ["œuf au plat", "oeuf au plat"]),
        .init("Omelette", 154, 11, 0.6, 12, grams: 130, labels: ["omelet", "omelette"]),
        .init("Scrambled eggs", 149, 10, 1.6, 11, grams: 130, labels: ["scrambled_eggs"], words: ["œufs brouillés", "oeufs brouillés"]),
        .init("Tofu", 144, 15, 3, 8.7, grams: 120, labels: ["tofu"]),
        .init("White rice, cooked", 130, 2.7, 28, 0.3, grams: 180, labels: ["rice", "white_rice"], words: ["rice", "riz"]),
        .init("Fried rice", 165, 4.5, 25, 5, grams: 250, labels: ["fried_rice"], words: ["riz cantonais"]),
        .init("Risotto", 140, 4, 20, 5, grams: 280, labels: ["risotto"]),
        .init("Paella", 155, 8, 19, 5, grams: 300, labels: ["paella"]),
        .init("Pasta, cooked", 158, 5.8, 31, 0.9, grams: 220, labels: ["pasta", "spaghetti"], words: ["pâtes", "pates"]),
        .init("Pasta with tomato sauce", 130, 4.6, 23, 2.2, grams: 300, words: ["pâtes sauce tomate"]),
        .init("Pasta bolognese", 145, 7.5, 17, 5, grams: 320, labels: ["spaghetti_bolognese"], words: ["bolognaise"]),
        .init("Pasta carbonara", 210, 8.5, 22, 10, grams: 300, labels: ["carbonara"]),
        .init("Macaroni and cheese", 170, 7, 20, 7, grams: 280, labels: ["macaroni"], words: ["mac and cheese"]),
        .init("Lasagne", 140, 8, 12, 6.5, grams: 300, labels: ["lasagna"], words: ["lasagna"]),
        .init("Gnocchi", 170, 4, 34, 1.5, grams: 220, labels: ["gnocchi"]),
        .init("Ravioli", 185, 8, 25, 6, grams: 220, labels: ["ravioli"], words: ["tortellini"]),
        .init("Noodles", 138, 4.5, 25, 2.1, grams: 220, labels: ["noodles", "noodle"], words: ["nouilles"]),
        .init("Ramen", 90, 5, 11, 3, grams: 500, labels: ["ramen"]),
        .init("Pho", 45, 3.5, 6, 0.8, grams: 500, labels: ["pho"]),
        .init("Pad thai", 155, 7, 20, 5.5, grams: 300, labels: ["pad_thai"]),
        .init("Couscous, cooked", 112, 3.8, 23, 0.2, grams: 180, labels: ["couscous"], words: ["semoule"]),
        .init("Quinoa, cooked", 120, 4.4, 21.3, 1.9, grams: 180, labels: ["quinoa"]),
        .init("Bread", 265, 9, 49, 3.2, grams: 50, labels: ["bread", "white_bread"], words: ["pain"]),
        .init("Baguette", 270, 9, 56, 1.3, grams: 60, labels: ["baguette"]),
        .init("Wholemeal bread", 247, 13, 41, 3.4, grams: 50, words: ["pain complet"]),
        .init("Toast", 290, 9, 54, 4, grams: 40, labels: ["toast"], words: ["pain grillé"]),
        .init("Garlic bread", 350, 8, 42, 17, grams: 60, labels: ["garlic_bread"]),
        .init("Pretzel", 340, 9, 70, 3, grams: 80, labels: ["pretzel"], words: ["bretzel"]),
        .init("Bagel", 257, 10, 50, 1.6, grams: 100, labels: ["bagel"]),
        .init("Croissant", 406, 8.2, 46, 21, grams: 60, labels: ["croissant"]),
        .init("Pain au chocolat", 420, 7, 45, 23, grams: 70, words: ["chocolatine"]),
        .init("Pancakes", 227, 6.4, 28, 10, grams: 120, labels: ["pancake"]),
        .init("Crêpe", 200, 6, 27, 7.5, grams: 100, labels: ["crepe"], words: ["crêpes"]),
        .init("Waffle", 291, 7.9, 33, 14, grams: 75, labels: ["waffle"], words: ["gaufre"]),
        .init("Oats", 389, 17, 66, 7, grams: 60, words: ["flocons d'avoine", "avoine"]),
        .init("Porridge", 71, 2.5, 12, 1.5, grams: 250, labels: ["oatmeal", "porridge"]),
        .init("Muesli or cereal", 370, 9, 72, 5, grams: 50, labels: ["cereal", "granola"], words: ["céréales", "muesli"]),
        .init("Pizza", 266, 11, 33, 10, grams: 300, labels: ["pizza"]),
        .init("Hamburger", 250, 13, 24, 12, grams: 220, labels: ["hamburger", "burger"]),
        .init("Cheeseburger", 265, 14, 23, 13.5, grams: 230, labels: ["cheeseburger"]),
        .init("Hot dog", 290, 10, 24, 17, grams: 120, labels: ["hotdog", "hot_dog"]),
        .init("Sandwich", 240, 11, 28, 9, grams: 200, labels: ["sandwich"]),
        .init("Club sandwich", 240, 13, 20, 12, grams: 250, labels: ["club_sandwich"]),
        .init("Croque-monsieur", 270, 14, 20, 15, grams: 180, labels: ["grilled_cheese"], words: ["croque"]),
        .init("Wrap", 220, 10, 25, 9, grams: 220, labels: ["wrap", "tortilla"]),
        .init("Burrito", 200, 9, 24, 8, grams: 300, labels: ["burrito"]),
        .init("Tacos", 215, 10, 20, 11, grams: 200, labels: ["taco"]),
        .init("Quesadilla", 290, 13, 25, 15, grams: 180, labels: ["quesadilla"]),
        .init("Nachos", 310, 8, 34, 16, grams: 180, labels: ["nachos"]),
        .init("Falafel", 333, 13, 32, 18, grams: 100, labels: ["falafel"]),
        .init("Hummus", 170, 8, 14, 10, grams: 60, labels: ["hummus"], words: ["houmous"]),
        .init("Chips (French fries)", 312, 3.4, 41, 15, grams: 140, labels: ["french_fries", "fries"], words: ["frites"]),
        .init("Crisps", 536, 7, 53, 35, grams: 30, labels: ["potato_chip", "chips"], words: ["chips salées"]),
        .init("Quiche", 270, 9, 18, 18, grams: 160, labels: ["quiche"]),
        .init("Fish and chips", 225, 10, 21, 11, grams: 350, labels: ["fish_and_chips"]),
        .init("Sushi", 145, 6, 27, 1.5, grams: 200, labels: ["sushi"], words: ["maki"]),
        .init("Sashimi", 140, 21, 0, 6, grams: 120, labels: ["sashimi"]),
        .init("Poke bowl", 140, 8, 18, 4, grams: 400, labels: ["poke"], words: ["poké"]),
        .init("Spring rolls", 220, 6, 25, 10, grams: 120, labels: ["spring_roll", "egg_roll", "springroll"], words: ["nems", "nem"]),
        .init("Dumplings", 200, 8, 25, 7, grams: 150, labels: ["dumpling", "gyoza", "pierogi", "wonton"], words: ["gyoza"]),
        .init("Curry", 130, 8, 8, 7.5, grams: 300, labels: ["curry"]),
        .init("Chilli con carne", 115, 8.5, 9, 5, grams: 300, labels: ["chili"], words: ["chili"]),
        .init("Stew", 105, 8, 7, 5, grams: 350, labels: ["stew", "casserole"], words: ["ragoût", "boeuf bourguignon"], generic: true),
        .init("Soup", 45, 2, 6, 1.5, grams: 300, labels: ["soup"], words: ["soupe"], generic: true),
        .init("Raclette (cheese)", 357, 24, 1, 28, grams: 150, labels: ["fondue"], words: ["raclette", "fondue"]),
        .init("Tartiflette", 180, 7, 13, 11, grams: 350),
        .init("Gratin dauphinois", 150, 4, 14, 9, grams: 220, labels: ["gratin"], words: ["gratin"]),
        .init("Cheese", 380, 25, 1.5, 31, grams: 40, labels: ["cheese"], words: ["fromage"]),
        .init("Mozzarella", 255, 19, 2, 19, grams: 100, labels: ["mozzarella"]),
        .init("Feta", 264, 14, 4, 21, grams: 50, labels: ["feta"]),
        .init("Yogurt, plain", 61, 3.5, 4.7, 3.3, grams: 125, labels: ["yogurt"], words: ["yaourt"]),
        .init("Greek yogurt 0%", 59, 10, 3.6, 0.4, grams: 150, words: ["skyr", "greek yogurt", "fromage blanc"]),
        .init("Milk", 47, 3.4, 4.8, 1.6, grams: 200, labels: ["milk"], words: ["lait"]),
        .init("Butter", 717, 0.9, 0.1, 81, grams: 10, labels: ["butter"], words: ["beurre"]),
        .init("Olive oil", 884, 0, 0, 100, grams: 10, words: ["huile d'olive", "huile"]),
        .init("Mayonnaise", 680, 1, 1, 75, grams: 15, labels: ["mayonnaise"]),
        .init("Ketchup", 112, 1.2, 26, 0.2, grams: 15, labels: ["ketchup"]),
        .init("Peanut butter", 588, 25, 20, 50, grams: 20, labels: ["peanut_butter"], words: ["beurre de cacahuète"]),
        .init("Jam", 250, 0.4, 62, 0.1, grams: 20, labels: ["jam"], words: ["confiture"]),
        .init("Honey", 304, 0.3, 82, 0, grams: 20, labels: ["honey"], words: ["miel"]),
        .init("Nuts", 607, 20, 21, 54, grams: 30, labels: ["nut", "peanut", "almond", "walnut", "cashew", "pistachio", "hazelnut", "pecan", "macadamia"], words: ["noix", "amandes", "cacahuètes", "almonds"]),
        .init("Popcorn", 387, 13, 78, 4.5, grams: 40, labels: ["popcorn"]),
        .init("Protein shake", 60, 10, 3, 1, grams: 350, words: ["shaker", "whey"]),
        .init("Protein bar", 360, 33, 35, 11, grams: 55, words: ["barre protéinée"]),
        .init("Chocolate", 546, 5, 60, 31, grams: 30, labels: ["chocolate"], words: ["chocolat"]),
        .init("Candy", 390, 0.5, 97, 0.2, grams: 40, labels: ["candy", "gummy", "candy_other", "lollipop", "marshmallow"], words: ["bonbons"]),
        .init("Biscuits", 480, 6, 66, 21, grams: 30, labels: ["cookie", "biscuit"], words: ["cookies", "gâteaux secs"]),
        .init("Brownie", 430, 5, 55, 22, grams: 70, labels: ["brownie"]),
        .init("Cake", 370, 4.5, 52, 16, grams: 100, labels: ["cake", "cupcake", "cake_regular", "birthday_cake", "fruitcake"], words: ["gâteau"]),
        .init("Cheesecake", 321, 5.5, 25.5, 22.5, grams: 120, labels: ["cheesecake"]),
        .init("Chocolate cake", 390, 5, 51, 19, grams: 100, labels: ["chocolate_cake"], words: ["fondant", "gâteau au chocolat"]),
        .init("Doughnut", 420, 5, 49, 22, grams: 60, labels: ["donut", "doughnut"], words: ["beignet"]),
        .init("Muffin", 375, 5, 52, 17, grams: 100, labels: ["muffin"]),
        .init("Macarons", 430, 8, 55, 20, grams: 40, labels: ["macaron"]),
        .init("Fruit tart", 260, 3, 37, 11, grams: 120, labels: ["pie", "tart"], words: ["tarte"]),
        .init("Tiramisu", 290, 5, 30, 17, grams: 120, labels: ["tiramisu"]),
        .init("Ice cream", 207, 3.5, 24, 11, grams: 100, labels: ["ice_cream", "gelato"], words: ["glace"]),
        .init("Pudding or custard", 130, 3.5, 20, 4, grams: 125, labels: ["pudding", "custard", "flan"], words: ["crème dessert", "creme brulee"]),
        .init("Coffee, black", 2, 0.1, 0, 0, grams: 200, labels: ["coffee", "espresso"], words: ["café"]),
        .init("Cappuccino or latte", 45, 2.5, 4, 2, grams: 250, labels: ["cappuccino", "latte"], words: ["café au lait"]),
        .init("Hot chocolate", 80, 3.5, 11, 2.5, grams: 250, labels: ["hot_chocolate"], words: ["chocolat chaud"]),
        .init("Tea", 1, 0, 0.2, 0, grams: 250, labels: ["tea_drink"], words: ["thé"]),
        .init("Fruit juice", 45, 0.6, 10.4, 0.1, grams: 250, labels: ["juice"], words: ["jus"]),
        .init("Smoothie", 60, 1, 14, 0.3, grams: 300, labels: ["smoothie"]),
        .init("Soft drink", 42, 0, 10.6, 0, grams: 330, labels: ["soda", "cola"], words: ["coca", "limonade"]),
        .init("Milkshake", 112, 3.9, 18, 3, grams: 300, labels: ["milkshake"]),
        .init("Beer", 43, 0.5, 3.6, 0, grams: 330, labels: ["beer"], words: ["bière"]),
        .init("Wine", 85, 0.1, 2.6, 0, grams: 150, labels: ["wine", "red_wine", "white_wine", "sparkling_wine"], words: ["vin"]),
        .init("Cocktail", 120, 0.1, 12, 0, grams: 200, labels: ["cocktail", "margarita", "mojito", "martini", "sangria"]),
        .init("Mackerel", 262, 24, 0, 18, grams: 130, labels: ["mackerel"], words: ["maquereau"]),
        .init("Sardines", 208, 25, 0, 11.5, grams: 100, labels: ["sardine"]),
        .init("Salami", 400, 22, 1.5, 34, grams: 40, labels: ["salami", "pepperoni"], words: ["saucisson", "chorizo"]),
        .init("Samosa", 285, 5, 30, 16, grams: 100, labels: ["samosa"]),
        .init("Tempura", 230, 9, 19, 13, grams: 150, labels: ["tempura"]),
        .init("Stir-fry", 110, 8, 8, 5, grams: 300, labels: ["stir_fry", "teriyaki"], words: ["wok"]),
        .init("Biryani", 162, 8, 20, 5.5, grams: 300, labels: ["biryani"]),
        .init("Naan", 290, 9, 50, 6, grams: 90, labels: ["naan"]),
        .init("Pita bread", 267, 9, 55, 1.2, grams: 60, labels: ["pita"]),
        .init("Guacamole", 160, 2, 8.5, 14, grams: 60, labels: ["guacamole"]),
        .init("Tabbouleh", 120, 2.5, 13, 6.5, grams: 150, labels: ["tabbouleh"], words: ["taboulé"]),
        .init("Coleslaw", 150, 1.2, 13, 10.5, grams: 120, labels: ["coleslaw"]),
        .init("Pickles", 14, 0.5, 2.4, 0.2, grams: 40, labels: ["pickle"], words: ["cornichon"]),
        .init("Radishes", 16, 0.7, 3.4, 0.1, grams: 40, labels: ["radish", "daikon"], words: ["radis"]),
        .init("Pumpkin", 30, 1, 6.5, 0.1, grams: 150, labels: ["pumpkin"], words: ["potiron", "courge"]),
        .init("Onion", 40, 1.1, 9.3, 0.1, grams: 50, labels: ["onion"], words: ["oignon"]),
        .init("Celery", 16, 0.7, 3, 0.2, grams: 60, labels: ["celery"], words: ["céleri"]),
        .init("Leeks, cooked", 31, 0.8, 7.6, 0.2, grams: 120, labels: ["leek"], words: ["poireau"]),
        .init("Edamame", 121, 12, 9, 5, grams: 100, labels: ["edamame"]),
        .init("Papaya", 43, 0.5, 10.8, 0.3, grams: 150, labels: ["papaya"], words: ["papaye"]),
        .init("Plums", 46, 0.7, 11.4, 0.3, grams: 100, labels: ["plum"], words: ["prune"]),
        .init("Coconut", 354, 3.3, 15, 33, grams: 40, labels: ["coconut"], words: ["noix de coco"]),
        .init("Scone", 354, 7, 50, 14, grams: 70, labels: ["scone"]),
        .init("Baklava", 438, 6, 45, 26, grams: 50, labels: ["baklava"]),
        .init("Ice lolly", 80, 0, 20, 0, grams: 80, labels: ["popsicle"], words: ["sorbet"]),
        .init("Pastry", 400, 7, 45, 21, grams: 70, labels: ["pastry", "baked_goods"], words: ["viennoiserie"], generic: true),
        .init("Dessert", 320, 4, 40, 16, grams: 120, labels: ["dessert", "frozen_dessert"], generic: true),
    ]
}
