import SwiftUI
import PhotosUI
import StrandDesign
#if canImport(VisionKit)
import VisionKit
#endif

/// Pulse Lab nutrition log (More › Body › Nutrition): today's calories and macros, plus four ways to
/// add food: search, barcode, voice and a meal photo sent to the user's own AI chat. No paid key.
struct NutritionView: View {
    @ObservedObject private var store = NutritionStore.shared
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var day = Date()
    @State private var sheet: AddSheet?
    @State private var photoItem: PhotosPickerItem?
    @State private var photoImage: Image?

    enum AddSheet: Identifiable {
        case search(String), barcode, voice, manual
        var id: String {
            switch self {
            case .search(let q): return "search-\(q)"
            case .barcode: return "barcode"
            case .voice: return "voice"
            case .manual: return "manual"
            }
        }
    }

    private var todays: [FoodEntry] { store.entries(on: day) }

    var body: some View {
        ScreenScaffold(title: "Nutrition", subtitle: "Calories and macros you log") {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                totalsCard
                if !todays.isEmpty { balanceCard }
                addCard
                photoCard
                if !todays.isEmpty { entriesCard }
                if !store.favourites.isEmpty || !store.recents.isEmpty { quickAddCard }
                Text("Food values from Open Food Facts (open database). Searches and scans are the only time Pulse Lab goes online for this; your log stays on your phone.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .sheet(item: $sheet) { s in
            NavigationStack {
                switch s {
                case .search(let q): FoodSearchSheet(initialQuery: q)
                case .barcode: BarcodeSheet()
                case .voice: VoiceFoodSheet()
                case .manual: ManualFoodSheet()
                }
            }
        }
        .onChange(of: photoItem) { _, item in
            Task {
                guard let data = try? await item?.loadTransferable(type: Data.self),
                      let ui = UIImage(data: data) else { return }
                photoImage = Image(uiImage: ui)
            }
        }
    }

    private var totalsCard: some View {
        let kcal = todays.reduce(0) { $0 + $1.kcal }
        return NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Today").strandOverline()
                    Spacer()
                    DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                        .labelsHidden()
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Int(kcal.rounded()))")
                        .font(StrandFont.display(44))
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("kcal").font(StrandFont.subhead).foregroundStyle(StrandPalette.textTertiary)
                }
                HStack(spacing: NoopMetrics.space3) {
                    StatTile(label: "Protein", value: grams(todays.reduce(0) { $0 + $1.protein }))
                    StatTile(label: "Carbs", value: grams(todays.reduce(0) { $0 + $1.carbs }))
                    StatTile(label: "Fat", value: grams(todays.reduce(0) { $0 + $1.fat }))
                }
            }
        }
    }

    private var addCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add food").strandOverline()
                HStack(spacing: 10) {
                    addButton("Search", "magnifyingglass") { sheet = .search("") }
                    addButton("Barcode", "barcode.viewfinder") { sheet = .barcode }
                    addButton("Voice", "mic.fill") { sheet = .voice }
                    addButton("Manual", "square.and.pencil") { sheet = .manual }
                }
            }
        }
    }

    private func addButton(_ title: LocalizedStringKey, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                Text(title).font(StrandFont.caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(NoopPanelSurface(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .foregroundStyle(StrandPalette.accent)
    }

    private var photoCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Meal photo").strandOverline()
                Text("Pick a photo, then send it to your own AI chat (ChatGPT, Gemini, Claude…) to estimate the calories. Log the answer with Manual.")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                HStack {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Choose photo", systemImage: "photo")
                    }
                    Spacer()
                    if let photoImage {
                        ShareLink(item: photoImage,
                                  message: Text("Estimate the calories, protein, carbs and fat of this meal. List each food with its weight in grams."),
                                  preview: SharePreview(Text("Meal photo"), image: photoImage)) {
                            Label("Export to AI", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                .font(StrandFont.subhead)
                .tint(StrandPalette.accent)
            }
        }
    }

    private var entriesCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Logged").strandOverline()
                ForEach(todays) { e in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: e.food.name).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                            Text("\(Int(e.grams)) g · \(e.date.formatted(date: .omitted, time: .shortened))")
                                .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                        }
                        Spacer()
                        Text("\(Int(e.kcal.rounded())) kcal").font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        Button { store.delete(e) } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityLabel("Delete")
                    }
                }
            }
        }
    }

    private var quickAddCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Quick add").strandOverline()
                ForEach(store.favourites + store.recents.filter { !store.isFavourite($0) }) { f in
                    FoodRow(food: f)
                }
            }
        }
    }

    private func grams(_ g: Double) -> String { "\(Int(g.rounded())) g" }

    private static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private func balance(on date: Date) -> NutritionBalance {
        let metric = repo.days.first { $0.day == Self.dayKey.string(from: date) }
        return NutritionBalance.make(entries: store.entries(on: date), strapKcal: metric?.activeKcalEst,
                                     trainingDay: (metric?.exerciseCount ?? 0) > 0,
                                     weightKg: profile.weightKg, heightCm: profile.heightCm,
                                     age: profile.age, sex: profile.sex)
    }

    /// Average balance over the last 7 days that have food logged (today excluded while it runs).
    private var weekAverage: (kcal: Double, days: Int)? {
        let cal = Calendar.current
        let start = cal.isDateInToday(day) ? 1 : 0
        let logged = (start..<(start + 7)).compactMap { cal.date(byAdding: .day, value: -$0, to: day) }
            .filter { !store.entries(on: $0).isEmpty }
        guard logged.count >= 3 else { return nil }
        return (logged.map { balance(on: $0).balanceKcal }.reduce(0, +) / Double(logged.count), logged.count)
    }

    private var balanceCard: some View {
        let b = balance(on: day)
        let isToday = Calendar.current.isDateInToday(day)
        let diff = Int(b.balanceKcal.rounded())
        return NoopCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Balance").strandOverline()
                HStack(alignment: .firstTextBaseline) {
                    Text(diff < 0 ? "Deficit" : "Surplus")
                        .font(StrandFont.headline)
                        .foregroundStyle(diff < 0 ? StrandPalette.metricCyan : StrandPalette.metricAmber)
                    Spacer()
                    Text("\(abs(diff)) kcal").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                }
                Text(b.burnedFromStrap
                     ? (isToday ? "Eaten \(Int(b.intakeKcal.rounded())) kcal, burned \(Int(b.burnedKcal.rounded())) kcal so far (strap estimate)."
                                : "Eaten \(Int(b.intakeKcal.rounded())) kcal, burned \(Int(b.burnedKcal.rounded())) kcal (strap estimate).")
                     : "Eaten \(Int(b.intakeKcal.rounded())) kcal, burned about \(Int(b.burnedKcal.rounded())) kcal (estimate from your profile).")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                levelRow("Protein", value: b.protein, target: b.proteinTarget, level: b.proteinLevel)
                levelRow("Carbs", value: b.carbs, target: b.carbsTarget, level: b.carbsLevel)
                Text(b.trainingDay ? "Targets for a training day." : "Targets for a rest day.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                if let week = weekAverage {
                    let kg = NutritionBalance.weeklyWeightChangeKg(averageBalanceKcal: week.kcal)
                    Text(abs(kg) < 0.1
                         ? "Last \(week.days) logged days: about even. Your weight should stay stable."
                         : (kg < 0 ? "Last \(week.days) logged days: \(Int(abs(week.kcal).rounded())) kcal a day under. At this pace you lose about \(String(format: "%.1f", abs(kg))) kg a week."
                                   : "Last \(week.days) logged days: \(Int(week.kcal.rounded())) kcal a day over. At this pace you gain about \(String(format: "%.1f", kg)) kg a week."))
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                }
                Text("Rough guide, not medical advice. Log everything you eat for it to be right.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    private func levelRow(_ title: LocalizedStringKey, value: Double, target: Double, level: NutritionBalance.Level) -> some View {
        HStack {
            Text(title).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
            Spacer()
            Text("\(Int(value.rounded())) / \(Int(target.rounded())) g").font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            Text(level == .low ? "Too low" : level == .high ? "High" : "On track")
                .font(StrandFont.caption)
                .foregroundStyle(level == .ok ? StrandPalette.accent : StrandPalette.statusWarning)
                .frame(width: 70, alignment: .trailing)
        }
    }
}

/// One food with its kcal per 100 g, a favourite star, and an Add button that asks for the grams.
struct FoodRow: View {
    @ObservedObject private var store = NutritionStore.shared
    let food: FoodItem
    var defaultGrams: Double = 100
    var onAdded: (() -> Void)?
    @State private var grams = ""
    @State private var asking = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: food.name).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary).lineLimit(2)
                Text("\(Int(food.kcalPer100.rounded())) kcal per 100 g").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
            Spacer()
            Button { store.toggleFavourite(food) } label: {
                Image(systemName: store.isFavourite(food) ? "star.fill" : "star")
            }
            .buttonStyle(.plain)
            .foregroundStyle(StrandPalette.metricAmber)
            .accessibilityLabel("Favourite")
            Button {
                grams = String(Int(defaultGrams))
                asking = true
            } label: { Image(systemName: "plus.circle.fill").font(.system(size: 22)) }
            .buttonStyle(.plain)
            .foregroundStyle(StrandPalette.accent)
            .accessibilityLabel("Add")
        }
        .alert("How many grams?", isPresented: $asking) {
            TextField("Grams", text: $grams).keyboardType(.decimalPad)
            Button("Add") {
                if let g = Double(grams.replacingOccurrences(of: ",", with: ".")), g > 0 {
                    store.add(food, grams: g)
                    onAdded?()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct FoodSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let initialQuery: String
    var grams: Double = 100
    @State private var query = ""
    @State private var results: [FoodItem] = []
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        List {
            if loading { ProgressView() }
            if failed { Text("Search failed. Check your internet connection.").foregroundStyle(StrandPalette.textSecondary) }
            ForEach(results) { f in FoodRow(food: f, defaultGrams: grams) { dismiss() } }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search foods")
        .onSubmit(of: .search) { Task { await run() } }
        .navigationTitle("Search food")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        .task {
            if query.isEmpty && !initialQuery.isEmpty {
                query = initialQuery
                await run()
            }
        }
    }

    private func run() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        loading = true; failed = false
        do { results = try await OpenFoodFacts.search(q) } catch { failed = true; results = [] }
        loading = false
    }
}

struct VoiceFoodSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var voice = CoachVoiceInput()
    @State private var text = ""
    @State private var items: [FoodPhraseParser.Item] = []

    var body: some View {
        Form {
            Section {
                TextField("e.g. 200 g chicken and 150 g rice", text: $text, axis: .vertical)
                Button {
                    if voice.isRecording {
                        voice.stopTranscribing { final in text = final; items = FoodPhraseParser.parse(final) }
                    } else {
                        voice.requestAuthorization { _ in
                            voice.startTranscribing { partial in text = partial }
                        }
                    }
                } label: {
                    Label(voice.isRecording ? "Stop" : "Speak", systemImage: voice.isRecording ? "stop.circle.fill" : "mic.fill")
                }
                if let msg = voice.statusMessage { Text(verbatim: msg).font(StrandFont.footnote).foregroundStyle(StrandPalette.statusWarning) }
                Button("Find foods") { items = FoodPhraseParser.parse(text) }
            } footer: {
                Text("Speech is turned into text on your iPhone. Each food is then looked up in Open Food Facts.")
            }
            if !items.isEmpty {
                Section("Foods") {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        NavigationLink {
                            FoodSearchSheet(initialQuery: item.name, grams: item.grams ?? 100)
                        } label: {
                            Text(verbatim: item.grams.map { "\(Int($0)) g · \(item.name)" } ?? item.name)
                        }
                    }
                }
            }
        }
        .navigationTitle("Log by voice")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
    }
}

struct ManualFoodSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""

    var body: some View {
        Form {
            Section {
                TextField("Food or meal", text: $name)
                TextField("Calories (kcal)", text: $kcal).keyboardType(.decimalPad)
                TextField("Protein (g)", text: $protein).keyboardType(.decimalPad)
                TextField("Carbs (g)", text: $carbs).keyboardType(.decimalPad)
                TextField("Fat (g)", text: $fat).keyboardType(.decimalPad)
            } footer: {
                Text("Enter the totals for the whole portion.")
            }
        }
        .navigationTitle("Add manually")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    // Stored as a 100 g portion so the per-100 g values equal the totals entered.
                    let food = FoodItem(name: name.isEmpty ? String(localized: "Meal") : name,
                                        kcalPer100: num(kcal), proteinPer100: num(protein),
                                        carbsPer100: num(carbs), fatPer100: num(fat),
                                        barcode: nil, source: "Manual")
                    NutritionStore.shared.add(food, grams: 100)
                    dismiss()
                }
                .disabled(num(kcal) <= 0)
            }
        }
    }

    private func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
}

struct BarcodeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var code: String?
    @State private var found: FoodItem?
    @State private var message: String?

    var body: some View {
        VStack(spacing: 16) {
            if let found {
                FoodRow(food: found) { dismiss() }
                    .padding()
            } else if let message {
                Text(verbatim: message).foregroundStyle(StrandPalette.textSecondary).padding()
            }
            #if canImport(VisionKit)
            if found == nil && DataScannerViewController.isSupported {
                BarcodeScanner { scanned in
                    guard code == nil else { return }
                    code = scanned
                    Task { await lookup(scanned) }
                }
            } else if found == nil {
                Text("Barcode scanning isn't available on this iPhone.").foregroundStyle(StrandPalette.textSecondary)
            }
            #endif
        }
        .navigationTitle("Scan barcode")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
    }

    private func lookup(_ barcode: String) async {
        do {
            if let item = try await OpenFoodFacts.product(barcode: barcode) {
                found = item
            } else {
                message = String(localized: "Product not found in Open Food Facts. Use Search or Manual.")
                code = nil
            }
        } catch {
            message = String(localized: "Lookup failed. Check your internet connection.")
            code = nil
        }
    }
}

#if canImport(VisionKit)
/// VisionKit live barcode scanner (iOS 16+, A12 or newer).
struct BarcodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce])],
                                           qualityLevel: .balanced, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let b) in items {
                if let value = b.payloadStringValue { onCode(value); return }
            }
        }
    }
}
#endif
