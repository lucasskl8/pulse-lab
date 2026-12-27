import ImageIO
import SwiftUI
import PhotosUI
import StrandDesign
import UIKit
import Vision
import VisionKit
import WhoopStore

/// Food: eaten against burned, what to fix, and three quick ways to log a meal.
struct PLFoodView: View {
    @EnvironmentObject private var state: PLState
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var store = NutritionStore.shared
    @State private var adding: Adding?
    @State private var weights: [(ts: Int, value: Double)] = []

    enum Adding: String, Identifiable { case photo, voice, barcode, search; var id: String { rawValue } }

    var body: some View {
        PLPage(overline: state.foodSection == .day ? PLFormat.date(state.day, "EEEE, d MMMM") : "Everything you logged", title: "Food", refresh: { await repo.refresh() }) {
            if state.foodSection == .day { PLStepper(canGoBack: true, canGoForward: state.dayOffset > 0, what: "day") { state.step($0) } }
        } content: {
            PLSegment(options: [(.day, "Day"), (.past, "Past meals")], selection: $state.foodSection)
            if state.foodSection == .past {
                PLPastMeals(date: logDate)
            } else {
                dayCards
            }
        }
        .sheet(item: $adding) { kind in
            switch kind {
            case .photo: PLMealSheet(mode: .photo, date: logDate)
            case .voice: PLMealSheet(mode: .voice, date: logDate)
            case .search: PLMealSheet(mode: .type, date: logDate)
            case .barcode: PLBarcodeSheet(date: logDate)
            }
        }
        .task(id: repo.refreshSeq) { await loadWeights() }
        #if DEBUG
        .task {
            guard CommandLine.arguments.contains("--demo-seed") else { return }
            store.seedDemo(photo: PLFoodVision.small(UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600)).image { ctx in
                UIColor(PL.warn).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
                UIColor(PL.mint).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 200, y: 100, width: 400, height: 400))
            }))
        }
        #endif
    }

    @ViewBuilder private var dayCards: some View {
        let entries = store.entries(on: state.day)
        let metric = state.metric(repo)
        let total = PLMacros(entries: entries)
        let kg = profile.weightKg
        // A strain of 50 or more counts as a hard day, which raises the protein and carb targets.
        let hard = (metric?.strain ?? 0) >= 50
        let protein = kg * (hard ? 2 : 1.6), carbs = kg * (hard ? 6 : 4), fat = kg
        let burned = metric?.activeKcalEst.flatMap { $0 > 0 ? $0 : nil }
        PLCard {
            PLTiles([.init(PLFormat.int(total.kcal), "Eaten, kcal"), .init(burned.map { PLFormat.int($0) } ?? "–", "Burned, kcal"),
                     .init(metric?.strain.map { PLFormat.one($0) } ?? "–", "Strain")])
            Text(verbatim: energySentence(eaten: total.kcal, burned: burned)).plNote()
        }
        PLCard(title: "Balance", value: "\(hard ? "hard day" : "normal day") · \(Int(kg.rounded())) kg") {
            if entries.isEmpty {
                Text(verbatim: "Log what you eat and this tells you what is missing for the day you had.").plNote()
            } else {
                tip(protein: total.protein, target: protein, hard: hard)
                carbTip(total.carbs, target: carbs, hard: hard)
                // Before the day is over a big gap only means dinner hasn't happened yet.
                if let burned, state.dayOffset > 0 || Calendar.current.component(.hour, from: Date()) >= 21 { calorieTip(total.kcal - burned) }
            }
        }
        weightCard
        PLCard(title: "Macros", value: "targets from your weight and strain") {
            PLMacroBar(name: "Protein", value: total.protein, target: protein, color: PL.mint)
            PLMacroBar(name: "Carbs", value: total.carbs, target: carbs, color: PL.strain)
            PLMacroBar(name: "Fat", value: total.fat, target: fat, color: PL.warn)
        }
        HStack(spacing: 8) {
            addButton("Snap meal", "camera", .photo, .mint)
            addButton("Say it", "mic", .voice, .ghost)
            addButton("Barcode", "barcode.viewfinder", .barcode, .ghost)
        }
        Button { adding = .search } label: { Text(verbatim: "Type a food") }.buttonStyle(.plGhost)
        ForEach(PLMeal.allCases) { meal in
            let foods = entries.filter { PLMeal(date: $0.date) == meal }.sorted { $0.date < $1.date }
            if !foods.isEmpty { mealCard(meal, foods) }
        }
        Text(verbatim: "Calorie estimates are approximate: a photo can't see oil, sauce or exact portions, so check the grams.").plSmall().padding(.horizontal, 2)
    }

    /// Now for today; the same clock time on the day being shown for an earlier one.
    private var logDate: Date { Calendar.current.date(byAdding: .day, value: -state.dayOffset, to: Date()) ?? Date() }

    private func energySentence(eaten: Double, burned: Double?) -> String {
        guard let burned else { return "No energy estimate for this day. Both numbers are estimates." }
        let left = burned - eaten
        return (left > 0 ? "\(PLFormat.int(left)) kcal left to match what you burned" : "\(PLFormat.int(-left)) kcal above what you burned") + ". Both numbers are estimates."
    }

    private func tipRow(_ title: String, _ text: String, _ color: Color) -> some View {
        PLInset {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(PL.font(15, .bold)).foregroundStyle(color)
                Text(verbatim: text).plSmall()
            }
        }
    }

    @ViewBuilder private func tip(protein: Double, target: Double, hard: Bool) -> some View {
        if protein < target * 0.8 {
            tipRow("Protein low for your effort", "\(Int(protein)) of \(Int(target)) g. On a \(hard ? "hard" : "normal") day aim for \(hard ? "2" : "1.6") g per kg.", PL.bad)
        } else {
            tipRow("Protein on track", "\(Int(protein)) of \(Int(target)) g.", PL.mint)
        }
    }

    @ViewBuilder private func carbTip(_ carbs: Double, target: Double, hard: Bool) -> some View {
        if carbs < target * 0.7 {
            tipRow(hard ? "Carbs low for a hard day" : "Carbs on the low side", "\(Int(carbs)) of \(Int(target)) g. Carbs refill your muscles after training.", PL.warn)
        }
    }

    @ViewBuilder private func calorieTip(_ balance: Double) -> some View {
        if balance < -500 {
            tipRow("Big calorie deficit", "\(PLFormat.int(-balance)) kcal under what you burned. Fine for one day; every day means losing weight and muscle.", PL.warn)
        } else if balance > 300 {
            tipRow("Calorie surplus", "\(PLFormat.int(balance)) kcal over what you burned. Kept up, that means gaining weight.", PL.warn)
        } else {
            tipRow("Calories balanced", "Within a few hundred kcal of what you burned.", PL.mint)
        }
    }

    // MARK: Weight

    @ViewBuilder private var weightCard: some View {
        if let first = weights.first, let last = weights.last, weights.count >= 3, last.ts - first.ts >= 7 * 86_400 {
            let perWeek = slope * 7 * 86_400
            PLCard(title: "Weight trend", value: (perWeek >= 0 ? "+" : "−") + PLFormat.one(abs(perWeek)) + " kg / week") {
                PLLineChart(points: weights, range: first.ts...last.ts, color: PL.mint, maxGap: .max, height: 60, padding: 0.3)
                // About 7,700 kcal per kilo of body weight.
                Text(verbatim: "Matches an average \(perWeek < 0 ? "deficit" : "surplus") of about \(PLFormat.int((abs(perWeek) * 7700 / 7 / 10).rounded() * 10)) kcal a day. Weigh-ins come from Apple Health.").plNote()
            }
        } else {
            PLCard(title: "Weight trend") {
                Text(verbatim: "Shows up after a week of weigh-ins from Apple Health.").plNote()
                Button { state.sheet = .route(.appleHealth) } label: { Text(verbatim: "Connect Apple Health") }.buttonStyle(.plGhost)
            }
        }
    }

    /// Straight-line fit through the weigh-ins, in kg per second.
    private var slope: Double {
        let x = weights.map { Double($0.ts) }, y = weights.map(\.value)
        guard let mx = PLFormat.mean(x), let my = PLFormat.mean(y) else { return 0 }
        let top = zip(x, y).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }, bottom = x.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
        return bottom > 0 ? top / bottom : 0
    }

    private func loadWeights() async {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        let from = Int(Date().timeIntervalSince1970) - 30 * 86_400
        weights = await repo.exploreSeries(key: "weight", source: "apple-health").compactMap { point in
            format.date(from: point.day).map { (Int($0.timeIntervalSince1970), point.value) }
        }.filter { $0.0 >= from }
    }

    // MARK: Logging

    private func addButton(_ title: String, _ icon: String, _ kind: Adding, _ style: PLButtonStyle.Kind) -> some View {
        Button { adding = kind } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(height: 22)
                Text(verbatim: title).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.vertical, 9)
        }
        .buttonStyle(PLButtonStyle(kind: style))
    }

    private func mealCard(_ meal: PLMeal, _ foods: [FoodEntry]) -> some View {
        PLCard(title: meal.title, value: "\(PLFormat.int(foods.reduce(0) { $0 + $1.kcal })) kcal") {
            let photos = foods.compactMap { store.photo(of: $0) }.reduce(into: [URL]()) { if !$0.contains($1) { $0.append($1) } }
            if !photos.isEmpty {
                HStack(spacing: 8) { ForEach(photos.prefix(3), id: \.self) { PLMealPhoto(url: $0, height: 110) } }
            }
            ForEach(foods) { e in
                PLInset {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: e.food.name).font(PL.font(15)).foregroundStyle(PL.ink)
                            Text(verbatim: "\(PLFormat.int(e.grams)) g · \(PLFormat.int(e.kcal)) kcal · P \(Int(e.protein.rounded())) C \(Int(e.carbs.rounded())) F \(Int(e.fat.rounded()))")
                                .font(PL.font(12.5)).foregroundStyle(PL.mute)
                        }
                        Spacer(minLength: 8)
                        PLRoundButton(icon: "xmark", label: "Remove \(e.food.name)") { store.delete(e) }
                    }
                }
            }
        }
    }
}

struct PLMacros {
    var kcal = 0.0, protein = 0.0, carbs = 0.0, fat = 0.0

    init(entries: [FoodEntry]) {
        for e in entries { kcal += e.kcal; protein += e.protein; carbs += e.carbs; fat += e.fat }
    }
}

/// Meals by the time they were logged.
enum PLMeal: String, CaseIterable, Identifiable {
    case breakfast, lunch, snack, dinner
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    init(date: Date) {
        switch Calendar.current.component(.hour, from: date) {
        case 4..<11: self = .breakfast
        case 11..<15: self = .lunch
        case 15..<18: self = .snack
        default: self = .dinner
        }
    }
}

private struct PLMacroBar: View {
    let name: String
    let value: Double
    let target: Double
    let color: Color

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text(verbatim: name).font(PL.font(13)).foregroundStyle(PL.ink)
                Spacer()
                Text(verbatim: "\(Int(value.rounded())) / \(Int(target.rounded())) g").font(PL.font(13)).foregroundStyle(PL.mute)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(PL.track)
                    Capsule().fill(color).frame(width: geo.size.width * CGFloat(min(1, value / max(1, target))))
                }
            }
            .frame(height: 7)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Past meals

/// Everything eaten before, with its photo, ready to log again or to add to.
private struct PLPastMeals: View {
    let date: Date
    @ObservedObject private var store = NutritionStore.shared
    @State private var sheet: Entry?
    @State private var query = ""

    private struct Entry: Identifiable {
        let id = UUID()
        var meal: LoggedMeal?
    }

    var body: some View {
        let all = store.pastMeals
        let shown = Array(all.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }.prefix(60))
        PLCard {
            Text(verbatim: "Forgot to log something?").font(PL.font(17, .bold)).foregroundStyle(PL.ink)
            Text(verbatim: "Pick its photo or type it, then set when you ate it.").plNote()
            Button { sheet = Entry() } label: { Text(verbatim: "Add a past meal") }.buttonStyle(.plMint)
        }
        if all.isEmpty {
            Text(verbatim: "Meals you log show up here with their photo, so you can add them again in one tap.").plNote().padding(.horizontal, 2)
        } else {
            if all.count > 6 {
                TextField(text: $query, prompt: Text(verbatim: "Search your meals").foregroundStyle(PL.mute)) { Text(verbatim: "Search your meals") }
                    .font(PL.font(16)).foregroundStyle(PL.ink).autocorrectionDisabled()
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(PL.card2))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PL.lineStrong))
            }
            LazyVStack(spacing: PL.gap) { ForEach(shown) { row($0) } }
        }
        Color.clear.frame(height: 0)
            .sheet(item: $sheet) { entry in
                if let meal = entry.meal {
                    PLMealSheet(mode: .type, date: date, meal: meal)
                } else {
                    PLMealSheet(mode: .photo, date: Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date(), past: true)
                }
            }
    }

    private func row(_ meal: LoggedMeal) -> some View {
        PLCard {
            if let photo = meal.photo { PLMealPhoto(url: photo, height: 150) }
            Text(verbatim: meal.name).font(PL.font(15, .bold)).foregroundStyle(PL.ink).lineLimit(2)
            HStack(spacing: 8) {
                Text(verbatim: "\(PLFormat.int(meal.kcal)) kcal · \(PLFormat.date(meal.date, "EEE d MMM"))" + (meal.times > 1 ? " · \(meal.times) times" : ""))
                    .font(PL.font(13)).foregroundStyle(PL.mute)
                Spacer(minLength: 4)
                Button { sheet = Entry(meal: meal) } label: { Text(verbatim: "Eat again") }
                    .buttonStyle(PLButtonStyle(kind: .ghost, full: false, height: 40))
            }
        }
    }
}

/// A meal's photo, cropped to a strip.
private struct PLMealPhoto: View {
    let url: URL
    let height: CGFloat
    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(PL.card2)
            .frame(maxWidth: .infinity).frame(height: height)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .task(id: url) {
                let path = url.path
                image = await Task.detached(priority: .utility) { UIImage(contentsOfFile: path)?.preparingForDisplay() }.value
            }
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "Meal photo"))
    }
}

// MARK: - Meal sheet

/// One meal being logged from a photo, from speech or by typing. Everything happens on the phone: the
/// photo goes to Apple's built-in image classifier, the foods come from `MealFood`, and a small copy of the
/// picture is kept with the meal.
struct PLMealSheet: View {
    enum Mode { case photo, voice, type }
    let mode: Mode
    /// Logging something eaten earlier: the camera stays shut and food can be typed without a photo.
    var past = false

    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @StateObject private var voice = CoachVoiceInput()
    @State private var lines: [Line] = []
    @State private var photo: UIImage?
    @State private var looking = false
    @State private var message: String?
    @State private var camera = false
    @State private var picked: PhotosPickerItem?
    @State private var query = ""
    @State private var online: [FoodItem] = []
    @State private var searching = false

    struct Line: Identifiable {
        let id = UUID()
        let food: FoodItem
        var grams: Double
        var kcal: Double { food.kcalPer100 * grams / 100 }
    }

    /// - Parameter meal: a past meal to eat again; its foods, amounts and photo come filled in.
    init(mode: Mode, date: Date, past: Bool = false, meal: LoggedMeal? = nil) {
        self.mode = mode
        self.past = past
        _date = State(initialValue: date)
        _lines = State(initialValue: meal?.entries.map { Line(food: $0.food, grams: $0.grams) } ?? [])
        _photo = State(initialValue: meal?.photo.flatMap { UIImage(contentsOfFile: $0.path) })
    }

    private var title: String {
        if past { return "Add a past meal" }
        return mode == .photo ? "Snap meal" : mode == .voice ? "Say it" : "Add food"
    }

    var body: some View {
        PLSheetPage(title: title) {
            switch mode {
            case .photo: photoPart
            case .voice: voicePart
            case .type:
                if let photo { picture(photo) }
            }
            if let message { Text(verbatim: message).plSmall() }
            ForEach($lines) { $line in
                PLInset {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: line.food.name).font(PL.font(15)).foregroundStyle(PL.ink)
                            Text(verbatim: "\(PLFormat.int(line.kcal)) kcal").font(PL.font(12.5)).foregroundStyle(PL.mute)
                        }
                        Spacer(minLength: 4)
                        TextField(text: Binding(get: { line.grams > 0 ? String(Int(line.grams.rounded())) : "" },
                                                set: { line.grams = min(5000, Double($0.filter(\.isNumber)) ?? 0) })) { Text(verbatim: "0") }
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            .font(PL.mono(15)).foregroundStyle(PL.ink)
                            .padding(8).frame(width: 74)
                            .background(RoundedRectangle(cornerRadius: 10).fill(PL.bg))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(PL.lineStrong))
                            .accessibilityLabel(Text(verbatim: "\(line.food.name) grams"))
                        Text(verbatim: "g").font(PL.font(15)).foregroundStyle(PL.mute)
                        PLRoundButton(icon: "xmark", label: "Remove \(line.food.name)") { lines.removeAll { $0.id == line.id } }
                    }
                }
            }
            if mode != .photo || photo != nil || past { addField }
            PLInset {
                HStack {
                    Text(verbatim: "Eaten").font(PL.font(15)).foregroundStyle(PL.ink)
                    Spacer()
                    DatePicker(selection: $date, in: ...max(Date(), date), displayedComponents: [.date, .hourAndMinute]) { Text(verbatim: "Eaten") }
                        .labelsHidden().tint(PL.mint)
                }
            }
            if !lines.isEmpty { totals }
        }
        .fullScreenCover(isPresented: $camera) { PLCamera { image in if let image { look(at: image) } }.ignoresSafeArea() }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                    message = "That photo could not be opened."
                    return
                }
                // A picture taken earlier says when the meal was.
                if let taken = PLFoodVision.dateTaken(data), taken < Date() { date = taken }
                look(at: image)
            }
        }
        .task {
            // The camera opens by itself, once this sheet has finished sliding in.
            guard mode == .photo, !past, photo == nil, UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
            try? await Task.sleep(nanoseconds: 450_000_000)
            if !Task.isCancelled, photo == nil { camera = true }
        }
        .onDisappear { if voice.isRecording { voice.stopTranscribing { _ in } } }
    }

    // MARK: Photo

    @ViewBuilder private var photoPart: some View {
        if let photo {
            picture(photo)
        } else {
            Text(verbatim: "Your phone looks at the photo and guesses the foods. The photo is kept with the meal and never leaves your phone.").plNote()
        }
        if looking { HStack(spacing: 8) { ProgressView().tint(PL.mint); Text(verbatim: "Finding foods…").plSmall() } }
        HStack(spacing: 8) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { camera = true } label: { Text(verbatim: photo == nil ? "Take a photo" : "Retake") }
                    .buttonStyle(PLButtonStyle(kind: photo == nil ? .mint : .ghost))
            }
            PhotosPicker(selection: $picked, matching: .images) { Text(verbatim: "From library") }.buttonStyle(.plGhost)
        }
    }

    private func picture(_ image: UIImage) -> some View {
        Color.clear.frame(maxWidth: .infinity).frame(height: 190)
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "Your meal photo"))
    }

    private func look(at image: UIImage) {
        photo = image
        lines = []
        message = nil
        looking = true
        Task {
            let foods = await PLFoodVision.foods(in: image)
            looking = false
            lines = foods.map { Line(food: $0.item, grams: $0.grams) }
            message = foods.isEmpty ? "No food recognised in this photo. Type what is on the plate below."
                : "Found \(foods.count) food\(foods.count == 1 ? "" : "s"). This is a guess from the look of it, with usual portions: fix the grams, remove what is wrong and add what is missing."
        }
    }

    // MARK: Voice

    @ViewBuilder private var voicePart: some View {
        Text(verbatim: "Say what you ate with amounts, like “200 g chicken and rice”.").plNote()
        Button {
            if voice.isRecording {
                voice.stopTranscribing { hear($0) }
            } else {
                voice.requestAuthorization { granted in
                    guard granted == .authorized else { message = "Allow the microphone and speech recognition for Pulse Lab in Settings."; return }
                    message = nil
                    voice.startTranscribing { _ in }
                }
            }
        } label: { Text(verbatim: voice.isRecording ? "Done talking" : "Start talking") }
            .buttonStyle(PLButtonStyle(kind: voice.isRecording ? .stop : .mint))
        if voice.isRecording { Text(verbatim: voice.partialTranscript.isEmpty ? "Listening…" : "“\(voice.partialTranscript)”").plNote() }
        if let status = voice.statusMessage { Text(verbatim: status).plSmall() }
    }

    private func hear(_ text: String) {
        var missed: [String] = []
        for part in FoodPhraseParser.parse(text) {
            let (count, name) = Self.count(in: part.name)
            guard let food = MealFood.match(name) else { missed.append(name); continue }
            lines.append(Line(food: food.item, grams: part.grams ?? food.grams * count))
        }
        message = text.isEmpty ? "Nothing heard. Try again closer to the phone."
            : "Heard “\(text)”." + (missed.isEmpty ? "" : " Not in the food table: \(missed.joined(separator: ", ")). Search for it below.")
        query = missed.first ?? ""
    }

    /// "2 eggs" is two usual portions of egg.
    static func count(in name: String) -> (Double, String) {
        let words = name.split(separator: " ", maxSplits: 1)
        guard words.count == 2, let n = Double(words[0]), n > 0, n <= 12 else { return (1, name) }
        return (n, String(words[1]))
    }

    // MARK: Typed

    @ViewBuilder private var addField: some View {
        TextField(text: $query, prompt: Text(verbatim: lines.isEmpty ? "Type a food" : "Add another food").foregroundStyle(PL.mute)) { Text(verbatim: "Food") }
            .font(PL.font(16)).foregroundStyle(PL.ink).autocorrectionDisabled()
            .submitLabel(.search).onSubmit(search)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(PL.card2))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PL.lineStrong))
            .onChange(of: query) { _, _ in online = [] }
        if query.count >= 2 {
            let local = MealFood.search(query, limit: 5)
            ForEach(local) { food in result(food.item, food.grams) }
            ForEach(online) { result($0, 100) }
            if online.isEmpty {
                Button(action: search) { Text(verbatim: searching ? "Searching…" : "Search packaged foods online") }.buttonStyle(.plGhost).disabled(searching)
            }
        }
    }

    private func result(_ food: FoodItem, _ grams: Double) -> some View {
        Button { lines.append(Line(food: food, grams: grams)); query = "" } label: {
            PLInset {
                HStack {
                    Text(verbatim: food.name).font(PL.font(15)).foregroundStyle(PL.ink)
                    Spacer(minLength: 8)
                    Text(verbatim: "\(PLFormat.int(food.kcalPer100)) kcal / 100 g").font(PL.font(12.5)).foregroundStyle(PL.mute)
                    Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(PL.mint)
                }
                .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.plain)
    }

    private func search() {
        let asked = query.trimmingCharacters(in: .whitespaces)
        guard asked.count >= 2, !searching else { return }
        searching = true
        Task {
            defer { searching = false }
            do {
                let found = try await OpenFoodFacts.search(asked)
                guard query.trimmingCharacters(in: .whitespaces) == asked else { return }
                online = Array(found.prefix(10))
                if found.isEmpty { message = "Nothing found for “\(asked)”." }
            } catch { message = "The food database could not be reached." }
        }
    }

    // MARK: Totals

    @ViewBuilder private var totals: some View {
        let p = lines.reduce(0) { $0 + $1.food.proteinPer100 * $1.grams / 100 }
        let c = lines.reduce(0) { $0 + $1.food.carbsPer100 * $1.grams / 100 }
        let f = lines.reduce(0) { $0 + $1.food.fatPer100 * $1.grams / 100 }
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: "\(PLFormat.int(lines.reduce(0) { $0 + $1.kcal })) kcal").font(PL.font(17, .bold)).foregroundStyle(PL.ink)
            Text(verbatim: "· P \(Int(p.rounded())) C \(Int(c.rounded())) F \(Int(f.rounded())) g · approximate").font(PL.font(13)).foregroundStyle(PL.mute)
        }
        .padding(.top, 2)
        Button {
            NutritionStore.shared.add(lines.filter { $0.grams > 0 }.map { ($0.food, $0.grams) }, at: date, photo: photo.flatMap(PLFoodVision.small))
            dismiss()
        } label: { Text(verbatim: "Add as " + (Calendar.current.isDateInToday(date) ? "" : PLFormat.date(date, "EEE d MMM") + " ") + PLMeal(date: date).rawValue) }
            .buttonStyle(.plMint).disabled(!lines.contains { $0.grams > 0 })
    }
}

extension MealFood {
    var item: FoodItem {
        FoodItem(name: name, kcalPer100: kcal, proteinPer100: protein, carbsPer100: carbs, fatPer100: fat, barcode: nil, source: "Pulse Lab")
    }
}

/// Guesses the foods in a photo with the image classifier built into iOS.
enum PLFoodVision {
    /// The whole picture, then overlapping parts of it, so foods side by side on a plate are each seen.
    private static let regions: [CGRect] = [
        CGRect(x: 0, y: 0, width: 1, height: 1), CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6),
        CGRect(x: 0, y: 0, width: 0.6, height: 0.6), CGRect(x: 0.4, y: 0, width: 0.6, height: 0.6),
        CGRect(x: 0, y: 0.4, width: 0.6, height: 0.6), CGRect(x: 0.4, y: 0.4, width: 0.6, height: 0.6),
    ]

    /// When a photo from the library was taken, from its own data.
    static func dateTaken(_ data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return format.date(from: text)
    }

    /// The copy kept with a meal: at most 1,000 points on the long side.
    static func small(_ image: UIImage) -> Data? {
        let scale = min(1, 1000 / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.7)
    }

    static func foods(in image: UIImage) async -> [MealFood] {
        guard let cg = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) { () -> [MealFood] in
            var seen: [(label: String, confidence: Double)] = []
            for (i, region) in regions.enumerated() {
                let request = VNClassifyImageRequest()
                request.regionOfInterest = region
                try? VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([request])
                // A part of the picture needs to be surer than the whole: crops invite wild guesses.
                for r in request.results ?? [] where Double(r.confidence) >= (i == 0 ? 0.12 : 0.35) {
                    seen.append((r.identifier, Double(r.confidence)))
                }
            }
            return MealFood.foods(seen: seen)
        }.value
    }
}

private extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        default: self = .up
        }
    }
}

/// The system camera.
private struct PLCamera: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: PLCamera
        init(_ parent: PLCamera) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.done(info[.originalImage] as? UIImage)
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

// MARK: - Barcode

private struct PLBarcodeSheet: View {
    let date: Date
    @Environment(\.dismiss) private var dismiss
    @State private var found: FoodItem?
    @State private var grams = ""
    @State private var pack = ""
    @State private var message = "Point the camera at the barcode…"
    @State private var busy = false

    var body: some View {
        PLSheetPage(title: "Scan a barcode") {
            if let found {
                PLInset {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: found.name).font(PL.font(15)).foregroundStyle(PL.ink)
                            Text(verbatim: "\(PLFormat.int(found.kcalPer100)) kcal · P \(Int(found.proteinPer100.rounded())) C \(Int(found.carbsPer100.rounded())) F \(Int(found.fatPer100.rounded())) per 100 g · from the label")
                                .plSmall()
                        }
                        Spacer(minLength: 8)
                    }
                }
                Text(verbatim: "How much of the pack did you eat?").font(PL.font(15, .bold)).foregroundStyle(PL.ink)
                HStack(spacing: 6) {
                    ForEach(Self.portions, id: \.name) { portion in
                        let amount = packGrams.map { Self.text($0 * portion.share) }
                        Button { if let amount { grams = amount } } label: { Text(verbatim: portion.name) }
                            .buttonStyle(PLButtonStyle(kind: amount != nil && amount == grams ? .mint : .ghost, height: 42))
                            .accessibilityLabel(Text(verbatim: portion.spoken))
                            .accessibilityAddTraits(amount != nil && amount == grams ? .isSelected : [])
                    }
                }
                .disabled(packGrams == nil)
                .opacity(packGrams == nil ? 0.45 : 1)
                gramsField("Whole pack", $pack)
                gramsField("You ate", $grams)
                Text(verbatim: packGrams == nil ? "The pack size isn't in the food database. Type it from the label, or just type what you ate."
                                                : eatenKcal(found).map { "\($0) kcal. Ate less? Type the grams." } ?? "Pick a part, or type the grams.").plSmall()
                Button {
                    if let g = Self.number(grams), g > 0 { NutritionStore.shared.add(found, grams: g, at: date); dismiss() }
                } label: { Text(verbatim: "Add as \(PLMeal(date: date).rawValue)") }.buttonStyle(.plMint).disabled((Self.number(grams) ?? 0) <= 0)
                Button { self.found = nil; message = "Point the camera at the barcode…" } label: { Text(verbatim: "Scan another") }.buttonStyle(.plGhost)
            } else if !DataScannerViewController.isSupported {
                Text(verbatim: "Barcode scanning isn't available on this iPhone. Type the food instead.").plNote()
            } else {
                BarcodeScanner { code in Task { await look(up: code) } }
                    .frame(height: 260).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(verbatim: message).plSmall()
            }
        }
    }

    /// Parts of a pack that are easy to judge by eye.
    private static let portions: [(name: String, share: Double, spoken: String)] = [
        ("All", 1, "The whole pack"), ("3/4", 0.75, "Three quarters"), ("1/2", 0.5, "Half"), ("1/4", 0.25, "A quarter"), ("1/8", 0.125, "An eighth"),
    ]

    private var packGrams: Double? { Self.number(pack).flatMap { $0 > 0 ? $0 : nil } }

    private static func number(_ text: String) -> Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }
    private static func text(_ grams: Double) -> String { String(Int(grams.rounded())) }

    private func eatenKcal(_ food: FoodItem) -> String? {
        Self.number(grams).flatMap { $0 > 0 ? PLFormat.int(food.kcalPer100 * $0 / 100) : nil }
    }

    private func gramsField(_ title: String, _ value: Binding<String>) -> some View {
        PLInset {
            HStack {
                Text(verbatim: title).font(PL.font(15)).foregroundStyle(PL.ink)
                Spacer(minLength: 8)
                TextField(text: value, prompt: Text(verbatim: "0").foregroundStyle(PL.mute)) { Text(verbatim: "\(title), grams") }
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .font(PL.mono(15)).foregroundStyle(PL.ink).frame(width: 80)
                Text(verbatim: "g").font(PL.font(15)).foregroundStyle(PL.mute)
            }
        }
    }

    /// Starts on the whole pack when its size is known, so one tap on a part is all that is left.
    private func show(_ food: FoodItem) {
        pack = food.packGrams.map(Self.text) ?? ""
        grams = pack
        found = food
    }

    private func look(up code: String) async {
        guard !busy, found == nil else { return }
        busy = true
        defer { busy = false }
        message = "Looking up \(code)…"
        do {
            if let item = try await OpenFoodFacts.product(barcode: code) { show(item) } else { message = "Not in the open food database. Try typing the food instead." }
        } catch { message = "The food database could not be reached." }
    }
}
