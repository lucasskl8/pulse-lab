import XCTest
import Vision
@testable import Strand

final class MealFoodTests: XCTestCase {
    /// A label the classifier doesn't know can never match, so a typo would silently lose a food.
    /// The failure lists the classifier's own labels, which is where the right spelling is found.
    func testEveryPhotoLabelExistsInTheClassifier() throws {
        let known = Set(try VNClassifyImageRequest().supportedIdentifiers())
        let unknown = MealFood.all.flatMap(\.labels).filter { !known.contains($0) }.sorted()
        XCTAssertTrue(unknown.isEmpty, "Unknown: \(unknown)\nClassifier labels: \(known.sorted())")
    }

    func testAnExactFoodBeatsACatchAll() {
        XCTAssertEqual(MealFood.foods(seen: [("meat", 0.9), ("steak", 0.4), ("food", 1)]).map(\.name), ["Steak"])
        XCTAssertEqual(MealFood.foods(seen: [("meat", 0.9)]).map(\.name), ["Meat, cooked"])
        XCTAssertTrue(MealFood.foods(seen: [("table", 0.9)]).isEmpty)
    }

    func testSpokenAndTypedNamesFindTheFood() {
        for (said, food) in [("chicken", "Chicken breast"), ("riz", "White rice, cooked"), ("rice", "White rice, cooked"),
                             ("eggs", "Egg, boiled"), ("pâtes", "Pasta, cooked"), ("potatoes", "Potatoes, boiled"), ("saumon", "Salmon")] {
            XCTAssertEqual(MealFood.match(said)?.name, food, said)
        }
        XCTAssertNil(MealFood.match("zzz"))
    }

    /// Calories and macros of each food have to agree with each other. Alcohol and acids carry energy
    /// that isn't protein, carbs or fat, so drinks with alcohol and lemon are left out.
    func testCaloriesMatchTheMacros() {
        for f in MealFood.all where !["Beer", "Wine", "Cocktail", "Lemon"].contains(f.name) {
            let fromMacros = 4 * f.protein + 4 * f.carbs + 9 * f.fat
            XCTAssertEqual(fromMacros, f.kcal, accuracy: max(15, 0.18 * f.kcal), f.name)
        }
        XCTAssertEqual(Set(MealFood.all.map(\.name)).count, MealFood.all.count)
    }
}
