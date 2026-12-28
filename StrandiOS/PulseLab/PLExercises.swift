import WhoopStore

/// The classic exercises offered when writing a plan, with the muscles each one works.
struct PLExercise: Identifiable, Hashable {
    enum Group: String, CaseIterable { case chest = "Chest", back = "Back", legs = "Legs", shoulders = "Shoulders", arms = "Arms", core = "Core" }

    let name: String
    let group: Group
    let primary: LiftMuscle
    let secondary: [LiftMuscle]
    var id: String { name }

    private init(_ name: String, _ group: Group, _ primary: LiftMuscle, _ secondary: [LiftMuscle] = []) {
        self.name = name
        self.group = group
        self.primary = primary
        self.secondary = secondary
    }

    static let all: [PLExercise] = [
        .init("Bench press", .chest, .chest, [.triceps, .frontDelts]),
        .init("Incline bench press", .chest, .chest, [.frontDelts, .triceps]),
        .init("Dumbbell bench press", .chest, .chest, [.triceps, .frontDelts]),
        .init("Incline dumbbell press", .chest, .chest, [.frontDelts, .triceps]),
        .init("Chest press machine", .chest, .chest, [.triceps, .frontDelts]),
        .init("Cable fly", .chest, .chest, [.frontDelts]),
        .init("Pec deck", .chest, .chest, [.frontDelts]),
        .init("Dips", .chest, .chest, [.triceps, .frontDelts]),
        .init("Push-ups", .chest, .chest, [.triceps, .frontDelts]),

        .init("Pull-ups", .back, .lats, [.biceps, .upperBack]),
        .init("Chin-ups", .back, .lats, [.biceps, .upperBack]),
        .init("Lat pulldown", .back, .lats, [.biceps, .upperBack]),
        .init("Barbell row", .back, .upperBack, [.lats, .biceps]),
        .init("Dumbbell row", .back, .lats, [.upperBack, .biceps]),
        .init("Seated cable row", .back, .upperBack, [.lats, .biceps]),
        .init("Chest-supported row", .back, .upperBack, [.lats, .rearDelts]),
        .init("Deadlift", .back, .hamstrings, [.glutes, .lowerBack, .traps]),
        .init("Back extension", .back, .lowerBack, [.glutes, .hamstrings]),
        .init("Shrugs", .back, .traps, [.forearms]),

        .init("Squat", .legs, .quads, [.glutes, .adductors]),
        .init("Front squat", .legs, .quads, [.glutes, .upperBack]),
        .init("Leg press", .legs, .quads, [.glutes]),
        .init("Hack squat", .legs, .quads, [.glutes]),
        .init("Bulgarian split squat", .legs, .quads, [.glutes, .adductors]),
        .init("Lunges", .legs, .quads, [.glutes, .hamstrings]),
        .init("Romanian deadlift", .legs, .hamstrings, [.glutes, .lowerBack]),
        .init("Hip thrust", .legs, .glutes, [.hamstrings]),
        .init("Leg extension", .legs, .quads),
        .init("Leg curl", .legs, .hamstrings),
        .init("Calf raise", .legs, .calves),

        .init("Overhead press", .shoulders, .frontDelts, [.triceps, .sideDelts]),
        .init("Dumbbell shoulder press", .shoulders, .frontDelts, [.triceps, .sideDelts]),
        .init("Lateral raise", .shoulders, .sideDelts),
        .init("Rear delt fly", .shoulders, .rearDelts, [.upperBack]),
        .init("Face pull", .shoulders, .rearDelts, [.upperBack, .traps]),

        .init("Biceps curl", .arms, .biceps, [.forearms]),
        .init("Hammer curl", .arms, .biceps, [.forearms]),
        .init("Preacher curl", .arms, .biceps),
        .init("Triceps pushdown", .arms, .triceps),
        .init("Overhead triceps extension", .arms, .triceps),
        .init("Skull crushers", .arms, .triceps),
        .init("Close-grip bench press", .arms, .triceps, [.chest, .frontDelts]),

        .init("Plank", .core, .abs, [.obliques]),
        .init("Cable crunch", .core, .abs),
        .init("Hanging leg raise", .core, .abs, [.obliques]),
        .init("Ab wheel", .core, .abs, [.lowerBack]),
        .init("Russian twist", .core, .obliques, [.abs]),
    ]

    static let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    /// Ready-made plans to start from. Each name is in `all`.
    static let starters: [(name: String, exercises: [String])] = [
        ("Full body", ["Squat", "Bench press", "Barbell row", "Overhead press", "Romanian deadlift", "Plank"]),
        ("Push", ["Bench press", "Overhead press", "Incline dumbbell press", "Lateral raise", "Triceps pushdown"]),
        ("Pull", ["Pull-ups", "Barbell row", "Lat pulldown", "Face pull", "Biceps curl"]),
        ("Legs", ["Squat", "Romanian deadlift", "Leg press", "Leg curl", "Calf raise"]),
    ]
}
